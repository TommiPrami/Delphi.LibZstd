unit LZSBenchmark.Report;

// Results of the benchmark, and writing them to files. All numbers use a decimal point,
// so the files look the same no matter what the regional settings are.

interface

uses
  LZSBenchmark.Worker;

type
  TCpuInfo = record
    Make: string;
    Model: string;
    Cores: Integer;
    Threads: Integer;
    class function Current: TCpuInfo; static;
  end;

  TBenchmark = record
  private
    function HasResults(ALevelIndex: Integer): Boolean;
    function MultithreadedResult(ALevelIndex: Integer): TMeasurement;
    function MultithreadedText: string;
    function SingleThreadedIndex: Integer;
    function SizeText(ASize: Int64): string;
  public
    SourceFileName: string;
    SourceSize: Int64;
    Levels: TArray<Integer>;
    Threads: TArray<Integer>;                // 0 = single-threaded, other values = worker threads
    Results: TArray<TArray<TMeasurement>>;   // [level index, thread index]
    RunsText: string;
    ZstdVersion: string;
    Started: TDateTime;
    function Ratio(const AResult: TMeasurement): Double;
    function Speed(const AResult: TMeasurement): Double; // MB/s
    function Csv: string;
    function Info: string;
    function MarkdownTable: string;
    // Writes <ABaseFileName>.md, .csv and .txt
    procedure Save(const ABaseFileName: string);
  end;

function FormatNumber(const AFormat: string; const AValue: Double): string;
function FormatSpeed(const AValue: Double): string;
function ThreadsText(AThreads: Integer): string;

implementation

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.IOUtils, System.Win.Registry;

const
  MEGABYTE = 1024 * 1024;
  NO_VALUE = '-';

function FormatNumber(const AFormat: string; const AValue: Double): string;
begin
  Result := FormatFloat(AFormat, AValue, TFormatSettings.Invariant);
end;

function FormatSpeed(const AValue: Double): string;
begin
  if AValue < 100 then
    Result := FormatNumber('0.0', AValue)
  else
    Result := FormatNumber('0', AValue);
end;

function ThreadsText(AThreads: Integer): string;
begin
  case AThreads of
    0: Result := 'single-threaded';
    1: Result := '1 worker thread';
  else
    Result := AThreads.ToString + ' threads';
  end;
end;

// Physical cores, in all processor groups
function CpuCoreCount: Integer;
var
  LBuffer: TBytes;
  LSize: DWORD;
begin
  Result := 0;
  LSize := 0;
  GetLogicalProcessorInformationEx(RelationProcessorCore, nil, LSize); // only asks for the size
  if LSize = 0 then
    Exit;

  SetLength(LBuffer, LSize);
  if not GetLogicalProcessorInformationEx(RelationProcessorCore, Pointer(LBuffer), LSize) then
    Exit;

  // One record per core. The records have different sizes.
  var LOffset: DWORD := 0;
  while LOffset < LSize do
  begin
    Inc(Result);
    Inc(LOffset, PSYSTEM_LOGICAL_PROCESSOR_INFORMATION_EX(@LBuffer[LOffset]).Size);
  end;
end;

class function TCpuInfo.Current: TCpuInfo;
begin
  Result := Default(TCpuInfo);
  Result.Cores := CpuCoreCount;
  Result.Threads := GetActiveProcessorCount(ALL_PROCESSOR_GROUPS);

  var LRegistry := TRegistry.Create(KEY_READ);
  try
    LRegistry.RootKey := HKEY_LOCAL_MACHINE;
    if LRegistry.OpenKeyReadOnly('\HARDWARE\DESCRIPTION\System\CentralProcessor\0') then
    begin
      Result.Make := LRegistry.ReadString('VendorIdentifier').Trim;
      Result.Model := LRegistry.ReadString('ProcessorNameString').Trim;
    end;
  finally
    LRegistry.Free;
  end;

  if Result.Make = 'GenuineIntel' then
    Result.Make := 'Intel'
  else if Result.Make = 'AuthenticAMD' then
    Result.Make := 'AMD';
end;

function TBenchmark.Ratio(const AResult: TMeasurement): Double;
begin
  Result := 0;
  if AResult.CompressedSize > 0 then
    Result := SourceSize / AResult.CompressedSize;
end;

function TBenchmark.Speed(const AResult: TMeasurement): Double;
begin
  Result := 0;
  if AResult.Seconds > 0 then
    Result := SourceSize / MEGABYTE / AResult.Seconds;
end;

function TBenchmark.HasResults(ALevelIndex: Integer): Boolean;
begin
  for var LResult in Results[ALevelIndex] do
    if LResult.Done then
      Exit(True);

  Result := False;
end;

// The compressed data is the same with any number of worker threads, so one ratio column is enough for all of them
function TBenchmark.MultithreadedResult(ALevelIndex: Integer): TMeasurement;
begin
  for var LIndex := 0 to High(Threads) do
    if (Threads[LIndex] > 0) and Results[ALevelIndex, LIndex].IsOK then
      Exit(Results[ALevelIndex, LIndex]);

  Result := Default(TMeasurement);
end;

// '8 or 28 threads', or '' when only single-threaded compression was measured
function TBenchmark.MultithreadedText: string;
var
  LCounts: TArray<string>;
begin
  for var LThreads in Threads do
    if LThreads > 0 then
      LCounts := LCounts + [LThreads.ToString];

  case Length(LCounts) of
    0: Result := '';
    1: Result := ThreadsText(LCounts[0].ToInteger);
  else
    Result := string.Join(', ', LCounts, 0, High(LCounts)) + ' or ' + LCounts[High(LCounts)] + ' threads';
  end;
end;

function TBenchmark.SingleThreadedIndex: Integer;
begin
  for Result := 0 to High(Threads) do
    if Threads[Result] = 0 then
      Exit;

  Result := -1;
end;

// Uses the unit that fits the source file for all sizes, so they are easy to compare
function TBenchmark.SizeText(ASize: Int64): string;
const
  UNITS: array[0..4] of string = ('bytes', 'KB', 'MB', 'GB', 'TB');
var
  LDivider: Double;
  LUnitIndex: Integer;
begin
  LDivider := 1;
  LUnitIndex := 0;
  while (SourceSize / LDivider >= 1024) and (LUnitIndex < High(UNITS)) do
  begin
    LDivider := LDivider * 1024;
    Inc(LUnitIndex);
  end;

  if LUnitIndex = 0 then
    Result := ASize.ToString
  else
    Result := FormatNumber('0.00', ASize / LDivider);
  Result := Result + ' ' + UNITS[LUnitIndex];
end;

function TBenchmark.MarkdownTable: string;

  function RatioCell(const AResult: TMeasurement): string;
  begin
    if AResult.IsOK then
      Result := FormatNumber('0.00', Ratio(AResult)) + ' (' + SizeText(AResult.CompressedSize) + ')'
    else
      Result := NO_VALUE;
  end;

var
  LLines: TStringList;
begin
  LLines := TStringList.Create;
  try
    var LHeader: TArray<string> := ['Level'];
    if SingleThreadedIndex >= 0 then
      LHeader := LHeader + ['Ratio (file size), ' + ThreadsText(0)];
    if not MultithreadedText.IsEmpty then
      LHeader := LHeader + ['Ratio (file size), ' + MultithreadedText];
    for var LThreads in Threads do
      LHeader := LHeader + ['MB/s (time), ' + ThreadsText(LThreads)];
    for var LThreads in Threads do
      LHeader := LHeader + ['Memory MB, ' + ThreadsText(LThreads)];

    LLines.Add('| ' + string.Join(' | ', LHeader) + ' |');
    LLines.Add('|' + StringOfChar('#', Length(LHeader)).Replace('#', '--:|'));

    for var LLevelIndex := 0 to High(Levels) do
      if HasResults(LLevelIndex) then
      begin
        var LCells: TArray<string> := [Levels[LLevelIndex].ToString];
        if SingleThreadedIndex >= 0 then
          LCells := LCells + [RatioCell(Results[LLevelIndex, SingleThreadedIndex])];
        if not MultithreadedText.IsEmpty then
          LCells := LCells + [RatioCell(MultithreadedResult(LLevelIndex))];

        for var LResult in Results[LLevelIndex] do
          if LResult.IsOK then
            LCells := LCells + [FormatSpeed(Speed(LResult)) + ' (' + FormatNumber('0.00', LResult.Seconds) + 's)']
          else if LResult.Done then
            LCells := LCells + [LResult.Error.Replace('|', '\|')]
          else
            LCells := LCells + [NO_VALUE];

        for var LResult in Results[LLevelIndex] do
          if LResult.IsOK then
            LCells := LCells + [FormatNumber('0', LResult.PeakMemory / MEGABYTE)]
          else
            LCells := LCells + [NO_VALUE];

        LLines.Add('| ' + string.Join(' | ', LCells) + ' |');
      end;

    Result := LLines.Text;
  finally
    LLines.Free;
  end;
end;

// The same table, but every number has its own column. A value that could not be measured is left empty.
function TBenchmark.Csv: string;

  function RatioCells(const AResult: TMeasurement): TArray<string>;
  begin
    if AResult.IsOK then
      Result := [FormatNumber('0.0000', Ratio(AResult)), AResult.CompressedSize.ToString]
    else
      Result := ['', ''];
  end;

var
  LLines: TStringList;
begin
  LLines := TStringList.Create;
  try
    var LHeader: TArray<string> := ['Level'];
    if SingleThreadedIndex >= 0 then
      LHeader := LHeader + ['Ratio (' + ThreadsText(0) + ')', 'File size bytes (' + ThreadsText(0) + ')'];
    if not MultithreadedText.IsEmpty then
      LHeader := LHeader + ['Ratio (multithreaded)', 'File size bytes (multithreaded)'];
    for var LThreads in Threads do
      LHeader := LHeader + ['MB/s (' + ThreadsText(LThreads) + ')', 'Seconds (' + ThreadsText(LThreads) + ')'];
    for var LThreads in Threads do
      LHeader := LHeader + ['Memory MB (' + ThreadsText(LThreads) + ')'];

    LLines.Add(string.Join(',', LHeader));

    for var LLevelIndex := 0 to High(Levels) do
      if HasResults(LLevelIndex) then
      begin
        var LCells: TArray<string> := [Levels[LLevelIndex].ToString];
        if SingleThreadedIndex >= 0 then
          LCells := LCells + RatioCells(Results[LLevelIndex, SingleThreadedIndex]);
        if not MultithreadedText.IsEmpty then
          LCells := LCells + RatioCells(MultithreadedResult(LLevelIndex));

        for var LResult in Results[LLevelIndex] do
          if LResult.IsOK then
            LCells := LCells + [FormatNumber('0.0', Speed(LResult)), FormatNumber('0.000', LResult.Seconds)]
          else
            LCells := LCells + ['', ''];

        for var LResult in Results[LLevelIndex] do
          if LResult.IsOK then
            LCells := LCells + [FormatNumber('0.0', LResult.PeakMemory / MEGABYTE)]
          else
            LCells := LCells + [''];

        LLines.Add(string.Join(',', LCells));
      end;

    Result := LLines.Text;
  finally
    LLines.Free;
  end;
end;

function TBenchmark.Info: string;
var
  LLines: TStringList;
begin
  var LCpu := TCpuInfo.Current;

  LLines := TStringList.Create;
  try
    // Only the name, not the folder: the info is meant to be shared
    LLines.Add('Test file:   ' + ExtractFileName(SourceFileName));
    LLines.Add('File size:   ' + SizeText(SourceSize) + ' (' + SourceSize.ToString + ' bytes)');
    LLines.Add('');
    LLines.Add('CPU make:    ' + LCpu.Make);
    LLines.Add('CPU model:   ' + LCpu.Model);
    LLines.Add('CPU cores:   ' + LCpu.Cores.ToString + ' (' + LCpu.Threads.ToString + ' threads)');
    LLines.Add('');
    LLines.Add('zstd:        ' + ZstdVersion + {$IFDEF WIN64}', Win64'{$ELSE}', Win32'{$ENDIF});
    LLines.Add('Runs:        ' + RunsText);
    LLines.Add('Started:     ' + FormatDateTime('yyyy-mm-dd hh:nn', Started, TFormatSettings.Invariant));
    Result := LLines.Text;
  finally
    LLines.Free;
  end;
end;

procedure TBenchmark.Save(const ABaseFileName: string);
begin
  // TFile.WriteAllText without an encoding = UTF-8 without BOM
  TFile.WriteAllText(ABaseFileName + '.md', MarkdownTable);
  TFile.WriteAllText(ABaseFileName + '.csv', Csv);
  TFile.WriteAllText(ABaseFileName + '.txt', Info);
end;

end.
