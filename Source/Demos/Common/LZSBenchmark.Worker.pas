unit LZSBenchmark.Worker;

// One measurement = one compression in its own process. The system only knows the peak memory of a whole
// process and it never goes down, so every measurement needs a new process.

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}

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
  SysUtils, Classes, LZSDemo.Platform, ZSTD, ZSTDLib, LZ4, LZ4Lib;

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
  Result := ChangeFileExt(ExeFileName, '.tmp.compressed');
end;

function Temp7ZipFileName: string;
begin
  Result := ChangeFileExt(ExeFileName, '.tmp.7z');
end;

function TempResultFileName: string;
begin
  Result := ChangeFileExt(ExeFileName, '.tmp.txt');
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
var
  LDestination, LSource: TStream;
  LStarted: Double;
begin
  Result := Default(TMeasurement);
  Result.Done := True;

  LSource := OpenSourceFile(ASourceFileName, BUFFER_SIZE);
  try
    LDestination := CreateDestinationFile(TempCompressedFileName, BUFFER_SIZE);
    try
      LStarted := SecondsNow;

      if CompressStream(ALibrary, LSource, LDestination, ALevel, AThreads) then
      begin
        Result.Seconds := SecondsNow - LStarted;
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

  Result.PeakMemory := PeakMemory;
end;

// Returns '' when the compressed file decompresses back to the source file
function Verify(ALibrary: TCompressionLibrary; const ASourceFileName: string): string;
const
  VERIFY_BUFFER_SIZE = 1024 * 1024;
var
  LCompare: TCompareStream;
  LCompressed, LSource: TStream;
begin
  Result := '';

  LSource := OpenSourceFile(ASourceFileName, VERIFY_BUFFER_SIZE);
  try
    LCompressed := OpenSourceFile(TempCompressedFileName, VERIFY_BUFFER_SIZE);
    try
      LCompare := TCompareStream.Create(LSource);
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
  Result := ParamText(1) = WORKER_SWITCH;
end;

// Parameters: -worker <library> <source file> <level> <threads> <verify 0/1>
// Result file: four lines: error text, seconds, compressed size, peak memory
procedure RunWorkerProcess;
var
  LLibrary: TCompressionLibrary;
  LMeasurement: TMeasurement;
begin
  LMeasurement := Default(TMeasurement);
  try
    LLibrary := TCompressionLibrary(StrToInt(ParamText(2)));
    LMeasurement := Compress(LLibrary, ParamText(3), StrToInt(ParamText(4)), StrToInt(ParamText(5)));

    if LMeasurement.IsOK and (ParamText(6) = '1') then
      LMeasurement.Error := Verify(LLibrary, ParamText(3));
  except
    on E: EOutOfMemory do
      LMeasurement.Error := OUT_OF_MEMORY;
    on E: Exception do
      LMeasurement.Error := E.Message;
  end;

  SaveText(TempResultFileName, LMeasurement.Error.Replace(#13, ' ').Replace(#10, ' ') + sLineBreak
    + FloatToStr(LMeasurement.Seconds, InvariantFormat) + sLineBreak
    + IntToStr(LMeasurement.CompressedSize) + sLineBreak
    + IntToStr(LMeasurement.PeakMemory) + sLineBreak);
end;

procedure DeleteTempFiles;
begin
  SysUtils.DeleteFile(TempCompressedFileName);
  SysUtils.DeleteFile(Temp7ZipFileName);
  SysUtils.DeleteFile(Temp7ZipFileName + '.tmp'); // 7-Zip uses this name until the archive is ready
  SysUtils.DeleteFile(TempResultFileName);
end;

function Measure(ALibrary: TCompressionLibrary; const ASourceFileName: string; ALevel, AThreads: Integer;
  AVerify: Boolean): TMeasurement;
var
  LExitCode: Integer;
  LLines: TStringList;
  LPeakMemory: Int64; // not used: includes verifying. The worker process measures it before that.
begin
  Result := Default(TMeasurement);
  Result.Done := True;

  DeleteTempFiles;
  LLines := TStringList.Create;
  try
    LExitCode := RunAndWait(ExeFileName, [WORKER_SWITCH, IntToStr(Ord(ALibrary)), ASourceFileName, IntToStr(ALevel),
      IntToStr(AThreads), IntToStr(Ord(AVerify))], LPeakMemory);

    if FileExists(TempResultFileName) then
      LoadText(TempResultFileName, LLines);

    if LLines.Count <> 4 then
    begin
      Result.Error := Format('the worker process ended without a result, exit code $%.8x', [LExitCode]);
      Exit;
    end;

    Result.Error := LLines[0];
    Result.Seconds := StrToFloat(LLines[1], InvariantFormat);
    Result.CompressedSize := StrToInt64(LLines[2]);
    Result.PeakMemory := StrToInt64(LLines[3]);
  finally
    LLines.Free;
    DeleteTempFiles;
  end;
end;

function SevenZipError(AExitCode: Integer): string;
const
  NOT_ENOUGH_MEMORY = 8;
begin
  case AExitCode of
    0: Result := '';
    NOT_ENOUGH_MEMORY: Result := OUT_OF_MEMORY;
  else
    Result := Format('7-Zip failed, exit code %d', [AExitCode]);
  end;
end;

function Measure7Zip(const A7ZipFileName, ASourceFileName: string; ALevel, AThreads: Integer; AVerify: Boolean): TMeasurement;
var
  LPeakMemory: Int64;
  LStarted: Double;
  LThreads: Integer;
begin
  Result := Default(TMeasurement);
  Result.Done := True;

  // 7-Zip has no separate worker threads: 1 is single-threaded
  LThreads := AThreads;
  if LThreads = 0 then
    LThreads := 1;

  DeleteTempFiles;
  try
    // -bso0 -bsp0 = no messages or progress, only errors. -spd = the file name is not a wildcard.
    LStarted := SecondsNow;
    Result.Error := SevenZipError(RunAndWait(A7ZipFileName, ['a', '-t7z', Format('-mx=%d', [ALevel]),
      Format('-mmt=%d', [LThreads]), '-bso0', '-bsp0', '-spd', '--', Temp7ZipFileName, ASourceFileName], Result.PeakMemory));
    Result.Seconds := SecondsNow - LStarted;

    if Result.IsOK then
      Result.CompressedSize := FileSizeOf(Temp7ZipFileName);

    if Result.IsOK and AVerify then
      Result.Error := SevenZipError(RunAndWait(A7ZipFileName, ['t', '-bso0', '-bsp0', '-spd', '--', Temp7ZipFileName], LPeakMemory));
  finally
    DeleteTempFiles;
  end;
end;

end.
