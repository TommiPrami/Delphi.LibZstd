unit LZSFpcTests.Common;

// What all the tests need: the libraries, test data and the base class of the tests.
// Every test is written once, and run for both formats.

{$I ../../LibZStd/CompressionPlatform.inc}
{$CODEPAGE UTF8}

interface

uses
  Classes, SysUtils, fpcunit, CompressionPlatform, ArchiveBase;

const
  ALIGNMENT = 16;

type
  // The same functions of ZSTD.pas and LZ4.pas
  TFormat = class abstract
  public
    function CompressStream(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; virtual; abstract;
    function DecompressStream(ASource, ADest: TStream; ACount: Int64 = 0;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; virtual; abstract;
    function CompressWithWorkers(ASource, ADest: TStream; AWorkers: Integer): Boolean; virtual; abstract;
    function Compress(ASource: Pointer; ASize: NativeInt; ADest: TStream; ALevel: Integer;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; virtual; abstract;
    function Compress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes; ALevel: Integer;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; virtual; abstract;
    function Compress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt; out ADestSize: NativeInt;
      ALevel: Integer; const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; virtual; abstract;
    function Decompress(ASource: Pointer; ASize: NativeInt; ADest: TStream;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; virtual; abstract;
    function Decompress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; virtual; abstract;
    function Decompress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt; out ADestSize: NativeInt;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; virtual; abstract;
    function MaxCompressedSize(ASize: NativeInt): NativeInt; virtual; abstract;
    function LastError: string; virtual; abstract;
    function MaxLevel: Integer; virtual; abstract;
    function MaxWorkers: Integer; virtual; abstract;
    function CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream; virtual; abstract;
    function CreateDecompressStream(ASource: TStream): TStream; virtual; abstract;
    function CreateArchiveCompressor(ALevel: Integer; const ADllName: string = ''): TCustomArchiveCompressor; virtual; abstract;
    function CreateArchiveDecompressor(const ADllName: string = ''): TCustomArchiveDecompressor; virtual; abstract;
    function DelphiData: TBytes; virtual; abstract; // TextData(300), compressed with the Delphi version
  end;

  TFormatTests = class abstract(TTestCase)
  protected
    FFormat: TFormat;
    procedure SetUp; override;
    procedure TearDown; override;
    function CreateFormat: TFormat; virtual; abstract;
    function Compressed(const AData: TBytes; ALevel: Integer = 3): TBytes;
    procedure CheckOK(AIsOK: Boolean); // the message is LastError
    procedure CheckSame(const AExpected, AActual: TBytes; const AMessage: string);
    procedure CheckError(const AExpected, AMessage: string); // LastError must contain AExpected
  end;

  // Returns True for the call number ACall. Use its method IsCancelled.
  TCanceller = class
  private
    FCalls: Integer;
    FCancelAt: Integer;
  public
    constructor Create(ACancelAt: Integer);
    function IsCancelled: Boolean;
    property Calls: Integer read FCalls;
  end;

  // Memory at any offset from an address that is divisible by 16. Reading or writing after the end is an access violation.
  TGuardedBlock = class
  private
    FMemory: PByte;
    FMemorySize: NativeInt; // without the page that can't be used
    FData: PByte;
    FSize: NativeInt;
  public
    constructor Create(ASize: NativeInt; AOffset: Integer);
    constructor CreateReadOnly(const AData: TBytes; AOffset: Integer);
    destructor Destroy; override;
    function IsIntact: Boolean; // False = something was written outside the block
    function ToBytes(ASize: NativeInt): TBytes;
    property Data: PByte read FData;
    property Size: NativeInt read FSize;
  end;

// Raises an exception if zstd can't be used. LZ4 is optional: without it its tests are left out.
procedure LoadLibraries(out AHasLZ4: Boolean);

function CreateZSTDFormat: TFormat;
function CreateLZ4Format: TFormat;

// The same data as in the Delphi tests. Text compresses well, noise doesn't compress at all.
function TextData(ASize: Integer): TBytes;
function NoiseData(ASize: Integer): TBytes;

function StreamToBytes(AStream: TMemoryStream): TBytes;
function HexToBytes(const AText: string): TBytes;

// An empty folder for the files of one test. The name has letters of many languages. Ends with a path delimiter.
function CreateTestFolder: string;
procedure DeleteFolder(const AFolder: string); // ends with a path delimiter too

implementation

uses
  {$IFDEF MSWINDOWS}Windows{$ELSE}BaseUnix{$ENDIF}, Generics.Collections, ZSTDLib, ZSTD, LZ4Lib, LZ4;

const
  GUARD_PAGE_SIZE = 4096;
  GUARD = $A5;

type
  TZSTDFormat = class(TFormat)
  public
    function CompressStream(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; override;
    function DecompressStream(ASource, ADest: TStream; ACount: Int64 = 0;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; override;
    function CompressWithWorkers(ASource, ADest: TStream; AWorkers: Integer): Boolean; override;
    function Compress(ASource: Pointer; ASize: NativeInt; ADest: TStream; ALevel: Integer;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Compress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes; ALevel: Integer;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Compress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt; out ADestSize: NativeInt;
      ALevel: Integer; const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Decompress(ASource: Pointer; ASize: NativeInt; ADest: TStream;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Decompress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Decompress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt; out ADestSize: NativeInt;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function MaxCompressedSize(ASize: NativeInt): NativeInt; override;
    function LastError: string; override;
    function MaxLevel: Integer; override;
    function MaxWorkers: Integer; override;
    function CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream; override;
    function CreateDecompressStream(ASource: TStream): TStream; override;
    function CreateArchiveCompressor(ALevel: Integer; const ADllName: string = ''): TCustomArchiveCompressor; override;
    function CreateArchiveDecompressor(const ADllName: string = ''): TCustomArchiveDecompressor; override;
    function DelphiData: TBytes; override;
  end;

  TLZ4Format = class(TFormat)
  public
    function CompressStream(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; override;
    function DecompressStream(ASource, ADest: TStream; ACount: Int64 = 0;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; override;
    function CompressWithWorkers(ASource, ADest: TStream; AWorkers: Integer): Boolean; override;
    function Compress(ASource: Pointer; ASize: NativeInt; ADest: TStream; ALevel: Integer;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Compress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes; ALevel: Integer;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Compress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt; out ADestSize: NativeInt;
      ALevel: Integer; const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Decompress(ASource: Pointer; ASize: NativeInt; ADest: TStream;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Decompress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function Decompress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt; out ADestSize: NativeInt;
      const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload; override;
    function MaxCompressedSize(ASize: NativeInt): NativeInt; override;
    function LastError: string; override;
    function MaxLevel: Integer; override;
    function MaxWorkers: Integer; override;
    function CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream; override;
    function CreateDecompressStream(ASource: TStream): TStream; override;
    function CreateArchiveCompressor(ALevel: Integer; const ADllName: string = ''): TCustomArchiveCompressor; override;
    function CreateArchiveDecompressor(const ADllName: string = ''): TCustomArchiveDecompressor; override;
    function DelphiData: TBytes; override;
  end;

procedure LoadLibraries(out AHasLZ4: Boolean);
begin
  ZSTDLoadDll('');
  Writeln('ZSTD: ', ZSTD_versionString, ', ', ZSTDDllName);
  try
    LZ4LoadDll('');
    AHasLZ4 := True;
    Writeln('LZ4:  ', LZ4_versionString, ', ', LZ4DllName);
  except
    on E: Exception do
    begin
      AHasLZ4 := False;
      Writeln('LZ4:  NOT TESTED. ', E.Message);
    end;
  end;
  Writeln;
end;

function CreateZSTDFormat: TFormat;
begin
  Result := TZSTDFormat.Create;
end;

function CreateLZ4Format: TFormat;
begin
  Result := TLZ4Format.Create;
end;

//**************************************************************************************************
// Data
//**************************************************************************************************

function TextData(ASize: Integer): TBytes;
var
  LText, LLine: RawByteString;
  LCount, LNumber: Integer;
begin
  Result := nil;
  SetLength(LText, ASize);
  LCount := 0;
  LNumber := 0;
  while LCount < ASize do
  begin
    Inc(LNumber);
    LLine := 'Line ' + IntToStr(LNumber) + ': the square of it is ' + IntToStr(Int64(LNumber) * LNumber) + #13#10;
    if Length(LLine) > ASize - LCount then
      SetLength(LLine, ASize - LCount);
    Move(LLine[1], LText[LCount + 1], Length(LLine));
    Inc(LCount, Length(LLine));
  end;
  SetLength(Result, ASize);
  if ASize > 0 then
    Move(LText[1], Result[0], ASize);
end;

function NoiseData(ASize: Integer): TBytes;
var
  LIndex: Integer;
  LValue: Cardinal;
begin
  Result := nil;
  SetLength(Result, ASize);
  LValue := 12345;
  for LIndex := 0 to ASize - 1 do
  begin
    LValue := Cardinal((QWord(LValue) * 1103515245 + 12345) and $7FFFFFFF);
    Result[LIndex] := Byte(LValue shr 16);
  end;
end;

function StreamToBytes(AStream: TMemoryStream): TBytes;
begin
  Result := nil;
  SetLength(Result, AStream.Size);
  if AStream.Size > 0 then
    Move(AStream.Memory^, Result[0], AStream.Size);
end;

function HexToBytes(const AText: string): TBytes;
var
  LIndex: Integer;
begin
  Result := nil;
  SetLength(Result, Length(AText) div 2);
  for LIndex := 0 to High(Result) do
    Result[LIndex] := StrToInt('$' + Copy(AText, 2 * LIndex + 1, 2));
end;

function CreateTestFolder: string;
const
  FOLDER_NAME: string = 'LibZstdTests Ääkköset 漢字 %d %d';
var
  LNumber: Integer;
begin
  LNumber := 0;
  repeat
    Inc(LNumber);
    Result := IncludeTrailingPathDelimiter(GetTempDir) + Format(FOLDER_NAME, [GetProcessID, LNumber]);
  until not DirectoryExists(Result);
  if not ForceDirectories(Result) then
    RaiseLastOSError;
  Result := IncludeTrailingPathDelimiter(Result);
end;

procedure DeleteFolder(const AFolder: string);
var
  LItems: TList<TFolderItem>;
  LItem: TFolderItem;
begin
  LItems := TList<TFolderItem>.Create;
  try
    ListFolder(AFolder, LItems);
    for LItem in LItems do
      if LItem.Kind = fikFolder then
        DeleteFolder(AFolder + LItem.Name + PathDelim)
      else
      if not SysUtils.DeleteFile(AFolder + LItem.Name) then
        RemoveDir(AFolder + LItem.Name); // a linked folder in Windows
  finally
    LItems.Free;
  end;
  if not RemoveDir(AFolder) then
    raise Exception.CreateFmt('Could not delete the folder %s', [AFolder]);
end;

//**************************************************************************************************
// TFormatTests
//**************************************************************************************************

procedure TFormatTests.SetUp;
begin
  FFormat := CreateFormat;
end;

procedure TFormatTests.TearDown;
begin
  FreeAndNil(FFormat);
end;

function TFormatTests.Compressed(const AData: TBytes; ALevel: Integer): TBytes;
begin
  Result := nil;
  CheckOK(FFormat.Compress(Pointer(AData), Length(AData), Result, ALevel));
end;

procedure TFormatTests.CheckOK(AIsOK: Boolean);
begin
  if not AIsOK then
    Fail(FFormat.LastError);
end;

procedure TFormatTests.CheckSame(const AExpected, AActual: TBytes; const AMessage: string);
begin
  AssertEquals(AMessage + ': size', Length(AExpected), Length(AActual));
  if (Length(AExpected) > 0) and (CompareByte(AExpected[0], AActual[0], Length(AExpected)) <> 0) then
    Fail(AMessage + ': different data');
end;

procedure TFormatTests.CheckError(const AExpected, AMessage: string);
begin
  if Pos(AExpected, FFormat.LastError) = 0 then
    Fail(Format('%s: "%s" expected, but the error is "%s"', [AMessage, AExpected, FFormat.LastError]));
end;

//**************************************************************************************************
// TCanceller
//**************************************************************************************************

constructor TCanceller.Create(ACancelAt: Integer);
begin
  inherited Create;
  FCancelAt := ACancelAt;
end;

function TCanceller.IsCancelled: Boolean;
begin
  Inc(FCalls);
  Result := FCalls = FCancelAt;
end;

//**************************************************************************************************
// TGuardedBlock
//**************************************************************************************************

constructor TGuardedBlock.Create(ASize: NativeInt; AOffset: Integer);
var
  LIsOK: Boolean;
{$IFDEF MSWINDOWS}
  LOldProtect: DWORD;
{$ENDIF}
begin
  inherited Create;
  // The end of the block is as near the forbidden page as the offset allows: at most 15 bytes from it
  FMemorySize := (ASize + 2 * ALIGNMENT + GUARD_PAGE_SIZE - 1) div GUARD_PAGE_SIZE * GUARD_PAGE_SIZE;
{$IFDEF MSWINDOWS}
  FMemory := VirtualAlloc(nil, FMemorySize + GUARD_PAGE_SIZE, MEM_COMMIT or MEM_RESERVE, PAGE_READWRITE);
  LIsOK := Assigned(FMemory) and VirtualProtect(FMemory + FMemorySize, GUARD_PAGE_SIZE, PAGE_NOACCESS, @LOldProtect);
{$ELSE}
  FMemory := fpmmap(nil, FMemorySize + GUARD_PAGE_SIZE, PROT_READ or PROT_WRITE, MAP_PRIVATE or MAP_ANONYMOUS, -1, 0);
  LIsOK := (FMemory <> MAP_FAILED) and (fpmprotect(FMemory + FMemorySize, GUARD_PAGE_SIZE, PROT_NONE) = 0);
{$ENDIF}
  if not LIsOK then
    RaiseLastOSError;
  FillChar(FMemory^, FMemorySize, GUARD);

  FSize := ASize;
  FData := FMemory + (FMemorySize - ASize - AOffset) div ALIGNMENT * ALIGNMENT + AOffset;
end;

constructor TGuardedBlock.CreateReadOnly(const AData: TBytes; AOffset: Integer);
var
  LIsOK: Boolean;
{$IFDEF MSWINDOWS}
  LOldProtect: DWORD;
{$ENDIF}
begin
  Create(Length(AData), AOffset);
  if Length(AData) > 0 then
    Move(AData[0], FData^, Length(AData));
{$IFDEF MSWINDOWS}
  LIsOK := VirtualProtect(FMemory, FMemorySize, PAGE_READONLY, @LOldProtect);
{$ELSE}
  LIsOK := fpmprotect(FMemory, FMemorySize, PROT_READ) = 0;
{$ENDIF}
  if not LIsOK then
    RaiseLastOSError;
end;

destructor TGuardedBlock.Destroy;
begin
{$IFDEF MSWINDOWS}
  VirtualFree(FMemory, 0, MEM_RELEASE);
{$ELSE}
  fpmunmap(FMemory, FMemorySize + GUARD_PAGE_SIZE);
{$ENDIF}
  inherited Destroy;
end;

function TGuardedBlock.IsIntact: Boolean;
var
  LByte: PByte;
begin
  Result := False;
  LByte := FMemory;
  while LByte < FData do
  begin
    if LByte^ <> GUARD then
      Exit;
    Inc(LByte);
  end;
  LByte := FData + FSize;
  while LByte < FMemory + FMemorySize do
  begin
    if LByte^ <> GUARD then
      Exit;
    Inc(LByte);
  end;
  Result := True;
end;

function TGuardedBlock.ToBytes(ASize: NativeInt): TBytes;
begin
  Result := nil;
  SetLength(Result, ASize);
  if ASize > 0 then
    Move(FData^, Result[0], ASize);
end;

//**************************************************************************************************
// TZSTDFormat
//**************************************************************************************************

function TZSTDFormat.CompressStream(ASource, ADest: TStream; ALevel: Integer; ACount: Int64;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := ZSTDCompressStream(ASource, ADest, ALevel, 0, ACount, AIsCancelled);
end;

function TZSTDFormat.DecompressStream(ASource, ADest: TStream; ACount: Int64; const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := ZSTDDecompressStream(ASource, ADest, ACount, AIsCancelled);
end;

function TZSTDFormat.CompressWithWorkers(ASource, ADest: TStream; AWorkers: Integer): Boolean;
begin
  Result := ZSTDCompressStream(ASource, ADest, 3, AWorkers);
end;

function TZSTDFormat.Compress(ASource: Pointer; ASize: NativeInt; ADest: TStream; ALevel: Integer;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := ZSTDCompressMemory(ASource, ASize, ADest, ALevel, 0, AIsCancelled);
end;

function TZSTDFormat.Compress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes; ALevel: Integer;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := ZSTDCompressMemory(ASource, ASize, ADest, ALevel, 0, AIsCancelled);
end;

function TZSTDFormat.Compress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt;
  out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := ZSTDCompressMemory(ASource, ASize, ADest, ACapacity, ADestSize, ALevel, 0, AIsCancelled);
end;

function TZSTDFormat.Decompress(ASource: Pointer; ASize: NativeInt; ADest: TStream;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := ZSTDDecompressMemory(ASource, ASize, ADest, AIsCancelled);
end;

function TZSTDFormat.Decompress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := ZSTDDecompressMemory(ASource, ASize, ADest, AIsCancelled);
end;

function TZSTDFormat.Decompress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt;
  out ADestSize: NativeInt; const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := ZSTDDecompressMemory(ASource, ASize, ADest, ACapacity, ADestSize, AIsCancelled);
end;

function TZSTDFormat.MaxCompressedSize(ASize: NativeInt): NativeInt;
begin
  Result := ZSTDMaxCompressedSize(ASize);
end;

function TZSTDFormat.LastError: string;
begin
  Result := ZSTDLastError;
end;

function TZSTDFormat.MaxLevel: Integer;
begin
  Result := TZSTDCompressStream.MaxLevel;
end;

function TZSTDFormat.MaxWorkers: Integer;
var
  LOptions: TZSTDCompressOptions;
begin
  LOptions.Init;
  Result := LOptions.WorkersMax;
end;

function TZSTDFormat.CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream;
begin
  Result := TZSTDCompressStream.Create(ADest, ALevel);
end;

function TZSTDFormat.CreateDecompressStream(ASource: TStream): TStream;
begin
  Result := TZSTDDecompressStream.Create(ASource);
end;

function TZSTDFormat.CreateArchiveCompressor(ALevel: Integer; const ADllName: string): TCustomArchiveCompressor;
begin
  Result := TZSTDArchiveCompressor.Create(ALevel, ADllName);
end;

function TZSTDFormat.CreateArchiveDecompressor(const ADllName: string): TCustomArchiveDecompressor;
begin
  Result := TZSTDArchiveDecompressor.Create(ADllName);
end;

function TZSTDFormat.DelphiData: TBytes;
begin
  Result := HexToBytes(
    '28B52FFD602C00350300F4034C696E6520313A2074686520737175617265206F6620697420697320310D0A32343339343136' +
    '35323536333637343938363439383131303A2074686520737111002043A018C81A50026408140359034A0C9521281686AC01' +
    '25203BA018C804E85D5CCA09');
end;

//**************************************************************************************************
// TLZ4Format
//**************************************************************************************************

function TLZ4Format.CompressStream(ASource, ADest: TStream; ALevel: Integer; ACount: Int64;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := LZ4CompressStream(ASource, ADest, ALevel, ACount, AIsCancelled);
end;

function TLZ4Format.DecompressStream(ASource, ADest: TStream; ACount: Int64; const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := LZ4DecompressStream(ASource, ADest, ACount, AIsCancelled);
end;

function TLZ4Format.CompressWithWorkers(ASource, ADest: TStream; AWorkers: Integer): Boolean;
var
  LOptions: TLZ4CompressOptions;
begin
  LOptions.Init;
  LOptions.Workers := AWorkers;
  Result := LZ4CompressStream(ASource, ADest, LOptions);
end;

function TLZ4Format.Compress(ASource: Pointer; ASize: NativeInt; ADest: TStream; ALevel: Integer;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := LZ4CompressMemory(ASource, ASize, ADest, ALevel, AIsCancelled);
end;

function TLZ4Format.Compress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes; ALevel: Integer;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := LZ4CompressMemory(ASource, ASize, ADest, ALevel, AIsCancelled);
end;

function TLZ4Format.Compress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt;
  out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := LZ4CompressMemory(ASource, ASize, ADest, ACapacity, ADestSize, ALevel, AIsCancelled);
end;

function TLZ4Format.Decompress(ASource: Pointer; ASize: NativeInt; ADest: TStream;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := LZ4DecompressMemory(ASource, ASize, ADest, AIsCancelled);
end;

function TLZ4Format.Decompress(ASource: Pointer; ASize: NativeInt; var ADest: TBytes;
  const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := LZ4DecompressMemory(ASource, ASize, ADest, AIsCancelled);
end;

function TLZ4Format.Decompress(ASource: Pointer; ASize: NativeInt; ADest: Pointer; ACapacity: NativeInt;
  out ADestSize: NativeInt; const AIsCancelled: TIsCancelledFunc): Boolean;
begin
  Result := LZ4DecompressMemory(ASource, ASize, ADest, ACapacity, ADestSize, AIsCancelled);
end;

function TLZ4Format.MaxCompressedSize(ASize: NativeInt): NativeInt;
begin
  Result := LZ4MaxCompressedSize(ASize);
end;

function TLZ4Format.LastError: string;
begin
  Result := LZ4LastError;
end;

function TLZ4Format.MaxLevel: Integer;
begin
  Result := TLZ4CompressStream.MaxLevel;
end;

function TLZ4Format.MaxWorkers: Integer;
var
  LOptions: TLZ4CompressOptions;
begin
  LOptions.Init;
  Result := LOptions.WorkersMax;
end;

function TLZ4Format.CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream;
begin
  Result := TLZ4CompressStream.Create(ADest, ALevel);
end;

function TLZ4Format.CreateDecompressStream(ASource: TStream): TStream;
begin
  Result := TLZ4DecompressStream.Create(ASource);
end;

function TLZ4Format.CreateArchiveCompressor(ALevel: Integer; const ADllName: string): TCustomArchiveCompressor;
begin
  Result := TLZ4ArchiveCompressor.Create(ALevel, ADllName);
end;

function TLZ4Format.CreateArchiveDecompressor(const ADllName: string): TCustomArchiveDecompressor;
begin
  Result := TLZ4ArchiveDecompressor.Create(ADllName);
end;

function TLZ4Format.DelphiData: TBytes;
begin
  Result := HexToBytes(
    '04224D185C402C01000000000000E077000000F1104C696E6520313A2074686520737175617265206F662069742069732031' +
    '0D0A1F001F321F000313341F001F331F000313391F001F345D0004133620001F3520000323323520001F3620000314334000' +
    '1F37200003143480001F382000031436BF001F392000031438FE00A031303A207468652073715C987D6B000000000AE068D1');
end;

end.
