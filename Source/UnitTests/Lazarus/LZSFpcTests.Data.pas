unit LZSFpcTests.Data;

// Compressing and decompressing streams, files and data in memory

{$I ../../LibZStd/CompressionPlatform.inc}
{$CODEPAGE UTF8}

interface

uses
  Classes, SysUtils, LZSFpcTests.Common;

type
  TStreamTests = class abstract(TFormatTests)
  private
    FFolder: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure RoundTrip;
    procedure FileRoundTrip;
    procedure DataFromDelphi;
    procedure CountLimitsSource;
    procedure WorkerThreads;
    procedure FramesAfterEachOther;
    procedure SmallPieces;
    procedure SeekSkipsData;
    procedure UnsupportedStreamFunctionsRaise;
    procedure PipeRoundTrip;
    procedure ReadErrorFails;
    procedure WriteErrorFails;
    procedure CutDataFails;
    procedure WrongFormatFails;
    procedure Cancel;
  end;

  TMemoryTests = class abstract(TFormatTests)
  private
    procedure CheckRoundTrip(const AData: TBytes; ALevel: Integer);
    procedure CheckAligned(const AData: TBytes; ALevel, ASourceOffset, ADestOffset: Integer);
  published
    procedure RoundTripSizes;
    procedure AllLevels;
    procedure SourceCanBeDestination;
    procedure AnyAlignment;
    procedure TooSmallBufferFails;
    procedure CutDataFails;
    procedure ExtraDataFails;
    procedure DamagedData;
    procedure InvalidLevelFails;
    procedure InvalidMemoryFails;
    procedure Cancel;
    {$IFDEF HAS_FUNCTION_REFERENCES}
    procedure CancelWithAnonymousFunction;
    {$ENDIF}
    procedure ManyThreads;
  end;

  TZSTDStreamTests = class(TStreamTests)
  protected
    function CreateFormat: TFormat; override;
  published
    procedure RecordsHaveSameSizeAsInC;
    procedure OptionLimits;
    procedure Options;
  end;

  TLZ4StreamTests = class(TStreamTests)
  protected
    function CreateFormat: TFormat; override;
  published
    procedure RecordsHaveSameSizeAsInC;
    procedure Options;
  end;

  TZSTDMemoryTests = class(TMemoryTests)
  protected
    function CreateFormat: TFormat; override;
  end;

  TLZ4MemoryTests = class(TMemoryTests)
  protected
    function CreateFormat: TFormat; override;
  end;

implementation

uses
  pipes, CompressionPlatform, CompressionBase, ZSTDLib, ZSTD, LZ4Lib, LZ4;

//**************************************************************************************************
// TStreamTests
//**************************************************************************************************

procedure TStreamTests.SetUp;
begin
  inherited SetUp;
  FFolder := CreateTestFolder;
end;

procedure TStreamTests.TearDown;
begin
  DeleteFolder(FFolder);
  inherited TearDown;
end;

procedure TStreamTests.RoundTrip;
const
  SIZES: array[0..8] of Integer = (0, 1, 100, 65535, 65536, 65537, 131073, 1000000, 5000000);

  procedure Check(const AData: TBytes);
  var
    LSource: TBytesStream;
    LCompressed, LDest: TMemoryStream;
  begin
    LSource := TBytesStream.Create(AData);
    LCompressed := TMemoryStream.Create;
    LDest := TMemoryStream.Create;
    try
      CheckOK(FFormat.CompressStream(LSource, LCompressed, 3));
      LCompressed.Position := 0;
      CheckOK(FFormat.DecompressStream(LCompressed, LDest));
      AssertEquals('', FFormat.LastError);
      CheckSame(AData, StreamToBytes(LDest), IntToStr(Length(AData)));
    finally
      LDest.Free;
      LCompressed.Free;
      LSource.Free;
    end;
  end;

var
  LSize: Integer;
begin
  for LSize in SIZES do
  begin
    Check(TextData(LSize));
    Check(NoiseData(LSize));
  end;
end;

procedure TStreamTests.FileRoundTrip;
const
  SOURCE_NAME: string = 'source ä漢.txt';
  DEST_NAME: string = 'compressed ä漢';
var
  LData: TBytes;
  LSource, LDest: TFileStream;
  LResult: TMemoryStream;
begin
  LData := TextData(300000);
  LSource := TFileStream.Create(FFolder + SOURCE_NAME, fmCreate);
  try
    LSource.WriteBuffer(LData[0], Length(LData));
  finally
    LSource.Free;
  end;

  LDest := nil;
  LSource := TFileStream.Create(FFolder + SOURCE_NAME, fmOpenRead or fmShareDenyWrite);
  try
    LDest := TFileStream.Create(FFolder + DEST_NAME, fmCreate);
    CheckOK(FFormat.CompressStream(LSource, LDest, 3));
  finally
    LDest.Free;
    LSource.Free;
  end;

  LResult := TMemoryStream.Create;
  LSource := TFileStream.Create(FFolder + DEST_NAME, fmOpenRead or fmShareDenyWrite);
  try
    AssertTrue('smaller', LSource.Size < Length(LData) div 3);
    CheckOK(FFormat.DecompressStream(LSource, LResult));
    CheckSame(LData, StreamToBytes(LResult), 'file');
  finally
    LSource.Free;
    LResult.Free;
  end;
end;

procedure TStreamTests.DataFromDelphi;
var
  LData, LResult: TBytes;
begin
  LData := FFormat.DelphiData;
  CheckOK(FFormat.Decompress(Pointer(LData), Length(LData), LResult));
  CheckSame(TextData(300), LResult, 'Delphi');
end;

procedure TStreamTests.CountLimitsSource;
var
  LSource: TBytesStream;
  LCompressed, LDest: TMemoryStream;
begin
  LSource := TBytesStream.Create(TextData(200000));
  LCompressed := TMemoryStream.Create;
  LDest := TMemoryStream.Create;
  try
    CheckOK(FFormat.CompressStream(LSource, LCompressed, 3, 100000));
    AssertEquals(Int64(100000), LSource.Position);
    LCompressed.Position := 0;
    CheckOK(FFormat.DecompressStream(LCompressed, LDest, 70000));
    CheckSame(TextData(70000), StreamToBytes(LDest), 'count');
    AssertFalse('negative', FFormat.CompressStream(LSource, LCompressed, 3, -1));
    CheckError('Invalid count', 'negative');
  finally
    LDest.Free;
    LCompressed.Free;
    LSource.Free;
  end;
end;

procedure TStreamTests.WorkerThreads;
var
  LSource: TBytesStream;
  LCompressed: TMemoryStream;
  LResult: TBytes;
begin
  LSource := TBytesStream.Create(TextData(20000000));
  LCompressed := TMemoryStream.Create;
  try
    if FFormat.MaxWorkers = 0 then
      Exit; // the library has no multi-threading
    CheckOK(FFormat.CompressWithWorkers(LSource, LCompressed, 4));
    CheckOK(FFormat.Decompress(LCompressed.Memory, LCompressed.Size, LResult));
    CheckSame(LSource.Bytes, LResult, 'workers');
  finally
    LCompressed.Free;
    LSource.Free;
  end;
end;

procedure TStreamTests.FramesAfterEachOther;
var
  LData, LResult: TBytes;
begin
  LData := Concat(Compressed(TextData(1000), 1), Compressed(nil), Compressed(NoiseData(70000), 9));
  CheckOK(FFormat.Decompress(Pointer(LData), Length(LData), LResult));
  CheckSame(Concat(TextData(1000), NoiseData(70000)), LResult, 'frames');
end;

procedure TStreamTests.SmallPieces;
var
  LData, LResult: TBytes;
  LStream: TMemoryStream;
  LCompressor: TCustomCompressStream;
  LDecompressor: TStream;
  LCount, LPiece: Integer;
begin
  LData := TextData(100000);
  LStream := TMemoryStream.Create;
  try
    LCompressor := FFormat.CreateCompressStream(LStream, 3);
    try
      LCount := 0;
      LPiece := 1;
      while LCount < Length(LData) do
      begin
        if LPiece > Length(LData) - LCount then
          LPiece := Length(LData) - LCount;
        LCompressor.WriteBuffer(LData[LCount], LPiece);
        Inc(LCount, LPiece);
        LPiece := LPiece mod 1000 + 7;
      end;
      LCompressor.Finish;
    finally
      LCompressor.Free;
    end;

    LStream.Position := 0;
    SetLength(LResult, Length(LData));
    LDecompressor := FFormat.CreateDecompressStream(LStream);
    try
      LCount := 0;
      while LCount < Length(LData) do
      begin
        LPiece := LCount mod 777 + 1;
        if LPiece > Length(LData) - LCount then
          LPiece := Length(LData) - LCount;
        LPiece := LDecompressor.Read(LResult[LCount], LPiece);
        AssertTrue('ended too early', LPiece > 0);
        Inc(LCount, LPiece);
        AssertEquals(Int64(LCount), LDecompressor.Position);
      end;
      AssertEquals('end', 0, LDecompressor.Read(LPiece, 1));
    finally
      LDecompressor.Free;
    end;
    CheckSame(LData, LResult, 'pieces');
  finally
    LStream.Free;
  end;
end;

procedure TStreamTests.SeekSkipsData;
var
  LCompressed: TBytesStream;
  LStream: TStream;
  LData, LResult: TBytes;
begin
  LData := NoiseData(200000);
  SetLength(LResult, 100);
  LStream := nil;
  LCompressed := TBytesStream.Create(Compressed(LData));
  try
    LStream := FFormat.CreateDecompressStream(LCompressed);
    AssertEquals(Int64(150000), LStream.Seek(Int64(150000), soCurrent));
    LStream.ReadBuffer(LResult[0], 100);
    CheckSame(Copy(LData, 150000, 100), LResult, 'seek');
  finally
    LStream.Free;
    LCompressed.Free;
  end;
end;

procedure TStreamTests.UnsupportedStreamFunctionsRaise;
var
  LDest: TMemoryStream;
  LStream: TCustomCompressStream;
  LByte: Byte;
  LIsRaised: Boolean;
begin
  LDest := TMemoryStream.Create;
  LStream := FFormat.CreateCompressStream(LDest, 3);
  try
    LIsRaised := False;
    try
      LStream.Read(LByte, 1);
    except
      on EOSError do
        LIsRaised := True;
    end;
    AssertTrue(LIsRaised);
    LStream.Abandon;
  finally
    LStream.Free;
    LDest.Free;
  end;
end;

// The size of a pipe isn't known, so the end of the data must not look like an error
procedure TStreamTests.PipeRoundTrip;
var
  LInput: TInputPipeStream;
  LOutput: TOutputPipeStream;
  LData, LResult: TBytes;
  LCompressed: TMemoryStream;
begin
  LData := TextData(1000); // fits in the buffer of the pipe
  LCompressed := TMemoryStream.Create;
  CreatePipeStreams(LInput, LOutput);
  try
    LOutput.WriteBuffer(LData[0], Length(LData));
    FreeAndNil(LOutput); // the end
    CheckOK(FFormat.CompressStream(LInput, LCompressed, 3));
    CheckOK(FFormat.Decompress(LCompressed.Memory, LCompressed.Size, LResult));
    CheckSame(LData, LResult, 'pipe');
  finally
    LOutput.Free;
    LInput.Free;
    LCompressed.Free;
  end;
end;

// A file that is opened only for writing can't be read. The file stream returns 0 then, like at the end of the file.
procedure TStreamTests.ReadErrorFails;
var
  LData: TBytes;
  LFile: TFileStream;
  LDest: TMemoryStream;
begin
  LData := Compressed(TextData(1000));
  LDest := TMemoryStream.Create;
  LFile := TFileStream.Create(FFolder + 'file', fmCreate);
  try
    LFile.WriteBuffer(LData[0], Length(LData));
    FreeAndNil(LFile);
    LFile := TFileStream.Create(FFolder + 'file', fmOpenWrite);
    AssertFalse('compress', FFormat.CompressStream(LFile, LDest, 3));
    CheckError('Reading the source failed', 'compress');
    AssertFalse('decompress', FFormat.DecompressStream(LFile, LDest));
    CheckError('Reading the source failed', 'decompress');
  finally
    LFile.Free;
    LDest.Free;
  end;
end;

procedure TStreamTests.WriteErrorFails;
var
  LSource: TBytesStream;
  LFile: TFileStream;
begin
  LSource := TBytesStream.Create(NoiseData(300000));
  LFile := TFileStream.Create(FFolder + 'file', fmCreate);
  try
    FreeAndNil(LFile);
    LFile := TFileStream.Create(FFolder + 'file', fmOpenRead);
    AssertFalse(FFormat.CompressStream(LSource, LFile, 3));
    CheckError('EWriteError', 'read only file');
  finally
    LFile.Free;
    LSource.Free;
  end;
end;

procedure TStreamTests.CutDataFails;
var
  LData: TBytes;
  LLength: Integer;
  LSource: TBytesStream;
  LDest: TMemoryStream;
begin
  LData := Compressed(TextData(1000));
  for LLength := 1 to Length(LData) - 1 do
  begin
    LDest := TMemoryStream.Create;
    LSource := TBytesStream.Create(Copy(LData, 0, LLength));
    try
      AssertFalse(FFormat.DecompressStream(LSource, LDest));
      CheckError('incomplete', IntToStr(LLength));
    finally
      LSource.Free;
      LDest.Free;
    end;
  end;
end;

procedure TStreamTests.WrongFormatFails;
var
  LSource: TBytesStream;
  LDest: TMemoryStream;
begin
  LDest := TMemoryStream.Create;
  LSource := TBytesStream.Create(TextData(1000));
  try
    AssertFalse(FFormat.DecompressStream(LSource, LDest));
    CheckError('failed with error', 'text');
  finally
    LSource.Free;
    LDest.Free;
  end;
end;

procedure TStreamTests.Cancel;
var
  LSource: TBytesStream;
  LDest: TMemoryStream;
  LCanceller: TCanceller;
begin
  LDest := TMemoryStream.Create;
  LSource := TBytesStream.Create(NoiseData(1000000));
  LCanceller := TCanceller.Create(3);
  try
    AssertFalse(FFormat.CompressStream(LSource, LDest, 3, 0, LCanceller.IsCancelled));
    AssertEquals('', FFormat.LastError);
    AssertEquals(3, LCanceller.Calls);
  finally
    LCanceller.Free;
    LSource.Free;
    LDest.Free;
  end;
end;

//**************************************************************************************************
// TMemoryTests
//**************************************************************************************************

procedure TMemoryTests.CheckRoundTrip(const AData: TBytes; ALevel: Integer);
var
  LMessage: string;
  LCompressed, LResult: TBytes;
  LStream: TMemoryStream;
  LSize: NativeInt;
begin
  LMessage := Format('%d bytes, level %d', [Length(AData), ALevel]);
  LStream := TMemoryStream.Create;
  try
    LCompressed := Compressed(AData, ALevel);
    CheckOK(FFormat.Compress(Pointer(AData), Length(AData), LStream, ALevel));
    CheckSame(LCompressed, StreamToBytes(LStream), LMessage + ' to stream');

    CheckOK(FFormat.Decompress(Pointer(LCompressed), Length(LCompressed), LResult));
    CheckSame(AData, LResult, LMessage);
    LStream.Clear;
    CheckOK(FFormat.Decompress(Pointer(LCompressed), Length(LCompressed), LStream));
    CheckSame(AData, StreamToBytes(LStream), LMessage + ' decompressed to stream');

    SetLength(LResult, FFormat.MaxCompressedSize(Length(AData)));
    AssertTrue(LMessage, FFormat.Compress(Pointer(AData), Length(AData), Pointer(LResult), Length(LResult), LSize, ALevel));
    CheckSame(LCompressed, Copy(LResult, 0, LSize), LMessage + ' to buffer');
  finally
    LStream.Free;
  end;
end;

procedure TMemoryTests.CheckAligned(const AData: TBytes; ALevel, ASourceOffset, ADestOffset: Integer);
var
  LMessage: string;
  LCompressed: TBytes;
  LSource, LDest: TGuardedBlock;
  LSize: NativeInt;
begin
  LMessage := Format('%d bytes, level %d, offsets %d and %d', [Length(AData), ALevel, ASourceOffset, ADestOffset]);
  LCompressed := Compressed(AData, ALevel);

  LDest := nil;
  LSource := TGuardedBlock.CreateReadOnly(AData, ASourceOffset);
  try
    LDest := TGuardedBlock.Create(Length(LCompressed), ADestOffset);
    AssertTrue(LMessage, FFormat.Compress(LSource.Data, LSource.Size, LDest.Data, LDest.Size, LSize, ALevel));
    CheckSame(LCompressed, LDest.ToBytes(LSize), LMessage);
    AssertTrue(LMessage, LDest.IsIntact);
  finally
    LDest.Free;
    LSource.Free;
  end;

  LDest := nil;
  LSource := TGuardedBlock.CreateReadOnly(LCompressed, ASourceOffset);
  try
    LDest := TGuardedBlock.Create(Length(AData), ADestOffset);
    AssertTrue(LMessage, FFormat.Decompress(LSource.Data, LSource.Size, LDest.Data, LDest.Size, LSize));
    CheckSame(AData, LDest.ToBytes(LSize), LMessage);
    AssertTrue(LMessage, LDest.IsIntact);
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TMemoryTests.RoundTripSizes;
const
  SIZES: array[0..10] of Integer = (0, 1, 2, 15, 255, 4096, 65535, 65536, 65537, 262145, 3000000);
var
  LSize: Integer;
begin
  for LSize in SIZES do
  begin
    CheckRoundTrip(TextData(LSize), 3);
    CheckRoundTrip(NoiseData(LSize), 3);
  end;
end;

procedure TMemoryTests.AllLevels;
var
  LLevel: Integer;
  LData: TBytes;
begin
  LData := Concat(TextData(100000), NoiseData(50000));
  for LLevel := -5 to FFormat.MaxLevel do
    CheckRoundTrip(LData, LLevel);
end;

procedure TMemoryTests.SourceCanBeDestination;
var
  LData: TBytes;
begin
  LData := TextData(100000);
  CheckOK(FFormat.Compress(Pointer(LData), Length(LData), LData, 3));
  CheckOK(FFormat.Decompress(Pointer(LData), Length(LData), LData));
  CheckSame(TextData(100000), LData, 'same array');
end;

procedure TMemoryTests.AnyAlignment;
var
  LSource, LDest, LLevel: Integer;
begin
  for LSource := 0 to ALIGNMENT - 1 do
    for LDest := 0 to ALIGNMENT - 1 do
    begin
      CheckAligned(TextData(5000), 3, LSource, LDest);
      CheckAligned(NoiseData(5000), 3, LSource, LDest);
    end;
  for LLevel := -1 to FFormat.MaxLevel do
    CheckAligned(TextData(3001), LLevel, (LLevel + 1) mod ALIGNMENT, (LLevel * 7 + 8) mod ALIGNMENT);
end;

procedure TMemoryTests.TooSmallBufferFails;
var
  LData, LCompressed, LBuffer: TBytes;
  LCapacity: Integer;
  LSize: NativeInt;
begin
  LData := TextData(1000);
  LCompressed := Compressed(LData);
  SetLength(LBuffer, Length(LData));
  for LCapacity := 0 to Length(LCompressed) - 1 do
  begin
    AssertFalse(FFormat.Compress(Pointer(LData), Length(LData), Pointer(LBuffer), LCapacity, LSize, 3));
    CheckError('does not fit', IntToStr(LCapacity));
    AssertTrue(LSize = 0);
  end;
  for LCapacity := 0 to Length(LData) - 1 do
  begin
    AssertFalse(FFormat.Decompress(Pointer(LCompressed), Length(LCompressed), Pointer(LBuffer), LCapacity, LSize));
    CheckError('does not fit', IntToStr(LCapacity));
    AssertTrue(LSize = 0);
  end;
end;

procedure TMemoryTests.CutDataFails;
var
  LCompressed, LResult: TBytes;
  LLength: Integer;
  LSize: NativeInt;
begin
  LCompressed := Compressed(TextData(1000));
  for LLength := 1 to Length(LCompressed) - 1 do
  begin
    LResult := nil;
    AssertFalse(FFormat.Decompress(Pointer(LCompressed), LLength, LResult));
    CheckError('incomplete', IntToStr(LLength));
    AssertEquals('not changed', 0, Length(LResult));
    SetLength(LResult, 1000); // exactly the right size
    AssertFalse(FFormat.Decompress(Pointer(LCompressed), LLength, Pointer(LResult), Length(LResult), LSize));
    CheckError('incomplete', IntToStr(LLength));
  end;
end;

procedure TMemoryTests.ExtraDataFails;
var
  LData, LResult: TBytes;
begin
  LData := Concat(Compressed(TextData(1000)), TextData(100));
  AssertFalse(FFormat.Decompress(Pointer(LData), Length(LData), LResult));
  AssertTrue(FFormat.LastError <> '');
end;

// Not every change can be noticed, but the program must never crash, and nothing may be written outside the block
procedure TMemoryTests.DamagedData;
const
  CHANGES: array[0..2] of Byte = ($01, $80, $FF);
var
  LCompressed, LDamaged: TBytes;
  LIndex: Integer;
  LChange: Byte;
  LSource, LDest: TGuardedBlock;
  LSize: NativeInt;
begin
  LCompressed := Compressed(Concat(TextData(700), NoiseData(50)));
  for LIndex := 0 to High(LCompressed) do
    for LChange in CHANGES do
    begin
      LDamaged := Copy(LCompressed, 0, Length(LCompressed));
      LDamaged[LIndex] := LDamaged[LIndex] xor LChange;
      LDest := nil;
      LSource := TGuardedBlock.CreateReadOnly(LDamaged, LIndex mod ALIGNMENT);
      try
        LDest := TGuardedBlock.Create(750, LIndex mod ALIGNMENT);
        if not FFormat.Decompress(LSource.Data, LSource.Size, LDest.Data, LDest.Size, LSize) then
          AssertEquals(FFormat.LastError, 0, Pos('EAccessViolation', FFormat.LastError));
        AssertTrue(IntToStr(LIndex), LDest.IsIntact);
      finally
        LDest.Free;
        LSource.Free;
      end;
    end;
end;

procedure TMemoryTests.InvalidLevelFails;
var
  LData, LResult: TBytes;
begin
  LData := TextData(100);
  AssertFalse(FFormat.Compress(Pointer(LData), Length(LData), LResult, FFormat.MaxLevel + 1));
  CheckError('CompressionLevel', 'too big');
  AssertFalse(FFormat.Compress(Pointer(LData), Length(LData), LResult, -10000000));
  CheckError('CompressionLevel', 'too small');
end;

procedure TMemoryTests.InvalidMemoryFails;
var
  LResult: TBytes;
  LByte: Byte;
begin
  AssertFalse(FFormat.Compress(nil, 1, LResult, 3));
  CheckError('Invalid pointer or size', 'nil');
  AssertFalse(FFormat.Compress(@LByte, -1, LResult, 3));
  CheckError('Invalid pointer or size', 'negative');
  AssertFalse(FFormat.Decompress(nil, 1, LResult));
  CheckError('Invalid pointer or size', 'decompress');
  AssertTrue(FFormat.MaxCompressedSize(-1) = 0);
end;

procedure TMemoryTests.Cancel;
var
  LData, LResult: TBytes;
  LCanceller: TCanceller;
begin
  LData := NoiseData(1000000);
  LCanceller := TCanceller.Create(3);
  try
    AssertFalse(FFormat.Compress(Pointer(LData), Length(LData), LResult, 3, LCanceller.IsCancelled));
    AssertEquals('', FFormat.LastError);
    AssertEquals(3, LCanceller.Calls);
  finally
    LCanceller.Free;
  end;

  LData := Compressed(LData);
  LCanceller := TCanceller.Create(2);
  try
    AssertFalse(FFormat.Decompress(Pointer(LData), Length(LData), LResult, LCanceller.IsCancelled));
    AssertEquals('', FFormat.LastError);
    AssertEquals(2, LCanceller.Calls);
  finally
    LCanceller.Free;
  end;
end;

{$IFDEF HAS_FUNCTION_REFERENCES}
procedure TMemoryTests.CancelWithAnonymousFunction;
var
  LData, LResult: TBytes;
  LCalls: Integer;
begin
  LData := NoiseData(1000000);
  LCalls := 0;
  AssertFalse(FFormat.Compress(Pointer(LData), Length(LData), LResult, 3,
    function: Boolean
    begin
      Inc(LCalls);
      Result := LCalls = 3;
    end));
  AssertEquals('', FFormat.LastError);
  AssertEquals(3, LCalls);
end;
{$ENDIF}

type
  TRoundTripThread = class(TThread)
  private
    FFormat: TFormat;
    FNumber: Integer;
    FError: string;
  protected
    procedure Execute; override;
  public
    constructor Create(AFormat: TFormat; ANumber: Integer);
    property Error: string read FError;
  end;

constructor TRoundTripThread.Create(AFormat: TFormat; ANumber: Integer);
begin
  FFormat := AFormat;
  FNumber := ANumber;
  inherited Create(False);
end;

procedure TRoundTripThread.Execute;
var
  LRound: Integer;
  LData, LCompressed, LResult: TBytes;
begin
  LData := Concat(TextData(10000 * FNumber), NoiseData(1000));
  for LRound := 1 to 20 do
  begin
    if not (FFormat.Compress(Pointer(LData), Length(LData), LCompressed, 1 + FNumber mod 9) and
      FFormat.Decompress(Pointer(LCompressed), Length(LCompressed), LResult))
    then
      FError := FFormat.LastError
    else
    if (Length(LResult) <> Length(LData)) or (CompareByte(LResult[0], LData[0], Length(LData)) <> 0) then
      FError := 'different data';

    // Every thread has its own error
    if Odd(FNumber) then
    begin
      if FFormat.Compress(nil, FNumber, LCompressed, 3) or (FFormat.LastError = '') then
        FError := 'no error';
    end
    else
    if FFormat.LastError <> '' then
      FError := 'the error of another thread';
  end;
end;

procedure TMemoryTests.ManyThreads;
var
  LThreads: array[1..16] of TRoundTripThread;
  LNumber: Integer;
  LErrors: string;
begin
  for LNumber := Low(LThreads) to High(LThreads) do
    LThreads[LNumber] := TRoundTripThread.Create(FFormat, LNumber);
  LErrors := '';
  for LNumber := Low(LThreads) to High(LThreads) do
  begin
    LThreads[LNumber].WaitFor;
    LErrors := LErrors + LThreads[LNumber].Error;
    LThreads[LNumber].Free;
  end;
  AssertEquals('', LErrors);
end;

//**************************************************************************************************
// Only for one format
//**************************************************************************************************

function TZSTDStreamTests.CreateFormat: TFormat;
begin
  Result := CreateZSTDFormat;
end;

// The records are passed to the C library, so a wrong size would be a crash or wrong settings
procedure TZSTDStreamTests.RecordsHaveSameSizeAsInC;
begin
  AssertEquals(SizeOf(Pointer) + 8, SizeOf(ZSTD_bounds));
  AssertEquals(3 * SizeOf(Pointer), SizeOf(ZSTD_inBuffer));
  AssertEquals(3 * SizeOf(Pointer), SizeOf(ZSTD_outBuffer));
  AssertEquals(4, SizeOf(ZSTD_cParameter));
  AssertEquals(4, SizeOf(ZSTD_EndDirective));
end;

// The C functions return a record here, which works in a different way on every platform
procedure TZSTDStreamTests.OptionLimits;
var
  LOptions: TZSTDCompressOptions;
begin
  LOptions.Init;
  AssertEquals(22, LOptions.CompressionLevelMax);
  AssertEquals(10, LOptions.WindowLogMin);
  AssertEquals({$IFDEF CPU64}31{$ELSE}30{$ENDIF}, LOptions.WindowLogMax);
  AssertEquals(1, LOptions.StrategyMin);
  AssertEquals(9, LOptions.StrategyMax);
end;

procedure TZSTDStreamTests.Options;
var
  LOptions: TZSTDCompressOptions;
  LData, LCompressed, LResult: TBytes;
begin
  LData := TextData(500000);
  LOptions.Init;
  LOptions.CompressionLevel := 9;
  LOptions.WindowLog := 18;
  LOptions.ChecksumFlag := True;
  LOptions.EnableLongDistanceMatching := True;
  CheckOK(ZSTDCompressMemory(Pointer(LData), Length(LData), LCompressed, LOptions));
  CheckOK(ZSTDDecompressMemory(Pointer(LCompressed), Length(LCompressed), LResult));
  CheckSame(LData, LResult, 'options');
  AssertEquals(Int64(500000), ZSTD_getFrameContentSize(Pointer(LCompressed), Length(LCompressed)));

  LOptions.WindowLog := 99;
  AssertFalse(ZSTDCompressMemory(Pointer(LData), Length(LData), LCompressed, LOptions));
  CheckError('WindowLog', 'too big');
end;

function TLZ4StreamTests.CreateFormat: TFormat;
begin
  Result := CreateLZ4Format;
end;

procedure TLZ4StreamTests.RecordsHaveSameSizeAsInC;
begin
  AssertEquals(32, SizeOf(LZ4F_frameInfo_t));
  AssertEquals(56, SizeOf(LZ4F_preferences_t));
  AssertEquals(16, SizeOf(LZ4F_compressOptions_t));
  AssertEquals(16, SizeOf(LZ4F_decompressOptions_t));
end;

procedure TLZ4StreamTests.Options;
const
  BLOCK_SIZES: array[0..4] of Integer = (0, 1, 65536, 100000, 4194304);
var
  LOptions: TLZ4CompressOptions;
  LData, LCompressed, LResult: TBytes;
  LBlockSize: Integer;
  LFlag: Boolean;
begin
  if FFormat.MaxWorkers > 0 then // 0 = the library has no multi-threading
    AssertEquals({$IFDEF CPU64}1024{$ELSE}128{$ENDIF}, FFormat.MaxWorkers);
  LData := TextData(500000);
  for LBlockSize in BLOCK_SIZES do
    for LFlag := False to True do
    begin
      LOptions.Init;
      LOptions.BlockSize := LBlockSize;
      LOptions.IndependentBlocks := LFlag;
      LOptions.ContentChecksum := LFlag;
      LOptions.BlockChecksum := not LFlag;
      CheckOK(LZ4CompressMemory(Pointer(LData), Length(LData), LCompressed, LOptions));
      CheckOK(LZ4DecompressMemory(Pointer(LCompressed), Length(LCompressed), LResult));
      CheckSame(LData, LResult, 'options');
    end;
end;

function TZSTDMemoryTests.CreateFormat: TFormat;
begin
  Result := CreateZSTDFormat;
end;

function TLZ4MemoryTests.CreateFormat: TFormat;
begin
  Result := CreateLZ4Format;
end;

end.
