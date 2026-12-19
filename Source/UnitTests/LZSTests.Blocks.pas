unit LZSTests.Blocks;

// Memory blocks for testing that the library works with any alignment, and touches nothing outside the blocks

interface

uses
  System.SysUtils;

const
  ALIGNMENT = 16; // the highest that memory managers normally give

type
  // A block whose address has the wanted offset: Data mod 16 = AOffset.
  // - Reading or writing past its end is an access violation, at the latest after the next address that is divisible by 16.
  // - CheckSurroundings finds what was written to the bytes next to the block.
  TGuardedBlock = class
  private
    FData: PByte;
    FMemory: PByte;
    FMemorySize: NativeInt;
    FSize: NativeInt;
  public
    constructor Create(ASize: NativeInt; AOffset: Integer);
    constructor CreateReadOnly(const AData: TBytes; AOffset: Integer); // writing to it is an access violation
    destructor Destroy; override;
    procedure CheckSurroundings(const AMessage: string);
    function ToBytes(ASize: NativeInt): TBytes;
    property Data: PByte read FData;
    property Size: NativeInt read FSize;
  end;

  // Between Start and Stop, every block that the current thread allocates with Delphi's memory manager (objects, strings
  // and arrays too) has the wanted offset. Like a program with a memory manager that doesn't align the blocks.
  TUnalignedMemory = record
  public
    class procedure Start(AOffset: Integer); static;
    class function Stop: Integer; static; // returns how many blocks were allocated
  end;

implementation

uses
  Winapi.Windows, DUnitX.TestFramework;

const
  GUARD = $A5;

//**************************************************************************************************
// TGuardedBlock
//**************************************************************************************************

constructor TGuardedBlock.Create(ASize: NativeInt; AOffset: Integer);
const
  PAGE_SIZE = 4096;
var
  LOldProtect: DWORD;
begin
  inherited Create;

  // Whole pages, and after them one that can't be accessed
  FSize := ASize;
  FMemorySize := (ASize + 2 * ALIGNMENT + PAGE_SIZE - 1) div PAGE_SIZE * PAGE_SIZE;
  FMemory := VirtualAlloc(nil, FMemorySize + PAGE_SIZE, MEM_RESERVE or MEM_COMMIT, PAGE_READWRITE);
  if not Assigned(FMemory) or not VirtualProtect(FMemory + FMemorySize, PAGE_SIZE, PAGE_NOACCESS, LOldProtect) then
    RaiseLastOSError;
  FillChar(FMemory^, FMemorySize, GUARD);

  // As near the end as possible
  FData := FMemory + (FMemorySize - ASize - AOffset) div ALIGNMENT * ALIGNMENT + AOffset;
end;

constructor TGuardedBlock.CreateReadOnly(const AData: TBytes; AOffset: Integer);
var
  LOldProtect: DWORD;
begin
  Create(Length(AData), AOffset);

  Move(Pointer(AData)^, FData^, FSize);
  if not VirtualProtect(FMemory, FMemorySize, PAGE_READONLY, LOldProtect) then
    RaiseLastOSError;
end;

destructor TGuardedBlock.Destroy;
begin
  if Assigned(FMemory) then
    VirtualFree(FMemory, 0, MEM_RELEASE);

  inherited Destroy;
end;

procedure TGuardedBlock.CheckSurroundings(const AMessage: string);
begin
  var LByte := FMemory;
  while LByte < FMemory + FMemorySize do
  begin
    if (LByte = FData) and (FSize > 0) then
      Inc(LByte, FSize)
    else
    begin
      if LByte^ <> GUARD then
        Assert.Fail(Format('%s: written outside the block of %d bytes, at %d', [AMessage, FSize, LByte - FData]));
      Inc(LByte);
    end;
  end;
end;

function TGuardedBlock.ToBytes(ASize: NativeInt): TBytes;
begin
  SetLength(Result, ASize);
  Move(FData^, Pointer(Result)^, ASize);
end;

//**************************************************************************************************
// TUnalignedMemory
//**************************************************************************************************

type
  TMovedBlock = record
    Data: PByte;     // what the program got
    Original: PByte; // what the real memory manager gave
    Size: NativeInt;
  end;

var
  // A fixed table, because this can't allocate memory itself. Blocks that don't fit in it are allocated normally.
  MovedBlocks: array[0..4095] of TMovedBlock;
  MovedCount: Integer;
  MovedLock: TRTLCriticalSection;
  AllocationCount: Integer;
  OffsetThreadId: DWORD; // 0 = stopped
  Offset: Integer;
  IsInstalled: Boolean;
  RealManager: TMemoryManagerEx;

function FindMoved(AData: Pointer): Integer;
begin
  Result := MovedCount - 1;
  while (Result >= 0) and (MovedBlocks[Result].Data <> AData) do
    Dec(Result);
end;

function UnalignedGetMem(ASize: NativeInt): Pointer;
begin
  if OffsetThreadId <> GetCurrentThreadId then
    Exit(RealManager.GetMem(ASize));

  EnterCriticalSection(MovedLock);
  try
    if MovedCount > High(MovedBlocks) then
      Exit(RealManager.GetMem(ASize));

    var LOriginal: PByte := RealManager.GetMem(ASize + 2 * ALIGNMENT);
    if not Assigned(LOriginal) then
      Exit(nil);

    Result := PByte((NativeUInt(LOriginal) + ALIGNMENT - 1) div ALIGNMENT * ALIGNMENT) + Offset;
    MovedBlocks[MovedCount].Data := Result;
    MovedBlocks[MovedCount].Original := LOriginal;
    MovedBlocks[MovedCount].Size := ASize;
    Inc(MovedCount);
    Inc(AllocationCount);
  finally
    LeaveCriticalSection(MovedLock);
  end;
end;

function UnalignedFreeMem(AData: Pointer): Integer;
begin
  EnterCriticalSection(MovedLock);
  try
    var LIndex := FindMoved(AData);
    if LIndex >= 0 then
    begin
      AData := MovedBlocks[LIndex].Original;
      Dec(MovedCount);
      MovedBlocks[LIndex] := MovedBlocks[MovedCount];
    end;
  finally
    LeaveCriticalSection(MovedLock);
  end;

  Result := RealManager.FreeMem(AData);
end;

function UnalignedReallocMem(AData: Pointer; ASize: NativeInt): Pointer;
var
  LOldSize: NativeInt;
begin
  EnterCriticalSection(MovedLock);
  try
    var LIndex := FindMoved(AData);
    if LIndex < 0 then
      Exit(RealManager.ReallocMem(AData, ASize));

    LOldSize := MovedBlocks[LIndex].Size;
  finally
    LeaveCriticalSection(MovedLock);
  end;

  Result := UnalignedGetMem(ASize);
  if not Assigned(Result) then
    Exit;

  if LOldSize > ASize then
    LOldSize := ASize;
  Move(AData^, Result^, LOldSize);
  UnalignedFreeMem(AData);
end;

function UnalignedAllocMem(ASize: NativeInt): Pointer;
begin
  Result := UnalignedGetMem(ASize);
  if Assigned(Result) then
    FillChar(Result^, ASize, 0);
end;

class procedure TUnalignedMemory.Start(AOffset: Integer);
begin
  if not IsInstalled then
  begin
    GetMemoryManager(RealManager);
    var LManager := RealManager;
    LManager.GetMem := UnalignedGetMem;
    LManager.FreeMem := UnalignedFreeMem;
    LManager.ReallocMem := UnalignedReallocMem;
    LManager.AllocMem := UnalignedAllocMem;
    SetMemoryManager(LManager);
    IsInstalled := True;
  end;

  AllocationCount := 0;
  Offset := AOffset;
  OffsetThreadId := GetCurrentThreadId;
end;

class function TUnalignedMemory.Stop: Integer;
begin
  OffsetThreadId := 0;
  Result := AllocationCount;

  // The real one can't free the moved blocks, so it comes back only when there are none left
  if IsInstalled and (MovedCount = 0) then
  begin
    SetMemoryManager(RealManager);
    IsInstalled := False;
  end;
end;

initialization
  InitializeCriticalSection(MovedLock);

finalization
  TUnalignedMemory.Stop;
  // MovedLock is not deleted: if some blocks are left, they are still freed after this

end.
