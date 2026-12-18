unit LZSBenchmark.Main;

interface

procedure RunBenchmark;

implementation

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.Generics.Collections, System.IOUtils, System.Math,
  LZSBenchmark.Report, LZSBenchmark.Worker, ZSTD, ZSTDLib, LZ4, LZ4Lib;

const
  // The levels above this are slow, so they are only measured once by default
  LAST_FAST_LEVEL = 9;
  DEFAULT_FAST_RUNS = 3;
  DEFAULT_THREADS = 8;

  ALGORITHM_ZSTD = 'zstd';
  ALGORITHM_LZ4 = 'LZ4';
  ALGORITHM_7ZIP = '7z LZMA2';
  NO_LEVELS = 'none';

type
  TOptions = record
    SourceFileName: string;
    Levels: TArray<Integer>; // empty = zstd is not measured
    Threads: TArray<Integer>;
    LZ4Levels: TArray<Integer>; // empty = LZ4 is not measured
    SevenZipFileName: string; // '' = 7-Zip is not measured
    SevenZipLevels: TArray<Integer>;
    Runs: Integer; // 0 = default
    function RunsForLevel(ALevel: Integer): Integer;
    function RunsText: string;
  end;

var
  GCancelled: Boolean;

function TOptions.RunsForLevel(ALevel: Integer): Integer;
begin
  if Runs > 0 then
    Result := Runs
  else if ALevel <= LAST_FAST_LEVEL then
    Result := DEFAULT_FAST_RUNS
  else
    Result := 1;
end;

function TOptions.RunsText: string;
begin
  if Runs = 1 then
    Result := 'one'
  else if Runs > 1 then
    Result := Format('median of %d', [Runs])
  else
    Result := Format('median of %d for levels 1-%d, one for the higher levels', [DEFAULT_FAST_RUNS, LAST_FAST_LEVEL]);
end;

// Ctrl+C also reaches the worker process and ends it. This process goes on and saves what it has.
function ConsoleCtrlHandler(ACtrlType: DWORD): BOOL; stdcall;
begin
  Result := ACtrlType in [CTRL_C_EVENT, CTRL_BREAK_EVENT];
  if Result then
    GCancelled := True;
end;

procedure ShowUsage;
begin
  Writeln('Compresses a file with several levels and thread counts, and measures speed, ratio and memory.');
  Writeln;
  Writeln('  LibZstdBenchmark <file> [-levels <list>] [-threads <list>] [-runs <count>]');
  Writeln('                   [-lz4 [-lz4levels <list>]] [-7z <7z.exe> [-7zlevels <list>]]');
  Writeln;
  Writeln('  -levels    zstd compression levels, default: 1,3,6,9,12,15,19,22');
  Writeln('             ', NO_LEVELS, ' = measure only LZ4 and/or 7-Zip');
  Writeln('  -threads   thread counts, 0 = single-threaded, default: 0,8,<number of CPU threads>');
  Writeln('  -runs      runs per combination, the median is reported');
  Writeln('             default: ', DEFAULT_FAST_RUNS, ' for levels 1-', LAST_FAST_LEVEL, ', 1 for the higher levels');
  Writeln('  -lz4       measures also LZ4, needs liblz4.dll. Threads need version 1.11 or newer.');
  Writeln('  -lz4levels LZ4 compression levels, default: 1,3,6,9,12');
  Writeln('  -7z        path and file name of 7z.exe: measures also 7-Zip, with its default method (LZMA2)');
  Writeln('  -7zlevels  7-Zip compression levels, default: 1,3,5,7,9');
  Writeln;
  Writeln('Examples:');
  Writeln('  LibZstdBenchmark C:\Data\test.bin -levels 1,3,9 -threads 0,4,8');
  Writeln('  LibZstdBenchmark C:\Data\test.bin -lz4 -7z "C:\Program Files\7-Zip\7z.exe"');
  Writeln;
  Writeln('The results are written beside the exe: Benchmark_<date>_<time>.md (table), .csv (table) and .txt (test details).');
  Writeln('Ctrl+C stops the benchmark and keeps the results so far.');
end;

// ACallDll calls any function of the DLL: the DLL is loaded on the first call.
// It is the one beside the exe, or if it isn't there, the one that Windows finds.
procedure CheckDll(const ADllName, AHelp: string; const ACallDll: TProc);
begin
  try
    ACallDll;
  except
    on E: Exception do
    begin
      // With no DLL the exception only says "procedure could not be found"
      var LReason := 'No ' + {$IFDEF WIN64}'64'{$ELSE}'32'{$ENDIF} + '-bit ' + ADllName + ' found.';
      if GetModuleHandle(PChar(ADllName)) <> 0 then
        LReason := 'Could not use ' + GetModuleName(GetModuleHandle(PChar(ADllName))) + ': ' + E.Message;

      raise Exception.Create(LReason + sLineBreak
        + 'Copy it to: ' + ExtractFilePath(ParamStr(0)) + sLineBreak
        + AHelp);
    end;
  end;
end;

procedure CheckZstdDll;
begin
  CheckDll('libzstd.dll', 'See libzstd-dll\BuildScripts\README.md for how to build it.',
    procedure
    begin
      ZSTD_versionNumber;
    end);
end;

procedure CheckLZ4Dll;
begin
  CheckDll('liblz4.dll', 'It is part of LZ4: https://github.com/lz4/lz4',
    procedure
    begin
      LZ4_versionNumber;
    end);
end;

function MaxZstdThreads: Integer;
var
  LOptions: TZSTDCompressOptions;
begin
  LOptions.Init;
  Result := LOptions.WorkersMax;
end;

function MaxLZ4Threads: Integer;
var
  LOptions: TLZ4CompressOptions;
begin
  LOptions.Init;
  Result := LOptions.WorkersMax;
end;

// Adds the numbers of '1,3,9' to AList and checks that they are in range
procedure AddNumbers(var AList: TArray<Integer>; const AText, AName: string; AMin, AMax: Integer);
var
  LValue: Integer;
begin
  for var LPart in AText.Split([','], TStringSplitOptions.ExcludeEmpty) do
  begin
    if not TryStrToInt(LPart.Trim, LValue) then
      raise Exception.CreateFmt('%s: "%s" is not a number', [AName, LPart]);
    if (LValue < AMin) or (LValue > AMax) then
      raise Exception.CreateFmt('%s: %d is not in the range %d..%d', [AName, LValue, AMin, AMax]);

    if not TArray.Contains<Integer>(AList, LValue) then
      AList := AList + [LValue];
  end;
end;

function ReadOptions: TOptions;
var
  LRuns: TArray<Integer>;
  LThreadLists: TArray<string>;
begin
  Result := Default(TOptions);

  // PowerShell turns 1,3,9 into separate parameters, so a list goes on until the next switch
  var LSwitch := '';
  var LIsZstdMeasured := True;
  var LIsLZ4Measured := False;
  for var LIndex := 1 to ParamCount do
  begin
    var LParam := ParamStr(LIndex);

    if LParam.StartsWith('-') or LParam.StartsWith('/') then
    begin
      LSwitch := '-' + LParam.Substring(1).ToLower;
      if not TArray.Contains<string>(['-levels', '-threads', '-runs', '-lz4', '-lz4levels', '-7z', '-7zlevels'], LSwitch) then
        raise Exception.Create('Unknown option: ' + LParam);

      if LSwitch.StartsWith('-lz4') and not LIsLZ4Measured then
      begin
        LIsLZ4Measured := True;
        CheckLZ4Dll; // the highest level comes from the DLL
      end;
    end
    else if (LSwitch = '-levels') and SameText(LParam, NO_LEVELS) then
      LIsZstdMeasured := False
    else if LSwitch = '-levels' then
    begin
      CheckZstdDll; // the highest level comes from the DLL
      AddNumbers(Result.Levels, LParam, LSwitch, 1, TZSTDCompressStream.MaxLevel);
    end
    else if LSwitch = '-threads' then
      LThreadLists := LThreadLists + [LParam] // the allowed range depends on the other parameters
    else if LSwitch = '-runs' then
      AddNumbers(LRuns, LParam, LSwitch, 1, 100)
    else if LSwitch = '-lz4levels' then
      AddNumbers(Result.LZ4Levels, LParam, LSwitch, 1, TLZ4CompressStream.MaxLevel)
    else if LSwitch = '-7zlevels' then
      AddNumbers(Result.SevenZipLevels, LParam, LSwitch, 1, 9)
    else if (LSwitch = '-7z') and Result.SevenZipFileName.IsEmpty then
      Result.SevenZipFileName := ExpandFileName(LParam)
    else if Result.SourceFileName.IsEmpty then
      Result.SourceFileName := ExpandFileName(LParam)
    else
      raise Exception.Create('Only one file can be given. Use quotes if the name has spaces.');
  end;

  if Result.SourceFileName.IsEmpty then
    raise Exception.Create('No file given');
  if not FileExists(Result.SourceFileName) then
    raise Exception.Create('File not found: ' + Result.SourceFileName);

  if Length(LRuns) > 1 then
    raise Exception.Create('-runs: give only one number');
  if Length(LRuns) = 1 then
    Result.Runs := LRuns[0];

  if not LIsZstdMeasured then
    Result.Levels := nil
  else
  begin
    CheckZstdDll;
    if Length(Result.Levels) = 0 then
      Result.Levels := [1, 3, 6, 9, 12, 15, 19, 22];
  end;

  if LIsLZ4Measured and (Length(Result.LZ4Levels) = 0) then
    Result.LZ4Levels := [1, 3, 6, 9, 12];

  if Result.SevenZipFileName.IsEmpty then
  begin
    if Length(Result.SevenZipLevels) > 0 then
      raise Exception.Create('Give also the path and file name of 7z.exe: -7z <7z.exe>');
    if not LIsZstdMeasured and not LIsLZ4Measured then
      raise Exception.Create('Nothing to measure: give also -lz4 or -7z <7z.exe>');
  end
  else
  begin
    if not FileExists(Result.SevenZipFileName) then
      raise Exception.Create('File not found: ' + Result.SevenZipFileName);
    if Length(Result.SevenZipLevels) = 0 then
      Result.SevenZipLevels := [1, 3, 5, 7, 9];
  end;

  // The highest of those that are measured: a DLL without multithreading doesn't limit the others
  var LCpuThreads := TCpuInfo.Current.Threads;
  var LMaxThreads := 0;
  if LIsZstdMeasured then
    LMaxThreads := MaxZstdThreads;
  if LIsLZ4Measured then
    LMaxThreads := Max(LMaxThreads, MaxLZ4Threads);
  if not Result.SevenZipFileName.IsEmpty then
    LMaxThreads := Max(LMaxThreads, LCpuThreads);

  for var LList in LThreadLists do
    AddNumbers(Result.Threads, LList, '-threads', 0, LMaxThreads);

  if Length(Result.Threads) = 0 then
  begin
    var LMax := Min(LCpuThreads, LMaxThreads);

    Result.Threads := [0];
    if LMax > DEFAULT_THREADS then
      Result.Threads := Result.Threads + [DEFAULT_THREADS];
    if LMax > 0 then
      Result.Threads := Result.Threads + [LMax];
  end;

  TArray.Sort<Integer>(Result.Levels);
  TArray.Sort<Integer>(Result.LZ4Levels);
  TArray.Sort<Integer>(Result.SevenZipLevels);
  TArray.Sort<Integer>(Result.Threads);
end;

function SevenZipVersion(const AFileName: string): string;
var
  LMajor, LMinor, LBuild: Cardinal;
begin
  if GetProductVersion(AFileName, LMajor, LMinor, LBuild) then
    Result := Format('%d.%.2d', [LMajor, LMinor])
  else
    Result := 'unknown version';
end;

// Time and memory are the medians of all runs. The compressed size is the same in every run.
// AMeasure makes one run. Its parameter tells if the result must be checked too.
function MeasureMedian(ARuns: Integer; const AMeasure: TFunc<Boolean, TMeasurement>): TMeasurement;
var
  LMemory: TArray<Int64>;
  LSeconds: TArray<Double>;
begin
  for var LRun := 1 to ARuns do
  begin
    Result := AMeasure(LRun = 1); // checking the result once is enough

    if GCancelled then
      Exit(Default(TMeasurement));
    if not Result.IsOK then
      Exit;

    LSeconds := LSeconds + [Result.Seconds];
    LMemory := LMemory + [Result.PeakMemory];
  end;

  TArray.Sort<Double>(LSeconds);
  TArray.Sort<Int64>(LMemory);
  // The middle value, or the average of the two in the middle
  Result.Seconds := (LSeconds[High(LSeconds) div 2] + LSeconds[Length(LSeconds) div 2]) / 2;
  Result.PeakMemory := (LMemory[High(LMemory) div 2] + LMemory[Length(LMemory) div 2]) div 2;
end;

procedure AddRow(var ABenchmark: TBenchmark; const AAlgorithm: string; ALevel: Integer);
var
  LRow: TBenchmarkRow;
begin
  LRow.Algorithm := AAlgorithm;
  LRow.Level := ALevel;
  SetLength(LRow.Results, Length(ABenchmark.Threads));
  ABenchmark.Rows := ABenchmark.Rows + [LRow];
end;

procedure RunBenchmark;
var
  LBenchmark: TBenchmark;
begin
  if ParamCount = 0 then
  begin
    ShowUsage;
    Exit;
  end;

  var LOptions := ReadOptions;

  LBenchmark := Default(TBenchmark);
  LBenchmark.SourceFileName := LOptions.SourceFileName;
  LBenchmark.SourceSize := TFile.GetSize(LOptions.SourceFileName);
  LBenchmark.Threads := LOptions.Threads;

  for var LLevel in LOptions.Levels do
    AddRow(LBenchmark, ALGORITHM_ZSTD, LLevel);
  for var LLevel in LOptions.LZ4Levels do
    AddRow(LBenchmark, ALGORITHM_LZ4, LLevel);
  for var LLevel in LOptions.SevenZipLevels do
    AddRow(LBenchmark, ALGORITHM_7ZIP, LLevel);

  LBenchmark.RunsText := LOptions.RunsText;
  if Length(LOptions.Levels) > 0 then
    LBenchmark.ZstdVersion := string(AnsiString(ZSTD_versionString));
  if Length(LOptions.LZ4Levels) > 0 then
    LBenchmark.LZ4Version := string(AnsiString(LZ4_versionString));
  if not LOptions.SevenZipFileName.IsEmpty then
    LBenchmark.SevenZipVersion := SevenZipVersion(LOptions.SevenZipFileName);
  LBenchmark.Started := Now;

  if LBenchmark.SourceSize = 0 then
    raise Exception.Create('The file is empty: ' + LOptions.SourceFileName);

  Writeln(LBenchmark.Info);
  if (Length(LOptions.Levels) > 0) and (MaxZstdThreads = 0) then
    Writeln('This libzstd.dll is built without multithreading, so zstd is only measured single-threaded.' + sLineBreak);
  if (Length(LOptions.LZ4Levels) > 0) and (MaxLZ4Threads = 0) then
    Writeln('This liblz4.dll is older than 1.11, so LZ4 is only measured single-threaded.' + sLineBreak);

  SetConsoleCtrlHandler(@ConsoleCtrlHandler, True);

  var LBaseFileName := ExtractFilePath(ParamStr(0)) + 'Benchmark_'
    + FormatDateTime('yyyy-mm-dd_hhnnss', LBenchmark.Started, TFormatSettings.Invariant);

  for var LRow in LBenchmark.Rows do
  begin
    for var LThreadIndex := 0 to High(LBenchmark.Threads) do
    begin
      var LThreads := LBenchmark.Threads[LThreadIndex];
      // A DLL without multithreading is only measured single-threaded
      if (LRow.Algorithm = ALGORITHM_ZSTD) and (LThreads > MaxZstdThreads) then
        Continue;
      if (LRow.Algorithm = ALGORITHM_LZ4) and (LThreads > MaxLZ4Threads) then
        Continue;

      Write(Format('%-8s level %2d, %15s: ', [LRow.Algorithm, LRow.Level, ThreadsText(LThreads)]));

      var LResult := MeasureMedian(LOptions.RunsForLevel(LRow.Level),
        function(AVerify: Boolean): TMeasurement
        begin
          if LRow.Algorithm = ALGORITHM_7ZIP then
            Result := Measure7Zip(LOptions.SevenZipFileName, LOptions.SourceFileName, LRow.Level, LThreads, AVerify)
          else if LRow.Algorithm = ALGORITHM_LZ4 then
            Result := Measure(clLZ4, LOptions.SourceFileName, LRow.Level, LThreads, AVerify)
          else
            Result := Measure(clZstd, LOptions.SourceFileName, LRow.Level, LThreads, AVerify);
        end);
      if GCancelled then
        Break;

      LRow.Results[LThreadIndex] := LResult; // the array is shared with LBenchmark.Rows

      if LResult.IsOK then
        Writeln(Format('%9s s  %6s MB/s  ratio %6s  %6s MB of memory', [FormatNumber('0.000', LResult.Seconds),
          FormatSpeed(LBenchmark.Speed(LResult)), FormatNumber('0.00', LBenchmark.Ratio(LResult)),
          FormatNumber('0', LResult.PeakMemory / 1024 / 1024)]))
      else
      begin
        Writeln(LResult.Error);
        ExitCode := 1;
      end;
    end;

    LBenchmark.Save(LBaseFileName); // after every level, so that a long benchmark is never lost completely

    if GCancelled then
    begin
      Writeln('cancelled');
      ExitCode := 1;
      Break;
    end;
  end;

  Writeln;
  Writeln(LBenchmark.MarkdownTable);
  Writeln('Saved: ', LBaseFileName, '.md, .csv and .txt');
end;

end.
