unit LZSTests.Common;

// Things that all the tests need: the DLLs and test data

interface

uses
  System.SysUtils;

// Finds and loads libzstd.dll and liblz4.dll. Raises an exception if libzstd.dll can't be used.
// liblz4.dll is optional, because this repository doesn't have it: without it the LZ4 tests are left out.
procedure LoadLibraries;
function IsLZ4Available: Boolean;

// The same data every time. Text compresses well, noise doesn't compress at all.
function TextData(ASize: Integer): TBytes;
function NoiseData(ASize: Integer): TBytes;

// For the AIsCancelled parameters: returns True only for the call number ACall
function CancelAtCall(ACall: Integer): TFunc<Boolean>;

implementation

uses
  Winapi.Windows, System.IOUtils, ZSTDLib, LZ4Lib;

const
{$IFDEF WIN64}
  PLATFORM_NAME = 'Win64';
{$ELSE}
  PLATFORM_NAME = 'Win32';
{$ENDIF}

var
  LZ4IsAvailable: Boolean;

// Looks beside the exe, and then in the Build\<name>-dll\<platform> folder, where the build scripts put libzstd.dll.
// If it's in neither, Windows searches for it, for example in PATH.
function FindDll(const AName: string): string;
begin
  var LExeFolder := ExtractFilePath(ParamStr(0)); // Build\UnitTests\<platform>\<config>

  Result := LExeFolder + AName;
  if TFile.Exists(Result) then
    Exit;

  Result := ExpandFileName(Format('%s..\..\..\%s-dll\%s\%s',
    [LExeFolder, ChangeFileExt(AName, ''), PLATFORM_NAME, AName]));
  if not TFile.Exists(Result) then
    Result := AName;
end;

procedure LoadLibraries;
begin
  ZSTDDllName := FindDll('libzstd.dll');
  if LoadLibrary(PChar(ZSTDDllName)) = 0 then
    raise Exception.CreateFmt('%s for %s can''t be loaded: %s'#13#10'Build it with ' +
      'libzstd-dll\BuildScripts\Build-LibZstd.cmd, or copy it beside this exe.',
      [ZSTDDllName, PLATFORM_NAME, SysErrorMessage(GetLastError)]);
  Writeln('ZSTD: ', string(AnsiString(ZSTD_versionString)), ', ', ZSTDDllName);

  LZ4DllName := FindDll('liblz4.dll');
  LZ4IsAvailable := LoadLibrary(PChar(LZ4DllName)) <> 0;
  if LZ4IsAvailable then
    Writeln('LZ4:  ', LZ4DllName)
  else
    Writeln('LZ4:  NOT TESTED, liblz4.dll for ', PLATFORM_NAME, ' was not found. Copy it beside this exe to test it too.');
  Writeln;
end;

function IsLZ4Available: Boolean;
begin
  Result := LZ4IsAvailable;
end;

function TextData(ASize: Integer): TBytes;
begin
  var LText := TStringBuilder.Create;
  try
    var LLine := 0;
    while LText.Length < ASize do
    begin
      Inc(LLine);
      LText.Append('Line ').Append(LLine).Append(': the square of it is ').Append(Int64(LLine) * LLine).AppendLine;
    end;
    Result := TEncoding.ASCII.GetBytes(LText.ToString(0, ASize));
  finally
    LText.Free;
  end;
end;

function NoiseData(ASize: Integer): TBytes;
begin
  RandSeed := 12345;
  SetLength(Result, ASize);
  for var LIndex := 0 to ASize - 1 do
    Result[LIndex] := Random(256);
end;

function CancelAtCall(ACall: Integer): TFunc<Boolean>;
begin
  var LCount := 0;
  Result :=
    function: Boolean
    begin
      Inc(LCount);
      Result := LCount = ACall;
    end;
end;

end.
