unit MemoryBase;

// Common things for the functions that compress and decompress data in memory. The same for all formats.

interface

uses
  Classes, SysUtils;

resourcestring
  SInvalidMemory  = 'Invalid pointer or size';
  SBufferTooSmall = 'The result does not fit in the destination buffer';

type
  // Collects the result to a byte array
  TResultStream = class(TBytesStream)
  protected
    function Realloc(var ANewCapacity: NativeInt): Pointer; override;
  public
    procedure MoveTo(var ADest: TBytes); // without copying. The stream is empty after it.
  end;

  // Writes to the caller's buffer, and raises an exception if the data doesn't fit
  TBufferStream = class(TStream)
  private
    FBuffer: PByte;
    FCapacity: NativeInt;
    FPosition: NativeInt;
  public
    constructor Create(ABuffer: Pointer; ACapacity: NativeInt);
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
  end;

// Raises an exception if the size is negative, or there should be data but the pointer is nil
procedure CheckMemory(AMemory: Pointer; ASize: NativeInt);

implementation

procedure CheckMemory(AMemory: Pointer; ASize: NativeInt);
begin
  if (ASize < 0) or ((ASize > 0) and not Assigned(AMemory)) then
    raise EArgumentException.CreateRes(@SInvalidMemory);
end;

//**************************************************************************************************
// TResultStream
//**************************************************************************************************

function TResultStream.Realloc(var ANewCapacity: NativeInt): Pointer;
begin
  // TBytesStream grows only as much as the next write needs, so big data would be moved again and again
  if (ANewCapacity > Capacity) and (ANewCapacity < Capacity + Capacity div 2) then
    ANewCapacity := Capacity + Capacity div 2;
  Result := inherited Realloc(ANewCapacity);
end;

procedure TResultStream.MoveTo(var ADest: TBytes);
var
  ResultSize: NativeInt;
begin
  ResultSize := Size;
  ADest := Bytes;
  Clear; // now ADest is the only reference, so SetLength doesn't need to copy the data
  SetLength(ADest, ResultSize);
end;

//**************************************************************************************************
// TBufferStream
//**************************************************************************************************

constructor TBufferStream.Create(ABuffer: Pointer; ACapacity: NativeInt);
begin
  inherited Create;
  CheckMemory(ABuffer, ACapacity);
  FBuffer := ABuffer;
  FCapacity := ACapacity;
end;

function TBufferStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0; // write only
end;

function TBufferStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := FPosition; // only the current position is ever asked
end;

function TBufferStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  if ACount > FCapacity - FPosition then
    raise EWriteError.CreateRes(@SBufferTooSmall);
  Move(ABuffer, FBuffer[FPosition], ACount);
  Inc(FPosition, ACount);
  Result := ACount;
end;

end.
