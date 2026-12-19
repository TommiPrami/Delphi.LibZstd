unit LZSFpcTests.Archive;

// Archives with several files

{$I ../../LibZStd/CompressionPlatform.inc}
{$CODEPAGE UTF8}

interface

uses
  Classes, SysUtils, ArchiveBase, LZSFpcTests.Common;

type
  TArchiveTests = class abstract(TFormatTests)
  private
    FFolder: string;
    FSource: string; // folder with the files to compress
    FDest: string;   // folder for extracted files
    FCompressor: TCustomArchiveCompressor;
    FDecompressor: TCustomArchiveDecompressor;
    procedure NewCompressor;
    procedure MakeFile(const AName: string; const AData: TBytes);
    procedure CheckFile(const AName: string; const AData: TBytes);
    procedure MakeArchive; // of FSource
    procedure Extract;
    function ArchiveName: string;
    function NamesInArchive: string;
    function TarEntry(const AName: RawByteString; const AData: TBytes): TBytes; // in the old format before pax and UTF-8
    procedure MakeTarArchive(const AEntries: TBytes);
    procedure CheckOK(AArchive: TCustomArchive; AIsOK: Boolean); overload;
    procedure CheckArchiveError(const AExpected: string; AArchive: TCustomArchive);
    procedure CheckUnsafeName(const AName: string);
    procedure CheckDllFails(const ADllName, AExpectedError: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure FolderRoundTrip;
    procedure NamesOfManyLanguages;
    procedure LongNames;
    procedure TimeIsKept;
    procedure FilesAreSortedByLevelAndExtension;
    procedure ArchiveInStream;
    procedure ExtractOneFile;
    procedure DuplicateNameFails;
    procedure UpperAndLowerCase;
    procedure UnsafeNamesFail;
    procedure OldNames;
    procedure OldFileIsOverwritten;
    procedure MissingFileDoesNotBreakArchive;
    procedure MissingFolderFails;
    procedure CancelledArchiveIsDeleted;
    procedure CutArchiveFails;
    procedure NotAnArchiveFails;
    procedure WrongDllRaises;
    {$IFNDEF MSWINDOWS}
    procedure LinksAndDevicesAreSkipped;
    procedure UnreadableFolderFails;
    procedure NamesThatWindowsDoesNotAllow;
    {$ENDIF}
  end;

  TZSTDArchiveTests = class(TArchiveTests)
  protected
    function CreateFormat: TFormat; override;
  end;

  TLZ4ArchiveTests = class(TArchiveTests)
  protected
    function CreateFormat: TFormat; override;
  end;

implementation

uses
  {$IFNDEF MSWINDOWS}BaseUnix,{$ENDIF} DateUtils, CompressionPlatform;

// Typed constants, because then they are not converted to UTF-16 and back
const
  ARCHIVE_NAME: string = 'archive ä漢.tar';
  LOWER_NAME: string = 'ä.txt';
  UPPER_NAME: string = 'Ä.TXT';
  OTHER_NAME: string = 'Ä.txt';
  CAFE_NAME: string = 'café.txt';

procedure TArchiveTests.SetUp;
begin
  inherited SetUp;
  FFolder := CreateTestFolder;
  FSource := FFolder + 'source' + PathDelim;
  FDest := FFolder + 'dest' + PathDelim;
  ForceDirectories(FSource);
  NewCompressor;
  FDecompressor := FFormat.CreateArchiveDecompressor;
end;

procedure TArchiveTests.TearDown;
begin
  FreeAndNil(FDecompressor);
  FreeAndNil(FCompressor);
  DeleteFolder(FFolder);
  inherited TearDown;
end;

procedure TArchiveTests.NewCompressor;
begin
  FreeAndNil(FCompressor);
  FCompressor := FFormat.CreateArchiveCompressor(3);
end;

function TArchiveTests.ArchiveName: string;
begin
  Result := FFolder + ARCHIVE_NAME;
end;

procedure TArchiveTests.MakeFile(const AName: string; const AData: TBytes);
var
  LFile: TFileStream;
begin
  MakeFolder(FolderOfFile(FSource + AName));
  LFile := TFileStream.Create(FSource + AName, fmCreate);
  try
    if Length(AData) > 0 then
      LFile.WriteBuffer(AData[0], Length(AData));
  finally
    LFile.Free;
  end;
end;

procedure TArchiveTests.CheckFile(const AName: string; const AData: TBytes);
var
  LFile: TFileStream;
  LData: TBytes;
begin
  LFile := TFileStream.Create(FDest + AName, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(LData, LFile.Size);
    if Length(LData) > 0 then
      LFile.ReadBuffer(LData[0], Length(LData));
    CheckSame(AData, LData, AName);
  finally
    LFile.Free;
  end;
end;

procedure TArchiveTests.MakeArchive;
begin
  CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
  CheckOK(FCompressor, FCompressor.AddFolder(FSource));
  CheckOK(FCompressor, FCompressor.CloseArchive);
end;

procedure TArchiveTests.Extract;
begin
  CheckOK(FDecompressor, FDecompressor.ExtractArchive(ArchiveName, FDest));
end;

function TArchiveTests.NamesInArchive: string;
var
  LEntries: TArray<TArchiveEntry>;
  LEntry: TArchiveEntry;
begin
  CheckOK(FDecompressor, FDecompressor.ListArchive(ArchiveName, LEntries));
  Result := '';
  for LEntry in LEntries do
    Result := Result + LEntry.Name + ';';
end;

function TArchiveTests.TarEntry(const AName: RawByteString; const AData: TBytes): TBytes;
var
  LText: RawByteString;
  LIndex, LSum: Integer;
begin
  Result := nil;
  SetLength(Result, 512); // zeros
  if AName <> '' then
    Move(AName[1], Result[0], Length(AName));
  LText := '0000644'#0'0000000'#0'0000000'#0 + OctStr(Length(AData), 11) + #0'00000000000'#0'        0';
  Move(LText[1], Result[100], Length(LText));
  LSum := 0;
  for LIndex := 0 to 511 do
    Inc(LSum, Result[LIndex]);
  LText := OctStr(LSum, 6) + #0;
  Move(LText[1], Result[148], 7);
  Result := Concat(Result, AData);
  SetLength(Result, (Length(Result) + 511) div 512 * 512);
end;

procedure TArchiveTests.MakeTarArchive(const AEntries: TBytes);
var
  LEnd, LData: TBytes;
  LFile: TFileStream;
begin
  LEnd := nil;
  SetLength(LEnd, 1024); // zeros
  LData := Compressed(Concat(AEntries, LEnd));
  LFile := TFileStream.Create(ArchiveName, fmCreate);
  try
    LFile.WriteBuffer(LData[0], Length(LData));
  finally
    LFile.Free;
  end;
end;

procedure TArchiveTests.CheckOK(AArchive: TCustomArchive; AIsOK: Boolean);
begin
  if not AIsOK then
    Fail(AArchive.LastError);
end;

procedure TArchiveTests.CheckArchiveError(const AExpected: string; AArchive: TCustomArchive);
begin
  if Pos(AExpected, AArchive.LastError) = 0 then
    Fail(Format('"%s" expected, but the error is "%s"', [AExpected, AArchive.LastError]));
end;

procedure TArchiveTests.FolderRoundTrip;
begin
  MakeFile('text.txt', TextData(200000));
  MakeFile('noise.bin', NoiseData(150000));
  MakeFile('empty', nil);
  MakeFile('sub' + PathDelim + 'sub 2' + PathDelim + 'one.txt', TextData(1));
  ForceDirectories(FSource + 'empty folder' + PathDelim + 'inside');
  FCompressor.RegisterLevel('txt', 9);
  MakeArchive;
  Extract;
  CheckFile('text.txt', TextData(200000));
  CheckFile('noise.bin', NoiseData(150000));
  CheckFile('empty', nil);
  CheckFile('sub' + PathDelim + 'sub 2' + PathDelim + 'one.txt', TextData(1));
  AssertTrue('empty folder', DirectoryExists(FDest + 'empty folder' + PathDelim + 'inside'));
  AssertEquals(0, Length(FCompressor.Skipped));
end;

procedure TArchiveTests.NamesOfManyLanguages;
const
  NAMES: array[0..4] of string = ('ÄÖÅ äöå.txt', '漢字.txt', 'Ελληνικά.txt', '😀.txt', 'Кириллица');
var
  LName: string;
begin
  for LName in NAMES do
    MakeFile(LName, TextData(Length(LName)));
  MakeArchive;
  for LName in NAMES do
    AssertTrue(LName, Pos(LName + ';', NamesInArchive) > 0);
  Extract;
  for LName in NAMES do
    CheckFile(LName, TextData(Length(LName)));
end;

procedure TArchiveTests.LongNames;
var
  LName: string;
begin
  LName := StringOfChar('a', 60) + PathDelim + StringOfChar('b', 60) + LOWER_NAME;
  MakeFile('short', TextData(10));
  CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
  CheckOK(FCompressor, FCompressor.AddFile(FSource + 'short', LName));
  CheckOK(FCompressor, FCompressor.CloseArchive);
  Extract;
  CheckFile(LName, TextData(10));
end;

procedure TArchiveTests.TimeIsKept;
const
  TIME = Int64(1234567891);
var
  LEntries: TArray<TArchiveEntry>;
  LFile: TFileStream;
  LData: TBytesStream;
begin
  LData := TBytesStream.Create(TextData(100));
  try
    CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
    CheckOK(FCompressor, FCompressor.AddStream(LData, 'a.txt', UnixToDateTime(TIME)));
    CheckOK(FCompressor, FCompressor.CloseArchive);
  finally
    LData.Free;
  end;
  CheckOK(FDecompressor, FDecompressor.ListArchive(ArchiveName, LEntries));
  AssertEquals(1, Length(LEntries));
  AssertEquals(TIME, DateTimeToUnix(LEntries[0].ModifiedUtc));
  AssertEquals(Int64(100), LEntries[0].Size);
  Extract;

  LFile := TFileStream.Create(FDest + 'a.txt', fmOpenRead);
  try
    AssertEquals(TIME, GetModifiedTime(LFile));
  finally
    LFile.Free;
  end;

  // From the file to the archive
  NewCompressor;
  CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
  CheckOK(FCompressor, FCompressor.AddFile(FDest + 'a.txt'));
  CheckOK(FCompressor, FCompressor.CloseArchive);
  CheckOK(FDecompressor, FDecompressor.ListArchive(ArchiveName, LEntries));
  AssertEquals(TIME, DateTimeToUnix(LEntries[0].ModifiedUtc));
end;

procedure TArchiveTests.FilesAreSortedByLevelAndExtension;
begin
  MakeFile('b.txt', TextData(10));
  MakeFile('a.zip', TextData(10));
  MakeFile('c.TXT', TextData(10));
  MakeFile('d.doc', TextData(10));
  MakeFile('e.doc', TextData(10));
  FCompressor.RegisterLevel(['txt', '.Doc'], 5);
  AssertEquals(5, FCompressor.LevelForFile('x.tXt'));
  AssertEquals(3, FCompressor.LevelForFile('x'));
  MakeArchive;
  AssertEquals('a.zip;d.doc;e.doc;b.txt;c.TXT;', NamesInArchive);
end;

procedure TArchiveTests.ArchiveInStream;
var
  LArchive: TMemoryStream;
  LData: TBytesStream;
  LEntries: TArray<TArchiveEntry>;
begin
  LArchive := TMemoryStream.Create;
  LData := TBytesStream.Create(TextData(100000));
  try
    CheckOK(FCompressor, FCompressor.CreateArchive(LArchive));
    CheckOK(FCompressor, FCompressor.AddStream(LData, 'folder/data.txt'));
    CheckOK(FCompressor, FCompressor.CloseArchive);
    LArchive.Position := 0;
    CheckOK(FDecompressor, FDecompressor.ListArchive(LArchive, LEntries));
    AssertEquals('folder/data.txt', LEntries[0].Name);
    LArchive.Position := 0;
    CheckOK(FDecompressor, FDecompressor.ExtractArchive(LArchive, FDest));
    CheckFile('folder' + PathDelim + 'data.txt', TextData(100000));
  finally
    LData.Free;
    LArchive.Free;
  end;
end;

procedure TArchiveTests.ExtractOneFile;
var
  LDest: TMemoryStream;
begin
  MakeFile('one.txt', TextData(70000));
  MakeFile('sub' + PathDelim + 'two.txt', TextData(80000));
  MakeArchive;
  LDest := TMemoryStream.Create;
  try
    CheckOK(FDecompressor, FDecompressor.ExtractFile(ArchiveName, 'sub' + PathDelim + 'two.txt', LDest));
    CheckSame(TextData(80000), StreamToBytes(LDest), 'two');
    AssertFalse(FDecompressor.ExtractFile(ArchiveName, 'three.txt', LDest));
    CheckArchiveError('does not have this file', FDecompressor);
  finally
    LDest.Free;
  end;
end;

procedure TArchiveTests.DuplicateNameFails;
begin
  MakeFile(LOWER_NAME, TextData(10));
  CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
  CheckOK(FCompressor, FCompressor.AddFile(FSource + LOWER_NAME));
  AssertFalse(FCompressor.AddFile(FSource + LOWER_NAME));
  CheckArchiveError('already has this file', FCompressor);
  CheckOK(FCompressor, FCompressor.CloseArchive);
  AssertEquals(LOWER_NAME + ';', NamesInArchive);
end;

// Two different files in Linux, but the same one in Windows
procedure TArchiveTests.UpperAndLowerCase;
const
  IS_SAME_FILE = {$IFDEF MSWINDOWS}True{$ELSE}False{$ENDIF};
var
  LDest: TMemoryStream;
begin
  MakeFile(LOWER_NAME, TextData(10));
  CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
  CheckOK(FCompressor, FCompressor.AddFile(FSource + LOWER_NAME));
  AssertEquals(not IS_SAME_FILE, FCompressor.AddFile(FSource + LOWER_NAME, UPPER_NAME));
  CheckOK(FCompressor, FCompressor.CloseArchive);
  LDest := TMemoryStream.Create;
  try
    CheckOK(FDecompressor, FDecompressor.ExtractFile(ArchiveName, LOWER_NAME, LDest));
    AssertEquals(IS_SAME_FILE, FDecompressor.ExtractFile(ArchiveName, OTHER_NAME, LDest));
  finally
    LDest.Free;
  end;
end;

procedure TArchiveTests.CheckUnsafeName(const AName: string);
begin
  AssertFalse(AName, FCompressor.AddFile(FSource + 'file', AName));
  CheckArchiveError('Invalid or unsafe', FCompressor);

  MakeTarArchive(TarEntry(EncodeFileName(AName), TextData(10)));
  AssertFalse(AName, FDecompressor.ExtractArchive(ArchiveName, FDest));
  CheckArchiveError('Invalid or unsafe', FDecompressor);
  AssertFalse(AName, FileExists(FFolder + 'out.txt'));
end;

procedure TArchiveTests.UnsafeNamesFail;
const
  NAMES: array[0..5] of string = ('../out.txt', 'a/../../out.txt', '/out.txt', 'a//out.txt', './../out.txt', '..');
  {$IFDEF MSWINDOWS}
  WINDOWS_NAMES: array[0..8] of string =
    ('..\out.txt', 'C:\out.txt', 'C:out.txt', 'con', 'a/NUL.txt', 'com1', 'COM¹.txt', 'dot.', 'what?');
  {$ENDIF}
var
  LName: string;
begin
  MakeFile('file', TextData(10));
  CheckOK(FCompressor, FCompressor.CreateArchive(FFolder + 'other'));
  for LName in NAMES do
    CheckUnsafeName(LName);
  {$IFDEF MSWINDOWS}
  for LName in WINDOWS_NAMES do
    CheckUnsafeName(LName);
  {$ENDIF}
end;

// Names before UTF-8: every byte is one character
procedure TArchiveTests.OldNames;
const
  OLD_NAME: array[0..7] of Byte = (Ord('c'), Ord('a'), Ord('f'), $E9, Ord('.'), Ord('t'), Ord('x'), Ord('t'));
var
  LName: RawByteString;
begin
  SetString(LName, PAnsiChar(@OLD_NAME[0]), Length(OLD_NAME));
  MakeTarArchive(Concat(TarEntry(LName, TextData(600)), TarEntry('folder/', nil), TarEntry('folder/a.txt', TextData(3))));
  AssertEquals(CAFE_NAME + ';folder;folder/a.txt;', NamesInArchive);
  Extract;
  CheckFile(CAFE_NAME, TextData(600));
  CheckFile('folder' + PathDelim + 'a.txt', TextData(3));
end;

procedure TArchiveTests.OldFileIsOverwritten;
begin
  MakeFile('a.txt', TextData(10));
  MakeArchive;
  Extract;
  MakeFile('a.txt', TextData(5));
  MakeArchive; // the same object can make many archives
  Extract;
  CheckFile('a.txt', TextData(5));
end;

procedure TArchiveTests.MissingFileDoesNotBreakArchive;
begin
  MakeFile('a.txt', TextData(10));
  CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
  AssertFalse(FCompressor.AddFile(FSource + 'missing.txt'));
  AssertTrue('error', FCompressor.LastError <> '');
  CheckOK(FCompressor, FCompressor.AddFile(FSource + 'a.txt'));
  CheckOK(FCompressor, FCompressor.CloseArchive);
  AssertEquals('a.txt;', NamesInArchive);
end;

procedure TArchiveTests.MissingFolderFails;
begin
  AssertFalse(FCompressor.AddFolder(FSource));
  CheckArchiveError('No archive is open', FCompressor);
  CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
  AssertFalse(FCompressor.AddFolder(FFolder + 'missing'));
  CheckArchiveError('Folder not found', FCompressor);
end;

procedure TArchiveTests.CancelledArchiveIsDeleted;
var
  LCanceller: TCanceller;
begin
  MakeFile('a.bin', NoiseData(1000000));
  LCanceller := TCanceller.Create(5);
  try
    FCompressor.IsCancelled := LCanceller.IsCancelled;
    CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
    AssertFalse(FCompressor.AddFolder(FSource));
    AssertEquals('', FCompressor.LastError);
    AssertFalse(FCompressor.CloseArchive);
    AssertFalse(FileExists(ArchiveName));
  finally
    LCanceller.Free;
  end;
end;

procedure TArchiveTests.CutArchiveFails;
var
  LFile: TFileStream;
  LEntries: TArray<TArchiveEntry>;
begin
  MakeFile('a.bin', NoiseData(100000));
  MakeArchive;
  LFile := TFileStream.Create(ArchiveName, fmOpenReadWrite);
  try
    LFile.Size := LFile.Size - 1;
  finally
    LFile.Free;
  end;
  AssertFalse(FDecompressor.ListArchive(ArchiveName, LEntries));
  CheckArchiveError('incomplete', FDecompressor);
  AssertEquals(0, Length(LEntries));
end;

procedure TArchiveTests.NotAnArchiveFails;
var
  LStream: TBytesStream;
begin
  LStream := TBytesStream.Create(Compressed(TextData(5000))); // compressed, but there is no tar inside
  try
    AssertFalse(FDecompressor.ExtractArchive(LStream, FDest));
    CheckArchiveError('not a tar archive', FDecompressor);
  finally
    LStream.Free;
  end;
end;

procedure TArchiveTests.CheckDllFails(const ADllName, AExpectedError: string);
var
  LError: string;
begin
  LError := '';
  try
    FFormat.CreateArchiveDecompressor(ADllName).Free;
  except
    on E: Exception do
      LError := E.Message;
  end;
  AssertTrue(LError, Pos(AExpectedError, LError) > 0);
end;

procedure TArchiveTests.WrongDllRaises;
begin
  CheckDllFails(FFolder + 'missing.dll', 'Could not load ' + FFolder + 'missing.dll');
  CheckDllFails({$IFDEF MSWINDOWS}'kernel32.dll'{$ELSE}'libc.so.6'{$ENDIF}, 'is not a');
end;

{$IFNDEF MSWINDOWS}

procedure TArchiveTests.LinksAndDevicesAreSkipped;
var
  LSkipped, LName: string;
begin
  MakeFile('folder/a.txt', TextData(10));
  AssertEquals(0, fpSymlink('folder', PAnsiChar(FSource + 'link to folder')));
  AssertEquals(0, fpSymlink('..', PAnsiChar(FSource + 'folder/link to parent')));
  AssertEquals(0, fpSymlink('missing', PAnsiChar(FSource + 'broken link')));
  AssertEquals(0, fpSymlink('folder/a.txt', PAnsiChar(FSource + 'link to file')));
  AssertEquals(0, fpMkfifo(FSource + 'pipe', &600));
  MakeArchive;
  AssertTrue(NamesInArchive, NamesInArchive = 'link to file;folder/a.txt;'); // the link is followed
  LSkipped := '';
  for LName in FCompressor.Skipped do
    LSkipped := LSkipped + ExtractFileName(LName) + ';';
  AssertEquals(LSkipped, 4, Length(FCompressor.Skipped));
end;

procedure TArchiveTests.UnreadableFolderFails;
begin
  if fpGetEUid = 0 then
    Exit; // root can read everything
  MakeFile('folder/a.txt', TextData(10));
  AssertEquals(0, fpChmod(FSource + 'folder', 0));
  try
    CheckOK(FCompressor, FCompressor.CreateArchive(ArchiveName));
    AssertFalse(FCompressor.AddFolder(FSource));
    CheckArchiveError('EOSError', FCompressor);
  finally
    fpChmod(FSource + 'folder', &700);
  end;
end;

procedure TArchiveTests.NamesThatWindowsDoesNotAllow;
const
  NAMES: array[0..6] of string =
    ('a:b?.txt', 'con', 'back\slash', 'dot.', ' "quoted" ', 'x\y/z.txt', '..\up/a.txt');
var
  LName: string;
begin
  for LName in NAMES do
    MakeFile(LName, TextData(Length(LName)));
  MakeArchive;
  Extract;
  for LName in NAMES do
    CheckFile(LName, TextData(Length(LName)));
  AssertFalse(DirectoryExists(FDest + 'x')); // \ is a normal letter, so there is no such folder
  AssertFalse(DirectoryExists(FFolder + 'up'));
end;

{$ENDIF}

function TZSTDArchiveTests.CreateFormat: TFormat;
begin
  Result := CreateZSTDFormat;
end;

function TLZ4ArchiveTests.CreateFormat: TFormat;
begin
  Result := CreateLZ4Format;
end;

end.
