unit ArchiveBase;

// Archives with several files, for formats that only compress one stream of data, like ZSTD and LZ4.
//
// The files are stored in the standard tar format (POSIX ustar, with pax headers when a name or size needs them),
// and the tar data is compressed. That makes normal .tar.zst and .tar.lz4 files, which other programs can open too.
//
// Both formats allow several compressed frames after each other, and every frame can have its own compression level.
// A new frame starts only when the level changes, so files with the same level are compressed together.
//
// Making and extracting archives are separate classes. The base classes here do everything that doesn't depend on the
// format, and these add the compression:
// - TZSTDArchiveCompressor and TZSTDArchiveDecompressor in unit ZSTD
// - TLZ4ArchiveCompressor and TLZ4ArchiveDecompressor in unit LZ4

interface

uses
  Windows, Classes, SysUtils, Generics.Collections;

type
  EArchiveError = class(Exception);

  // Common base of the compression streams
  TCustomCompressStream = class(TStream)
  protected
    FFinished: Boolean; // finished, failed or abandoned: Destroy must not write to the destination
  public
    procedure Finish; virtual; abstract; // Writes the end of the compressed data. Destroy does it too if this wasn't called,
                                         // but an error raised in Destroy leaks the object, so call this first.
                                         // Nothing can be written after it.
    procedure Abandon; // Cancelled or failed: Destroy writes nothing more
  end;

  TArchiveEntryKind = (aekFile, aekFolder, aekOther); // aekOther = links, devices...: listed, but never extracted

  TArchiveEntry = record
    Name: string;           // relative path, with / between the folders
    Kind: TArchiveEntryKind;
    Size: Int64;            // uncompressed
    ModifiedUtc: TDateTime;
  end;

  // Common base of TCustomArchiveCompressor and TCustomArchiveDecompressor.
  //
  // Functions that return a Boolean never raise exceptions.
  // Result: True  = everything was done.
  //         False = cancelled or failed. LastError holds the reason, or is empty if it was cancelled.
  //
  // An object can be used for several archives after each other, but only from one thread at a time.
  TCustomArchive = class abstract
  private
    FIsCancelled: TFunc<Boolean>;
    FLastError: string;
    FSkipped: TArray<string>;
    FBuffer: TBytes;
    procedure CheckCancelled;
    procedure SetLastError(E: Exception);
    procedure CopyData(ASource, ADest: TStream; ACount: Int64);
  public
    constructor Create;
    property LastError: string read FLastError; // 'ExceptionClass: message'
    // Links, devices and such, which were left out by AddFolder (since CreateArchive) or by the last ExtractArchive
    property Skipped: TArray<string> read FSkipped;
    property IsCancelled: TFunc<Boolean> read FIsCancelled write FIsCancelled; // called between 64 KB chunks
  end;

  // Makes archives: CreateArchive, any number of Add* calls, and CloseArchive.
  // - A file that can't be opened makes only that Add* call fail, and more files can still be added.
  //   AddFolder stops at the first such file.
  // - After a cancel, or an error in the middle of writing, the archive can't be used: all following calls return
  //   False, and CloseArchive deletes the file. LastError keeps the original reason.
  //
  // The constructor and RegisterLevel raise an exception when the compression level is not valid for the format.
  TCustomArchiveCompressor = class abstract(TCustomArchive)
  private type
    TFolderItem = record
      FileName: string; // '' = empty folder
      Name: string;
      Level: Integer;
    end;
  private
    FDefaultLevel: Integer;
    FLevels: TDictionary<string, Integer>;
    FDest: TStream;
    FArchiveName: string; // '' = the caller's stream
    FCompressor: TCustomCompressStream;
    FCompressorLevel: Integer;
    FNames: TDictionary<string, Boolean>;
    FBroken: Boolean; // cancelled or failed while writing: the archive can't be finished
    procedure StartArchive(ADest: TStream; const AArchiveName: string);
    procedure EndArchive(AKeep: Boolean);
    function DoWrite(const AAction: TProc): Boolean;
    procedure SelectLevel(ALevel: Integer);
    procedure WriteHeader(const AName: string; AType: AnsiChar; ASize, AUnixTime: Int64);
    procedure WritePadding(ASize: Int64);
    procedure WriteEntry(const AName: string; AType: AnsiChar; ASource: TStream; ASize, AUnixTime: Int64; ALevel: Integer);
    procedure WriteFile(const AFileName, AName: string; ALevel: Integer);
    procedure CollectFolder(const AFolder, APrefix: string; AItems: TList<TFolderItem>);
    procedure WriteFolder(const AFolder, APrefix: string);
  protected
    // Raises an exception if the format doesn't have this compression level
    procedure CheckLevel(ALevel: Integer); virtual; abstract;
    function CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream; virtual; abstract;
  public
    constructor Create(ADefaultLevel: Integer);
    destructor Destroy; override; // an archive that was not closed with CloseArchive is deleted

    // Compression level for an extension, like 'txt', '.txt' or '*.txt' (upper and lower case are the same).
    // '' = files without an extension. Extensions that aren't registered use the default level.
    procedure RegisterLevel(const AExtension: string; ALevel: Integer); overload;
    procedure RegisterLevel(const AExtensions: array of string; ALevel: Integer); overload;
    procedure UnregisterLevel(const AExtension: string);
    procedure ClearLevels;
    function LevelForFile(const AFileName: string): Integer;

    function CreateArchive(const AArchiveName: string): Boolean; overload; // overwrites an existing file
    function CreateArchive(ADest: TStream): Boolean; overload;             // the caller frees ADest after CloseArchive
    function AddFile(const AFileName: string; const ANameInArchive: string = ''): Boolean; // '' = file name without path
    // Adds from the current position of ASource to its end. AModifiedUtc: 0 = now
    function AddStream(ASource: TStream; const ANameInArchive: string; AModifiedUtc: TDateTime = 0): Boolean;
    // Adds everything inside AFolder, subfolders too. AFolderInArchive: '' = the root of the archive.
    // Files are sorted by level and extension: similar files compress better next to each other.
    function AddFolder(const AFolder: string; const AFolderInArchive: string = ''): Boolean;
    function CloseArchive: Boolean;

    property DefaultLevel: Integer read FDefaultLevel;
  end;

  // Lists and extracts archives. Works with all .tar files in the same compression format, not only those made with
  // TCustomArchiveCompressor. Compression levels don't matter here: the compressed data has what is needed.
  TCustomArchiveDecompressor = class abstract(TCustomArchive)
  private type
    TEntryHandler = reference to function(const AEntry: TArchiveEntry; AData: TStream): Boolean; // False = stop reading
  private
    function DoRead(const AAction: TProc): Boolean;
    procedure ReadArchive(ASource: TStream; const AHandler: TEntryHandler);
    procedure ReadEntries(ASource: TStream; out AEntries: TArray<TArchiveEntry>);
    procedure ReadToFolder(ASource: TStream; const AFolder: string);
    procedure ReadOneFile(ASource: TStream; const AName: string; ADest: TStream);
  protected
    // The stream must continue with the next frame when one ends, and raise an exception if the data ends inside a frame.
    // Reading its Position must work too.
    function CreateDecompressStream(ASource: TStream): TStream; virtual; abstract;
  public
    function ListArchive(const AArchiveName: string; out AEntries: TArray<TArchiveEntry>): Boolean; overload;
    function ListArchive(ASource: TStream; out AEntries: TArray<TArchiveEntry>): Boolean; overload;
    // Overwrites existing files. Fails if a name would end up outside AFolder.
    function ExtractArchive(const AArchiveName, AFolder: string): Boolean; overload;
    function ExtractArchive(ASource: TStream; const AFolder: string): Boolean; overload;
    // Extracts one file. Reads only until the file is found, so the rest of the archive is not checked.
    function ExtractFile(const AArchiveName, ANameInArchive: string; ADest: TStream): Boolean; overload;
    function ExtractFile(ASource: TStream; const ANameInArchive: string; ADest: TStream): Boolean; overload;
  end;

implementation

{$WARN SYMBOL_PLATFORM OFF} // the whole library is for Windows only

uses
  DateUtils, Generics.Defaults;

const
  CopyBufferSize = 65536;
  TarBlockSize = 512;
  MaxOctalSize = $1FFFFFFFF;        // 11 octal digits, 8 GB
  MaxExtraHeaderSize = 1024 * 1024; // long names and such; a bigger one is surely damaged

  TypeFile      = '0';
  TypeOldFile   = #0;
  TypeReserved  = '7'; // handled like a normal file, says the standard
  TypeFolder    = '5';
  TypePax       = 'x';
  TypeGlobalPax = 'g';
  TypeLongName  = 'L'; // GNU tar
  TypeLongLink  = 'K'; // GNU tar

resourcestring
  SNotOpen          = 'No archive is open for writing';
  SAlreadyOpen      = 'The previous archive is not closed yet';
  SInvalidExtension = 'Invalid file extension: %s';
  SInvalidName      = 'Invalid or unsafe file name in the archive: %s';
  SDuplicateName    = 'The archive already has this file: %s';
  SNotFound         = 'The archive does not have this file: %s';
  SFolderNotFound   = 'Folder not found: %s';
  SSourceTooShort   = 'The file got shorter while it was read, or the data ended too early';
  SNotTar           = 'The compressed data is not a tar archive, or it is damaged';
  SIncomplete       = 'The archive is incomplete: the end is missing';

type
  EArchiveCancelled = class(EAbort);

  TTarHeader = packed record
    Name: array[0..99] of AnsiChar;
    Mode: array[0..7] of AnsiChar;
    UserId: array[0..7] of AnsiChar;
    GroupId: array[0..7] of AnsiChar;
    Size: array[0..11] of AnsiChar;
    ModifiedTime: array[0..11] of AnsiChar;
    Checksum: array[0..7] of AnsiChar;
    TypeFlag: AnsiChar;
    LinkName: array[0..99] of AnsiChar;
    Magic: array[0..5] of AnsiChar;
    Version: array[0..1] of AnsiChar;
    UserName: array[0..31] of AnsiChar;
    GroupName: array[0..31] of AnsiChar;
    DevMajor: array[0..7] of AnsiChar;
    DevMinor: array[0..7] of AnsiChar;
    Prefix: array[0..154] of AnsiChar;
    Padding: array[0..11] of AnsiChar;
  end;

//**************************************************************************************************
// Time: tar uses seconds since 1970, in UTC
//**************************************************************************************************

const
  FileTimeUnixEpoch = 116444736000000000;
  FileTimePerSecond = 10000000;

function FileTimeToUnix(const AFileTime: TFileTime): Int64;
begin
  Result := (Int64(AFileTime.dwHighDateTime) shl 32 or AFileTime.dwLowDateTime - FileTimeUnixEpoch) div FileTimePerSecond;
end;

function UnixNow: Int64;
var
  FileTime: TFileTime;
begin
  GetSystemTimeAsFileTime(FileTime);
  Result := FileTimeToUnix(FileTime);
end;

// Keeps damaged times inside the range that TDateTime and Windows can handle (years 1601-9999)
function LimitUnixTime(AUnixTime: Int64): Int64;
begin
  Result := AUnixTime;
  if Result < -11644473600 then Result := -11644473600;
  if Result > 253402300799 then Result := 253402300799;
end;

//**************************************************************************************************
// Names
//**************************************************************************************************

function NormalizeName(const AName: string): string;
begin
  Result := StringReplace(AName, '\', '/', [rfReplaceAll]);
  while Copy(Result, 1, 2) = './' do
    Delete(Result, 1, 2);
  while (Result <> '') and (Result[Length(Result)] = '/') do
    SetLength(Result, Length(Result) - 1);
  if Result = '.' then
    Result := '';
end;

// Raises an exception if the name could point outside the folder it's extracted to, or to something else than a file
procedure CheckName(const AName: string);
const
  DeviceNames: array[0..5] of string = ('CON', 'PRN', 'AUX', 'NUL', 'CONIN$', 'CONOUT$');
var
  Part, Base: string;
  C: Char;
  Invalid: Boolean;
  Device: string;
begin
  Invalid := AName = '';
  for C in AName do
    if (C < ' ') or CharInSet(C, [':', '*', '?', '"', '<', '>', '|']) then
      Invalid := True;

  for Part in AName.Split(['/']) do
    begin
      // Windows ignores dots and spaces at the end, so this covers '..' and all its disguises
      if (Part = '') or CharInSet(Part[Length(Part)], ['.', ' ']) then
        begin
          Invalid := True;
          Break;
        end;
      Base := UpperCase(Trim(Part.Split(['.'])[0]));
      for Device in DeviceNames do
        if Base = Device then
          Invalid := True;
      if (Length(Base) = 4) and ((Copy(Base, 1, 3) = 'COM') or (Copy(Base, 1, 3) = 'LPT')) and
        CharInSet(Base[4], ['0'..'9', #$B9, #$B2, #$B3])
      then
        Invalid := True;
    end;

  if Invalid then
    raise EArchiveError.CreateResFmt(@SInvalidName, [AName]);
end;

function NormalizeExtension(const AExtension: string): string;
begin
  Result := AExtension;
  if Copy(Result, 1, 1) = '*' then Delete(Result, 1, 1);
  if Copy(Result, 1, 1) = '.' then Delete(Result, 1, 1);
  if Result.IndexOfAny(['.', '*', '?', '/', '\', ':']) >= 0 then // only the last extension is compared, so 'tar.gz' would never match
    raise EArchiveError.CreateResFmt(@SInvalidExtension, [AExtension]);
  Result := Result.ToLowerInvariant;
end;

//**************************************************************************************************
// Tar headers
//**************************************************************************************************

procedure SetText(var AField: array of AnsiChar; const AText: RawByteString);
var
  I: Integer;
begin
  for I := 0 to High(AField) do
    if I < Length(AText) then AField[I] := AText[I + 1]
                         else AField[I] := #0;
end;

procedure SetOctal(var AField: array of AnsiChar; AValue: Int64);
var
  I: Integer;
begin
  AField[High(AField)] := #0;
  for I := High(AField) - 1 downto 0 do
    begin
      AField[I] := AnsiChar(Ord('0') + (AValue and 7));
      AValue := AValue shr 3;
    end;
end;

function GetText(const AField: array of AnsiChar): RawByteString;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(AField) do
    begin
      if AField[I] = #0 then Break;
      Result := Result + AField[I];
    end;
end;

function GetNumber(const AField: array of AnsiChar): Int64;
var
  I: Integer;
begin
  Result := 0;
  if Ord(AField[0]) and $80 <> 0 then
    begin
      // GNU tar: big and negative numbers are binary, big-endian
      if Ord(AField[0]) and $40 <> 0 then
        Result := -1;
      for I := High(AField) - 7 to High(AField) do
        Result := (Result shl 8) or Ord(AField[I]);
    end
  else
    for I := 0 to High(AField) do
      case AField[I] of
        '0'..'7':
          Result := (Result shl 3) or (Ord(AField[I]) - Ord('0'));
        ' ', #0:
          ;
      else
        raise EArchiveError.CreateRes(@SNotTar);
      end;
end;

function GetChecksum(AHeader: TTarHeader): Integer;
var
  I: Integer;
  P: PByte;
begin
  FillChar(AHeader.Checksum, SizeOf(AHeader.Checksum), ' ');
  Result := 0;
  P := @AHeader;
  for I := 1 to SizeOf(AHeader) do
    begin
      Inc(Result, P^);
      Inc(P);
    end;
end;

function IsEmptyBlock(const AHeader: TTarHeader): Boolean;
var
  I: Integer;
  P: PByte;
begin
  P := @AHeader;
  for I := 1 to SizeOf(AHeader) do
    begin
      if P^ <> 0 then Exit(False);
      Inc(P);
    end;
  Result := True;
end;

function PaddingOf(ASize: Int64): Integer;
begin
  Result := (TarBlockSize - ASize mod TarBlockSize) mod TarBlockSize;
end;

// One pax record: "<length> <key>=<value><LF>", where the length includes its own digits
function PaxRecord(const AKey, AValue: UTF8String): UTF8String;
var
  Rest: UTF8String;
  Size: Integer;
begin
  Rest := ' ' + AKey + '=' + AValue + #10;
  Size := Length(Rest) + 1;
  while Length(IntToStr(Size)) + Length(Rest) <> Size do
    Inc(Size);
  Result := UTF8String(IntToStr(Size)) + Rest;
end;

procedure ReadPaxRecords(const AData: UTF8String; AValues: TDictionary<string, string>);
var
  Start, Space, Size, Equal: Integer;
  Item: UTF8String;
begin
  Start := 1;
  while (Start <= Length(AData)) and (AData[Start] <> #0) do
    begin
      Space := Start;
      while (Space <= Length(AData)) and (AData[Space] <> ' ') do
        Inc(Space);
      Size := StrToIntDef(string(Copy(AData, Start, Space - Start)), 0);
      if (Size <= Space - Start + 1) or (Size > Length(AData) - Start + 1) then
        raise EArchiveError.CreateRes(@SNotTar);
      Item := Copy(AData, Space + 1, Size - (Space - Start) - 2); // without the LF
      Equal := Pos(UTF8String('='), Item);
      if Equal = 0 then
        raise EArchiveError.CreateRes(@SNotTar);
      AValues.AddOrSetValue(string(Copy(Item, 1, Equal - 1)), string(Copy(Item, Equal + 1, MaxInt)));
      Inc(Start, Size);
    end;
end;

//**************************************************************************************************
// TCustomCompressStream
//**************************************************************************************************

procedure TCustomCompressStream.Abandon;
begin
  FFinished := True;
end;

//**************************************************************************************************
// TCustomArchive
//**************************************************************************************************

constructor TCustomArchive.Create;
begin
  inherited Create;
  SetLength(FBuffer, CopyBufferSize);
end;

procedure TCustomArchive.CheckCancelled;
begin
  if Assigned(FIsCancelled) and FIsCancelled() then
    raise EArchiveCancelled.Create('');
end;

procedure TCustomArchive.SetLastError(E: Exception);
begin
  if E is EArchiveCancelled then FLastError := ''
                            else FLastError := E.ClassName + ': ' + E.Message;
end;

// ADest = nil: only skips the data. Raises an exception if ASource has less than ACount bytes.
procedure TCustomArchive.CopyData(ASource, ADest: TStream; ACount: Int64);
var
  Count: Integer;
begin
  while ACount > 0 do
    begin
      CheckCancelled;
      if ACount > CopyBufferSize then Count := CopyBufferSize
                                 else Count := ACount;
      Count := ASource.Read(FBuffer[0], Count);
      if Count <= 0 then
        raise EArchiveError.CreateRes(@SSourceTooShort);
      if Assigned(ADest) then
        ADest.WriteBuffer(FBuffer[0], Count);
      Dec(ACount, Count);
    end;
end;

//**************************************************************************************************
// TCustomArchiveCompressor
//**************************************************************************************************

constructor TCustomArchiveCompressor.Create(ADefaultLevel: Integer);
begin
  inherited Create;
  CheckLevel(ADefaultLevel);
  FDefaultLevel := ADefaultLevel;
  FLevels := TDictionary<string, Integer>.Create;
  FNames := TDictionary<string, Boolean>.Create;
end;

destructor TCustomArchiveCompressor.Destroy;
begin
  EndArchive(False);
  FNames.Free;
  FLevels.Free;
  inherited Destroy;
end;

procedure TCustomArchiveCompressor.RegisterLevel(const AExtension: string; ALevel: Integer);
begin
  CheckLevel(ALevel);
  FLevels.AddOrSetValue(NormalizeExtension(AExtension), ALevel);
end;

procedure TCustomArchiveCompressor.RegisterLevel(const AExtensions: array of string; ALevel: Integer);
var
  Extension: string;
begin
  for Extension in AExtensions do
    RegisterLevel(Extension, ALevel);
end;

procedure TCustomArchiveCompressor.UnregisterLevel(const AExtension: string);
begin
  FLevels.Remove(NormalizeExtension(AExtension));
end;

procedure TCustomArchiveCompressor.ClearLevels;
begin
  FLevels.Clear;
end;

function TCustomArchiveCompressor.LevelForFile(const AFileName: string): Integer;
begin
  if not FLevels.TryGetValue(Copy(ExtractFileExt(AFileName), 2, MaxInt).ToLowerInvariant, Result) then
    Result := FDefaultLevel;
end;

procedure TCustomArchiveCompressor.StartArchive(ADest: TStream; const AArchiveName: string);
begin
  FDest := ADest;
  FArchiveName := AArchiveName;
  FBroken := False;
  FNames.Clear;
  FSkipped := nil;
end;

procedure TCustomArchiveCompressor.EndArchive(AKeep: Boolean);
var
  ArchiveName: string;
begin
  if Assigned(FCompressor) then
    FCompressor.Abandon; // does nothing if it was already finished
  FreeAndNil(FCompressor);

  ArchiveName := FArchiveName;
  FArchiveName := '';
  if ArchiveName <> '' then
    FDest.Free;
  FDest := nil;
  if (ArchiveName <> '') and not AKeep then
    SysUtils.DeleteFile(ArchiveName);
end;

function TCustomArchiveCompressor.DoWrite(const AAction: TProc): Boolean;
begin
  Result := False;
  if FBroken then Exit; // LastError still has the original reason
  FLastError := '';
  try
    if not Assigned(FDest) then
      raise EArchiveError.CreateRes(@SNotOpen);
    CheckCancelled;
    AAction();
    Result := True;
  except
    on E: Exception do
    begin
      SetLastError(E);
      if E is EArchiveCancelled then
        FBroken := True;
    end;
  end;
end;

function TCustomArchiveCompressor.CreateArchive(const AArchiveName: string): Boolean;
begin
  Result := False;
  FLastError := '';
  try
    if Assigned(FDest) then
      raise EArchiveError.CreateRes(@SAlreadyOpen);
    StartArchive(TFileStream.Create(AArchiveName, fmCreate), ExpandFileName(AArchiveName));
    Result := True;
  except
    on E: Exception do
      SetLastError(E);
  end;
end;

function TCustomArchiveCompressor.CreateArchive(ADest: TStream): Boolean;
begin
  Result := False;
  FLastError := '';
  try
    if Assigned(FDest) then
      raise EArchiveError.CreateRes(@SAlreadyOpen);
    StartArchive(ADest, '');
    Result := True;
  except
    on E: Exception do
      SetLastError(E);
  end;
end;

function TCustomArchiveCompressor.CloseArchive: Boolean;
begin
  Result := DoWrite(
    procedure
    var
      EndBlocks: array[0..2 * TarBlockSize - 1] of Byte;
    begin
      FBroken := True; // stays so if something below fails
      if not Assigned(FCompressor) then
        SelectLevel(FDefaultLevel);
      FillChar(EndBlocks, SizeOf(EndBlocks), 0);
      FCompressor.WriteBuffer(EndBlocks, SizeOf(EndBlocks));
      FCompressor.Finish;
      FBroken := False;
    end);
  EndArchive(Result);
  FBroken := False;
end;

// Ends the current frame and starts a new one, if the level changes
procedure TCustomArchiveCompressor.SelectLevel(ALevel: Integer);
begin
  if Assigned(FCompressor) and (FCompressorLevel = ALevel) then Exit;
  if Assigned(FCompressor) then
    FCompressor.Finish;
  FreeAndNil(FCompressor);
  FCompressor := CreateCompressStream(FDest, ALevel);
  FCompressorLevel := ALevel;
end;

procedure TCustomArchiveCompressor.WritePadding(ASize: Int64);
var
  Zeros: array[0..TarBlockSize - 1] of Byte;
begin
  FillChar(Zeros, SizeOf(Zeros), 0);
  if PaddingOf(ASize) > 0 then
    FCompressor.WriteBuffer(Zeros, PaddingOf(ASize));
end;

procedure TCustomArchiveCompressor.WriteHeader(const AName: string; AType: AnsiChar; ASize, AUnixTime: Int64);

  procedure WriteBlock(const ABlockName: RawByteString; ABlockType: AnsiChar; ABlockSize: Int64);
  var
    Header: TTarHeader;
    Checksum: array[0..6] of AnsiChar;
  begin
    FillChar(Header, SizeOf(Header), 0);
    SetText(Header.Name, ABlockName);
    if ABlockType = TypeFolder then SetOctal(Header.Mode, 493)  // rwxr-xr-x
                               else SetOctal(Header.Mode, 420); // rw-r--r--
    SetOctal(Header.UserId, 0);
    SetOctal(Header.GroupId, 0);
    SetOctal(Header.Size, ABlockSize);
    if (AUnixTime >= 0) and (AUnixTime <= MaxOctalSize) then SetOctal(Header.ModifiedTime, AUnixTime)
                                                        else SetOctal(Header.ModifiedTime, 0);
    Header.TypeFlag := ABlockType;
    SetText(Header.Magic, 'ustar');
    SetText(Header.Version, '00');
    SetOctal(Header.DevMajor, 0);
    SetOctal(Header.DevMinor, 0);
    SetOctal(Checksum, GetChecksum(Header));
    Move(Checksum, Header.Checksum, SizeOf(Checksum));
    Header.Checksum[7] := ' ';
    FCompressor.WriteBuffer(Header, SizeOf(Header));
  end;

var
  Name, Pax: UTF8String;
  ShortName: RawByteString;
  I: Integer;
begin
  Name := UTF8Encode(AName);
  if AType = TypeFolder then
    Name := Name + '/';

  // What doesn't fit in the old header goes to an extra pax header before it
  ShortName := Copy(Name, 1, 100);
  for I := 1 to Length(ShortName) do
    if ShortName[I] > #126 then
      ShortName[I] := '_';
  Pax := '';
  if UTF8String(ShortName) <> Name then
    Pax := Pax + PaxRecord('path', Name);
  if ASize > MaxOctalSize then
    Pax := Pax + PaxRecord('size', UTF8String(IntToStr(ASize)));
  if (AUnixTime < 0) or (AUnixTime > MaxOctalSize) then
    Pax := Pax + PaxRecord('mtime', UTF8String(IntToStr(AUnixTime)));

  if Pax <> '' then
    begin
      WriteBlock('PaxHeader', TypePax, Length(Pax));
      FCompressor.WriteBuffer(Pax[1], Length(Pax));
      WritePadding(Length(Pax));
    end;
  if ASize > MaxOctalSize then WriteBlock(ShortName, AType, 0)
                          else WriteBlock(ShortName, AType, ASize);
end;

procedure TCustomArchiveCompressor.WriteEntry(const AName: string; AType: AnsiChar; ASource: TStream; ASize, AUnixTime: Int64;
  ALevel: Integer);
var
  Name: string;
begin
  Name := NormalizeName(AName);
  CheckName(Name);
  if FNames.ContainsKey(Name.ToLowerInvariant) then
    raise EArchiveError.CreateResFmt(@SDuplicateName, [Name]);

  FBroken := True; // stays so if something below fails: the archive would have half a file in the middle
  SelectLevel(ALevel);
  WriteHeader(Name, AType, ASize, AUnixTime);
  CopyData(ASource, FCompressor, ASize);
  WritePadding(ASize);
  FNames.Add(Name.ToLowerInvariant, True);
  FBroken := False;
end;

procedure TCustomArchiveCompressor.WriteFile(const AFileName, AName: string; ALevel: Integer);
var
  Source: TFileStream;
  FileTime: TFileTime;
begin
  Source := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyWrite);
  try
    if not GetFileTime(Source.Handle, nil, nil, @FileTime) then
      RaiseLastOSError;
    WriteEntry(AName, TypeFile, Source, Source.Size, FileTimeToUnix(FileTime), ALevel);
  finally
    Source.Free;
  end;
end;

function TCustomArchiveCompressor.AddFile(const AFileName, ANameInArchive: string): Boolean;
begin
  Result := DoWrite(
    procedure
    begin
      if ANameInArchive = '' then WriteFile(AFileName, ExtractFileName(AFileName), LevelForFile(AFileName))
                             else WriteFile(AFileName, ANameInArchive, LevelForFile(ANameInArchive));
    end);
end;

function TCustomArchiveCompressor.AddStream(ASource: TStream; const ANameInArchive: string; AModifiedUtc: TDateTime): Boolean;
begin
  Result := DoWrite(
    procedure
    var
      UnixTime: Int64;
    begin
      if AModifiedUtc = 0 then UnixTime := UnixNow
                          else UnixTime := DateTimeToUnix(AModifiedUtc, True);
      WriteEntry(ANameInArchive, TypeFile, ASource, ASource.Size - ASource.Position, UnixTime, LevelForFile(ANameInArchive));
    end);
end;

procedure TCustomArchiveCompressor.CollectFolder(const AFolder, APrefix: string; AItems: TList<TFolderItem>);
const
  LinkTags: array[0..1] of DWORD = ($A000000C, $A0000003); // symbolic link, junction
var
  Search: TSearchRec;
  Item: TFolderItem;
  Code: Integer;
  Empty: Boolean;
begin
  CheckCancelled;
  Empty := True;
  Code := FindFirst(AFolder + '*', faAnyFile, Search);
  if Code = 0 then
    try
      while Code = 0 do
        begin
          if (Search.Name <> '.') and (Search.Name <> '..') then
            begin
              Empty := False;
              Item.FileName := AFolder + Search.Name;
              Item.Name := APrefix + Search.Name;
              if Search.Attr and faDirectory = 0 then
                begin
                  Item.Level := LevelForFile(Search.Name);
                  if not SameText(Item.FileName, FArchiveName) then // the archive itself can be in the same folder
                    AItems.Add(Item);
                end
              else
              // A linked folder could be a parent of this one, and never end
              if (Search.FindData.dwFileAttributes and FILE_ATTRIBUTE_REPARSE_POINT <> 0) and
                ((Search.FindData.dwReserved0 = LinkTags[0]) or (Search.FindData.dwReserved0 = LinkTags[1]))
              then
                FSkipped := FSkipped + [Item.FileName]
              else
                CollectFolder(Item.FileName + '\', Item.Name + '/', AItems);
            end;
          Code := FindNext(Search);
        end;
    finally
      FindClose(Search);
    end;
  if (Code <> ERROR_NO_MORE_FILES) and (Code <> ERROR_FILE_NOT_FOUND) then
    RaiseLastOSError(Code);

  if Empty and (APrefix <> '') then
    begin
      Item.FileName := '';
      Item.Name := APrefix;
      Item.Level := FDefaultLevel;
      AItems.Add(Item);
    end;
end;

procedure TCustomArchiveCompressor.WriteFolder(const AFolder, APrefix: string);
var
  Items: TList<TFolderItem>;
  Item: TFolderItem;
  Prefix: string;
begin
  if not DirectoryExists(AFolder) then
    raise EArchiveError.CreateResFmt(@SFolderNotFound, [AFolder]);
  Prefix := NormalizeName(APrefix);
  if Prefix <> '' then
    Prefix := Prefix + '/';

  Items := TList<TFolderItem>.Create;
  try
    CollectFolder(IncludeTrailingPathDelimiter(ExpandFileName(AFolder)), Prefix, Items);
    Items.Sort(TComparer<TFolderItem>.Construct(
      function(const ALeft, ARight: TFolderItem): Integer
      begin
        Result := TComparer<Integer>.Default.Compare(ALeft.Level, ARight.Level);
        if Result = 0 then
          Result := CompareText(ExtractFileExt(ALeft.FileName), ExtractFileExt(ARight.FileName));
        if Result = 0 then
          Result := CompareText(ALeft.Name, ARight.Name);
      end));
    for Item in Items do
      if Item.FileName <> '' then WriteFile(Item.FileName, Item.Name, Item.Level)
                             else WriteEntry(Item.Name, TypeFolder, nil, 0, UnixNow, Item.Level);
  finally
    Items.Free;
  end;
end;

function TCustomArchiveCompressor.AddFolder(const AFolder, AFolderInArchive: string): Boolean;
begin
  Result := DoWrite(
    procedure
    begin
      WriteFolder(AFolder, AFolderInArchive);
    end);
end;

//**************************************************************************************************
// TCustomArchiveDecompressor
//**************************************************************************************************

function TCustomArchiveDecompressor.DoRead(const AAction: TProc): Boolean;
begin
  Result := False;
  FLastError := '';
  try
    AAction();
    Result := True;
  except
    on E: Exception do
      SetLastError(E);
  end;
end;

// Calls AHandler for every file, folder and other entry. The handler can read AEntry.Size bytes from AData, or nothing.
procedure TCustomArchiveDecompressor.ReadArchive(ASource: TStream; const AHandler: TEntryHandler);
var
  Data: TStream;
  Header: TTarHeader;
  LongName: UTF8String;
  Pax: TDictionary<string, string>;

  function ReadHeader: Boolean;
  var
    Count, Total: Integer;
  begin
    Total := 0;
    while Total < SizeOf(Header) do
      begin
        Count := Data.Read((PByte(@Header) + Total)^, SizeOf(Header) - Total);
        if Count <= 0 then
          raise EArchiveError.CreateRes(@SIncomplete); // also between files: the end of the archive has empty blocks
        Inc(Total, Count);
      end;
    Result := not IsEmptyBlock(Header);
    if Result and (GetNumber(Header.Checksum) <> GetChecksum(Header)) then
      raise EArchiveError.CreateRes(@SNotTar);
  end;

  function ReadText(ASize: Int64): UTF8String;
  begin
    if (ASize < 0) or (ASize > MaxExtraHeaderSize) then
      raise EArchiveError.CreateRes(@SNotTar);
    SetLength(Result, ASize);
    if ASize > 0 then
      Data.ReadBuffer(Result[1], ASize);
    CopyData(Data, nil, PaddingOf(ASize));
  end;

  function GetEntry: TArchiveEntry;
  var
    Value: string;
    UnixTime: Int64;
  begin
    Result.Size := GetNumber(Header.Size);
    UnixTime := GetNumber(Header.ModifiedTime);
    if LongName <> '' then
      Result.Name := string(LongName)
    else
      begin
        Result.Name := UTF8ToString(GetText(Header.Name));
        if (GetText(Header.Magic) = 'ustar') and (Header.Prefix[0] <> #0) then // GNU tar has 'ustar ' and no prefix
          Result.Name := UTF8ToString(GetText(Header.Prefix)) + '/' + Result.Name;
      end;

    if Pax.TryGetValue('path', Value) then
      Result.Name := Value;
    if Pax.TryGetValue('size', Value) then
      Result.Size := StrToInt64(Value);
    if Pax.TryGetValue('mtime', Value) then
      UnixTime := StrToInt64Def(Value.Split(['.'])[0], 0);
    if Result.Size < 0 then
      raise EArchiveError.CreateRes(@SNotTar);
    Result.ModifiedUtc := UnixToDateTime(LimitUnixTime(UnixTime), True);

    case Header.TypeFlag of
      TypeFile, TypeOldFile, TypeReserved:
        if Result.Name.EndsWith('/') then Result.Kind := aekFolder // very old archives
                                     else Result.Kind := aekFile;
      TypeFolder:
        Result.Kind := aekFolder;
    else
      Result.Kind := aekOther;
    end;
    for Value in Pax.Keys do
      if Value.StartsWith('GNU.sparse.') then // only a part of the real file, in a special format
        Result.Kind := aekOther;
    if CharInSet(Header.TypeFlag, ['2'..'6']) then
      Result.Size := 0; // these have no data, whatever the size says
    Result.Name := NormalizeName(Result.Name);
  end;

var
  Entry: TArchiveEntry;
  EntryEnd: Int64;
begin
  Pax := nil;
  Data := CreateDecompressStream(ASource);
  try
    Pax := TDictionary<string, string>.Create;
    LongName := '';
    while ReadHeader do
      begin
        CheckCancelled;
        case Header.TypeFlag of
          TypePax:
            ReadPaxRecords(ReadText(GetNumber(Header.Size)), Pax);
          TypeLongName:
            LongName := UTF8String(PAnsiChar(ReadText(GetNumber(Header.Size)))); // ends with #0
          TypeGlobalPax, TypeLongLink:
            ReadText(GetNumber(Header.Size));
        else
          Entry := GetEntry;
          LongName := '';
          Pax.Clear;
          EntryEnd := Data.Position + Entry.Size;
          if (Entry.Name <> '') and not AHandler(Entry, Data) then Exit; // '' = the root folder itself
          CopyData(Data, nil, EntryEnd - Data.Position + PaddingOf(Entry.Size));
        end;
      end;

    // Read the rest too: checksums are at the end
    repeat
      CheckCancelled;
    until Data.Read(FBuffer[0], Length(FBuffer)) <= 0;
  finally
    Data.Free;
    Pax.Free;
  end;
end;

procedure TCustomArchiveDecompressor.ReadEntries(ASource: TStream; out AEntries: TArray<TArchiveEntry>);
var
  Entries: TList<TArchiveEntry>;
begin
  Entries := TList<TArchiveEntry>.Create;
  try
    ReadArchive(ASource,
      function(const AEntry: TArchiveEntry; AData: TStream): Boolean
      begin
        Entries.Add(AEntry);
        Result := True;
      end);
    AEntries := Entries.ToArray;
  finally
    Entries.Free;
  end;
end;

procedure TCustomArchiveDecompressor.ReadToFolder(ASource: TStream; const AFolder: string);
var
  Folder: string;
begin
  FSkipped := nil;
  Folder := IncludeTrailingPathDelimiter(ExpandFileName(AFolder));
  ForceDirectories(Folder);
  ReadArchive(ASource,
    function(const AEntry: TArchiveEntry; AData: TStream): Boolean
    var
      FileName: string;
      Dest: TFileStream;
      FileTime: TFileTime;
      Time: Int64;
      Complete: Boolean;
    begin
      Result := True;
      if AEntry.Kind = aekOther then
        begin
          FSkipped := FSkipped + [AEntry.Name];
          Exit;
        end;

      CheckName(AEntry.Name);
      FileName := Folder + StringReplace(AEntry.Name, '/', '\', [rfReplaceAll]);
      if AEntry.Kind = aekFolder then
        begin
          if not ForceDirectories(FileName) then
            RaiseLastOSError;
          Exit;
        end;

      if not ForceDirectories(ExtractFilePath(FileName)) then
        RaiseLastOSError;
      Complete := False;
      Dest := TFileStream.Create(FileName, fmCreate);
      try
        CopyData(AData, Dest, AEntry.Size);
        Time := DateTimeToUnix(AEntry.ModifiedUtc, True) * FileTimePerSecond + FileTimeUnixEpoch;
        FileTime.dwLowDateTime := DWORD(Time and $FFFFFFFF);
        FileTime.dwHighDateTime := DWORD(Time shr 32);
        SetFileTime(Dest.Handle, nil, nil, @FileTime);
        Complete := True;
      finally
        Dest.Free;
        if not Complete then
          SysUtils.DeleteFile(FileName);
      end;
    end);
end;

procedure TCustomArchiveDecompressor.ReadOneFile(ASource: TStream; const AName: string; ADest: TStream);
var
  Name: string;
  Found: Boolean;
begin
  Name := NormalizeName(AName);
  Found := False;
  ReadArchive(ASource,
    function(const AEntry: TArchiveEntry; AData: TStream): Boolean
    begin
      if (AEntry.Kind = aekFile) and AnsiSameText(AEntry.Name, Name) then
        begin
          CopyData(AData, ADest, AEntry.Size);
          Found := True;
        end;
      Result := not Found;
    end);
  if not Found then
    raise EArchiveError.CreateResFmt(@SNotFound, [AName]);
end;

function TCustomArchiveDecompressor.ListArchive(ASource: TStream; out AEntries: TArray<TArchiveEntry>): Boolean;
var
  Entries: TArray<TArchiveEntry>;
begin
  Result := DoRead(
    procedure
    begin
      ReadEntries(ASource, Entries);
    end);
  AEntries := Entries;
end;

function TCustomArchiveDecompressor.ListArchive(const AArchiveName: string; out AEntries: TArray<TArchiveEntry>): Boolean;
var
  Entries: TArray<TArchiveEntry>;
begin
  Result := DoRead(
    procedure
    var
      Source: TFileStream;
    begin
      Source := TFileStream.Create(AArchiveName, fmOpenRead or fmShareDenyWrite);
      try
        ReadEntries(Source, Entries);
      finally
        Source.Free;
      end;
    end);
  AEntries := Entries;
end;

function TCustomArchiveDecompressor.ExtractArchive(ASource: TStream; const AFolder: string): Boolean;
begin
  Result := DoRead(
    procedure
    begin
      ReadToFolder(ASource, AFolder);
    end);
end;

function TCustomArchiveDecompressor.ExtractArchive(const AArchiveName, AFolder: string): Boolean;
begin
  Result := DoRead(
    procedure
    var
      Source: TFileStream;
    begin
      Source := TFileStream.Create(AArchiveName, fmOpenRead or fmShareDenyWrite);
      try
        ReadToFolder(Source, AFolder);
      finally
        Source.Free;
      end;
    end);
end;

function TCustomArchiveDecompressor.ExtractFile(ASource: TStream; const ANameInArchive: string; ADest: TStream): Boolean;
begin
  Result := DoRead(
    procedure
    begin
      ReadOneFile(ASource, ANameInArchive, ADest);
    end);
end;

function TCustomArchiveDecompressor.ExtractFile(const AArchiveName, ANameInArchive: string; ADest: TStream): Boolean;
begin
  Result := DoRead(
    procedure
    var
      Source: TFileStream;
    begin
      Source := TFileStream.Create(AArchiveName, fmOpenRead or fmShareDenyWrite);
      try
        ReadOneFile(Source, ANameInArchive, ADest);
      finally
        Source.Free;
      end;
    end);
end;

end.
