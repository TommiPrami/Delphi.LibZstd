unit CompressionBase;

// Everything that the streams and functions of all formats have in common. Units ZSTD and LZ4 add only what their DLL needs.

interface

uses
  Windows, Classes, SysUtils;

const
  CopyBufferSize = 64 * 1024; // AIsCancelled is called between chunks of this size

resourcestring
  SInvalidMemory    = 'Invalid pointer or size';
  SBufferTooSmall   = 'The result does not fit in the destination buffer';
  SInvalidCount     = 'Invalid count: %d';
  SInvalidParameter = 'Incorrect parameter %s with value: %d (allowed range %d..%d)';
  SReadFailed       = 'Reading the source failed: %s';
  SAlreadyFinished  = 'Cannot write: the compressed data is already finished, or an earlier write failed';
  SIncompleteData   = 'The compressed data is incomplete: it ends in the middle of a frame';

type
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

  // Compresses everything that is written to one frame. The formats override the abstract methods.
  TFrameCompressStream = class(TCustomCompressStream)
  private
    FIsStarted: Boolean;
    procedure Start;
  protected
    FDest: TStream; // set this last in the constructor: Destroy writes nothing if the constructor failed before that
    FSourceSize: Int64; // if known beforehand, otherwise 0. Exactly this much must then be written.
    FOutBuffer: Pointer;
    FOutBufferSize: size_t;
    procedure CreateOutBuffer(ASize: size_t);
    procedure WriteOutBuffer(ASize: size_t); // writes the first ASize bytes of the buffer to FDest
    procedure StartFrame; virtual; abstract; // must call CreateOutBuffer
    procedure CompressData(const ABuffer; ACount: Integer); virtual; abstract;
    procedure EndFrame; virtual; abstract;
  public
    destructor Destroy; override; // calls Finish, so free what it needs only after this
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    procedure Finish; override;
  end;

  // Decompresses any number of frames after each other. The formats override the abstract methods.
  TFrameDecompressStream = class(TStream)
  private
    FSource: TStream;
    FPosition: Int64;
    FIsStarted: Boolean;
    FIsInsideFrame: Boolean; // the source must not end now
    FInBuffer: PByte;
    FInPos: PByte;           // the part of the buffer that is not decompressed yet
    FInCount: size_t;
    FOutBuffer: PByte;
    FOutPos: PByte;          // the part of the buffer that is not read yet
    FOutCount: size_t;
    FSeekBuffer: Pointer;
  protected
    FInBufferSize: size_t;   // StartDecompress can change these
    FOutBufferSize: size_t;
    procedure StartDecompress; virtual; abstract;
    // The sizes tell how much there is data and room, and after the call how much of them was used.
    // Result: True = in the middle of a frame, False = at the end of one
    function DecompressData(ASource: Pointer; var ASourceSize: size_t; ADest: Pointer; var ADestSize: size_t): Boolean;
      virtual; abstract;
  public
    constructor Create(ASource: TStream);
    destructor Destroy; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override; // only forward
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
  end;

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

  // Why the last call failed. For threadvars, so not a string: Delphi doesn't free those when a thread ends.
  TLastError = record
  private
    FText: array[0..511] of Char;
  public
    procedure Clear;
    function Failed(E: Exception): Boolean; // Stores the error. Result = False, for the function that failed
    function Text: string; // 'ExceptionClass: message', or '' = no error
  end;

// Raises an exception if the size is negative, or there should be data but the pointer is nil
procedure CheckMemory(AMemory: Pointer; ASize: NativeInt);

// Raises an exception if the value of an option is not in the range. 0 is always valid: it means "use default".
procedure CheckParameter(const AName: string; AValue, AMin, AMax: Integer);

// The functions below do the work of the public functions of the formats. They raise exceptions when something fails.
// Result: False = cancelled.
// They also free the compressor or decompressor, so it can be created in the call.

// ACount: how many bytes are read from ASource, 0 = everything to its end
function CompressFromStream(ACompressor: TFrameCompressStream; ASource: TStream; ACount: Int64;
  const AIsCancelled: TFunc<Boolean>): Boolean;
function CompressFromMemory(ACompressor: TFrameCompressStream; ASource: Pointer; ASourceSize: NativeInt;
  const AIsCancelled: TFunc<Boolean>): Boolean;

// ACount: how many bytes are written to ADest, 0 = everything
function DecompressToStream(ADecompressor: TFrameDecompressStream; ADest: TStream; ACount: Int64;
  const AIsCancelled: TFunc<Boolean>): Boolean;

// These read straight from the memory, so create ADecompressor without a source (nil)
function DecompressMemoryToStream(ADecompressor: TFrameDecompressStream; ASource: Pointer; ASourceSize: NativeInt;
  ADest: TStream; const AIsCancelled: TFunc<Boolean>): Boolean;
function DecompressMemoryToBuffer(ADecompressor: TFrameDecompressStream; ASource: Pointer; ASourceSize: NativeInt;
  ADest: Pointer; ADestCapacity: NativeInt; out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean>): Boolean;

implementation

const
  WorkBufferSize = 128 * 1024;      // for decompressing from memory to a stream
  MaxStepSize    = 4 * 1024 * 1024; // AIsCancelled is called at least this often when decompressing to memory

procedure CheckMemory(AMemory: Pointer; ASize: NativeInt);
begin
  if (ASize < 0) or ((ASize > 0) and not Assigned(AMemory)) then
    raise EArgumentException.CreateRes(@SInvalidMemory);
end;

procedure CheckCount(ACount: Int64);
begin
  if ACount < 0 then
    raise EArgumentException.CreateResFmt(@SInvalidCount, [ACount]);
end;

procedure CheckParameter(const AName: string; AValue, AMin, AMax: Integer);
begin
  if (AValue <> 0) and ((AValue < AMin) or (AValue > AMax)) then
    raise Exception.CreateResFmt(@SInvalidParameter, [AName, AValue, AMin, AMax]);
end;

function IsCancelled(const AIsCancelled: TFunc<Boolean>): Boolean; inline;
begin
  Result := Assigned(AIsCancelled) and AIsCancelled();
end;

// The same as ASource.Read, but raises an exception if reading fails. Delphi's file streams only return 0 then, which looks
// the same as the end of the file: the rest of the data would be left out, and nobody would notice.
function ReadSource(ASource: TStream; ABuffer: Pointer; ACount: Integer): Integer;
begin
  Result := ASource.Read(ABuffer^, ACount);
  if Result > 0 then Exit;

  if Result = 0 then
    begin
      // Only files can tell if this really was the end. For example pipes have no size.
      if not (ASource is THandleStream) or (GetFileType(THandleStream(ASource).Handle) <> FILE_TYPE_DISK) then Exit;
      if ASource.Position >= ASource.Size then Exit;

      // Try again: it gives the reason, and works if another program wrote more to the file just now
      SetLastError(ERROR_READ_FAULT);
      Result := ASource.Read(ABuffer^, ACount);
      if Result > 0 then Exit;
    end
  else
    SetLastError(ERROR_READ_FAULT);
  raise EReadError.CreateResFmt(@SReadFailed, [SysErrorMessage(GetLastError)]);
end;

function CompressFromStream(ACompressor: TFrameCompressStream; ASource: TStream; ACount: Int64;
  const AIsCancelled: TFunc<Boolean>): Boolean;
var
  Buffer: Pointer;
  FullStream: Boolean;
  Read: Integer;
begin
  Result := False;
  Buffer := nil;
  try
    CheckCount(ACount);
    GetMem(Buffer, CopyBufferSize);
    FullStream := ACount = 0;
    while True do
      begin
        if IsCancelled(AIsCancelled) then
          Exit; // Result = False; the finally block still frees everything
        if FullStream then
          begin
            Read := ReadSource(ASource, Buffer, CopyBufferSize);
            if Read = 0 then Break;
            ACompressor.WriteBuffer(Buffer^, Read);
          end
        else
          begin
            if ACount > CopyBufferSize then Read := CopyBufferSize
                                       else Read := ACount;
            ASource.ReadBuffer(Buffer^, Read);
            ACompressor.WriteBuffer(Buffer^, Read);
            Dec(ACount, Read);
            if ACount = 0 then Break;
          end;
      end;
    ACompressor.Finish;
    Result := True;
  finally
    ACompressor.Abandon; // cancelled or failed: write nothing more to the destination
    ACompressor.Free;
    FreeMem(Buffer);
  end;
end;

function CompressFromMemory(ACompressor: TFrameCompressStream; ASource: Pointer; ASourceSize: NativeInt;
  const AIsCancelled: TFunc<Boolean>): Boolean;
var
  Source: PByte;
  Count: Integer;
begin
  Result := False;
  try
    CheckMemory(ASource, ASourceSize);
    ACompressor.FSourceSize := ASourceSize;
    Source := ASource;
    while True do
      begin
        if IsCancelled(AIsCancelled) then
          Exit; // Result = False; the finally block still frees everything
        if ASourceSize = 0 then Break;
        if ASourceSize > CopyBufferSize then Count := CopyBufferSize
                                        else Count := ASourceSize;
        ACompressor.WriteBuffer(Source^, Count);
        Inc(Source, Count);
        Dec(ASourceSize, Count);
      end;
    ACompressor.Finish;
    Result := True;
  finally
    ACompressor.Abandon; // cancelled or failed: write nothing more to the destination
    ACompressor.Free;
  end;
end;

function DecompressToStream(ADecompressor: TFrameDecompressStream; ADest: TStream; ACount: Int64;
  const AIsCancelled: TFunc<Boolean>): Boolean;
var
  Buffer: Pointer;
  FullStream: Boolean;
  Read: Integer;
begin
  Result := False;
  Buffer := nil;
  try
    CheckCount(ACount);
    GetMem(Buffer, CopyBufferSize);
    FullStream := ACount = 0;
    while True do
      begin
        if IsCancelled(AIsCancelled) then
          Exit; // Result = False; the finally block still frees everything
        if FullStream then
          begin
            Read := ADecompressor.Read(Buffer^, CopyBufferSize);
            if Read = 0 then Break;
            ADest.WriteBuffer(Buffer^, Read);
          end
        else
          begin
            if ACount > CopyBufferSize then Read := CopyBufferSize
                                       else Read := ACount;
            ADecompressor.ReadBuffer(Buffer^, Read);
            ADest.WriteBuffer(Buffer^, Read);
            Dec(ACount, Read);
            if ACount = 0 then Break;
          end;
      end;
    Result := True;
  finally
    ADecompressor.Free;
    FreeMem(Buffer);
  end;
end;

// ADest = nil: everything goes straight to ABuffer, and ADestSize tells how much.
// Otherwise ABuffer is only a work buffer, and its contents are written to ADest after every step.
function DecompressMemory(ADecompressor: TFrameDecompressStream; ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
  ABuffer: Pointer; ABufferSize: NativeInt; out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean>): Boolean;
var
  Source, Buffer: PByte;
  BufferLeft: NativeInt;
  ReadSize, WriteSize: size_t;
  InsideFrame: Boolean;
  ExtraByte: Byte;
begin
  Result := False;
  ADestSize := 0;
  CheckMemory(ASource, ASourceSize);
  CheckMemory(ABuffer, ABufferSize);

  Source := ASource;
  Buffer := ABuffer;
  BufferLeft := ABufferSize;
  InsideFrame := False;

  ADecompressor.StartDecompress;
  while True do
    begin
      if IsCancelled(AIsCancelled) then Exit;
      if not InsideFrame and (ASourceSize = 0) then Break;

      // When the whole rest of the buffer is offered at once, zstd can decompress a frame in one go, which is faster
      ReadSize := ASourceSize;
      WriteSize := BufferLeft;
      if Assigned(AIsCancelled) and (WriteSize > MaxStepSize) then
        WriteSize := MaxStepSize;
      InsideFrame := ADecompressor.DecompressData(Source, ReadSize, Buffer, WriteSize);
      if (ReadSize = 0) and (WriteSize = 0) then // can't continue
        begin
          // The buffer is full and all data is read: if there is nothing for one more byte, the end of the data is missing
          if (BufferLeft = 0) and (ASourceSize = 0) then
            begin
              WriteSize := SizeOf(ExtraByte);
              ADecompressor.DecompressData(Source, ReadSize, @ExtraByte, WriteSize);
            end;
          if (ASourceSize = 0) and (WriteSize = 0) then
            raise EReadError.CreateRes(@SIncompleteData);
          if BufferLeft = 0 then
            raise EWriteError.CreateRes(@SBufferTooSmall);
        end;

      Inc(Source, ReadSize);
      Dec(ASourceSize, ReadSize);
      if Assigned(ADest) then
        ADest.WriteBuffer(ABuffer^, NativeInt(WriteSize))
      else
        begin
          Inc(Buffer, WriteSize);
          Dec(BufferLeft, WriteSize);
        end;
    end;
  ADestSize := ABufferSize - BufferLeft;
  Result := True;
end;

function DecompressMemoryToStream(ADecompressor: TFrameDecompressStream; ASource: Pointer; ASourceSize: NativeInt;
  ADest: TStream; const AIsCancelled: TFunc<Boolean>): Boolean;
var
  Buffer: Pointer;
  Size: NativeInt;
begin
  Buffer := nil;
  try
    GetMem(Buffer, WorkBufferSize);
    Result := DecompressMemory(ADecompressor, ASource, ASourceSize, ADest, Buffer, WorkBufferSize, Size, AIsCancelled);
  finally
    ADecompressor.Free;
    FreeMem(Buffer);
  end;
end;

function DecompressMemoryToBuffer(ADecompressor: TFrameDecompressStream; ASource: Pointer; ASourceSize: NativeInt;
  ADest: Pointer; ADestCapacity: NativeInt; out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean>): Boolean;
begin
  try
    Result := DecompressMemory(ADecompressor, ASource, ASourceSize, nil, ADest, ADestCapacity, ADestSize, AIsCancelled);
  finally
    ADecompressor.Free;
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
// TFrameCompressStream
//**************************************************************************************************

destructor TFrameCompressStream.Destroy;
begin
  try
    if Assigned(FDest) then
      Finish;
  finally
    FreeMem(FOutBuffer);
  end;
  inherited Destroy;
end;

procedure TFrameCompressStream.CreateOutBuffer(ASize: size_t);
begin
  GetMem(FOutBuffer, ASize);
  FOutBufferSize := ASize;
end;

procedure TFrameCompressStream.WriteOutBuffer(ASize: size_t);
begin
  if ASize > 0 then
    FDest.WriteBuffer(FOutBuffer^, NativeInt(ASize));
end;

procedure TFrameCompressStream.Start;
begin
  if FIsStarted then Exit;
  FIsStarted := True;
  StartFrame;
end;

procedure TFrameCompressStream.Finish;
begin
  if FFinished then Exit;
  FFinished := True; // also when something below fails
  Start; // nothing was written: an empty frame. Other programs don't accept an empty file.
  EndFrame;
end;

function TFrameCompressStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := 0; // Make compiler happy;
  RaiseLastOSError(ERROR_INVALID_FUNCTION);
end;

function TFrameCompressStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0; // Make compiler happy;
  RaiseLastOSError(ERROR_INVALID_FUNCTION);
end;

function TFrameCompressStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := ACount;
  if ACount = 0 then Exit;
  if FFinished then
    raise EWriteError.CreateRes(@SAlreadyFinished);
  FFinished := True; // stays so if something below fails: a frame with missing data can't be continued
  Start;
  CompressData(ABuffer, ACount);
  FFinished := False;
end;

//**************************************************************************************************
// TFrameDecompressStream
//**************************************************************************************************

constructor TFrameDecompressStream.Create(ASource: TStream);
begin
  inherited Create;
  FSource := ASource;
  FInBufferSize := CopyBufferSize;
  FOutBufferSize := CopyBufferSize;
end;

destructor TFrameDecompressStream.Destroy;
begin
  FreeMem(FInBuffer);
  FreeMem(FOutBuffer);
  FreeMem(FSeekBuffer);
  inherited Destroy;
end;

function TFrameDecompressStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
var
  SeekSizeTotal: Int64;
  SeekSize: Integer;
begin
  if (AOrigin <> soCurrent) or (AOffset < 0) then
    begin
      Result := 0; // Make compiler happy;
      RaiseLastOSError(ERROR_INVALID_FUNCTION);
    end
  else
    begin
      if (AOffset > 0) and not Assigned(FSeekBuffer) then
        GetMem(FSeekBuffer, CopyBufferSize);
      SeekSizeTotal := AOffset;
      while SeekSizeTotal > 0 do
        begin
          if SeekSizeTotal > CopyBufferSize then SeekSize := CopyBufferSize
                                            else SeekSize := SeekSizeTotal;
          SeekSize := Read(FSeekBuffer^, SeekSize);
          if SeekSize = 0 then Break;
          Dec(SeekSizeTotal, SeekSize);
        end;
      Result := FPosition;
    end;
end;

function TFrameDecompressStream.Read(var ABuffer; ACount: Longint): Longint;
var
  Buffer: PByte;
  Count: Integer;
  ReadSize, WriteSize: size_t;
  InsideFrame: Boolean;
begin
  Result := 0;
  if ACount = 0 then Exit;

  if not FIsStarted then
    begin
      StartDecompress;
      ReallocMem(FInBuffer, FInBufferSize);
      ReallocMem(FOutBuffer, FOutBufferSize);
      FIsStarted := True;
    end;

  Buffer := @ABuffer;
  while ACount > 0 do
    begin
      if FOutCount > 0 then
        begin
          if FOutCount > size_t(ACount) then Count := ACount
                                        else Count := FOutCount;
          Move(FOutPos^, Buffer^, Count);
          Inc(FOutPos, Count);
          Dec(FOutCount, Count);
          Inc(Buffer, Count);
          Dec(ACount, Count);
          Inc(Result, Count);
          Inc(FPosition, Count);
          Continue;
        end;

      if FInCount = 0 then
        begin
          FInCount := ReadSource(FSource, FInBuffer, FInBufferSize);
          FInPos := FInBuffer;
        end;

      // Also when there is nothing more to read: the DLL can still have some data in its own buffers
      ReadSize := FInCount;
      WriteSize := FOutBufferSize;
      InsideFrame := DecompressData(FInPos, ReadSize, FOutBuffer, WriteSize);
      // Without any progress the result only tells what the next frame would need
      if (ReadSize > 0) or (WriteSize > 0) then
        FIsInsideFrame := InsideFrame;
      if (FInCount = 0) and (WriteSize = 0) then
        begin
          if FIsInsideFrame then
            raise EReadError.CreateRes(@SIncompleteData);
          Break;
        end;

      Inc(FInPos, ReadSize);
      Dec(FInCount, ReadSize);
      FOutPos := FOutBuffer;
      FOutCount := WriteSize;
    end;
end;

function TFrameDecompressStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := 0; // Make compiler happy;
  RaiseLastOSError(ERROR_INVALID_FUNCTION);
end;

//**************************************************************************************************
// TLastError
//**************************************************************************************************

procedure TLastError.Clear;
begin
  FText[0] := #0;
end;

function TLastError.Failed(E: Exception): Boolean;
begin
  StrPLCopy(FText, E.ClassName + ': ' + E.Message, Length(FText) - 1);
  Result := False;
end;

function TLastError.Text: string;
begin
  Result := FText;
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
