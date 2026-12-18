unit LZSTests.Memory;

// Tests of the functions that compress and decompress data in memory, in the ZSTD and LZ4 units.
// TCustomMemoryTests has the tests that are the same for both.

interface

uses
  System.SysUtils, System.Classes, DUnitX.TestFramework;

type
  TCustomMemoryTests = class abstract
  protected
    // To a stream, a byte array and a buffer
    function Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ALevel: Integer;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload; virtual; abstract;
    function Compress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; ALevel: Integer;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload; virtual; abstract;
    function Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
      out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload; virtual; abstract;
    function Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload; virtual; abstract;
    function Decompress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload; virtual; abstract;
    function Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
      out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload; virtual; abstract;
    // The older functions, from stream to stream
    function CompressStream(ASource, ADest: TStream): Boolean; virtual; abstract;
    function DecompressStream(ASource, ADest: TStream): Boolean; virtual; abstract;

    function LastError: string; virtual; abstract;
    function MaxLevel: Integer; virtual; abstract;
    function MaxCompressedSize(ASize: NativeInt): NativeInt; virtual; abstract;

    function Compressed(const AData: TBytes; ALevel: Integer = 3): TBytes;
    procedure CheckSame(const AExpected, AActual: TBytes; const AMessage: string);
    procedure CheckRoundTrip(const AData: TBytes; const AMessage: string);
  public
    [Test]
    [TestCase('0')]
    [TestCase('1')]
    [TestCase('100')]
    [TestCase('65535')]
    [TestCase('65536')]
    [TestCase('65537')]
    [TestCase('131072')]
    [TestCase('262145')]
    [TestCase('5000000')]
    procedure RoundTrip(ASize: Integer);
    [Test]
    procedure RoundTripAllLevels;
    [Test]
    procedure SameFormatAsStreams;
    [Test]
    procedure StreamPositionIsUsed;
    [Test]
    procedure FramesAfterEachOther;
    [Test]
    procedure SourceCanBeDestination;

    // The caller's own buffer
    [Test]
    procedure MaxCompressedSizeIsEnough;
    [Test]
    procedure CompressToTooSmallBufferFails;
    [Test]
    procedure DecompressToTooSmallBufferFails;
    [Test]
    procedure NothingIsWrittenOutsideBuffer;

    // Errors and cancelling
    [Test]
    procedure InvalidLevelFails;
    [Test]
    procedure InvalidMemoryFails;
    [Test]
    procedure CutDataFails;
    [Test]
    procedure ExtraDataFails;
    [Test]
    procedure CancelCompress;
    [Test]
    procedure CancelDecompress;
    [Test]
    procedure CancelDecompressToBuffer;
  end;

  TZSTDMemoryTests = class(TCustomMemoryTests)
  protected
    function Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ALevel: Integer;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Compress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; ALevel: Integer;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
      out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Decompress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
      out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function CompressStream(ASource, ADest: TStream): Boolean; override;
    function DecompressStream(ASource, ADest: TStream): Boolean; override;
    function LastError: string; override;
    function MaxLevel: Integer; override;
    function MaxCompressedSize(ASize: NativeInt): NativeInt; override;
  public
    [Test]
    procedure SizeIsStored;
    [Test]
    procedure WorkerThreads;
    [Test]
    procedure Options;
  end;

  TLZ4MemoryTests = class(TCustomMemoryTests)
  protected
    function Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ALevel: Integer;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Compress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; ALevel: Integer;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
      out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Decompress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
      out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function CompressStream(ASource, ADest: TStream): Boolean; override;
    function DecompressStream(ASource, ADest: TStream): Boolean; override;
    function LastError: string; override;
    function MaxLevel: Integer; override;
    function MaxCompressedSize(ASize: NativeInt): NativeInt; override;
  public
    [Test]
    procedure WorkerThreads;
    [Test]
    procedure Options;
  end;

procedure RegisterMemoryTests;

implementation

uses
  LZSTests.Common, ZSTDLib, ZSTD, LZ4;

procedure RegisterMemoryTests;
begin
  TDUnitX.RegisterTestFixture(TZSTDMemoryTests);
  if IsLZ4Available then
    TDUnitX.RegisterTestFixture(TLZ4MemoryTests);
end;

//**************************************************************************************************
// TCustomMemoryTests
//**************************************************************************************************

function TCustomMemoryTests.Compressed(const AData: TBytes; ALevel: Integer): TBytes;
begin
  Assert.IsTrue(Compress(Pointer(AData), Length(AData), Result, ALevel), LastError);
end;

procedure TCustomMemoryTests.CheckSame(const AExpected, AActual: TBytes; const AMessage: string);
begin
  Assert.AreEqual(Length(AExpected), Length(AActual), AMessage + ' size');
  Assert.IsTrue(CompareMem(Pointer(AExpected), Pointer(AActual), Length(AExpected)), AMessage + ' content');
end;

// All three destinations, in both directions
procedure TCustomMemoryTests.CheckRoundTrip(const AData: TBytes; const AMessage: string);
var
  LBuffer, LCompressed, LResult: TBytes;
  LSize: NativeInt;
begin
  LCompressed := Compressed(AData);

  SetLength(LBuffer, MaxCompressedSize(Length(AData)));
  Assert.IsTrue(Compress(Pointer(AData), Length(AData), Pointer(LBuffer), Length(LBuffer), LSize, 3), AMessage + ' ' + LastError);
  CheckSame(LCompressed, Copy(LBuffer, 0, LSize), AMessage + ' compressed to buffer');

  var LStream := TBytesStream.Create;
  try
    Assert.IsTrue(Compress(Pointer(AData), Length(AData), LStream, 3), AMessage + ' ' + LastError);
    CheckSame(LCompressed, Copy(LStream.Bytes, 0, LStream.Size), AMessage + ' compressed to stream');

    LStream.Size := 0;
    Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), LStream), AMessage + ' ' + LastError);
    CheckSame(AData, Copy(LStream.Bytes, 0, LStream.Size), AMessage + ' decompressed to stream');
  finally
    LStream.Free;
  end;

  Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), LResult), AMessage + ' ' + LastError);
  CheckSame(AData, LResult, AMessage + ' decompressed to array');

  SetLength(LBuffer, Length(AData)); // exactly the right size must be enough
  Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), Pointer(LBuffer), Length(LBuffer), LSize),
    AMessage + ' ' + LastError);
  Assert.AreEqual(Int64(Length(AData)), Int64(LSize), AMessage + ' ADestSize');
  CheckSame(AData, LBuffer, AMessage + ' decompressed to buffer');
end;

procedure TCustomMemoryTests.RoundTrip(ASize: Integer);
begin
  CheckRoundTrip(TextData(ASize), 'text');
  CheckRoundTrip(NoiseData(ASize), 'noise');
end;

procedure TCustomMemoryTests.RoundTripAllLevels;
var
  LResult: TBytes;
begin
  var LData := TextData(100000);
  for var LLevel := -5 to MaxLevel do
  begin
    var LCompressed := Compressed(LData, LLevel);
    Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), LResult), LastError);
    CheckSame(LData, LResult, Format('level %d', [LLevel]));
  end;
end;

procedure TCustomMemoryTests.SameFormatAsStreams;
var
  LResult: TBytes;
begin
  var LData := TextData(200000);
  var LSource := TBytesStream.Create(Compressed(LData));
  var LDest := TBytesStream.Create;
  try
    Assert.IsTrue(DecompressStream(LSource, LDest), LastError);
    CheckSame(LData, Copy(LDest.Bytes, 0, LDest.Size), 'memory to stream');

    LDest.Position := 0;
    LSource.Size := 0;
    Assert.IsTrue(CompressStream(LDest, LSource), LastError);
    Assert.IsTrue(Decompress(LSource.Memory, LSource.Size, LResult), LastError);
    CheckSame(LData, LResult, 'stream to memory');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TCustomMemoryTests.StreamPositionIsUsed;
begin
  var LData := TextData(1000);
  var LHeader := TextData(10);
  var LDest := TBytesStream.Create;
  try
    LDest.WriteBuffer(LHeader[0], Length(LHeader));
    Assert.IsTrue(Compress(Pointer(LData), Length(LData), LDest, 3), LastError);
    Assert.AreEqual(LDest.Size, LDest.Position);
    CheckSame(LHeader + Compressed(LData), Copy(LDest.Bytes, 0, LDest.Size), 'header and data');
  finally
    LDest.Free;
  end;
end;

procedure TCustomMemoryTests.FramesAfterEachOther;
var
  LResult: TBytes;
  LSize: NativeInt;
begin
  var LData := TextData(300000) + NoiseData(70000);
  var LCompressed := Compressed(TextData(300000)) + Compressed(NoiseData(70000));
  Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), LResult), LastError);
  CheckSame(LData, LResult, 'array');

  FillChar(LResult[0], Length(LResult), 0);
  Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), Pointer(LResult), Length(LResult), LSize), LastError);
  CheckSame(LData, LResult, 'buffer');
end;

procedure TCustomMemoryTests.SourceCanBeDestination;
begin
  var LData := TextData(100000);
  Assert.IsTrue(Compress(Pointer(LData), Length(LData), LData, 3), LastError);
  Assert.IsTrue(Length(LData) < 100000);
  Assert.IsTrue(Decompress(Pointer(LData), Length(LData), LData), LastError);
  CheckSame(TextData(100000), LData, 'same array');
end;

procedure TCustomMemoryTests.MaxCompressedSizeIsEnough;
const
  SIZES: array[0..11] of Integer = (0, 1, 2, 50, 255, 1000, 65535, 65537, 131071, 131073, 300000, 4500000);
var
  LSize: NativeInt;
begin
  for var LSourceSize in SIZES do
  begin
    var LData := NoiseData(LSourceSize); // can't be compressed, so this is the worst case
    for var LLevel in TArray<Integer>.Create(-5, 1, 3, MaxLevel) do
    begin
      var LBuffer: TBytes;
      SetLength(LBuffer, MaxCompressedSize(LSourceSize));
      Assert.IsTrue(Compress(Pointer(LData), LSourceSize, Pointer(LBuffer), Length(LBuffer), LSize, LLevel),
        Format('%d bytes, level %d: %s', [LSourceSize, LLevel, LastError]));
    end;
  end;
end;

procedure TCustomMemoryTests.CompressToTooSmallBufferFails;
var
  LBuffer: TBytes;
  LSize: NativeInt;
begin
  var LData := TextData(1000);
  var LNeeded := Length(Compressed(LData));
  SetLength(LBuffer, LNeeded);
  for var LCapacity := 0 to LNeeded - 1 do
  begin
    Assert.IsFalse(Compress(Pointer(LData), Length(LData), Pointer(LBuffer), LCapacity, LSize, 3), LCapacity.ToString);
    Assert.Contains(LastError, 'does not fit');
    Assert.AreEqual(Int64(0), Int64(LSize));
  end;
  Assert.IsTrue(Compress(Pointer(LData), Length(LData), Pointer(LBuffer), LNeeded, LSize, 3), LastError);
end;

procedure TCustomMemoryTests.DecompressToTooSmallBufferFails;
var
  LBuffer: TBytes;
  LSize: NativeInt;
begin
  for var LData in TArray<TBytes>.Create(TextData(1000), NoiseData(200000)) do
  begin
    var LCompressed := Compressed(LData);
    SetLength(LBuffer, Length(LData));
    for var LCapacity in TArray<Integer>.Create(0, 1, 500, Length(LData) - 1) do
    begin
      Assert.IsFalse(Decompress(Pointer(LCompressed), Length(LCompressed), Pointer(LBuffer), LCapacity, LSize),
        LCapacity.ToString);
      Assert.Contains(LastError, 'does not fit');
      Assert.AreEqual(Int64(0), Int64(LSize));
    end;
  end;
end;

procedure TCustomMemoryTests.NothingIsWrittenOutsideBuffer;
const
  GUARD = $A5;
  GUARD_SIZE = 64;
var
  LBuffer: TBytes;
  LSize: NativeInt;

  procedure CheckGuards(ACapacity: Integer);
  begin
    for var LIndex := 0 to GUARD_SIZE - 1 do
      if (LBuffer[LIndex] <> GUARD) or (LBuffer[GUARD_SIZE + ACapacity + LIndex] <> GUARD) then
        Assert.Fail(Format('written outside the buffer of %d bytes', [ACapacity]));
  end;

begin
  var LData := TextData(3000);
  var LCompressed := Compressed(LData);
  for var LCapacity := 0 to Length(LData) do
  begin
    SetLength(LBuffer, LCapacity + 2 * GUARD_SIZE);
    FillChar(LBuffer[0], Length(LBuffer), GUARD);
    Assert.AreEqual(LCapacity = Length(LData),
      Decompress(Pointer(LCompressed), Length(LCompressed), @LBuffer[GUARD_SIZE], LCapacity, LSize));
    CheckGuards(LCapacity);

    Assert.AreEqual(LCapacity >= Length(LCompressed),
      Compress(Pointer(LData), Length(LData), @LBuffer[GUARD_SIZE], LCapacity, LSize, 3));
    CheckGuards(LCapacity);
  end;
end;

procedure TCustomMemoryTests.InvalidLevelFails;
var
  LSize: NativeInt;
begin
  var LData := TextData(1000);
  var LDest := TextData(10);
  Assert.IsFalse(Compress(Pointer(LData), Length(LData), LDest, MaxLevel + 1));
  Assert.Contains(LastError, 'CompressionLevel');
  CheckSame(TextData(10), LDest, 'must not change');

  LSize := -1;
  Assert.IsFalse(Compress(Pointer(LData), Length(LData), Pointer(LDest), Length(LDest), LSize, MaxLevel + 1));
  Assert.Contains(LastError, 'CompressionLevel');
  Assert.AreEqual(Int64(0), Int64(LSize));
end;

procedure TCustomMemoryTests.InvalidMemoryFails;
var
  LDest: TBytes;
  LSize: NativeInt;
begin
  var LData := TextData(1000);
  var LCompressed := Compressed(LData);
  Assert.IsFalse(Compress(nil, 10, LDest, 3), 'compress nil');
  Assert.Contains(LastError, 'Invalid pointer or size');
  Assert.IsFalse(Compress(Pointer(LData), -1, LDest, 3), 'compress -1');
  Assert.IsFalse(Compress(Pointer(LData), Length(LData), nil, 1000, LSize, 3), 'compress to nil');
  Assert.IsFalse(Decompress(nil, 10, LDest), 'decompress nil');
  Assert.Contains(LastError, 'Invalid pointer or size');
  Assert.IsFalse(Decompress(Pointer(LCompressed), -1, LDest), 'decompress -1');
  Assert.IsFalse(Decompress(Pointer(LCompressed), Length(LCompressed), nil, 1000, LSize), 'decompress to nil');
  Assert.AreEqual(Int64(0), Int64(MaxCompressedSize(-1)));
end;

procedure TCustomMemoryTests.CutDataFails;
var
  LBuffer, LDest: TBytes;
  LSize: NativeInt;
begin
  var LCompressed := Compressed(TextData(3000));
  SetLength(LBuffer, 4000);
  LDest := TextData(10);
  for var LCutSize := 1 to Length(LCompressed) - 1 do
  begin
    Assert.IsFalse(Decompress(Pointer(LCompressed), LCutSize, LDest), Format('array, cut to %d bytes', [LCutSize]));
    Assert.IsFalse(Decompress(Pointer(LCompressed), LCutSize, Pointer(LBuffer), Length(LBuffer), LSize),
      Format('buffer, cut to %d bytes', [LCutSize]));
    Assert.AreNotEqual('', LastError);
    Assert.AreEqual(Int64(0), Int64(LSize));
  end;
  CheckSame(TextData(10), LDest, 'must not change');
end;

procedure TCustomMemoryTests.ExtraDataFails;
var
  LBuffer, LDest: TBytes;
  LSize: NativeInt;
begin
  SetLength(LBuffer, 4000);
  for var LExtra in TArray<Integer>.Create(1, 3, 4, 10, 100) do
  begin
    var LCompressed := Compressed(TextData(3000)) + TextData(LExtra);
    Assert.IsFalse(Decompress(Pointer(LCompressed), Length(LCompressed), LDest), Format('array, %d extra', [LExtra]));
    Assert.IsFalse(Decompress(Pointer(LCompressed), Length(LCompressed), Pointer(LBuffer), Length(LBuffer), LSize),
      Format('buffer, %d extra', [LExtra]));
  end;
end;

procedure TCustomMemoryTests.CancelCompress;
var
  LDest: TBytes;
begin
  var LData := TextData(1000000);
  Assert.IsFalse(Compress(Pointer(LData), Length(LData), LDest, 3, CancelAtCall(3)));
  Assert.AreEqual('', LastError);
  Assert.AreEqual(0, Length(LDest));
end;

procedure TCustomMemoryTests.CancelDecompress;
begin
  var LCompressed := Compressed(TextData(2000000));
  var LDest := TBytesStream.Create;
  try
    Assert.IsFalse(Decompress(Pointer(LCompressed), Length(LCompressed), LDest, CancelAtCall(3)));
    Assert.AreEqual('', LastError);
    Assert.IsTrue(LDest.Size < 2000000, 'must stop before the end');
  finally
    LDest.Free;
  end;
end;

procedure TCustomMemoryTests.CancelDecompressToBuffer;
const
  DATA_SIZE = 20000000;
var
  LBuffer: TBytes;
  LSize: NativeInt;
begin
  var LData := TextData(DATA_SIZE);
  var LCompressed := Compressed(LData);
  SetLength(LBuffer, DATA_SIZE);
  Assert.IsFalse(Decompress(Pointer(LCompressed), Length(LCompressed), Pointer(LBuffer), DATA_SIZE, LSize, CancelAtCall(3)));
  Assert.AreEqual('', LastError);
  Assert.AreEqual(Int64(0), Int64(LSize));
  Assert.AreEqual(0, Integer(LBuffer[DATA_SIZE - 1]), 'must stop before the end');

  // The same in steps, but not cancelled
  Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), Pointer(LBuffer), DATA_SIZE, LSize, CancelAtCall(-1)),
    LastError);
  CheckSame(LData, LBuffer, 'in steps');
end;

//**************************************************************************************************
// TZSTDMemoryTests
//**************************************************************************************************

function TZSTDMemoryTests.Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ALevel: Integer;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := ZSTDCompressMemory(ASource, ASourceSize, ADest, ALevel, 0, AIsCancelled);
end;

function TZSTDMemoryTests.Compress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; ALevel: Integer;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := ZSTDCompressMemory(ASource, ASourceSize, ADest, ALevel, 0, AIsCancelled);
end;

function TZSTDMemoryTests.Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := ZSTDCompressMemory(ASource, ASourceSize, ADest, ADestCapacity, ADestSize, ALevel, 0, AIsCancelled);
end;

function TZSTDMemoryTests.Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := ZSTDDecompressMemory(ASource, ASourceSize, ADest, AIsCancelled);
end;

function TZSTDMemoryTests.Decompress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := ZSTDDecompressMemory(ASource, ASourceSize, ADest, AIsCancelled);
end;

function TZSTDMemoryTests.Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := ZSTDDecompressMemory(ASource, ASourceSize, ADest, ADestCapacity, ADestSize, AIsCancelled);
end;

function TZSTDMemoryTests.CompressStream(ASource, ADest: TStream): Boolean;
begin
  Result := ZSTDCompressStream(ASource, ADest, 3);
end;

function TZSTDMemoryTests.DecompressStream(ASource, ADest: TStream): Boolean;
begin
  Result := ZSTDDecompressStream(ASource, ADest);
end;

function TZSTDMemoryTests.LastError: string;
begin
  Result := ZSTDLastError;
end;

function TZSTDMemoryTests.MaxLevel: Integer;
begin
  Result := TZSTDCompressStream.MaxLevel;
end;

function TZSTDMemoryTests.MaxCompressedSize(ASize: NativeInt): NativeInt;
begin
  Result := ZSTDMaxCompressedSize(ASize);
end;

procedure TZSTDMemoryTests.SizeIsStored;
const
  DATA_SIZE = 12345;
var
  LCompressed: TBytes;
  LOptions: TZSTDCompressOptions;
begin
  LCompressed := Compressed(TextData(DATA_SIZE));
  Assert.AreEqual(Int64(DATA_SIZE), ZSTD_getFrameContentSize(Pointer(LCompressed), Length(LCompressed)), 'level');

  LOptions.Init;
  Assert.IsTrue(ZSTDCompressMemory(Pointer(TextData(DATA_SIZE)), DATA_SIZE, LCompressed, LOptions), ZSTDLastError);
  Assert.AreEqual(Int64(DATA_SIZE), ZSTD_getFrameContentSize(Pointer(LCompressed), Length(LCompressed)), 'options');
end;

procedure TZSTDMemoryTests.WorkerThreads;
const
  THREAD_COUNT = 4;
var
  LCompressed, LResult: TBytes;
begin
  // Runs single-threaded if the DLL has no multi-threading
  var LData := TextData(5000000);
  Assert.IsTrue(ZSTDCompressMemory(Pointer(LData), Length(LData), LCompressed, 3, THREAD_COUNT), ZSTDLastError);
  Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), LResult), LastError);
  CheckSame(LData, LResult, 'threads');
end;

procedure TZSTDMemoryTests.Options;
var
  LCompressed, LResult: TBytes;
  LOptions: TZSTDCompressOptions;
begin
  LOptions.Init;
  LOptions.ChecksumFlag := True;
  var LData := NoiseData(1000);
  Assert.IsTrue(ZSTDCompressMemory(Pointer(LData), Length(LData), LCompressed, LOptions), ZSTDLastError);
  Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), LResult), LastError);
  CheckSame(LData, LResult, 'checksum');

  LCompressed[500] := LCompressed[500] xor 1; // noise is stored as it is, so only the checksum can notice this
  Assert.IsFalse(Decompress(Pointer(LCompressed), Length(LCompressed), LResult));
end;

//**************************************************************************************************
// TLZ4MemoryTests
//**************************************************************************************************

function TLZ4MemoryTests.Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ALevel: Integer;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := LZ4CompressMemory(ASource, ASourceSize, ADest, ALevel, AIsCancelled);
end;

function TLZ4MemoryTests.Compress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; ALevel: Integer;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := LZ4CompressMemory(ASource, ASourceSize, ADest, ALevel, AIsCancelled);
end;

function TLZ4MemoryTests.Compress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := LZ4CompressMemory(ASource, ASourceSize, ADest, ADestCapacity, ADestSize, ALevel, AIsCancelled);
end;

function TLZ4MemoryTests.Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := LZ4DecompressMemory(ASource, ASourceSize, ADest, AIsCancelled);
end;

function TLZ4MemoryTests.Decompress(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := LZ4DecompressMemory(ASource, ASourceSize, ADest, AIsCancelled);
end;

function TLZ4MemoryTests.Decompress(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := LZ4DecompressMemory(ASource, ASourceSize, ADest, ADestCapacity, ADestSize, AIsCancelled);
end;

function TLZ4MemoryTests.CompressStream(ASource, ADest: TStream): Boolean;
begin
  Result := LZ4CompressStream(ASource, ADest, 3);
end;

function TLZ4MemoryTests.DecompressStream(ASource, ADest: TStream): Boolean;
begin
  Result := LZ4DecompressStream(ASource, ADest);
end;

function TLZ4MemoryTests.LastError: string;
begin
  Result := LZ4LastError;
end;

function TLZ4MemoryTests.MaxLevel: Integer;
begin
  Result := TLZ4CompressStream.MaxLevel;
end;

function TLZ4MemoryTests.MaxCompressedSize(ASize: NativeInt): NativeInt;
begin
  Result := LZ4MaxCompressedSize(ASize);
end;

// Noise doesn't compress, so this also checks that LZ4MaxCompressedSize is enough with threads
procedure TLZ4MemoryTests.WorkerThreads;
var
  LBuffer, LResult: TBytes;
  LOptions: TLZ4CompressOptions;
  LSize: NativeInt;
begin
  var LData := NoiseData(10000000);
  SetLength(LBuffer, MaxCompressedSize(Length(LData)));

  for var LBlockSize in TArray<Integer>.Create(0, 65536) do
  begin
    LOptions.Init;
    LOptions.BlockSize := LBlockSize;
    LOptions.Workers := 4;
    if LOptions.Workers > LOptions.WorkersMax then
      LOptions.Workers := LOptions.WorkersMax; // liblz4 is older than 1.11

    Assert.IsTrue(LZ4CompressMemory(Pointer(LData), Length(LData), Pointer(LBuffer), Length(LBuffer), LSize, LOptions),
      LZ4LastError);
    Assert.IsTrue(Decompress(Pointer(LBuffer), LSize, LResult), LastError);
    CheckSame(LData, LResult, Format('block size %d', [LBlockSize]));
  end;
end;

procedure TLZ4MemoryTests.Options;
var
  LCompressed, LResult: TBytes;
  LOptions: TLZ4CompressOptions;
begin
  var LData := TextData(300000);
  for var LBlockSize in TArray<Integer>.Create(0, 65536, 262144, 4 * 1024 * 1024) do
    for var LIsIndependent in [False, True] do
    begin
      LOptions.Init;
      LOptions.BlockSize := LBlockSize;
      LOptions.IndependentBlocks := LIsIndependent;
      LOptions.ContentChecksum := LIsIndependent;
      Assert.IsTrue(LZ4CompressMemory(Pointer(LData), Length(LData), LCompressed, LOptions), LZ4LastError);
      Assert.IsTrue(Decompress(Pointer(LCompressed), Length(LCompressed), LResult), LastError);
      CheckSame(LData, LResult, Format('block size %d', [LBlockSize]));
    end;
end;

end.
