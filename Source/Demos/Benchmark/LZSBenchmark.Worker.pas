unit LZSBenchmark.Worker;

// One measurement = one compression in its own process. Windows only knows the peak memory of a whole
// process and it never goes down, so every measurement needs a new process.

interface

type
  TCompressionLibrary = (clZstd, clLZ4);

  TMeasurement = record
    Done: Boolean;         // False = not measured (yet)
    Error: string;         // '' = OK
    Seconds: Double;
    CompressedSize: Int64;
    PeakMemory: Int64;     // bytes of RAM, whole process
    function IsOK: Boolean;
  end;

// True when this process was started by Measure
function IsWorkerProcess: Boolean;
procedure RunWorkerProcess;

// Starts the worker process and waits for it. AVerify: also decompress the result and compare it to the source.
function Measure(ALibrary: TCompressionLibrary; const ASourceFileName: string; ALevel, AThreads: Integer;
  AVerify: Boolean): TMeasurement;

// The same with 7z.exe. Only the level and the thread count are set, so everything else is as 7-Zip has it by default,
// for example the LZMA2 method. AVerify: also let 7-Zip test the archive, which checks the CRC of the decompressed data.
function Measure7Zip(const A7ZipFileName, ASourceFileName: string; ALevel, AThreads: Integer; AVerify: Boolean): TMeasurement;

implementation

uses
  Winapi.Windows, Winapi.PsAPI, System.SysUtils, System.Classes, System.Diagnostics, System.IOUtils,
  ZSTD, ZSTDLib, LZ4, LZ4Lib;

const
  WORKER_SWITCH = '-worker';
  BUFFER_SIZE = 32 * 1024 * 1024; // same as in the Simple demo
  OUT_OF_MEMORY = 'out of memory';

type
  // Compares everything written to it with ASource
  TCompareStream = class(TStream)
  private
    FBuffer: TBytes;
    FCount: Int64;
    FIsSame: Boolean;
    FSource: TStream;
  public
    constructor Create(ASource: TStream);
    function IsSame: Boolean;
    function Read(var Buffer; Count: Longint): Longint; override;
    function Seek(const Offset: Int64; Origin: TSeekOrigin): Int64; override;
    function Write(const Buffer; Count: Longint): Longint; override;
  end;

constructor TCompareStream.Create(ASource: TStream);
begin
  inherited Create;

  FSource := ASource;
  FIsSame := True;
end;

function TCompareStream.IsSame: Boolean;
begin
  Result := FIsSame and (FCount = FSource.Size);
end;

function TCompareStream.Read(var Buffer; Count: Longint): Longint;
begin
  Result := 0; // write only
end;

function TCompareStream.Seek(const Offset: Int64; Origin: TSeekOrigin): Int64;
begin
  Result := FCount; // only the current position is ever asked
end;

function TCompareStream.Write(const Buffer; Count: Longint): Longint;
begin
  if Length(FBuffer) < Count then
    SetLength(FBuffer, Count);

  if (Count > 0) and ((FSource.Read(FBuffer[0], Count) <> Count) or not CompareMem(@FBuffer[0], @Buffer, Count)) then
    FIsSame := False;

  Inc(FCount, Count);
  Result := Count;
end;

function TMeasurement.IsOK: Boolean;
begin
  Result := Done and Error.IsEmpty;
end;

function TempCompressedFileName: string;
begin
  Result := ChangeFileExt(ParamStr(0), '.tmp.compressed');
end;

function Temp7ZipFileName: string;
begin
  Result := ChangeFileExt(ParamStr(0), '.tmp.7z');
end;

function TempResultFileName: string;
begin
  Result := ChangeFileExt(ParamStr(0), '.tmp.txt');
end;

function PeakMemory(AProcess: THandle): Int64;
var
  LCounters: TProcessMemoryCounters;
begin
  LCounters.cb := SizeOf(LCounters);
  if not GetProcessMemoryInfo(AProcess, @LCounters, SizeOf(LCounters)) then
    RaiseLastOSError;

  Result := LCounters.PeakWorkingSetSize;
end;

// "<exception class>: <message>"
function LastErrorText(ALibrary: TCompressionLibrary): string;
begin
  if ALibrary = clLZ4 then
    Result := LZ4LastError
  else
    Result := ZSTDLastError;

  if Result.StartsWith(EOutOfMemory.ClassName + ':') then
    Result := OUT_OF_MEMORY;
end;

function CompressStream(ALibrary: TCompressionLibrary; ASource, ADest: TStream; ALevel, AThreads: Integer): Boolean;
var
  LOptions: TLZ4CompressOptions;
begin
  if ALibrary = clLZ4 then
  begin
    LOptions.Init;
    LOptions.CompressionLevel := ALevel;
    LOptions.Workers := AThreads;
    Result := LZ4CompressStream(ASource, ADest, LOptions);
  end
  else
    Result := ZSTDCompressStream(ASource, ADest, ALevel, AThreads);
end;

function DecompressStream(ALibrary: TCompressionLibrary; ASource, ADest: TStream): Boolean;
begin
  if ALibrary = clLZ4 then
    Result := LZ4DecompressStream(ASource, ADest)
  else
    Result := ZSTDDecompressStream(ASource, ADest);
end;

function Compress(ALibrary: TCompressionLibrary; const ASourceFileName: string; ALevel, AThreads: Integer): TMeasurement;
begin
  Result := Default(TMeasurement);
  Result.Done := True;

  var LSource := TBufferedFileStream.Create(ASourceFileName, fmOpenRead or fmShareDenyWrite, BUFFER_SIZE);
  try
    var LDestination := TBufferedFileStream.Create(TempCompressedFileName, fmCreate or fmShareDenyWrite, BUFFER_SIZE);
    try
      var LStopWatch := TStopwatch.StartNew;

      if CompressStream(ALibrary, LSource, LDestination, ALevel, AThreads) then
      begin
        Result.Seconds := LStopWatch.Elapsed.TotalSeconds;
        Result.CompressedSize := LDestination.Position;
      end
      else
        Result.Error := LastErrorText(ALibrary);
    finally
      LDestination.Free;
    end;
  finally
    LSource.Free;
  end;

  Result.PeakMemory := PeakMemory(GetCurrentProcess);
end;

// Returns '' when the compressed file decompresses back to the source file
function Verify(ALibrary: TCompressionLibrary; const ASourceFileName: string): string;
const
  VERIFY_BUFFER_SIZE = 1024 * 1024;
begin
  Result := '';

  var LSource := TBufferedFileStream.Create(ASourceFileName, fmOpenRead or fmShareDenyWrite, VERIFY_BUFFER_SIZE);
  try
    var LCompressed := TBufferedFileStream.Create(TempCompressedFileName, fmOpenRead or fmShareDenyWrite, VERIFY_BUFFER_SIZE);
    try
      var LCompare := TCompareStream.Create(LSource);
      try
        if not DecompressStream(ALibrary, LCompressed, LCompare) then
          Result := 'decompression failed: ' + LastErrorText(ALibrary)
        else if not LCompare.IsSame then
          Result := 'decompressed data is different';
      finally
        LCompare.Free;
      end;
    finally
      LCompressed.Free;
    end;
  finally
    LSource.Free;
  end;
end;

function IsWorkerProcess: Boolean;
begin
  Result := ParamStr(1) = WORKER_SWITCH;
end;

// Parameters: -worker <library> <source file> <level> <threads> <verify 0/1>
// Result file: four lines: error text, seconds, compressed size, peak memory
procedure RunWorkerProcess;
var
  LMeasurement: TMeasurement;
begin
  ZSTDDllName := 'libzstd.dll';
  LZ4DllName := 'liblz4.dll';

  try
    var LLibrary := TCompressionLibrary(ParamStr(2).ToInteger);
    LMeasurement := Compress(LLibrary, ParamStr(3), ParamStr(4).ToInteger, ParamStr(5).ToInteger);

    if LMeasurement.IsOK and (ParamStr(6) = '1') then
      LMeasurement.Error := Verify(LLibrary, ParamStr(3));
  except
    on E: EOutOfMemory do
      LMeasurement.Error := OUT_OF_MEMORY;
    on E: Exception do
      LMeasurement.Error := E.Message;
  end;

  TFile.WriteAllLines(TempResultFileName, [LMeasurement.Error.Replace(#13, ' ').Replace(#10, ' '),
    FloatToStr(LMeasurement.Seconds, TFormatSettings.Invariant), LMeasurement.CompressedSize.ToString,
    LMeasurement.PeakMemory.ToString], TEncoding.UTF8);
end;

procedure DeleteTempFiles;
begin
  System.SysUtils.DeleteFile(TempCompressedFileName);
  System.SysUtils.DeleteFile(Temp7ZipFileName);
  System.SysUtils.DeleteFile(Temp7ZipFileName + '.tmp'); // 7-Zip uses this name until the archive is ready
  System.SysUtils.DeleteFile(TempResultFileName);
end;

// Returns the exit code
function RunAndWait(const ACommandLine: string; out APeakMemory: Int64): Cardinal;
var
  LCommandLine: string;
  LProcessInfo: TProcessInformation;
  LStartupInfo: TStartupInfo;
begin
  LCommandLine := ACommandLine;
  UniqueString(LCommandLine); // CreateProcess may write to it

  FillChar(LStartupInfo, SizeOf(LStartupInfo), 0);
  LStartupInfo.cb := SizeOf(LStartupInfo);

  if not CreateProcess(nil, PChar(LCommandLine), nil, nil, False, 0, nil, nil, LStartupInfo, LProcessInfo) then
    RaiseLastOSError;
  try
    WaitForSingleObject(LProcessInfo.hProcess, INFINITE);
    if not GetExitCodeProcess(LProcessInfo.hProcess, Result) then
      RaiseLastOSError;
    APeakMemory := PeakMemory(LProcessInfo.hProcess); // Windows keeps it until the handle is closed
  finally
    CloseHandle(LProcessInfo.hThread);
    CloseHandle(LProcessInfo.hProcess);
  end;
end;

function Measure(ALibrary: TCompressionLibrary; const ASourceFileName: string; ALevel, AThreads: Integer;
  AVerify: Boolean): TMeasurement;
var
  LPeakMemory: Int64; // not used: includes verifying. The worker process measures it before that.
begin
  Result := Default(TMeasurement);
  Result.Done := True;

  DeleteTempFiles;
  try
    var LExitCode := RunAndWait(Format('"%s" %s %d "%s" %d %d %d',
      [ParamStr(0), WORKER_SWITCH, Ord(ALibrary), ASourceFileName, ALevel, AThreads, Ord(AVerify)]), LPeakMemory);

    var LLines: TArray<string> := nil;
    if TFile.Exists(TempResultFileName) then
      LLines := TFile.ReadAllLines(TempResultFileName, TEncoding.UTF8);

    if Length(LLines) <> 4 then
    begin
      Result.Error := Format('the worker process ended without a result, exit code $%.8x', [LExitCode]);
      Exit;
    end;

    Result.Error := LLines[0];
    Result.Seconds := StrToFloat(LLines[1], TFormatSettings.Invariant);
    Result.CompressedSize := LLines[2].ToInt64;
    Result.PeakMemory := LLines[3].ToInt64;
  finally
    DeleteTempFiles;
  end;
end;

function SevenZipError(AExitCode: Cardinal): string;
const
  NOT_ENOUGH_MEMORY = 8;
begin
  case AExitCode of
    0: Result := '';
    NOT_ENOUGH_MEMORY: Result := OUT_OF_MEMORY;
  else
    Result := Format('7z.exe failed, exit code %d', [AExitCode]);
  end;
end;

function Measure7Zip(const A7ZipFileName, ASourceFileName: string; ALevel, AThreads: Integer; AVerify: Boolean): TMeasurement;
const
  // -bso0 -bsp0 = no messages or progress, only errors. -spd = the file name is not a wildcard.
  COMMAND_COMPRESS = '"%s" a -t7z -mx=%d -mmt=%d -bso0 -bsp0 -spd -- "%s" "%s"';
  COMMAND_TEST = '"%s" t -bso0 -bsp0 -spd -- "%s"';
var
  LPeakMemory: Int64;
begin
  Result := Default(TMeasurement);
  Result.Done := True;

  // 7-Zip has no separate worker threads: 1 is single-threaded
  var LThreads := AThreads;
  if LThreads = 0 then
    LThreads := 1;

  DeleteTempFiles;
  try
    var LStopWatch := TStopwatch.StartNew;
    Result.Error := SevenZipError(RunAndWait(
      Format(COMMAND_COMPRESS, [A7ZipFileName, ALevel, LThreads, Temp7ZipFileName, ASourceFileName]), Result.PeakMemory));
    Result.Seconds := LStopWatch.Elapsed.TotalSeconds;

    if Result.IsOK then
      Result.CompressedSize := TFile.GetSize(Temp7ZipFileName);

    if Result.IsOK and AVerify then
      Result.Error := SevenZipError(RunAndWait(Format(COMMAND_TEST, [A7ZipFileName, Temp7ZipFileName]), LPeakMemory));
  finally
    DeleteTempFiles;
  end;
end;

end.
