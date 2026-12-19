unit LZSDemo.Platform;

// Everything in the demos that is different in Delphi and Free Pascal, or in Windows and Linux.
// The other units share the same code.

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}

interface

uses
  SysUtils, Classes;

const
{$IFDEF MSWINDOWS}
  PLATFORM_NAME = {$IFDEF WIN64}'Win64'{$ELSE}'Win32'{$ENDIF};
  ZSTD_FILE = 'libzstd.dll';
  LZ4_FILE = 'liblz4.dll';
  ZSTD_HELP = 'See libzstd-dll\BuildScripts\README.md for how to build it.';
  LZ4_HELP = 'It is part of LZ4: https://github.com/lz4/lz4';
{$ELSE}
  PLATFORM_NAME = {$IFDEF CPU64}'Linux64'{$ELSE}'Linux32'{$ENDIF};
  ZSTD_FILE = 'libzstd.so.1';
  LZ4_FILE = 'liblz4.so.1';
  ZSTD_HELP = 'Or install it, for example in Ubuntu: sudo apt install libzstd1';
  LZ4_HELP = 'Or install it, for example in Ubuntu: sudo apt install liblz4-1';
{$ENDIF}

type
  TCpuInfo = record
    Make: string;
    Model: string;
    Cores: Integer;
    Threads: Integer;
  end;

// Program and parameters

// The same as ParamStr. But that one can't return all letters in Windows, if the program is made with Free Pascal.
function ParamText(AIndex: Integer): string;
function ExeFileName: string;

// Time, numbers and text files

function SecondsNow: Double; // only for measuring how long something takes
function InvariantFormat: TFormatSettings; // decimal point, no matter what the regional settings are
procedure SaveText(const AFileName, AText: string); // UTF-8 without BOM
procedure LoadText(const AFileName: string; ALines: TStrings);

// Files

// Delphi reads and writes big blocks, if the buffer is big. Free Pascal doesn't use the buffer.
function OpenSourceFile(const AFileName: string; ABufferSize: Integer): TStream;
function CreateDestinationFile(const AFileName: string; ABufferSize: Integer): TStream;
function FileSizeOf(const AFileName: string): Int64;

// The computer

function CpuInfo: TCpuInfo;
function CpuThreadCount: Integer;

// Processes

function PeakMemory: Int64; // of this process, bytes of RAM

// Starts the program, waits until it ends, and returns its exit code
function RunAndWait(const AFileName: string; const AParameters: array of string; out APeakMemory: Int64): Integer;

// After CatchCtrlC, Ctrl+C doesn't end this process, but IsCtrlCPressed returns True.
// It still ends the processes that RunAndWait started.
procedure CatchCtrlC;
function IsCtrlCPressed: Boolean;

function SevenZipVersion(const AFileName: string): string;

// The libraries

function LoadedFrom(const ADllName: string): string; // with the path, if the system knows it

implementation

uses
{$IFDEF MSWINDOWS}
  Windows, Registry,
{$ELSE}
  BaseUnix, Linux, Syscall,
{$ENDIF}
{$IFDEF FPC}
  Process,
{$ENDIF}
  CompressionPlatform;

var
  GCtrlCPressed: Boolean;

function ExeFileName: string;
begin
  Result := ParamText(0);
end;

function InvariantFormat: TFormatSettings;
begin
{$IFDEF FPC}
  Result := DefaultFormatSettings;
  Result.DecimalSeparator := '.';
  Result.ThousandSeparator := ',';
  Result.DateSeparator := '/';
  Result.TimeSeparator := ':';
{$ELSE}
  Result := TFormatSettings.Invariant;
{$ENDIF}
end;

procedure SaveText(const AFileName, AText: string);
var
  LFile: TFileStream;
  LText: UTF8String;
begin
  LText := UTF8String(AText);
  LFile := TFileStream.Create(AFileName, fmCreate);
  try
    if LText <> '' then
      LFile.WriteBuffer(LText[1], Length(LText));
  finally
    LFile.Free;
  end;
end;

procedure LoadText(const AFileName: string; ALines: TStrings);
var
  LFile: TFileStream;
  LText: UTF8String;
begin
  LFile := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(LText, LFile.Size);
    if LText <> '' then
      LFile.ReadBuffer(LText[1], Length(LText));
  finally
    LFile.Free;
  end;
  ALines.Text := string(LText);
end;

function OpenSourceFile(const AFileName: string; ABufferSize: Integer): TStream;
begin
{$IFDEF FPC}
  Result := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyWrite);
{$ELSE}
  Result := TBufferedFileStream.Create(AFileName, fmOpenRead or fmShareDenyWrite, ABufferSize);
{$ENDIF}
end;

function CreateDestinationFile(const AFileName: string; ABufferSize: Integer): TStream;
begin
{$IFDEF FPC}
  Result := TFileStream.Create(AFileName, fmCreate or fmShareDenyWrite);
{$ELSE}
  Result := TBufferedFileStream.Create(AFileName, fmCreate or fmShareDenyWrite, ABufferSize);
{$ENDIF}
end;

function FileSizeOf(const AFileName: string): Int64;
var
  LFile: TFileStream;
begin
  LFile := TFileStream.Create(AFileName, fmOpenRead or fmShareDenyNone);
  try
    Result := LFile.Size;
  finally
    LFile.Free;
  end;
end;

function CpuThreadCount: Integer;
begin
  Result := CpuInfo.Threads;
end;

function IsCtrlCPressed: Boolean;
begin
  Result := GCtrlCPressed;
end;

function SevenZipVersion(const AFileName: string): string;
{$IFDEF FPC}
var
  LOutput, LWord: string;
begin
  // The first line is for example: 7-Zip (z) 23.01 (x64) : Copyright (c) 1999-2023 Igor Pavlov : 2023-06-20
  Result := 'unknown version';
  if RunCommand(AFileName, ['i'], LOutput) then
    for LWord in Copy(LOutput, Pos('7-Zip ', LOutput) + Length('7-Zip '), 100).Split([' ']) do
      if (LWord <> '') and CharInSet(LWord[1], ['0'..'9']) then
        Exit(LWord);
end;
{$ELSE}
var
  LMajor, LMinor, LBuild: Cardinal;
begin
  if GetProductVersion(AFileName, LMajor, LMinor, LBuild) then
    Result := Format('%d.%.2d', [LMajor, LMinor])
  else
    Result := 'unknown version';
end;
{$ENDIF}

{$IFDEF MSWINDOWS}

//**************************************************************************************************
// Windows
//**************************************************************************************************

const
  ALL_CPU_GROUPS = $FFFF;
  RELATION_CPU_CORE = 0;

type
  TPeakMemoryCounters = record // PROCESS_MEMORY_COUNTERS
    Size: DWORD;
    PageFaultCount: DWORD;
    PeakWorkingSetSize: NativeUInt;
    OtherCounters: array[0..6] of NativeUInt;
  end;

// Declared here, because Free Pascal doesn't have all of these
function GetProcessMemory(AProcess: THandle; out ACounters: TPeakMemoryCounters; ASize: DWORD): BOOL; stdcall;
  external 'kernel32.dll' name 'K32GetProcessMemoryInfo';
function GetCpuCount(AGroup: Word): DWORD; stdcall; external 'kernel32.dll' name 'GetActiveProcessorCount';
function GetCpuInformation(ARelation: Integer; ABuffer: Pointer; var ASize: DWORD): BOOL; stdcall;
  external 'kernel32.dll' name 'GetLogicalProcessorInformationEx';

{$IFDEF FPC}
function CommandLineToArgv(ACommandLine: PWideChar; out ACount: Integer): PPWideChar; stdcall;
  external 'shell32.dll' name 'CommandLineToArgvW';

function ParamText(AIndex: Integer): string;
var
  LCount: Integer;
  LName: array[0..32767] of WideChar;
  LParameters: PPWideChar;
begin
  Result := '';
  if AIndex = 0 then
  begin
    if GetModuleFileNameW(0, @LName[0], Length(LName)) = 0 then
      RaiseLastOSError;
    Exit(UTF8Encode(UnicodeString(PWideChar(@LName[0]))));
  end;

  LParameters := CommandLineToArgv(GetCommandLineW, LCount);
  if not Assigned(LParameters) then
    RaiseLastOSError;
  if AIndex < LCount then
    Result := UTF8Encode(UnicodeString(LParameters[AIndex]));
  LocalFree(HLOCAL(LParameters));
end;
{$ELSE}
function ParamText(AIndex: Integer): string;
begin
  Result := ParamStr(AIndex);
end;
{$ENDIF}

function SecondsNow: Double;
var
  LCount, LFrequency: Int64;
begin
  QueryPerformanceFrequency(LFrequency);
  QueryPerformanceCounter(LCount);
  Result := LCount / LFrequency;
end;

// Physical cores, in all processor groups
function CpuCoreCount: Integer;
var
  LBuffer: TBytes;
  LOffset, LSize: DWORD;
begin
  Result := 0;
  LSize := 0;
  GetCpuInformation(RELATION_CPU_CORE, nil, LSize); // only asks for the size
  if LSize = 0 then
    Exit;

  SetLength(LBuffer, LSize);
  if not GetCpuInformation(RELATION_CPU_CORE, Pointer(LBuffer), LSize) then
    Exit;

  // One record per core. The records have different sizes, the second DWORD is the size.
  LOffset := 0;
  while LOffset < LSize do
  begin
    Inc(Result);
    Inc(LOffset, PDWORD(@LBuffer[LOffset + SizeOf(DWORD)])^);
  end;
end;

function CpuInfo: TCpuInfo;
var
  LRegistry: TRegistry;
begin
  Result := Default(TCpuInfo);
  Result.Cores := CpuCoreCount;
  Result.Threads := GetCpuCount(ALL_CPU_GROUPS);

  LRegistry := TRegistry.Create(KEY_READ);
  try
    LRegistry.RootKey := HKEY_LOCAL_MACHINE;
    if LRegistry.OpenKeyReadOnly('\HARDWARE\DESCRIPTION\System\CentralProcessor\0') then
    begin
      Result.Make := Trim(string(LRegistry.ReadString('VendorIdentifier')));
      Result.Model := Trim(string(LRegistry.ReadString('ProcessorNameString')));
    end;
  finally
    LRegistry.Free;
  end;
end;

function PeakMemoryOf(AProcess: THandle): Int64;
var
  LCounters: TPeakMemoryCounters;
begin
  if not GetProcessMemory(AProcess, LCounters, SizeOf(LCounters)) then
    RaiseLastOSError;

  Result := LCounters.PeakWorkingSetSize;
end;

function PeakMemory: Int64;
begin
  Result := PeakMemoryOf(GetCurrentProcess);
end;

function RunAndWait(const AFileName: string; const AParameters: array of string; out APeakMemory: Int64): Integer;
var
  LCommandLine: UnicodeString;
  LExitCode: DWORD;
  LParameter: string;
  LProcessInfo: TProcessInformation;
  LStartupInfo: TStartupInfoW;
begin
  LCommandLine := '"' + UnicodeString(AFileName) + '"';
  for LParameter in AParameters do
    LCommandLine := LCommandLine + ' "' + UnicodeString(LParameter) + '"'; // file names can't have quotes
  UniqueString(LCommandLine); // CreateProcess may write to it

  FillChar(LStartupInfo, SizeOf(LStartupInfo), 0);
  LStartupInfo.cb := SizeOf(LStartupInfo);

  if not CreateProcessW(nil, PWideChar(LCommandLine), nil, nil, False, 0, nil, nil, LStartupInfo, LProcessInfo) then
    RaiseLastOSError;
  try
    WaitForSingleObject(LProcessInfo.hProcess, INFINITE);
    if not GetExitCodeProcess(LProcessInfo.hProcess, LExitCode) then
      RaiseLastOSError;
    Result := Integer(LExitCode);
    APeakMemory := PeakMemoryOf(LProcessInfo.hProcess); // Windows keeps it until the handle is closed
  finally
    CloseHandle(LProcessInfo.hThread);
    CloseHandle(LProcessInfo.hProcess);
  end;
end;

function ConsoleCtrlHandler(ACtrlType: DWORD): BOOL; stdcall;
begin
  Result := (ACtrlType = CTRL_C_EVENT) or (ACtrlType = CTRL_BREAK_EVENT);
  if Result then
    GCtrlCPressed := True;
end;

procedure CatchCtrlC;
begin
  SetConsoleCtrlHandler(@ConsoleCtrlHandler, True);
end;

function LoadedFrom(const ADllName: string): string;
begin
  Result := LoadedDllName(GetModuleHandleW(PWideChar(UnicodeString(ADllName))), ADllName);
end;

{$ELSE}

//**************************************************************************************************
// Linux
//**************************************************************************************************

const
  USAGE_SELF = 0; // RUSAGE_SELF

type
  TResourceUsage = record // rusage
    Times: array[0..3] of clong;
    PeakMemoryKB: clong;
    Others: array[0..12] of clong;
  end;

function ParamText(AIndex: Integer): string;
begin
  Result := ParamStr(AIndex);
end;

function SecondsNow: Double;
var
  LTime: timespec;
begin
  clock_gettime(CLOCK_MONOTONIC, @LTime);
  Result := LTime.tv_sec + LTime.tv_nsec / 1000000000;
end;

function CpuInfo: TCpuInfo;
var
  LCores: TStringList;
  LLine, LName, LPackage, LValue: string;
  LLines: TStringList;
begin
  Result := Default(TCpuInfo);
  LPackage := '';
  LCores := TStringList.Create;
  LLines := TStringList.Create;
  try
    LCores.Sorted := True;
    LCores.Duplicates := dupIgnore;
    // Every CPU thread has its own "name : value" lines here
    LLines.LoadFromFile('/proc/cpuinfo');
    for LLine in LLines do
    begin
      LName := Trim(Copy(LLine, 1, Pos(':', LLine) - 1));
      LValue := Trim(Copy(LLine, Pos(':', LLine) + 1, MaxInt));
      if LName = 'processor' then
        Inc(Result.Threads)
      else if LName = 'vendor_id' then
        Result.Make := LValue
      else if LName = 'model name' then
        Result.Model := LValue
      else if LName = 'physical id' then
        LPackage := LValue
      else if LName = 'core id' then
        LCores.Add(LPackage + '/' + LValue);
    end;
    Result.Cores := LCores.Count;
  finally
    LLines.Free;
    LCores.Free;
  end;

  if Result.Cores = 0 then // not all processors tell this
    Result.Cores := Result.Threads;
end;

function PeakMemory: Int64;
var
  LUsage: TResourceUsage;
begin
  if do_syscall(syscall_nr_getrusage, USAGE_SELF, TSysParam(@LUsage)) <> 0 then
    RaiseLastOSError;
  Result := Int64(LUsage.PeakMemoryKB) * 1024;
end;

function RunAndWait(const AFileName: string; const AParameters: array of string; out APeakMemory: Int64): Integer;
var
  LIndex: Integer;
  LParameters: array of PAnsiChar;
  LProcess, LResult: TPid;
  LStatus: cint;
  LUsage: TResourceUsage;
begin
  SetLength(LParameters, Length(AParameters) + 2); // the first one is the program, the last one is nil
  LParameters[0] := PAnsiChar(AFileName);
  for LIndex := 0 to High(AParameters) do
    LParameters[LIndex + 1] := PAnsiChar(AParameters[LIndex]);
  LParameters[High(LParameters)] := nil;

  LProcess := fpFork;
  if LProcess < 0 then
    RaiseLastOSError;
  if LProcess = 0 then // this is the new process
  begin
    fpExecve(PAnsiChar(AFileName), PPAnsiChar(LParameters), envp);
    fpExit(127); // only if it could not be started
  end;

  // The same as fpWaitPid, but this also tells how much memory the process used. Ctrl+C interrupts the waiting.
  repeat
    LResult := do_syscall(syscall_nr_wait4, LProcess, TSysParam(@LStatus), 0, TSysParam(@LUsage));
  until (LResult <> -1) or (fpgeterrno <> ESysEINTR);
  if LResult = -1 then
    RaiseLastOSError;

  if wifexited(LStatus) then
    Result := wexitstatus(LStatus)
  else
    Result := 128 + wtermsig(LStatus); // the same number as in the shell
  APeakMemory := Int64(LUsage.PeakMemoryKB) * 1024;
end;

procedure InterruptHandler(ASignal: cint); cdecl;
begin
  GCtrlCPressed := True;
end;

procedure CatchCtrlC;
begin
  fpSignal(SIGINT, @InterruptHandler);
end;

function LoadedFrom(const ADllName: string): string;
begin
  Result := ADllName;
end;

{$ENDIF}

end.
