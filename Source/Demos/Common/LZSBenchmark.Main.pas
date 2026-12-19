unit LZSBenchmark.Main;

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}

interface

// The whole program. Also runs the worker processes, see LZSBenchmark.Worker.
procedure RunBenchmarkProgram;

implementation

uses
  SysUtils, Generics.Collections, Math, LZSBenchmark.Report, LZSBenchmark.Worker, LZSDemo.Platform, ZSTD, ZSTDLib, LZ4, LZ4Lib;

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

procedure ShowUsage;
const
  EXAMPLE_FILE = {$IFDEF MSWINDOWS}'C:\Data\test.bin'{$ELSE}'/data/test.bin'{$ENDIF};
  EXAMPLE_7ZIP = {$IFDEF MSWINDOWS}'"C:\Program Files\7-Zip\7z.exe"'{$ELSE}'/usr/bin/7z'{$ENDIF};
begin
  Writeln('Compresses a file with several levels and thread counts, and measures speed, ratio and memory.');
  Writeln;
  Writeln('  LibZstdBenchmark <file> [-levels <list>] [-threads <list>] [-runs <count>]');
  Writeln('                   [-lz4 [-lz4levels <list>]] [-7z <7-Zip> [-7zlevels <list>]]');
  Writeln;
  Writeln('  -levels    zstd compression levels, default: 1,3,6,9,12,15,19,22');
  Writeln('             ', NO_LEVELS, ' = measure only LZ4 and/or 7-Zip');
  Writeln('  -threads   thread counts, 0 = single-threaded, default: 0,8,<number of CPU threads>');
  Writeln('  -runs      runs per combination, the median is reported');
  Writeln('             default: ', DEFAULT_FAST_RUNS, ' for levels 1-', LAST_FAST_LEVEL, ', 1 for the higher levels');
  Writeln('  -lz4       measures also LZ4, needs ', LZ4_FILE, '. Threads need version 1.11 or newer.');
  Writeln('  -lz4levels LZ4 compression levels, default: 1,3,6,9,12');
  Writeln('  -7z        path and file name of the 7-Zip program: measures also 7-Zip, with its default method (LZMA2)');
  Writeln('  -7zlevels  7-Zip compression levels, default: 1,3,5,7,9');
  Writeln;
  Writeln('Examples:');
  Writeln('  LibZstdBenchmark ', EXAMPLE_FILE, ' -levels 1,3,9 -threads 0,4,8');
  Writeln('  LibZstdBenchmark ', EXAMPLE_FILE, ' -lz4 -7z ', EXAMPLE_7ZIP);
  Writeln;
  Writeln('The results are written beside the program: Benchmark_<date>_<time>.md (table), .csv (table) and .txt (test details).');
  Writeln('Ctrl+C stops the benchmark and keeps the results so far.');
end;

procedure RaiseDllError(const AReason, ADllName, AHelp: string);
begin
  raise Exception.Create(AReason + sLineBreak
    + 'Copy the ' + PLATFORM_NAME + ' version of ' + ADllName + ' to: ' + ExtractFilePath(ExeFileName) + sLineBreak
    + AHelp);
end;

// Any function loads the DLL on the first call.
// It is the one beside the program, or if it isn't there, the one that the system finds.
procedure CheckZstdDll;
begin
  try
    ZSTD_versionNumber;
  except
    on E: Exception do
      RaiseDllError(E.Message, ZSTD_FILE, ZSTD_HELP);
  end;
end;

procedure CheckLZ4Dll;
begin
  try
    LZ4_versionNumber;
  except
    on E: Exception do
      RaiseDllError(E.Message, LZ4_FILE, LZ4_HELP);
  end;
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

function ContainsNumber(const AList: TArray<Integer>; AValue: Integer): Boolean;
var
  LValue: Integer;
begin
  for LValue in AList do
    if LValue = AValue then
      Exit(True);

  Result := False;
end;

procedure SortNumbers(var AList: TArray<Integer>);
var
  LList: TList<Integer>;
  LValue: Integer;
begin
  LList := TList<Integer>.Create;
  try
    for LValue in AList do
      LList.Add(LValue);
    LList.Sort;
    AList := LList.ToArray;
  finally
    LList.Free;
  end;
end;

// Adds the numbers of '1,3,9' to AList and checks that they are in range
procedure AddNumbers(var AList: TArray<Integer>; const AText, AName: string; AMin, AMax: Integer);
var
  LPart: string;
  LValue: Integer;
begin
  for LPart in AText.Split([',']) do
  begin
    if LPart = '' then
      Continue;
    if not TryStrToInt(Trim(LPart), LValue) then
      raise Exception.CreateFmt('%s: "%s" is not a number', [AName, LPart]);
    if (LValue < AMin) or (LValue > AMax) then
      raise Exception.CreateFmt('%s: %d is not in the range %d..%d', [AName, LValue, AMin, AMax]);

    if not ContainsNumber(AList, LValue) then
      AList := AList + [LValue];
  end;
end;

// In Linux a name that begins with / is a file
function IsSwitch(const AParameter: string): Boolean;
begin
  Result := AParameter.StartsWith('-') {$IFDEF MSWINDOWS}or AParameter.StartsWith('/'){$ENDIF};
end;

function ReadOptions: TOptions;
const
  SWITCHES = ' -levels -threads -runs -lz4 -lz4levels -7z -7zlevels ';
var
  LCpuThreads, LIndex, LMaxThreads: Integer;
  LIsLZ4Measured, LIsZstdMeasured: Boolean;
  LList, LParam, LSwitch: string;
  LRuns: TArray<Integer>;
  LThreadLists: TArray<string>;
begin
  Result := Default(TOptions);
  LRuns := nil;
  LThreadLists := nil;

  // PowerShell turns 1,3,9 into separate parameters, so a list goes on until the next switch
  LSwitch := '';
  LIsZstdMeasured := True;
  LIsLZ4Measured := False;
  for LIndex := 1 to ParamCount do
  begin
    LParam := ParamText(LIndex);

    if IsSwitch(LParam) then
    begin
      LSwitch := '-' + LowerCase(Copy(LParam, 2, MaxInt));
      if Pos(' ' + LSwitch + ' ', SWITCHES) = 0 then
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
      raise Exception.Create('Give also the path and file name of the 7-Zip program: -7z <7-Zip>');
    if not LIsZstdMeasured and not LIsLZ4Measured then
      raise Exception.Create('Nothing to measure: give also -lz4 or -7z <7-Zip>');
  end
  else
  begin
    if not FileExists(Result.SevenZipFileName) then
      raise Exception.Create('File not found: ' + Result.SevenZipFileName);
    if Length(Result.SevenZipLevels) = 0 then
      Result.SevenZipLevels := [1, 3, 5, 7, 9];
  end;

  // The highest of those that are measured: a DLL without multithreading doesn't limit the others
  LCpuThreads := CpuThreadCount;
  LMaxThreads := 0;
  if LIsZstdMeasured then
    LMaxThreads := MaxZstdThreads;
  if LIsLZ4Measured then
    LMaxThreads := Max(LMaxThreads, MaxLZ4Threads);
  if not Result.SevenZipFileName.IsEmpty then
    LMaxThreads := Max(LMaxThreads, LCpuThreads);

  for LList in LThreadLists do
    AddNumbers(Result.Threads, LList, '-threads', 0, LMaxThreads);

  if Length(Result.Threads) = 0 then
  begin
    LMaxThreads := Min(LCpuThreads, LMaxThreads);

    Result.Threads := [0];
    if LMaxThreads > DEFAULT_THREADS then
      Result.Threads := Result.Threads + [DEFAULT_THREADS];
    if LMaxThreads > 0 then
      Result.Threads := Result.Threads + [LMaxThreads];
  end;

  SortNumbers(Result.Levels);
  SortNumbers(Result.LZ4Levels);
  SortNumbers(Result.SevenZipLevels);
  SortNumbers(Result.Threads);
end;

// AVerify: check the result too
function MeasureOnce(const AOptions: TOptions; const ARow: TBenchmarkRow; AThreads: Integer; AVerify: Boolean): TMeasurement;
begin
  if ARow.Algorithm = ALGORITHM_7ZIP then
    Result := Measure7Zip(AOptions.SevenZipFileName, AOptions.SourceFileName, ARow.Level, AThreads, AVerify)
  else if ARow.Algorithm = ALGORITHM_LZ4 then
    Result := Measure(clLZ4, AOptions.SourceFileName, ARow.Level, AThreads, AVerify)
  else
    Result := Measure(clZstd, AOptions.SourceFileName, ARow.Level, AThreads, AVerify);
end;

// Time and memory are the medians of all runs. The compressed size is the same in every run.
function MeasureMedian(const AOptions: TOptions; const ARow: TBenchmarkRow; AThreads: Integer): TMeasurement;
var
  LMemory: TList<Int64>;
  LRun: Integer;
  LSeconds: TList<Double>;
begin
  LSeconds := TList<Double>.Create;
  LMemory := TList<Int64>.Create;
  try
    for LRun := 1 to AOptions.RunsForLevel(ARow.Level) do
    begin
      Result := MeasureOnce(AOptions, ARow, AThreads, LRun = 1); // checking the result once is enough

      if IsCtrlCPressed then
        Exit(Default(TMeasurement));
      if not Result.IsOK then
        Exit;

      LSeconds.Add(Result.Seconds);
      LMemory.Add(Result.PeakMemory);
    end;

    LSeconds.Sort;
    LMemory.Sort;
    // The middle value, or the average of the two in the middle
    Result.Seconds := (LSeconds[(LSeconds.Count - 1) div 2] + LSeconds[LSeconds.Count div 2]) / 2;
    Result.PeakMemory := (LMemory[(LMemory.Count - 1) div 2] + LMemory[LMemory.Count div 2]) div 2;
  finally
    LMemory.Free;
    LSeconds.Free;
  end;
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
  LBaseFileName: string;
  LBenchmark: TBenchmark;
  LLevel, LThreadIndex, LThreads: Integer;
  LOptions: TOptions;
  LResult: TMeasurement;
  LRow: TBenchmarkRow;
begin
  if ParamCount = 0 then
  begin
    ShowUsage;
    Exit;
  end;

  LOptions := ReadOptions;

  LBenchmark := Default(TBenchmark);
  LBenchmark.SourceFileName := LOptions.SourceFileName;
  LBenchmark.SourceSize := FileSizeOf(LOptions.SourceFileName);
  LBenchmark.Threads := LOptions.Threads;

  for LLevel in LOptions.Levels do
    AddRow(LBenchmark, ALGORITHM_ZSTD, LLevel);
  for LLevel in LOptions.LZ4Levels do
    AddRow(LBenchmark, ALGORITHM_LZ4, LLevel);
  for LLevel in LOptions.SevenZipLevels do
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
    Writeln('This ', ZSTD_FILE, ' is built without multithreading, so zstd is only measured single-threaded.' + sLineBreak);
  if (Length(LOptions.LZ4Levels) > 0) and (MaxLZ4Threads = 0) then
    Writeln('This ', LZ4_FILE, ' is older than 1.11, so LZ4 is only measured single-threaded.' + sLineBreak);

  CatchCtrlC; // it also reaches the worker process and ends it. This process goes on and saves what it has.

  LBaseFileName := ExtractFilePath(ExeFileName) + 'Benchmark_'
    + FormatDateTime('yyyy-mm-dd_hhnnss', LBenchmark.Started, InvariantFormat);

  for LRow in LBenchmark.Rows do
  begin
    for LThreadIndex := 0 to High(LBenchmark.Threads) do
    begin
      LThreads := LBenchmark.Threads[LThreadIndex];
      // A DLL without multithreading is only measured single-threaded
      if (LRow.Algorithm = ALGORITHM_ZSTD) and (LThreads > MaxZstdThreads) then
        Continue;
      if (LRow.Algorithm = ALGORITHM_LZ4) and (LThreads > MaxLZ4Threads) then
        Continue;

      Write(Format('%-8s level %2d, %15s: ', [LRow.Algorithm, LRow.Level, ThreadsText(LThreads)]));

      LResult := MeasureMedian(LOptions, LRow, LThreads);
      if IsCtrlCPressed then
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

    if IsCtrlCPressed then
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

procedure RunBenchmarkProgram;
begin
  try
    if IsWorkerProcess then
      RunWorkerProcess
    else
      RunBenchmark;
  except
    on E: Exception do
    begin
      Writeln('Error: ', E.Message);
      ExitCode := 1;
    end;
  end;
end;

end.
