unit LZSTests.Archive;

// Tests of the archive classes. TCustomArchiveTests has the tests that are the same for all formats.
// The plain format doesn't compress anything: with it the base classes are tested without any DLL, and
// the tests can change the tar data directly.

interface

uses
  System.SysUtils, System.Classes, DUnitX.TestFramework, ArchiveBase;

type
  TCustomArchiveTests = class abstract
  private
    FCompressor: TCustomArchiveCompressor;
    FDecompressor: TCustomArchiveDecompressor;
    FFolder: string; // own temporary folder for every test, with \ at the end
  protected
    function CreateCompressor(ADefaultLevel: Integer): TCustomArchiveCompressor; virtual; abstract;
    function CreateDecompressor: TCustomArchiveDecompressor; virtual; abstract;
    function MaxLevel: Integer; virtual; abstract;
    function MinCut: Integer; virtual; // how many bytes must be cut from the end before it has to be noticed

    function ArchiveName: string;
    function SourceFolder: string;
    function TargetFolder: string;
    procedure MakeFile(const AName: string; const AContent: TBytes); // in the source folder
    procedure MakeArchive; // of the source folder
    procedure CheckFile(const AName: string; const AContent: TBytes); // in the target folder
  public
    [Setup]
    procedure Setup;
    [TearDown]
    procedure TearDown;

    // Compression levels
    [Test]
    procedure InvalidLevelRaises;
    [Test]
    [TestCase('a.txt,2')]
    [TestCase('A.TXT,2')]
    [TestCase('C:\folder.jpg\b.txt,2')]
    [TestCase('a.jpg,1')]
    [TestCase('noextension,1')]
    [TestCase('a.pas,3')]
    [TestCase('a.txt.bak,3')]
    procedure LevelForFile(const AFileName: string; ALevel: Integer);
    [Test]
    procedure UnregisterLevel;

    // Making and extracting
    [Test]
    procedure FolderRoundTrip;
    [Test]
    procedure MixedLevelsRoundTrip;
    [Test]
    procedure FileTimeIsKept;
    [Test]
    procedure EmptyArchive;
    [Test]
    procedure ArchiveInStream;
    [Test]
    procedure ExtractOneFile;
    [Test]
    procedure ExtractMissingFileFails;

    // Errors and cancelling
    [Test]
    procedure MissingFileDoesNotBreakArchive;
    [Test]
    procedure DuplicateNameFails;
    [Test]
    procedure AddWithoutCreateFails;
    [Test]
    procedure UnclosedArchiveIsDeleted;
    [Test]
    procedure CancelledArchiveIsDeleted;
    [Test]
    procedure CutArchiveFails;
  end;

  // The formats that need a DLL. It is already loaded when these run, see LZSTests.Common.
  TCustomDllArchiveTests = class abstract(TCustomArchiveTests)
  protected
    function DllName: string; virtual; abstract; // the loaded one
    function CreateCompressorWithDll(const ADllName: string): TCustomArchiveCompressor; virtual; abstract;
    function CreateDecompressorWithDll(const ADllName: string): TCustomArchiveDecompressor; virtual; abstract;
    procedure CheckDllFails(const ADllName, AExpectedError: string);
  public
    [Test]
    procedure LoadedDllIsAccepted;
    [Test]
    procedure MissingDllRaises;
    [Test]
    procedure WrongDllRaises;
    [Test]
    procedure SecondDllRaises;
  end;

  TZSTDArchiveTests = class(TCustomDllArchiveTests)
  protected
    function DllName: string; override;
    function CreateCompressorWithDll(const ADllName: string): TCustomArchiveCompressor; override;
    function CreateDecompressorWithDll(const ADllName: string): TCustomArchiveDecompressor; override;
    function CreateCompressor(ADefaultLevel: Integer): TCustomArchiveCompressor; override;
    function CreateDecompressor: TCustomArchiveDecompressor; override;
    function MaxLevel: Integer; override;
  public
    [Test]
    procedure ThreadCount;
  end;

  TLZ4ArchiveTests = class(TCustomDllArchiveTests)
  protected
    function DllName: string; override;
    function CreateCompressorWithDll(const ADllName: string): TCustomArchiveCompressor; override;
    function CreateDecompressorWithDll(const ADllName: string): TCustomArchiveDecompressor; override;
    function CreateCompressor(ADefaultLevel: Integer): TCustomArchiveCompressor; override;
    function CreateDecompressor: TCustomArchiveDecompressor; override;
    function MaxLevel: Integer; override;
  end;

  TPlainArchiveTests = class(TCustomArchiveTests)
  private
    procedure AddBytes(const AContent: TBytes; const AName: string);
    procedure ChangeHeader(AArchive: TMemoryStream; AHeader, AField: Integer; const AValue: TBytes);
  protected
    function CreateCompressor(ADefaultLevel: Integer): TCustomArchiveCompressor; override;
    function CreateDecompressor: TCustomArchiveDecompressor; override;
    function MaxLevel: Integer; override;
    function MinCut: Integer; override;
  public
    // Names that would write outside the target folder, or to a device
    [Test]
    [TestCase('../evil.txt')]
    [TestCase('..\evil.txt')]
    [TestCase('sub/../../evil.txt')]
    [TestCase('.. /evil.txt')]
    [TestCase('/evil.txt')]
    [TestCase('C:/evil.txt')]
    [TestCase('evil.txt:stream')]
    [TestCase('NUL')]
    [TestCase('sub/con.txt')]
    procedure UnsafeNameIsRefused(const AName: string);
    [Test]
    procedure NamesInOldCharacterSet;
    [Test]
    procedure LongNameInOldCharacterSet;
    [Test]
    procedure DamagedHeaderFails;
    [Test]
    procedure ImpossibleSizeFails;
  end;

procedure RegisterArchiveTests;

implementation

uses
  Winapi.Windows, System.DateUtils, System.IOUtils, LZSTests.Common, ZSTDLib, ZSTD, LZ4Lib, LZ4;

procedure RegisterArchiveTests;
begin
  TDUnitX.RegisterTestFixture(TPlainArchiveTests);
  TDUnitX.RegisterTestFixture(TZSTDArchiveTests);
  if IsLZ4Available then
    TDUnitX.RegisterTestFixture(TLZ4ArchiveTests);
end;

//**************************************************************************************************
// Plain format
//**************************************************************************************************

const
  PLAIN_MAX_LEVEL = 9;

type
  TPlainWriteStream = class(TCustomCompressStream)
  private
    FDest: TStream;
  public
    constructor Create(ADest: TStream);
    procedure Finish; override;
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
  end;

  TPlainReadStream = class(TStream)
  private
    FSource: TStream;
  public
    constructor Create(ASource: TStream);
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
  end;

  TPlainCompressor = class(TCustomArchiveCompressor)
  protected
    procedure CheckLevel(ALevel: Integer); override;
    function CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream; override;
  end;

  TPlainDecompressor = class(TCustomArchiveDecompressor)
  protected
    function CreateDecompressStream(ASource: TStream): TStream; override;
  end;

constructor TPlainWriteStream.Create(ADest: TStream);
begin
  inherited Create;

  FDest := ADest;
end;

procedure TPlainWriteStream.Finish;
begin
  FFinished := True;
end;

function TPlainWriteStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0; // write only
end;

function TPlainWriteStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := FDest.Write(ABuffer, ACount);
end;

constructor TPlainReadStream.Create(ASource: TStream);
begin
  inherited Create;

  FSource := ASource;
end;

function TPlainReadStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := FSource.Read(ABuffer, ACount);
end;

function TPlainReadStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := FSource.Seek(AOffset, AOrigin);
end;

function TPlainReadStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := 0; // read only
end;

procedure TPlainCompressor.CheckLevel(ALevel: Integer);
begin
  if (ALevel < 1) or (ALevel > PLAIN_MAX_LEVEL) then
    raise EArgumentOutOfRangeException.CreateFmt('Invalid level %d', [ALevel]);
end;

function TPlainCompressor.CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream;
begin
  Result := TPlainWriteStream.Create(ADest);
end;

function TPlainDecompressor.CreateDecompressStream(ASource: TStream): TStream;
begin
  Result := TPlainReadStream.Create(ASource);
end;

//**************************************************************************************************
// TCustomArchiveTests
//**************************************************************************************************

const
  DEFAULT_LEVEL = 3;

procedure TCustomArchiveTests.Setup;
begin
  FFolder := IncludeTrailingPathDelimiter(TPath.Combine(TPath.GetTempPath, 'LibZstdTests-' + TGUID.NewGuid.ToString));
  TDirectory.CreateDirectory(SourceFolder);
  FCompressor := CreateCompressor(DEFAULT_LEVEL);
  FDecompressor := CreateDecompressor;
end;

procedure TCustomArchiveTests.TearDown;
begin
  FreeAndNil(FDecompressor);
  FreeAndNil(FCompressor);
  if TDirectory.Exists(FFolder) then
    TDirectory.Delete(FFolder, True);
end;

function TCustomArchiveTests.MinCut: Integer;
begin
  Result := 1;
end;

function TCustomArchiveTests.ArchiveName: string;
begin
  Result := FFolder + 'test.archive';
end;

function TCustomArchiveTests.SourceFolder: string;
begin
  Result := FFolder + 'source\';
end;

function TCustomArchiveTests.TargetFolder: string;
begin
  Result := FFolder + 'target\';
end;

procedure TCustomArchiveTests.MakeFile(const AName: string; const AContent: TBytes);
begin
  TDirectory.CreateDirectory(ExtractFilePath(SourceFolder + AName));
  TFile.WriteAllBytes(SourceFolder + AName, AContent);
end;

procedure TCustomArchiveTests.MakeArchive;
begin
  Assert.IsTrue(FCompressor.CreateArchive(ArchiveName), FCompressor.LastError);
  Assert.IsTrue(FCompressor.AddFolder(SourceFolder), FCompressor.LastError);
  Assert.IsTrue(FCompressor.CloseArchive, FCompressor.LastError);
end;

procedure TCustomArchiveTests.CheckFile(const AName: string; const AContent: TBytes);
begin
  Assert.IsTrue(TFile.Exists(TargetFolder + AName), AName + ' is missing');
  var LContent := TFile.ReadAllBytes(TargetFolder + AName);
  Assert.AreEqual(Length(AContent), Length(LContent), AName + ' size');
  Assert.IsTrue(CompareMem(Pointer(AContent), Pointer(LContent), Length(AContent)), AName + ' content');
end;

procedure TCustomArchiveTests.InvalidLevelRaises;
begin
  Assert.WillRaiseAny(
    procedure
    begin
      CreateCompressor(MaxLevel + 1).Free;
    end, 'constructor');
  Assert.WillRaiseAny(
    procedure
    begin
      FCompressor.RegisterLevel('txt', MaxLevel + 1);
    end, 'RegisterLevel');
  Assert.AreEqual(DEFAULT_LEVEL, FCompressor.LevelForFile('a.txt'), 'the invalid level must not stay');
end;

procedure TCustomArchiveTests.LevelForFile(const AFileName: string; ALevel: Integer);
begin
  FCompressor.RegisterLevel(['*.txt', '.csv'], 2);
  FCompressor.RegisterLevel(['JPG', ''], 1);
  Assert.AreEqual(ALevel, FCompressor.LevelForFile(AFileName));
end;

procedure TCustomArchiveTests.UnregisterLevel;
begin
  FCompressor.RegisterLevel(['txt', 'jpg'], 1);
  FCompressor.UnregisterLevel('.TXT');
  Assert.AreEqual(DEFAULT_LEVEL, FCompressor.LevelForFile('a.txt'));
  Assert.AreEqual(1, FCompressor.LevelForFile('a.jpg'));

  FCompressor.ClearLevels;
  Assert.AreEqual(DEFAULT_LEVEL, FCompressor.LevelForFile('a.jpg'));
end;

procedure TCustomArchiveTests.FolderRoundTrip;
begin
  var LLongName := StringOfChar('x', 60) + '\' + StringOfChar('y', 60) + '.txt'; // too long for a basic tar header
  var LUnicodeName := #$00E4#$00E4#$6587 + '.txt';
  MakeFile('a.txt', TextData(200000));
  MakeFile('empty.txt', nil);
  MakeFile('sub\folder\noise.bin', NoiseData(70000));
  MakeFile(LLongName, TextData(10));
  MakeFile(LUnicodeName, TextData(20));
  TDirectory.CreateDirectory(SourceFolder + 'emptyfolder');

  MakeArchive;
  Assert.IsTrue(FDecompressor.ExtractArchive(ArchiveName, TargetFolder), FDecompressor.LastError);

  CheckFile('a.txt', TextData(200000));
  CheckFile('empty.txt', nil);
  CheckFile('sub\folder\noise.bin', NoiseData(70000));
  CheckFile(LLongName, TextData(10));
  CheckFile(LUnicodeName, TextData(20));
  Assert.IsTrue(TDirectory.Exists(TargetFolder + 'emptyfolder'), 'empty folder');
  Assert.AreEqual(5, Length(TDirectory.GetFiles(TargetFolder, '*', TSearchOption.soAllDirectories)));
end;

procedure TCustomArchiveTests.MixedLevelsRoundTrip;
begin
  FCompressor.RegisterLevel('txt', MaxLevel);
  FCompressor.RegisterLevel('bin', 1);
  for var LIndex := 1 to 5 do
  begin
    MakeFile(Format('%d.txt', [LIndex]), TextData(LIndex * 1000));
    MakeFile(Format('%d.bin', [LIndex]), NoiseData(LIndex * 1000));
    MakeFile(Format('%d.other', [LIndex]), TextData(LIndex * 100));
  end;

  MakeArchive;
  Assert.IsTrue(FDecompressor.ExtractArchive(ArchiveName, TargetFolder), FDecompressor.LastError);

  for var LIndex := 1 to 5 do
  begin
    CheckFile(Format('%d.txt', [LIndex]), TextData(LIndex * 1000));
    CheckFile(Format('%d.bin', [LIndex]), NoiseData(LIndex * 1000));
    CheckFile(Format('%d.other', [LIndex]), TextData(LIndex * 100));
  end;
end;

procedure TCustomArchiveTests.FileTimeIsKept;
begin
  var LTime := EncodeDateTime(2001, 2, 3, 4, 5, 6, 0); // UTC
  MakeFile('a.txt', TextData(10));
  TFile.SetLastWriteTimeUtc(SourceFolder + 'a.txt', LTime);

  MakeArchive;
  Assert.IsTrue(FDecompressor.ExtractArchive(ArchiveName, TargetFolder), FDecompressor.LastError);

  Assert.AreEqual(Int64(0), SecondsBetween(LTime, TFile.GetLastWriteTimeUtc(TargetFolder + 'a.txt')));
end;

procedure TCustomArchiveTests.EmptyArchive;
var
  LEntries: TArray<TArchiveEntry>;
begin
  Assert.IsTrue(FCompressor.CreateArchive(ArchiveName), FCompressor.LastError);
  Assert.IsTrue(FCompressor.CloseArchive, FCompressor.LastError);

  Assert.IsTrue(FDecompressor.ListArchive(ArchiveName, LEntries), FDecompressor.LastError);
  Assert.AreEqual(0, Length(LEntries));
end;

procedure TCustomArchiveTests.ArchiveInStream;
var
  LEntries: TArray<TArchiveEntry>;
begin
  var LData := TBytesStream.Create(TextData(5000));
  var LArchive := TMemoryStream.Create;
  try
    Assert.IsTrue(FCompressor.CreateArchive(LArchive), FCompressor.LastError);
    Assert.IsTrue(FCompressor.AddStream(LData, 'sub\data.txt'), FCompressor.LastError);
    Assert.IsTrue(FCompressor.CloseArchive, FCompressor.LastError);

    LArchive.Position := 0;
    Assert.IsTrue(FDecompressor.ListArchive(LArchive, LEntries), FDecompressor.LastError);
    Assert.AreEqual(1, Length(LEntries));
    Assert.AreEqual('sub/data.txt', LEntries[0].Name);
    Assert.AreEqual(Int64(5000), LEntries[0].Size);
    Assert.IsTrue(LEntries[0].Kind = aekFile);

    LArchive.Position := 0;
    Assert.IsTrue(FDecompressor.ExtractArchive(LArchive, TargetFolder), FDecompressor.LastError);
    CheckFile('sub\data.txt', TextData(5000));
  finally
    LArchive.Free;
    LData.Free;
  end;
end;

procedure TCustomArchiveTests.ExtractOneFile;
begin
  MakeFile('a.txt', TextData(1000));
  MakeFile('sub\b.txt', TextData(2000));
  MakeFile('sub\c.txt', TextData(3000));
  MakeArchive;

  var LDest := TBytesStream.Create;
  try
    Assert.IsTrue(FDecompressor.ExtractFile(ArchiveName, 'sub/b.txt', LDest), FDecompressor.LastError);
    Assert.AreEqual(Int64(2000), LDest.Size);
    Assert.IsTrue(CompareMem(Pointer(TextData(2000)), LDest.Memory, 2000));
  finally
    LDest.Free;
  end;
end;

procedure TCustomArchiveTests.ExtractMissingFileFails;
begin
  MakeFile('a.txt', TextData(1000));
  MakeArchive;

  var LDest := TBytesStream.Create;
  try
    Assert.IsFalse(FDecompressor.ExtractFile(ArchiveName, 'b.txt', LDest));
    Assert.Contains(FDecompressor.LastError, 'b.txt');
    Assert.AreEqual(Int64(0), LDest.Size);
  finally
    LDest.Free;
  end;
end;

procedure TCustomArchiveTests.MissingFileDoesNotBreakArchive;
begin
  MakeFile('a.txt', TextData(1000));

  Assert.IsTrue(FCompressor.CreateArchive(ArchiveName), FCompressor.LastError);
  Assert.IsFalse(FCompressor.AddFile(SourceFolder + 'missing.txt'));
  Assert.Contains(FCompressor.LastError, 'missing.txt');
  Assert.IsTrue(FCompressor.AddFile(SourceFolder + 'a.txt'), FCompressor.LastError);
  Assert.IsTrue(FCompressor.CloseArchive, FCompressor.LastError);

  Assert.IsTrue(FDecompressor.ExtractArchive(ArchiveName, TargetFolder), FDecompressor.LastError);
  CheckFile('a.txt', TextData(1000));
end;

procedure TCustomArchiveTests.DuplicateNameFails;
begin
  MakeFile('a.txt', TextData(1000));

  Assert.IsTrue(FCompressor.CreateArchive(ArchiveName), FCompressor.LastError);
  Assert.IsTrue(FCompressor.AddFile(SourceFolder + 'a.txt'), FCompressor.LastError);
  Assert.IsFalse(FCompressor.AddFile(SourceFolder + 'a.txt', 'A.TXT'), 'upper and lower case are the same in Windows');
  Assert.IsTrue(FCompressor.AddFile(SourceFolder + 'a.txt', 'b.txt'), FCompressor.LastError);
  Assert.IsTrue(FCompressor.CloseArchive, FCompressor.LastError);
end;

procedure TCustomArchiveTests.AddWithoutCreateFails;
begin
  MakeFile('a.txt', TextData(1000));

  Assert.IsFalse(FCompressor.AddFile(SourceFolder + 'a.txt'));
  Assert.AreNotEqual('', FCompressor.LastError);
  Assert.IsFalse(FCompressor.CloseArchive);
end;

procedure TCustomArchiveTests.UnclosedArchiveIsDeleted;
begin
  MakeFile('a.txt', TextData(1000));

  Assert.IsTrue(FCompressor.CreateArchive(ArchiveName), FCompressor.LastError);
  Assert.IsTrue(FCompressor.AddFolder(SourceFolder), FCompressor.LastError);
  Assert.IsTrue(TFile.Exists(ArchiveName), 'before');
  FreeAndNil(FCompressor);
  Assert.IsFalse(TFile.Exists(ArchiveName), 'after');
end;

procedure TCustomArchiveTests.CancelledArchiveIsDeleted;
begin
  MakeFile('a.txt', TextData(1000000));
  var LCallCount := 0;
  FCompressor.IsCancelled :=
    function: Boolean
    begin
      Inc(LCallCount);
      Result := LCallCount = 5;
    end;

  Assert.IsTrue(FCompressor.CreateArchive(ArchiveName), FCompressor.LastError);
  Assert.IsFalse(FCompressor.AddFolder(SourceFolder), 'AddFolder');
  Assert.AreEqual('', FCompressor.LastError);
  Assert.IsFalse(FCompressor.CloseArchive, 'CloseArchive');
  Assert.IsFalse(TFile.Exists(ArchiveName));
end;

procedure TCustomArchiveTests.CutArchiveFails;
var
  LEntries: TArray<TArchiveEntry>;
begin
  // Different levels, so there are several compressed frames. The end between two of them must be noticed too.
  FCompressor.RegisterLevel('txt', 1);
  FCompressor.RegisterLevel('csv', 2);
  MakeFile('a.txt', TextData(300));
  MakeFile('b.csv', TextData(300));
  MakeFile('c.bin', NoiseData(100));
  MakeArchive;

  var LArchive := TFile.ReadAllBytes(ArchiveName);
  for var LSize := 0 to Length(LArchive) - MinCut do
  begin
    var LStream := TBytesStream.Create(Copy(LArchive, 0, LSize));
    try
      Assert.IsFalse(FDecompressor.ListArchive(LStream, LEntries), Format('cut to %d bytes', [LSize]));
    finally
      LStream.Free;
    end;
  end;
end;

//**************************************************************************************************
// TCustomDllArchiveTests
//**************************************************************************************************

procedure TCustomDllArchiveTests.CheckDllFails(const ADllName, AExpectedError: string);
begin
  for var LIsCompressor in [False, True] do
  begin
    var LError := 'no exception';
    try
      if LIsCompressor then
        CreateCompressorWithDll(ADllName).Free
      else
        CreateDecompressorWithDll(ADllName).Free;
    except
      on E: Exception do
        LError := E.Message;
    end;
    Assert.Contains(LError, AExpectedError);
  end;

  MakeArchive; // the loaded DLL must still work
end;

procedure TCustomDllArchiveTests.LoadedDllIsAccepted;
begin
  CreateCompressorWithDll(DllName).Free;
  CreateDecompressorWithDll(DllName).Free;
  MakeFile('a.txt', TextData(1000));
  MakeArchive;
end;

procedure TCustomDllArchiveTests.MissingDllRaises;
begin
  CheckDllFails('C:\No such folder\no.dll', 'Could not load C:\No such folder\no.dll');
end;

procedure TCustomDllArchiveTests.WrongDllRaises;
begin
  CheckDllFails('kernel32.dll', 'kernel32.dll is not a');
end;

// The same library, but a different file: one program can only use one of them
procedure TCustomDllArchiveTests.SecondDllRaises;
begin
  var LCopy := SourceFolder + 'copy.dll';
  TFile.Copy(GetModuleName(GetModuleHandle(PChar(DllName))), LCopy);
  CheckDllFails(LCopy, 'already uses');
  TFile.Delete(LCopy); // works only if it was unloaded
end;

//**************************************************************************************************
// TZSTDArchiveTests
//**************************************************************************************************

function TZSTDArchiveTests.DllName: string;
begin
  Result := ZSTDDllName;
end;

function TZSTDArchiveTests.CreateCompressorWithDll(const ADllName: string): TCustomArchiveCompressor;
begin
  Result := TZSTDArchiveCompressor.Create(DEFAULT_LEVEL, ADllName);
end;

function TZSTDArchiveTests.CreateDecompressorWithDll(const ADllName: string): TCustomArchiveDecompressor;
begin
  Result := TZSTDArchiveDecompressor.Create(ADllName);
end;

function TZSTDArchiveTests.CreateCompressor(ADefaultLevel: Integer): TCustomArchiveCompressor;
begin
  Result := TZSTDArchiveCompressor.Create(ADefaultLevel);
end;

function TZSTDArchiveTests.CreateDecompressor: TCustomArchiveDecompressor;
begin
  Result := TZSTDArchiveDecompressor.Create;
end;

function TZSTDArchiveTests.MaxLevel: Integer;
begin
  Result := TZSTDCompressStream.MaxLevel;
end;

procedure TZSTDArchiveTests.ThreadCount;
begin
  var LCompressor := FCompressor as TZSTDArchiveCompressor;
  MakeFile('a.txt', TextData(3000000));

  // Too many is not an error: the archive must also work with a DLL that has no multi-threading
  for var LThreads in TArray<Integer>.Create(0, 4, MaxInt) do
  begin
    LCompressor.ThreadCount := LThreads;
    MakeArchive;
    Assert.IsTrue(FDecompressor.ExtractArchive(ArchiveName, TargetFolder), FDecompressor.LastError);
    CheckFile('a.txt', TextData(3000000));
  end;

  Assert.WillRaiseAny(
    procedure
    begin
      LCompressor.ThreadCount := -1;
    end);
end;

//**************************************************************************************************
// TLZ4ArchiveTests
//**************************************************************************************************

function TLZ4ArchiveTests.DllName: string;
begin
  Result := LZ4DllName;
end;

function TLZ4ArchiveTests.CreateCompressorWithDll(const ADllName: string): TCustomArchiveCompressor;
begin
  Result := TLZ4ArchiveCompressor.Create(DEFAULT_LEVEL, ADllName);
end;

function TLZ4ArchiveTests.CreateDecompressorWithDll(const ADllName: string): TCustomArchiveDecompressor;
begin
  Result := TLZ4ArchiveDecompressor.Create(ADllName);
end;

function TLZ4ArchiveTests.CreateCompressor(ADefaultLevel: Integer): TCustomArchiveCompressor;
begin
  Result := TLZ4ArchiveCompressor.Create(ADefaultLevel);
end;

function TLZ4ArchiveTests.CreateDecompressor: TCustomArchiveDecompressor;
begin
  Result := TLZ4ArchiveDecompressor.Create;
end;

function TLZ4ArchiveTests.MaxLevel: Integer;
begin
  Result := TLZ4CompressStream.MaxLevel;
end;

//**************************************************************************************************
// TPlainArchiveTests
//**************************************************************************************************

function TPlainArchiveTests.CreateCompressor(ADefaultLevel: Integer): TCustomArchiveCompressor;
begin
  Result := TPlainCompressor.Create(ADefaultLevel);
end;

function TPlainArchiveTests.CreateDecompressor: TCustomArchiveDecompressor;
begin
  Result := TPlainDecompressor.Create;
end;

function TPlainArchiveTests.MaxLevel: Integer;
begin
  Result := PLAIN_MAX_LEVEL;
end;

function TPlainArchiveTests.MinCut: Integer;
begin
  Result := 2 * 512; // a tar file ends with two empty blocks, and it's fine if only a part of them is missing
end;

const
  // Positions in a tar header
  NAME_FIELD = 0;
  PREFIX_FIELD = 345;
  SIZE_FIELD = 124;
  CHECKSUM_FIELD = 148;
  TYPE_FIELD = 156;

  CHECKSUM_SIZE = 8;
  BLOCK_SIZE = 512; // also the size of a header

procedure TPlainArchiveTests.AddBytes(const AContent: TBytes; const AName: string);
begin
  var LContent := TBytesStream.Create(AContent);
  try
    Assert.IsTrue(FCompressor.AddStream(LContent, AName), FCompressor.LastError);
  finally
    LContent.Free;
  end;
end;

// Writes AValue to the header at the position AHeader, and corrects its checksum
procedure TPlainArchiveTests.ChangeHeader(AArchive: TMemoryStream; AHeader, AField: Integer; const AValue: TBytes);
begin
  var LHeader := PByte(AArchive.Memory) + AHeader;
  Move(AValue[0], LHeader[AField], Length(AValue));

  FillChar(LHeader[CHECKSUM_FIELD], CHECKSUM_SIZE, ' ');
  var LSum := 0;
  for var LIndex := 0 to BLOCK_SIZE - 1 do
    Inc(LSum, LHeader[LIndex]);
  for var LIndex := 5 downto 0 do // six octal digits
  begin
    LHeader[CHECKSUM_FIELD + LIndex] := Ord('0') + (LSum and 7);
    LSum := LSum shr 3;
  end;
  LHeader[CHECKSUM_FIELD + 6] := 0;
end;

procedure TPlainArchiveTests.UnsafeNameIsRefused(const AName: string);
begin
  // The compressor refuses these names, so make an archive with a good name and change the name in it
  var LArchive := TMemoryStream.Create;
  try
    var LContent := TBytesStream.Create(TextData(10));
    try
      Assert.IsTrue(FCompressor.CreateArchive(LArchive), FCompressor.LastError);
      Assert.IsFalse(FCompressor.AddStream(LContent, AName), 'the compressor must refuse it too');
      Assert.IsTrue(FCompressor.AddStream(LContent, StringOfChar('a', AName.Length)), FCompressor.LastError);
      Assert.IsTrue(FCompressor.CloseArchive, FCompressor.LastError);
    finally
      LContent.Free;
    end;

    ChangeHeader(LArchive, 0, NAME_FIELD, TEncoding.ASCII.GetBytes(AName));

    LArchive.Position := 0;
    Assert.IsFalse(FDecompressor.ExtractArchive(LArchive, TargetFolder));
    Assert.Contains(FDecompressor.LastError, 'unsafe file name');
    Assert.AreEqual(0, Length(TDirectory.GetFiles(FFolder, '*', TSearchOption.soAllDirectories)), 'no file may be written');
  finally
    LArchive.Free;
  end;
end;

// Names that are not UTF-8 must stay different from each other: otherwise one file would overwrite the other
procedure TPlainArchiveTests.NamesInOldCharacterSet;
begin
  var LArchive := TMemoryStream.Create;
  try
    Assert.IsTrue(FCompressor.CreateArchive(LArchive), FCompressor.LastError);
    AddBytes(TextData(10), 'x.txt');
    AddBytes(TextData(20), 'y.txt');
    Assert.IsTrue(FCompressor.CloseArchive, FCompressor.LastError);

    ChangeHeader(LArchive, 0, NAME_FIELD, [$E4]);
    ChangeHeader(LArchive, 2 * BLOCK_SIZE, NAME_FIELD, [$F6]); // the first file has a header and one block of data
    ChangeHeader(LArchive, 2 * BLOCK_SIZE, PREFIX_FIELD, [$E5]); // the folder

    LArchive.Position := 0;
    Assert.IsTrue(FDecompressor.ExtractArchive(LArchive, TargetFolder), FDecompressor.LastError);
    CheckFile(#$00E4 + '.txt', TextData(10));
    CheckFile(#$00E5 + '\' + #$00F6 + '.txt', TextData(20));
  finally
    LArchive.Free;
  end;
end;

// GNU tar: the data of an extra entry of type L is the name of the next one
procedure TPlainArchiveTests.LongNameInOldCharacterSet;
begin
  for var LIsUtf8 in [False, True] do
  begin
    var LName := TEncoding.ASCII.GetBytes(StringOfChar('a', 150));
    if LIsUtf8 then
      LName := LName + [$C3, $A4, 0]
    else
      LName := LName + [$E4, 0];

    var LArchive := TMemoryStream.Create;
    try
      Assert.IsTrue(FCompressor.CreateArchive(LArchive), FCompressor.LastError);
      AddBytes(LName, 'longname');
      AddBytes(TextData(10), 'short');
      Assert.IsTrue(FCompressor.CloseArchive, FCompressor.LastError);

      ChangeHeader(LArchive, 0, TYPE_FIELD, [Ord('L')]);

      LArchive.Position := 0;
      Assert.IsTrue(FDecompressor.ExtractArchive(LArchive, TargetFolder), FDecompressor.LastError);
      CheckFile(StringOfChar('a', 150) + #$00E4, TextData(10));
      TDirectory.Delete(TargetFolder, True);
    finally
      LArchive.Free;
    end;
  end;
end;

procedure TPlainArchiveTests.DamagedHeaderFails;
var
  LEntries: TArray<TArchiveEntry>;
begin
  MakeFile('a.txt', TextData(10));
  MakeArchive;

  var LArchive := TFile.ReadAllBytes(ArchiveName);
  LArchive[0] := LArchive[0] xor 1; // the first letter of the name, only the header's checksum can notice it
  var LStream := TBytesStream.Create(LArchive);
  try
    Assert.IsFalse(FDecompressor.ListArchive(LStream, LEntries));
    Assert.AreNotEqual('', FDecompressor.LastError);
  finally
    LStream.Free;
  end;
end;

// So big that the end of the file would be past the biggest Int64
procedure TPlainArchiveTests.ImpossibleSizeFails;
var
  LEntries: TArray<TArchiveEntry>;
begin
  var LArchive := TMemoryStream.Create;
  try
    Assert.IsTrue(FCompressor.CreateArchive(LArchive), FCompressor.LastError);
    AddBytes(nil, 'a.txt');
    Assert.IsTrue(FCompressor.CloseArchive, FCompressor.LastError);

    ChangeHeader(LArchive, 0, SIZE_FIELD, [$80, 0, 0, 0, $7F, $FF, $FF, $FF, $FF, $FF, $FF, 0]);

    LArchive.Position := 0;
    Assert.IsFalse(FDecompressor.ListArchive(LArchive, LEntries));
    Assert.Contains(FDecompressor.LastError, 'damaged');
  finally
    LArchive.Free;
  end;
end;

end.
