unit LZSTests.Streams;

// Tests of the simple functions and stream classes in the ZSTD and LZ4 units.
// TCustomStreamTests has the tests that are the same for both.

interface

uses
  System.SysUtils, System.Classes, DUnitX.TestFramework;

type
  TCustomStreamTests = class abstract
  protected
    function Compress(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; virtual; abstract;
    function Decompress(ASource, ADest: TStream; const AIsCancelled: TFunc<Boolean> = nil): Boolean; virtual; abstract;
    function LastError: string; virtual; abstract;
    function MaxLevel: Integer; virtual; abstract;
    function CreateCompressStream(ADest: TStream): TStream; virtual; abstract;
    function CreateDecompressStream(ASource: TStream): TStream; virtual; abstract;

    function Compressed(const AData: TBytes; ALevel: Integer): TBytes;
    procedure CheckDecompress(const AExpected, ACompressed: TBytes; const AMessage: string);
    procedure CheckDecompressFails(const ACompressed: TBytes; const AMessage: string);
  public
    [Test]
    [TestCase('0')]
    [TestCase('1')]
    [TestCase('65535')]
    [TestCase('65536')]
    [TestCase('65537')]
    [TestCase('1000000')]
    procedure RoundTrip(ASize: Integer);
    [Test]
    procedure RoundTripAllLevels;
    [Test]
    procedure HighLevelCompressesBetter;
    [Test]
    procedure InvalidLevelFails;
    [Test]
    procedure CountLimitsSource;
    [Test]
    procedure FramesAfterEachOther;
    [Test]
    procedure CutDataFails;
    [Test]
    procedure WrongFormatFails;
    [Test]
    procedure SuccessClearsLastError;
    [Test]
    procedure CancelCompress;
    [Test]
    procedure CancelDecompress;
    [Test]
    procedure WriteInSmallPieces;
    [Test]
    procedure ReadInSmallPieces;
  end;

  TZSTDStreamTests = class(TCustomStreamTests)
  protected
    function Compress(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Decompress(ASource, ADest: TStream; const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function LastError: string; override;
    function MaxLevel: Integer; override;
    function CreateCompressStream(ADest: TStream): TStream; override;
    function CreateDecompressStream(ASource: TStream): TStream; override;
  public
    [Test]
    procedure WorkerThreads;
    [Test]
    procedure ChecksumFindsDamage;
  end;

  TLZ4StreamTests = class(TCustomStreamTests)
  protected
    function Compress(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
      const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function Decompress(ASource, ADest: TStream; const AIsCancelled: TFunc<Boolean> = nil): Boolean; override;
    function LastError: string; override;
    function MaxLevel: Integer; override;
    function CreateCompressStream(ADest: TStream): TStream; override;
    function CreateDecompressStream(ASource: TStream): TStream; override;
  public
    [Test]
    procedure WorkerThreads;
    [Test]
    procedure CancelWorkerThreads;
    [Test]
    procedure ChecksumFindsDamage;
  end;

procedure RegisterStreamTests;

implementation

uses
  LZSTests.Common, ZSTD, LZ4;

procedure RegisterStreamTests;
begin
  TDUnitX.RegisterTestFixture(TZSTDStreamTests);
  if IsLZ4Available then
    TDUnitX.RegisterTestFixture(TLZ4StreamTests);
end;

//**************************************************************************************************
// TCustomStreamTests
//**************************************************************************************************

function TCustomStreamTests.Compressed(const AData: TBytes; ALevel: Integer): TBytes;
begin
  var LSource := TBytesStream.Create(AData);
  var LDest := TBytesStream.Create;
  try
    Assert.IsTrue(Compress(LSource, LDest, ALevel), LastError);
    Result := Copy(LDest.Bytes, 0, LDest.Size);
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TCustomStreamTests.CheckDecompress(const AExpected, ACompressed: TBytes; const AMessage: string);
begin
  var LSource := TBytesStream.Create(ACompressed);
  var LDest := TBytesStream.Create;
  try
    Assert.IsTrue(Decompress(LSource, LDest), AMessage + ' ' + LastError);
    Assert.AreEqual(Int64(Length(AExpected)), LDest.Size, AMessage + ' size');
    Assert.IsTrue(CompareMem(Pointer(AExpected), LDest.Memory, LDest.Size), AMessage + ' content');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TCustomStreamTests.CheckDecompressFails(const ACompressed: TBytes; const AMessage: string);
begin
  var LSource := TBytesStream.Create(ACompressed);
  var LDest := TBytesStream.Create;
  try
    Assert.IsFalse(Decompress(LSource, LDest), AMessage);
    Assert.AreNotEqual('', LastError, AMessage + ' LastError');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TCustomStreamTests.RoundTrip(ASize: Integer);
begin
  CheckDecompress(TextData(ASize), Compressed(TextData(ASize), 3), 'text');
  CheckDecompress(NoiseData(ASize), Compressed(NoiseData(ASize), 3), 'noise');
end;

procedure TCustomStreamTests.RoundTripAllLevels;
begin
  var LData := TextData(100000);
  for var LLevel := -5 to MaxLevel do
    CheckDecompress(LData, Compressed(LData, LLevel), Format('level %d', [LLevel]));
end;

procedure TCustomStreamTests.HighLevelCompressesBetter;
begin
  var LData := TextData(1000000);
  Assert.IsTrue(Length(Compressed(LData, MaxLevel)) < Length(Compressed(LData, 1)));
end;

procedure TCustomStreamTests.InvalidLevelFails;
begin
  var LSource := TBytesStream.Create(TextData(100));
  var LDest := TBytesStream.Create;
  try
    Assert.IsFalse(Compress(LSource, LDest, MaxLevel + 1));
    Assert.Contains(LastError, 'CompressionLevel');
    Assert.AreEqual(Int64(0), LDest.Size, 'nothing must be written');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TCustomStreamTests.CountLimitsSource;
const
  START = 1000;
  COUNT = 70000;
begin
  var LData := TextData(200000);
  var LSource := TBytesStream.Create(LData);
  var LDest := TBytesStream.Create;
  try
    LSource.Position := START;
    Assert.IsTrue(Compress(LSource, LDest, 3, COUNT), LastError);
    Assert.AreEqual(Int64(START + COUNT), LSource.Position);
    CheckDecompress(Copy(LData, START, COUNT), Copy(LDest.Bytes, 0, LDest.Size), 'part');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TCustomStreamTests.FramesAfterEachOther;
begin
  var LFirst := TextData(100000);
  var LSecond := NoiseData(70000);
  CheckDecompress(LFirst + LSecond, Compressed(LFirst, 1) + Compressed(LSecond, MaxLevel), 'two frames');
end;

procedure TCustomStreamTests.CutDataFails;
begin
  var LCompressed := Compressed(TextData(3000), 3);
  for var LSize := 1 to Length(LCompressed) - 1 do
    CheckDecompressFails(Copy(LCompressed, 0, LSize), Format('cut to %d bytes', [LSize]));
end;

procedure TCustomStreamTests.WrongFormatFails;
begin
  CheckDecompressFails(TextData(1000), 'not compressed at all');
end;

procedure TCustomStreamTests.SuccessClearsLastError;
begin
  CheckDecompressFails(TextData(1000), 'not compressed at all');
  Compressed(TextData(1000), 3);
  Assert.AreEqual('', LastError);
end;

procedure TCustomStreamTests.CancelCompress;
begin
  var LSource := TBytesStream.Create(TextData(1000000));
  var LDest := TBytesStream.Create;
  try
    Assert.IsFalse(Compress(LSource, LDest, 3, 0, CancelAtCall(3)));
    Assert.AreEqual('', LastError);
    Assert.IsTrue(LSource.Position < LSource.Size, 'must stop before the end');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TCustomStreamTests.CancelDecompress;
begin
  var LSource := TBytesStream.Create(Compressed(TextData(1000000), 3));
  var LDest := TBytesStream.Create;
  try
    Assert.IsFalse(Decompress(LSource, LDest, CancelAtCall(3)));
    Assert.AreEqual('', LastError);
    Assert.IsTrue(LDest.Size < 1000000, 'must stop before the end');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TCustomStreamTests.WriteInSmallPieces;
const
  PIECE_SIZE = 777;
begin
  var LData := TextData(100000);
  var LDest := TBytesStream.Create;
  try
    var LCompressStream := CreateCompressStream(LDest);
    try
      var LPosition := 0;
      while LPosition < Length(LData) do
      begin
        var LCount := PIECE_SIZE;
        if LCount > Length(LData) - LPosition then
          LCount := Length(LData) - LPosition;
        LCompressStream.WriteBuffer(LData[LPosition], LCount);
        Inc(LPosition, LCount);
      end;
    finally
      LCompressStream.Free;
    end;
    CheckDecompress(LData, Copy(LDest.Bytes, 0, LDest.Size), 'pieces');
  finally
    LDest.Free;
  end;
end;

procedure TCustomStreamTests.ReadInSmallPieces;
const
  PIECE_SIZE = 777;
var
  LPiece: array[0..PIECE_SIZE - 1] of Byte;
begin
  var LData := TextData(100000);
  var LSource := TBytesStream.Create(Compressed(LData, 3));
  var LDest := TBytesStream.Create;
  try
    var LDecompressStream := CreateDecompressStream(LSource);
    try
      var LCount := LDecompressStream.Read(LPiece, PIECE_SIZE);
      while LCount > 0 do
      begin
        LDest.WriteBuffer(LPiece, LCount);
        LCount := LDecompressStream.Read(LPiece, PIECE_SIZE);
      end;
    finally
      LDecompressStream.Free;
    end;
    Assert.AreEqual(Int64(Length(LData)), LDest.Size);
    Assert.IsTrue(CompareMem(Pointer(LData), LDest.Memory, LDest.Size));
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

//**************************************************************************************************
// TZSTDStreamTests
//**************************************************************************************************

function TZSTDStreamTests.Compress(ASource, ADest: TStream; ALevel: Integer; ACount: Int64;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := ZSTDCompressStream(ASource, ADest, ALevel, 0, ACount, AIsCancelled);
end;

function TZSTDStreamTests.Decompress(ASource, ADest: TStream; const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := ZSTDDecompressStream(ASource, ADest, 0, AIsCancelled);
end;

function TZSTDStreamTests.LastError: string;
begin
  Result := ZSTDLastError;
end;

function TZSTDStreamTests.MaxLevel: Integer;
begin
  Result := TZSTDCompressStream.MaxLevel;
end;

function TZSTDStreamTests.CreateCompressStream(ADest: TStream): TStream;
begin
  Result := TZSTDCompressStream.Create(ADest, 3);
end;

function TZSTDStreamTests.CreateDecompressStream(ASource: TStream): TStream;
begin
  Result := TZSTDDecompressStream.Create(ASource);
end;

procedure TZSTDStreamTests.WorkerThreads;
const
  THREAD_COUNT = 4;
var
  LOptions: TZSTDCompressOptions;
begin
  LOptions.Init;
  var LIsSupported := LOptions.WorkersMax > 0; // depends on how the DLL was built

  var LData := TextData(5000000);
  var LSource := TBytesStream.Create(LData);
  var LDest := TBytesStream.Create;
  try
    Assert.AreEqual(LIsSupported, ZSTDCompressStream(LSource, LDest, 3, THREAD_COUNT), ZSTDLastError);
    if LIsSupported then
      CheckDecompress(LData, Copy(LDest.Bytes, 0, LDest.Size), 'threads')
    else
      Assert.Contains(ZSTDLastError, 'multi-threading');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TZSTDStreamTests.ChecksumFindsDamage;
var
  LOptions: TZSTDCompressOptions;
begin
  LOptions.Init;
  LOptions.ChecksumFlag := True;

  var LSource := TBytesStream.Create(NoiseData(1000));
  var LDest := TBytesStream.Create;
  try
    Assert.IsTrue(ZSTDCompressStream(LSource, LDest, LOptions), ZSTDLastError);
    var LCompressed := Copy(LDest.Bytes, 0, LDest.Size);
    LCompressed[500] := LCompressed[500] xor 1; // noise is stored as it is, so only the checksum can notice this
    CheckDecompressFails(LCompressed, 'damaged');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

//**************************************************************************************************
// TLZ4StreamTests
//**************************************************************************************************

function TLZ4StreamTests.Compress(ASource, ADest: TStream; ALevel: Integer; ACount: Int64;
  const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := LZ4CompressStream(ASource, ADest, ALevel, ACount, AIsCancelled);
end;

function TLZ4StreamTests.Decompress(ASource, ADest: TStream; const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  Result := LZ4DecompressStream(ASource, ADest, 0, AIsCancelled);
end;

function TLZ4StreamTests.LastError: string;
begin
  Result := LZ4LastError;
end;

function TLZ4StreamTests.MaxLevel: Integer;
begin
  Result := TLZ4CompressStream.MaxLevel;
end;

function TLZ4StreamTests.CreateCompressStream(ADest: TStream): TStream;
begin
  Result := TLZ4CompressStream.Create(ADest, 3);
end;

function TLZ4StreamTests.CreateDecompressStream(ASource: TStream): TStream;
begin
  Result := TLZ4DecompressStream.Create(ASource);
end;

procedure TLZ4StreamTests.WorkerThreads;
const
  DATA_SIZE = 20000000; // enough for several jobs per thread, so a lot of data is still waiting at the end
var
  LOptions: TLZ4CompressOptions;
begin
  LOptions.Init;
  if LOptions.WorkersMax = 0 then // liblz4 is older than 1.11
  begin
    LOptions.Workers := 4;
    var LSmall := TBytesStream.Create(TextData(1000));
    var LUnused := TBytesStream.Create;
    try
      Assert.IsFalse(LZ4CompressStream(LSmall, LUnused, LOptions));
      Assert.Contains(LZ4LastError, 'multi-threading');
    finally
      LUnused.Free;
      LSmall.Free;
    end;
    Exit;
  end;

  for var LData in TArray<TBytes>.Create(TextData(DATA_SIZE), NoiseData(DATA_SIZE)) do
    for var LBlockSize in TArray<Integer>.Create(65536, 4 * 1024 * 1024) do
      for var LIsIndependent in [False, True] do
      begin
        var LFirst: TBytes := nil;
        for var LThreads in TArray<Integer>.Create(1, 4, 16) do
        begin
          LOptions.Workers := LThreads;
          LOptions.BlockSize := LBlockSize;
          LOptions.IndependentBlocks := LIsIndependent;

          var LSource := TBytesStream.Create(LData);
          var LDest := TBytesStream.Create;
          try
            Assert.IsTrue(LZ4CompressStream(LSource, LDest, LOptions), LZ4LastError);
            var LCompressed := Copy(LDest.Bytes, 0, LDest.Size);
            CheckDecompress(LData, LCompressed, Format('%d threads, block size %d', [LThreads, LBlockSize]));

            if LFirst = nil then
              LFirst := LCompressed;
            Assert.AreEqual(Length(LFirst), Length(LCompressed), 'the thread count must not change the result');
          finally
            LDest.Free;
            LSource.Free;
          end;
        end;
      end;
end;

procedure TLZ4StreamTests.CancelWorkerThreads;
var
  LOptions: TLZ4CompressOptions;
begin
  LOptions.Init;
  LOptions.Workers := 4;
  if LOptions.Workers > LOptions.WorkersMax then
    LOptions.Workers := LOptions.WorkersMax;

  var LSource := TBytesStream.Create(TextData(20000000));
  var LDest := TBytesStream.Create;
  try
    Assert.IsFalse(LZ4CompressStream(LSource, LDest, LOptions, 0, CancelAtCall(200)));
    Assert.AreEqual('', LZ4LastError);
    Assert.IsTrue(LSource.Position < LSource.Size, 'must stop before the end');
  finally
    LDest.Free;
    LSource.Free;
  end;
end;

procedure TLZ4StreamTests.ChecksumFindsDamage;
begin
  var LCompressed := Compressed(NoiseData(1000), 3); // checksums are on by default
  LCompressed[500] := LCompressed[500] xor 1;
  CheckDecompressFails(LCompressed, 'damaged');
end;

end.
