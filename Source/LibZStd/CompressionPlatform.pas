unit CompressionPlatform;

// Everything that is different in Delphi and Free Pascal, or in Windows and Linux. The other units share the same code.

{$I CompressionPlatform.inc}

interface

uses
  {$IFDEF MSWINDOWS}Windows,{$ELSE}BaseUnix, DynLibs,{$ENDIF} Classes, SysUtils, Generics.Collections;

type
  size_t  = {$IFDEF FPC}SizeUInt{$ELSE}Windows.SIZE_T{$ENDIF};
  ssize_t = {$IFDEF FPC}SizeInt{$ELSE}Windows.SSIZE_T{$ENDIF};

  TStreamCapacity = {$IFDEF FPC}PtrInt{$ELSE}NativeInt{$ENDIF}; // for TMemoryStream.Realloc

  // Called now and then during long operations. Result: True = cancel.
  // Delphi and Free Pascal 3.3.1: an anonymous function, a method or a normal function. Free Pascal 3.2: only a method.
  {$IF Defined(HAS_FUNCTION_REFERENCES)}
  TIsCancelledFunc = reference to function: Boolean;
  {$ELSEIF Defined(FPC)}
  TIsCancelledFunc = function: Boolean of object;
  {$ELSE}
  TIsCancelledFunc = TFunc<Boolean>;
  {$IFEND}

  TFolderItemKind = (fikFile, fikFolder, fikOther); // fikOther = linked folders, devices...

  TFolderItem = record
    Name: string; // without the path
    Kind: TFolderItemKind;
  end;

// The DLL. In Linux it's a shared library, for example libzstd.so.1

// The file beside the exe. If it isn't there, only the name: then the system searches for it.
function DefaultDllName(const AFileName: string): string;
function LoadDll(const AFileName: string): HMODULE; // 0 = failed, the reason is in LoadDllError
function LoadDllError: string;
function LoadedDllName(ADll: HMODULE; const AFileName: string): string; // with the path, if the system knows it

// Errors

procedure RaiseNotSupported; // a stream can't do this
procedure SetReadError;      // "reading failed" as the last error of the system, if reading doesn't give a better one
function LastErrorText: string;

// Files

function IsDiskFile(AFile: THandleStream): Boolean; // False = a pipe, device...
function UnixNow: Int64; // the times are in seconds since 1970, in UTC
function GetModifiedTime(AFile: TFileStream): Int64;
procedure SetModifiedTime(AFile: TFileStream; AUnixTime: Int64); // if it fails, the file only keeps its current time
// Everything inside the folder, without subfolders. Raises an exception if the folder can't be read.
procedure ListFolder(const AFolder: string; AItems: TList<TFolderItem>);
// The same as ForceDirectories and ExtractFilePath. But those of Free Pascal think that also \ separates folders in Linux,
// so that a name like '..\a' in an archive could make a folder outside the folder where the archive is extracted.
function MakeFolder(const AFolder: string): Boolean;
function FolderOfFile(const AFileName: string): string;

// File names

function LowerCaseText(const AText: string): string;
// The same result for two names = they mean the same file. Upper and lower case are different in Linux, but not in Windows.
function FileNameKey(const AName: string): string;
// One part of a path. False = it could point to another folder or to a device, or the system doesn't allow it
function IsSafeFileName(const AName: string): Boolean;
// Names in archives should be UTF-8, but old programs used the character set of the computer
function DecodeFileName(AName: RawByteString): string;
function EncodeFileName(const AName: string): UTF8String;

implementation

{$IFNDEF FPC}
{$WARN SYMBOL_PLATFORM OFF} // Delphi is supported only in Windows
{$ENDIF}

function DefaultDllName(const AFileName: string): string;
begin
  Result := ExtractFilePath(ParamStr(0)) + AFileName;
  if not FileExists(Result) then
    Result := AFileName;
end;

{$IFDEF MSWINDOWS}

//**************************************************************************************************
// Windows
//**************************************************************************************************

const
  FileTimeUnixEpoch = 116444736000000000;
  FileTimePerSecond = 10000000;

function LoadDll(const AFileName: string): HMODULE;
begin
  Result := LoadLibraryW(PWideChar(UnicodeString(AFileName)));
end;

function LoadDllError: string;
begin
  Result := SysErrorMessage(GetLastError);
end;

function LoadedDllName(ADll: HMODULE; const AFileName: string): string;
begin
  Result := GetModuleName(ADll);
end;

procedure RaiseNotSupported;
begin
  RaiseLastOSError(ERROR_INVALID_FUNCTION);
end;

procedure SetReadError;
begin
  SetLastError(ERROR_READ_FAULT);
end;

function LastErrorText: string;
begin
  Result := SysErrorMessage(GetLastError);
end;

function IsDiskFile(AFile: THandleStream): Boolean;
begin
  Result := GetFileType(AFile.Handle) = FILE_TYPE_DISK;
end;

function FileTimeToUnix(const AFileTime: TFileTime): Int64;
begin
  Result := (Int64(AFileTime.dwHighDateTime) shl 32 or AFileTime.dwLowDateTime - FileTimeUnixEpoch) div FileTimePerSecond;
end;

function UnixNow: Int64;
var
  FileTime: TFileTime;
begin
  GetSystemTimeAsFileTime({$IFDEF FPC}@{$ENDIF}FileTime);
  Result := FileTimeToUnix(FileTime);
end;

function GetModifiedTime(AFile: TFileStream): Int64;
var
  FileTime: TFileTime;
begin
  if not GetFileTime(AFile.Handle, nil, nil, @FileTime) then
    RaiseLastOSError;
  Result := FileTimeToUnix(FileTime);
end;

procedure SetModifiedTime(AFile: TFileStream; AUnixTime: Int64);
var
  FileTime: TFileTime;
  Time: Int64;
begin
  Time := AUnixTime * FileTimePerSecond + FileTimeUnixEpoch;
  FileTime.dwLowDateTime := DWORD(Time and $FFFFFFFF);
  FileTime.dwHighDateTime := DWORD(Time shr 32);
  SetFileTime(AFile.Handle, nil, nil, @FileTime);
end;

procedure ListFolder(const AFolder: string; AItems: TList<TFolderItem>);
const
  LinkTags: array[0..1] of DWORD = ($A000000C, $A0000003); // symbolic link, junction
var
  Search: TSearchRec;
  Item: TFolderItem;
  Code: Integer;
begin
  Code := FindFirst(IncludeTrailingPathDelimiter(AFolder) + '*', faAnyFile, Search);
  if Code = 0 then
    try
      while Code = 0 do
        begin
          if (Search.Name <> '.') and (Search.Name <> '..') then
            begin
              Item.Name := Search.Name;
              if Search.Attr and faDirectory = 0 then
                Item.Kind := fikFile
              else
              if (Search.FindData.dwFileAttributes and FILE_ATTRIBUTE_REPARSE_POINT <> 0) and
                ((Search.FindData.dwReserved0 = LinkTags[0]) or (Search.FindData.dwReserved0 = LinkTags[1]))
              then
                Item.Kind := fikOther
              else
                Item.Kind := fikFolder;
              AItems.Add(Item);
            end;
          Code := FindNext(Search);
        end;
    finally
      FindClose(Search);
    end;
  if (Code <> ERROR_NO_MORE_FILES) and (Code <> ERROR_FILE_NOT_FOUND) then
    RaiseLastOSError(Code);
end;

function MakeFolder(const AFolder: string): Boolean;
begin
  Result := ForceDirectories(AFolder);
end;

function FolderOfFile(const AFileName: string): string;
begin
  Result := ExtractFilePath(AFileName);
end;

function LowerCaseText(const AText: string): string;
begin
  // ToLowerInvariant of Free Pascal changes only the letters A-Z
  Result := {$IFDEF FPC}string(UnicodeLowerCase(UnicodeString(AText))){$ELSE}AText.ToLowerInvariant{$ENDIF};
end;

function FileNameKey(const AName: string): string;
begin
  Result := LowerCaseText(AName);
end;

function IsSafeFileName(const AName: string): Boolean;
const
  DeviceNames: array[0..5] of string = ('CON', 'PRN', 'AUX', 'NUL', 'CONIN$', 'CONOUT$');
var
  Base: UnicodeString;
  Device: string;
  C: Char;
begin
  // Windows ignores dots and spaces at the end, so this covers '..' and all its disguises
  if (AName = '') or CharInSet(AName[Length(AName)], ['.', ' ']) then
    Exit(False);
  for C in AName do
    if (C < ' ') or CharInSet(C, [':', '*', '?', '"', '<', '>', '|', '/', '\']) then
      Exit(False);

  Base := UnicodeString(UpperCase(Trim(AName.Split(['.'])[0])));
  for Device in DeviceNames do
    if Base = UnicodeString(Device) then
      Exit(False);
  if (Length(Base) = 4) and ((Copy(Base, 1, 3) = 'COM') or (Copy(Base, 1, 3) = 'LPT')) then
    case Ord(Base[4]) of
      Ord('0')..Ord('9'), $B9, $B2, $B3:
        Exit(False);
    end;
  Result := True;
end;

// Windows-1252 is the most common one of the old character sets, and there every byte is a character, so that different
// names always stay different
function DecodeFileName(AName: RawByteString): string;
const
  Windows1252 = 1252;
begin
  if AName = '' then Exit('');
  if MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, PAnsiChar(AName), Length(AName), nil, 0) > 0 then
    SetCodePage(AName, CP_UTF8, False)
  else
    SetCodePage(AName, Windows1252, False);
  Result := string(AName);
end;

function EncodeFileName(const AName: string): UTF8String;
begin
  Result := UTF8Encode(AName);
end;

{$ELSE}

//**************************************************************************************************
// Linux. File names are bytes, and nothing here converts them, so this doesn't need the unit cwstring
//**************************************************************************************************

function LoadDll(const AFileName: string): HMODULE;
begin
  Result := LoadLibrary(RawByteString(AFileName));
end;

function LoadDllError: string;
begin
  Result := GetLoadErrorStr;
end;

function LoadedDllName(ADll: HMODULE; const AFileName: string): string;
begin
  Result := AFileName;
end;

procedure RaiseNotSupported;
begin
  RaiseLastOSError(ESysENOSYS);
end;

procedure SetReadError;
begin
  fpseterrno(ESysEIO);
end;

function LastErrorText: string;
begin
  Result := SysErrorMessage(fpgeterrno);
end;

function IsDiskFile(AFile: THandleStream): Boolean;
var
  Info: stat;
begin
  Result := (fpfstat(AFile.Handle, Info) = 0) and fpS_ISREG(Info.st_mode);
end;

function UnixNow: Int64;
begin
  Result := fpTime;
end;

function GetModifiedTime(AFile: TFileStream): Int64;
var
  Info: stat;
begin
  if fpfstat(AFile.Handle, Info) <> 0 then
    RaiseLastOSError;
  Result := Info.st_mtime;
end;

procedure SetModifiedTime(AFile: TFileStream; AUnixTime: Int64);
var
  Times: utimbuf;
begin
  Times.actime := fpTime;
  Times.modtime := AUnixTime;
  fpUTime(AFile.FileName, @Times);
end;

procedure ListFolder(const AFolder: string; AItems: TList<TFolderItem>);
var
  Dir: pDir;
  Entry: pDirent;
  Item: TFolderItem;
  Info, LinkInfo: stat;
  FileName: string;
  ErrorCode: Integer;
begin
  Dir := fpOpenDir(AFolder);
  if not Assigned(Dir) then
    RaiseLastOSError;
  try
    while True do
      begin
        fpseterrno(0);
        Entry := fpReadDir(Dir^);
        if not Assigned(Entry) then
          begin
            ErrorCode := fpgeterrno;
            if ErrorCode <> 0 then
              RaiseLastOSError(ErrorCode);
            Break;
          end;

        Item.Name := PAnsiChar(@Entry^.d_name[0]);
        if (Item.Name = '.') or (Item.Name = '..') then Continue;
        FileName := IncludeTrailingPathDelimiter(AFolder) + Item.Name;
        // Links to files are followed. Opening a pipe could wait forever, so only real files are read.
        Item.Kind := fikOther;
        if fpStat(FileName, Info) = 0 then
          begin
            if fpS_ISREG(Info.st_mode) then
              Item.Kind := fikFile
            else
            if fpS_ISDIR(Info.st_mode) and (fpLstat(FileName, LinkInfo) = 0) and fpS_ISDIR(LinkInfo.st_mode) then
              Item.Kind := fikFolder;
          end;
        AItems.Add(Item);
      end;
  finally
    fpCloseDir(Dir^);
  end;
end;

function MakeFolder(const AFolder: string): Boolean;

  function IsFolder(const AName: string): Boolean;
  var
    Info: stat;
  begin
    Result := (fpStat(AName, Info) = 0) and fpS_ISDIR(Info.st_mode);
  end;

var
  Folder: string;
begin
  Folder := AFolder;
  while (Folder <> '') and (Folder[Length(Folder)] = '/') do
    SetLength(Folder, Length(Folder) - 1);
  Result := (Folder = '') or IsFolder(Folder) or
    (MakeFolder(FolderOfFile(Folder)) and ((fpMkdir(Folder, &777) = 0) or IsFolder(Folder)));
end;

function FolderOfFile(const AFileName: string): string;
var
  I: Integer;
begin
  I := Length(AFileName);
  while (I > 0) and (AFileName[I] <> '/') do
    Dec(I);
  Result := Copy(AFileName, 1, I);
end;

function LowerCaseText(const AText: string): string;
begin
  Result := AnsiLowerCase(AText);
end;

function FileNameKey(const AName: string): string;
begin
  Result := AName;
end;

function IsSafeFileName(const AName: string): Boolean;
begin
  Result := (AName <> '') and (AName <> '.') and (AName <> '..') and (Pos('/', AName) = 0) and (Pos(#0, AName) = 0);
end;

function IsUtf8(const AText: RawByteString): Boolean;
var
  I, Left: Integer;
  Code, Smallest: Cardinal;
begin
  Left := 0; // how many bytes of the character are still missing
  Code := 0;
  Smallest := 0;
  for I := 1 to Length(AText) do
    begin
      if Left > 0 then
        begin
          if Ord(AText[I]) and $C0 <> $80 then Exit(False);
          Code := Code shl 6 or Cardinal(Ord(AText[I]) and $3F);
          Dec(Left);
          if (Left = 0) and ((Code < Smallest) or (Code > $10FFFF) or ((Code >= $D800) and (Code <= $DFFF))) then
            Exit(False);
        end
      else
        case Ord(AText[I]) of
          $00..$7F: ;
          $C0..$DF: begin Left := 1; Code := Ord(AText[I]) and $1F; Smallest := $80; end;
          $E0..$EF: begin Left := 2; Code := Ord(AText[I]) and $0F; Smallest := $800; end;
          $F0..$F7: begin Left := 3; Code := Ord(AText[I]) and $07; Smallest := $10000; end;
        else
          Exit(False);
        end;
    end;
  Result := Left = 0;
end;

// Other names than UTF-8 are read as ISO 8859-1: there every byte is a character, so that different names always stay different
function DecodeFileName(AName: RawByteString): string;
var
  C: AnsiChar;
begin
  if IsUtf8(AName) then
    Result := AName
  else
    begin
      Result := '';
      for C in AName do
        if C < #$80 then Result := Result + C
                    else Result := Result + AnsiChar($C0 or Ord(C) shr 6) + AnsiChar($80 or Ord(C) and $3F);
    end;
  SetCodePage(RawByteString(Result), DefaultSystemCodePage, False);
end;

function EncodeFileName(const AName: string): UTF8String;
var
  Name: RawByteString;
begin
  Name := AName;
  SetCodePage(Name, CP_UTF8, False);
  Result := Name;
end;

{$ENDIF}

end.
