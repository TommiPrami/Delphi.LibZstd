unit LZSBenchmark.Main;

interface

procedure RunBenchmark;

implementation

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.Generics.Collections, System.IOUtils,
  LZSBenchmark.Report, LZSBenchmark.Worker, ZSTD, ZSTDLib;

const
  // The levels above this are slow, so they are only measured once by default
  LAST_FAST_LEVEL = 9;
  DEFAULT_FAST_RUNS = 3;
  DEFAULT_THREADS = 8;

type
  TOptions = record
    SourceFileName: string;
    Levels: TArray<Integer>;
    Threads: TArray<Integer>;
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
  Writeln;
  Writeln('  -levels   compression levels, default: 1,3,6,9,12,15,19,22');
  Writeln('  -threads  worker threads, 0 = single-threaded, default: 0,8,<number of CPU threads>');
  Writeln('  -runs     runs per combination, the median is reported');
  Writeln('            default: ', DEFAULT_FAST_RUNS, ' for levels 1-', LAST_FAST_LEVEL, ', 1 for the higher levels');
  Writeln;
  Writeln('Example: LibZstdBenchmark C:\Data\test.bin -levels 1,3,9 -threads 0,4,8');
  Writeln;
  Writeln('The results are written beside the exe: Benchmark_<date>_<time>.md (table), .csv (table) and .txt (test details).');
  Writeln('Ctrl+C stops the benchmark and keeps the results so far.');
end;

// The DLL is loaded on the first call
procedure CheckDll;
begin
  ZSTDDllName := 'libzstd.dll';
  try
    ZSTD_versionNumber;
  except
    on E: Exception do
    begin
      // With no DLL the exception only says "procedure could not be found"
      var LReason := 'No ' + {$IFDEF WIN64}'64'{$ELSE}'32'{$ENDIF} + '-bit ' + ZSTDDllName + ' found.';
      if GetModuleHandle(PChar(ZSTDDllName)) <> 0 then
        LReason := 'Could not use ' + GetModuleName(GetModuleHandle(PChar(ZSTDDllName))) + ': ' + E.Message;

      raise Exception.Create(LReason + sLineBreak
        + 'Copy it to: ' + ExtractFilePath(ParamStr(0)) + sLineBreak
        + 'See libzstd-dll\BuildScripts\README.md for how to build it.');
    end;
  end;
end;

function MaxWorkerThreads: Integer;
var
  LOptions: TZSTDCompressOptions;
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
begin
  Result := Default(TOptions);

  // PowerShell turns 1,3,9 into separate parameters, so a list goes on until the next switch
  var LSwitch := '';
  for var LIndex := 1 to ParamCount do
  begin
    var LParam := ParamStr(LIndex);

    if LParam.StartsWith('-') or LParam.StartsWith('/') then
    begin
      LSwitch := '-' + LParam.Substring(1).ToLower;
      if not TArray.Contains<string>(['-levels', '-threads', '-runs'], LSwitch) then
        raise Exception.Create('Unknown option: ' + LParam);
    end
    else if LSwitch = '-levels' then
      AddNumbers(Result.Levels, LParam, LSwitch, 1, TZSTDCompressStream.MaxLevel)
    else if LSwitch = '-threads' then
      AddNumbers(Result.Threads, LParam, LSwitch, 0, MaxWorkerThreads)
    else if LSwitch = '-runs' then
      AddNumbers(LRuns, LParam, LSwitch, 1, 100)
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

  if Length(Result.Levels) = 0 then
    Result.Levels := [1, 3, 6, 9, 12, 15, 19, 22];

  if Length(Result.Threads) = 0 then
  begin
    var LMax := TCpuInfo.Current.Threads;
    if LMax > MaxWorkerThreads then
      LMax := MaxWorkerThreads;

    Result.Threads := [0];
    if LMax > DEFAULT_THREADS then
      Result.Threads := Result.Threads + [DEFAULT_THREADS];
    if LMax > 0 then
      Result.Threads := Result.Threads + [LMax];
  end;

  TArray.Sort<Integer>(Result.Levels);
  TArray.Sort<Integer>(Result.Threads);
end;

// Time and memory are the medians of all runs. The compressed size is the same in every run.
function MeasureMedian(const ASourceFileName: string; ALevel, AThreads, ARuns: Integer): TMeasurement;
var
  LMemory: TArray<Int64>;
  LSeconds: TArray<Double>;
begin
  for var LRun := 1 to ARuns do
  begin
    Result := Measure(ASourceFileName, ALevel, AThreads, LRun = 1); // checking the result once is enough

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

procedure RunBenchmark;
var
  LBenchmark: TBenchmark;
begin
  if ParamCount = 0 then
  begin
    ShowUsage;
    Exit;
  end;

  CheckDll;
  var LOptions := ReadOptions;

  LBenchmark := Default(TBenchmark);
  LBenchmark.SourceFileName := LOptions.SourceFileName;
  LBenchmark.SourceSize := TFile.GetSize(LOptions.SourceFileName);
  LBenchmark.Levels := LOptions.Levels;
  LBenchmark.Threads := LOptions.Threads;
  LBenchmark.RunsText := LOptions.RunsText;
  LBenchmark.ZstdVersion := string(AnsiString(ZSTD_versionString));
  LBenchmark.Started := Now;
  SetLength(LBenchmark.Results, Length(LOptions.Levels), Length(LOptions.Threads));

  if LBenchmark.SourceSize = 0 then
    raise Exception.Create('The file is empty: ' + LOptions.SourceFileName);

  Writeln(LBenchmark.Info);
  if MaxWorkerThreads = 0 then
    Writeln('This libzstd.dll is built without multithreading, so only single-threaded compression is measured.' + sLineBreak);

  SetConsoleCtrlHandler(@ConsoleCtrlHandler, True);

  var LBaseFileName := ExtractFilePath(ParamStr(0)) + 'Benchmark_'
    + FormatDateTime('yyyy-mm-dd_hhnnss', LBenchmark.Started, TFormatSettings.Invariant);

  for var LLevelIndex := 0 to High(LOptions.Levels) do
  begin
    for var LThreadIndex := 0 to High(LOptions.Threads) do
    begin
      var LLevel := LOptions.Levels[LLevelIndex];
      Write(Format('Level %2d, %15s: ', [LLevel, ThreadsText(LOptions.Threads[LThreadIndex])]));

      var LResult := MeasureMedian(LOptions.SourceFileName, LLevel, LOptions.Threads[LThreadIndex], LOptions.RunsForLevel(LLevel));
      if GCancelled then
        Break;

      LBenchmark.Results[LLevelIndex, LThreadIndex] := LResult;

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
