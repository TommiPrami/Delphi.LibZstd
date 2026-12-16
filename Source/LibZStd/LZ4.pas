unit LZ4;

interface

uses
  Windows, Classes, SysUtils, LZ4Lib, ArchiveBase;

type
  TLZ4CompressOptions = record
    CompressionLevel: Integer;  (* 0 = default (fast mode), 1..CompressionLevelMax = better and slower compression.
                                 * Negative values are faster than the default, but compress less. *)
    BlockSize: Integer;         (* Maximum size of a block in bytes. LZ4 supports 64 KB, 256 KB, 1 MB and 4 MB:
                                 * other values are rounded up to the next supported size.
                                 * Larger blocks compress slightly better, but need more memory on both sides.
                                 * Special: value 0 means 4 MB. *)
    IndependentBlocks: Boolean; (* False: blocks use data of the previous blocks, which compresses better, especially with small blocks.
                                 * True: some LZ4 decoders are only compatible with independent blocks. *)
    ContentChecksum: Boolean;   (* A 32-bits checksum of the uncompressed data is written at end of frame (default: True) *)
    BlockChecksum: Boolean;     (* A 32-bits checksum of the compressed data is written after each block (default: True) *)
    Workers: Integer;           (* How many threads compress in parallel. 0 = single-threaded (default).
                                 * More threads are faster, but need more memory. The compressed data is the same with any
                                 * number of threads from 1 up, but slightly different with 0.
                                 * Needs liblz4 1.11 or newer (WorkersMax = 0 with older ones), where this is still experimental.
                                 * If liblz4 was built without multi-threading, this works but is no faster. *)
    procedure Init;
    function CompressionLevelMin: Integer; inline;
    function CompressionLevelMax: Integer; inline;
    function BlockSizeMin: Integer; inline;
    function BlockSizeMax: Integer; inline;
    function WorkersMin: Integer; inline;
    function WorkersMax: Integer;
    procedure Check;
  end;

// These functions never raise exceptions.
// Result: True  = all data was processed.
//         False = cancelled or failed; ADest then holds incomplete data and the caller should discard it.
//                 - Cancelled: AIsCancelled (optional, called between 64 KB chunks) returned True;
//                   LZ4LastError is then empty.
//                 - Failed: invalid parameters, corrupt or incomplete input, I/O error, out of memory...;
//                   LZ4LastError holds the reason.
// Safe to call from a background thread as long as the AIsCancelled callback is.
function LZ4CompressStream(ASource, ADest: TStream; const AOption: TLZ4CompressOptions; ACount: Int64 = 0;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;
function LZ4CompressStream(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;
function LZ4DecompressStream(ASource, ADest: TStream; ACount: Int64 = 0;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;

// The same for data in memory: ASource points to ASourceSize bytes. These never raise exceptions either.
// The compressed data is the same format, so it can also be decompressed with the functions above, and the other way round.
//
// The result goes to one of these:
// - ADest: TStream  written to the current position.
// - ADest: TBytes   gets the right length. It can be the same array that ASource points to. Not changed on failure.
// - ADest: Pointer  your own buffer of ADestCapacity bytes, which must not overlap with ASource. ADestSize = bytes used,
//                   or 0 on failure. Fails if the result doesn't fit.
//                   LZ4MaxCompressedSize tells how big the buffer must be, so that compressed data always fits.
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; const AOption: TLZ4CompressOptions;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ALevel: Integer;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; const AOption: TLZ4CompressOptions;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; ALevel: Integer;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AOption: TLZ4CompressOptions; const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;

// ASource must have whole compressed data: anything missing from the end, or extra after it, is an error.
// A few bytes can decompress to gigabytes. If the data isn't from a trusted source, use your own buffer: it sets the limit.
function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;
function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;
function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean> = nil): Boolean; overload;

// The most bytes that ASourceSize bytes can take when compressed. 0 = failed, see LZ4LastError.
function LZ4MaxCompressedSize(ASourceSize: NativeInt): NativeInt;

// Why the last call of the functions above on the current thread returned False ("ExceptionClass: message"),
// or '' when it succeeded or was cancelled. Kept per thread, like GetLastError.
function LZ4LastError: string;

type
  TLZ4CompressStream = class(TCustomCompressStream)
  public
    class function MaxLevel: Integer;
    constructor Create(ADest: TStream; ALevel: Integer); overload; // ALevel in range 0-MaxLevel
    constructor Create(ADest: TStream; const AOption: TLZ4CompressOptions); overload;
    destructor Destroy; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
    procedure Finish; override;
  private
    FDest: TStream;
    FOptions: TLZ4CompressOptions;
    FSourceSize: Int64; // if known beforehand, otherwise 0. Exactly this much must then be written.
    FStreamOutBufferSize: size_t;
    FStreamOutBuffer: Pointer;
    FContext: LZ4F_cctx;
  end;

  TLZ4DecompressStream = class(TStream)
  public
    constructor Create(ASource: TStream);
    destructor Destroy; override;
    function Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64; override;
    function Read(var ABuffer; ACount: Longint): Longint; override;
    function Write(const ABuffer; ACount: Longint): Longint; override;
  private
    FSource: TStream;
    FPosition: Int64;
    FStreamInBufferSize: size_t;
    FStreamInBuffer: PByte;
    FStreamInBufferAvailableSize: size_t;
    FStreamInBufferPos: PByte;
    FStreamOutBufferSize: size_t;
    FStreamOutBuffer: PByte;
    FStreamOutBufferAvailableSize: size_t;
    FStreamOutBufferPos: PByte;
    FContext: LZ4F_dctx;
    FSeekBuffer: Pointer;
    FInsideFrame: Boolean; // the source must not end now
  end;

  // .tar.lz4 archives with several files. Everything common is in the base classes (unit ArchiveBase).
  TLZ4ArchiveCompressor = class(TCustomArchiveCompressor)
  protected
    procedure CheckLevel(ALevel: Integer); override;
    function CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream; override;
  public
    // ADllName: path and file name of the DLL, '' = the default, see LZ4DllName in unit LZ4Lib.
    // The whole program uses the same DLL. Raises an exception if another one is already loaded, or if this one can't be used.
    constructor Create(ADefaultLevel: Integer; const ADllName: string = '');
  end;

  TLZ4ArchiveDecompressor = class(TCustomArchiveDecompressor)
  protected
    function CreateDecompressStream(ASource: TStream): TStream; override;
  public
    constructor Create(const ADllName: string = ''); // ADllName: the same as in TLZ4ArchiveCompressor
  end;

implementation

uses
  MemoryBase;

const
  CopyBufferSize = 65536;
  WorkBufferSize = 128 * 1024;       // for decompressing from memory to a stream
  MaxStepSize    = 4 * 1024 * 1024;  // AIsCancelled is called at least this often when decompressing to memory

  BlockSize64KB  = 64 * 1024;
  BlockSize256KB = 256 * 1024;
  BlockSize1MB   = 1024 * 1024;

resourcestring
  SAlreadyFinished = 'Cannot write: the compressed data is already finished, or an earlier write failed';
  SIncompleteData = 'The compressed data is incomplete: it ends in the middle of a frame';

threadvar
  // Not a string: Delphi doesn't free those when a thread ends
  GLZ4LastError: array[0..511] of Char;

function LZ4LastError: string;
begin
  Result := GLZ4LastError;
end;

function IsCancelled(const AIsCancelled: TFunc<Boolean>): Boolean; inline;
begin
  Result := Assigned(AIsCancelled) and AIsCancelled();
end;

// The Do* functions do the work and may raise; the public functions below turn exceptions into False.

function DoCompressStream(ASource, ADest: TStream; const AOption: TLZ4CompressOptions; ACount: Int64;
  const AIsCancelled: TFunc<Boolean>): Boolean;
var
  Buffer: Pointer;
  CompressStream: TLZ4CompressStream;
  FullStream: Boolean;
  Read: Integer;
begin
  Result := False;
  GetMem(Buffer, CopyBufferSize);
  try
    CompressStream := TLZ4CompressStream.Create(ADest, AOption);
    try
      FullStream := ACount = 0;
      while True do
        begin
          if IsCancelled(AIsCancelled) then
            Exit; // Result = False; the finally blocks still free everything
          if FullStream then
            begin
              Read := ASource.Read(Buffer^, CopyBufferSize);
              if Read = 0 then Break;
              CompressStream.WriteBuffer(Buffer^, Read);
            end
          else
            begin
              if ACount > CopyBufferSize then Read := CopyBufferSize
                                         else Read := ACount;
              ASource.ReadBuffer(Buffer^, Read);
              CompressStream.WriteBuffer(Buffer^, Read);
              Dec(ACount, Read);
              if ACount = 0 then Break;
            end;
        end;
      CompressStream.Finish;
      Result := True;
    finally
      CompressStream.Abandon; // cancelled or failed: write nothing more to ADest
      CompressStream.Free;
    end;
  finally
    FreeMem(Buffer);
  end;
end;

function DoDecompressStream(ASource, ADest: TStream; ACount: Int64; const AIsCancelled: TFunc<Boolean>): Boolean;
var
  Buffer: Pointer;
  DecompressStream: TStream;
  FullStream: Boolean;
  Read: Integer;
begin
  Result := False;
  GetMem(Buffer, CopyBufferSize);
  try
    DecompressStream := TLZ4DecompressStream.Create(ASource);
    try
      FullStream := ACount = 0;
      while True do
        begin
          if IsCancelled(AIsCancelled) then
            Exit; // Result = False; the finally blocks still free everything
          if FullStream then
            begin
              Read := DecompressStream.Read(Buffer^, CopyBufferSize);
              if Read = 0 then Break;
              ADest.WriteBuffer(Buffer^, Read);
            end
          else
            begin
              if ACount > CopyBufferSize then Read := CopyBufferSize
                                         else Read := ACount;
              DecompressStream.ReadBuffer(Buffer^, Read);
              ADest.WriteBuffer(Buffer^, Read);
              Dec(ACount, Read);
              if ACount = 0 then Break;
            end;
        end;
      Result := True;
    finally
      DecompressStream.Free;
    end;
  finally
    FreeMem(Buffer);
  end;
end;

procedure SetLastErrorFromException(E: Exception);
begin
  StrPLCopy(GLZ4LastError, E.ClassName + ': ' + E.Message, Length(GLZ4LastError) - 1);
end;

function LZ4CompressStream(ASource, ADest: TStream; const AOption: TLZ4CompressOptions; ACount: Int64 = 0;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;
begin
  GLZ4LastError := '';
  try
    AOption.Check; // liblz4 itself accepts any level, so a wrong one would go unnoticed
    Result := DoCompressStream(ASource, ADest, AOption, ACount, AIsCancelled);
  except
    on E: Exception do
    begin
      SetLastErrorFromException(E);
      Result := False;
    end;
  end;
end;

function LZ4CompressStream(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Result := LZ4CompressStream(ASource, ADest, Options, ACount, AIsCancelled);
end;

function LZ4DecompressStream(ASource, ADest: TStream; ACount: Int64 = 0;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;
begin
  GLZ4LastError := '';
  try
    Result := DoDecompressStream(ASource, ADest, ACount, AIsCancelled);
  except
    on E: Exception do
    begin
      SetLastErrorFromException(E);
      Result := False;
    end;
  end;
end;

//**************************************************************************************************
// Data in memory
//**************************************************************************************************

function DoCompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; const AOption: TLZ4CompressOptions;
  const AIsCancelled: TFunc<Boolean>): Boolean;
var
  Options: TLZ4CompressOptions;
  CompressStream: TLZ4CompressStream;
  Source: PByte;
  Count: Integer;
begin
  Result := False;
  CheckMemory(ASource, ASourceSize);
  AOption.Check; // liblz4 itself accepts any level, so a wrong one would go unnoticed
  Options := AOption;
  if (Options.BlockSize = 0) and (ASourceSize < Options.BlockSizeMax) then
    Options.BlockSize := ASourceSize; // rounded up. Smaller blocks need less memory, and one is enough for all the data
  CompressStream := TLZ4CompressStream.Create(ADest, Options);
  try
    CompressStream.FSourceSize := ASourceSize;
    Source := ASource;
    while True do
      begin
        if IsCancelled(AIsCancelled) then
          Exit; // Result = False; the finally block still frees everything
        if ASourceSize = 0 then Break;
        if ASourceSize > CopyBufferSize then Count := CopyBufferSize
                                        else Count := ASourceSize;
        CompressStream.WriteBuffer(Source^, Count);
        Inc(Source, Count);
        Dec(ASourceSize, Count);
      end;
    CompressStream.Finish;
    Result := True;
  finally
    CompressStream.Abandon; // cancelled or failed: write nothing more to ADest
    CompressStream.Free;
  end;
end;

// ADest = nil: everything goes straight to ABuffer, and ADestSize tells how much.
// Otherwise ABuffer is only a work buffer, and its contents are written to ADest after every step.
function DoDecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ABuffer: Pointer;
  ABufferSize: NativeInt; out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean>): Boolean; overload;
var
  Context: LZ4F_dctx;
  Source, Buffer: PByte;
  BufferLeft: NativeInt;
  ReadSize, WriteSize: size_t;
  InsideFrame: Boolean;
begin
  Result := False;
  ADestSize := 0;
  CheckMemory(ASource, ASourceSize);
  CheckMemory(ABuffer, ABufferSize);

  Source := ASource;
  Buffer := ABuffer;
  BufferLeft := ABufferSize;
  InsideFrame := False;

  LZ4FCheck(sLZ4F_createDecompressionContext, LZ4F_createDecompressionContext(Context, LZ4F_getVersion));
  try
    while True do
      begin
        if IsCancelled(AIsCancelled) then
          Exit; // Result = False; the finally block still frees everything
        if not InsideFrame and (ASourceSize = 0) then Break;

        ReadSize := ASourceSize;
        WriteSize := BufferLeft;
        if Assigned(AIsCancelled) and (WriteSize > MaxStepSize) then
          WriteSize := MaxStepSize;
        InsideFrame := LZ4FCheck(sLZ4F_decompress,
          LZ4F_decompress(Context, Buffer, WriteSize, Source, ReadSize, nil)) <> 0; // 0 = end of a frame
        if InsideFrame and (ReadSize = 0) and (WriteSize = 0) then // can't continue
          begin
            if BufferLeft = 0 then
              raise EWriteError.CreateRes(@SBufferTooSmall);
            if ASourceSize = 0 then
              raise EReadError.CreateRes(@SIncompleteData);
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
    if not Assigned(ADest) then
      ADestSize := ABufferSize - BufferLeft;
    Result := True;
  finally
    LZ4F_freeDecompressionContext(Context);
  end;
end;

function DoDecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
  const AIsCancelled: TFunc<Boolean>): Boolean; overload;
var
  Buffer: Pointer;
  Size: NativeInt;
begin
  GetMem(Buffer, WorkBufferSize);
  try
    Result := DoDecompressMemory(ASource, ASourceSize, ADest, Buffer, WorkBufferSize, Size, AIsCancelled);
  finally
    FreeMem(Buffer);
  end;
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; const AOption: TLZ4CompressOptions;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;
begin
  GLZ4LastError := '';
  try
    Result := DoCompressMemory(ASource, ASourceSize, ADest, AOption, AIsCancelled);
  except
    on E: Exception do
    begin
      SetLastErrorFromException(E);
      Result := False;
    end;
  end;
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ALevel: Integer;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Result := LZ4CompressMemory(ASource, ASourceSize, ADest, Options, AIsCancelled);
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; const AOption: TLZ4CompressOptions;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;
var
  Dest: TResultStream;
begin
  GLZ4LastError := '';
  try
    Dest := TResultStream.Create;
    try
      Result := DoCompressMemory(ASource, ASourceSize, Dest, AOption, AIsCancelled);
      if Result then
        Dest.MoveTo(ADest);
    finally
      Dest.Free;
    end;
  except
    on E: Exception do
    begin
      SetLastErrorFromException(E);
      Result := False;
    end;
  end;
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; ALevel: Integer;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Result := LZ4CompressMemory(ASource, ASourceSize, ADest, Options, AIsCancelled);
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AOption: TLZ4CompressOptions; const AIsCancelled: TFunc<Boolean> = nil): Boolean;
var
  Dest: TBufferStream;
begin
  ADestSize := 0;
  GLZ4LastError := '';
  try
    Dest := TBufferStream.Create(ADest, ADestCapacity);
    try
      Result := DoCompressMemory(ASource, ASourceSize, Dest, AOption, AIsCancelled);
      if Result then
        ADestSize := Dest.Position;
    finally
      Dest.Free;
    end;
  except
    on E: Exception do
    begin
      SetLastErrorFromException(E);
      Result := False;
    end;
  end;
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TFunc<Boolean> = nil): Boolean;
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Result := LZ4CompressMemory(ASource, ASourceSize, ADest, ADestCapacity, ADestSize, Options, AIsCancelled);
end;

function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;
begin
  GLZ4LastError := '';
  try
    Result := DoDecompressMemory(ASource, ASourceSize, ADest, AIsCancelled);
  except
    on E: Exception do
    begin
      SetLastErrorFromException(E);
      Result := False;
    end;
  end;
end;

function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes;
  const AIsCancelled: TFunc<Boolean> = nil): Boolean;
var
  Dest: TResultStream;
begin
  GLZ4LastError := '';
  try
    Dest := TResultStream.Create;
    try
      Result := DoDecompressMemory(ASource, ASourceSize, Dest, AIsCancelled);
      if Result then
        Dest.MoveTo(ADest);
    finally
      Dest.Free;
    end;
  except
    on E: Exception do
    begin
      SetLastErrorFromException(E);
      Result := False;
    end;
  end;
end;

function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AIsCancelled: TFunc<Boolean> = nil): Boolean;
begin
  GLZ4LastError := '';
  try
    Result := DoDecompressMemory(ASource, ASourceSize, nil, ADest, ADestCapacity, ADestSize, AIsCancelled);
  except
    on E: Exception do
    begin
      ADestSize := 0;
      SetLastErrorFromException(E);
      Result := False;
    end;
  end;
end;

function LZ4MaxCompressedSize(ASourceSize: NativeInt): NativeInt;
var
  Preferences: LZ4F_preferences_t;
begin
  GLZ4LastError := '';
  try
    if ASourceSize < 0 then
      raise EArgumentException.CreateRes(@SInvalidMemory);
    // The options that add the most extra data
    ZeroMemory(@Preferences, SizeOf(Preferences));
    Preferences.frameInfo.blockSizeID := LZ4F_max64KB;
    Preferences.frameInfo.contentChecksumFlag := LZ4F_contentChecksumEnabled;
    Preferences.frameInfo.blockChecksumFlag := LZ4F_blockChecksumEnabled;
    Result := LZ4FCheck(sLZ4F_compressFrameBound, LZ4F_compressFrameBound(ASourceSize, @Preferences));
  except
    on E: Exception do
    begin
      SetLastErrorFromException(E);
      Result := 0;
    end;
  end;
end;

//**************************************************************************************************
// TLZ4CompressOptions
//**************************************************************************************************

procedure TLZ4CompressOptions.Init;
begin
  ZeroMemory(@Self, SizeOf(Self));
  ContentChecksum := True;
  BlockChecksum := True;
end;

function TLZ4CompressOptions.CompressionLevelMin: Integer;
begin
  Result := -65536; // = 1 - LZ4_ACCELERATION_MAX; liblz4 has no function for this
end;

function TLZ4CompressOptions.CompressionLevelMax: Integer;
begin
  Result := LZ4F_compressionLevel_max;
end;

function TLZ4CompressOptions.BlockSizeMin: Integer;
begin
  Result := 1; // rounded up to 64 KB
end;

function TLZ4CompressOptions.BlockSizeMax: Integer;
begin
  Result := 4 * 1024 * 1024;
end;

function TLZ4CompressOptions.WorkersMin: Integer;
begin
  Result := 0;
end;

function TLZ4CompressOptions.WorkersMax: Integer;
const
  FirstVersionWithWorkers = 11100; // 1.11.0
begin
  // The highest values that liblz4 uses. It has no function for this.
  if LZ4_versionNumber < FirstVersionWithWorkers then
    Result := 0
  else
    Result := {$IFDEF WIN64}1024{$ELSE}128{$ENDIF};
end;

procedure TLZ4CompressOptions.Check;

  procedure CheckParam(const AName: string; AValue, AMin, AMax: Integer);
  begin
    if AValue = 0 then // 0 always means "use default"
      Exit;
    if (AValue < AMin) or (AValue > AMax) then
      raise Exception.CreateFmt('Incorrect parameter %s with value: %d (allowed range %d..%d)', [AName, AValue, AMin, AMax]);
  end;

begin
  CheckParam('CompressionLevel', CompressionLevel, CompressionLevelMin, CompressionLevelMax);
  CheckParam('BlockSize',        BlockSize,        BlockSizeMin,        BlockSizeMax);
  if (Workers > 0) and (WorkersMax = 0) then
    raise Exception.CreateFmt('Incorrect parameter Workers with value: %d. The loaded liblz4 is older than 1.11 and has ' +
      'no multi-threading support, only 0 (single-threaded) is allowed', [Workers]);
  CheckParam('Workers',          Workers,          WorkersMin,          WorkersMax);
end;

//**************************************************************************************************
// TLZ4CompressStream
//**************************************************************************************************

class function TLZ4CompressStream.MaxLevel: Integer;
begin
  Result := LZ4F_compressionLevel_max;
end;

constructor TLZ4CompressStream.Create(ADest: TStream; ALevel: Integer);
begin
  inherited Create;
  FOptions.Init;
  FDest := ADest;
  FOptions.CompressionLevel := ALevel;
  if FOptions.CompressionLevel < 0 then FOptions.CompressionLevel := 0;
  if FOptions.CompressionLevel > MaxLevel then FOptions.CompressionLevel := MaxLevel;
end;

constructor TLZ4CompressStream.Create(ADest: TStream; const AOption: TLZ4CompressOptions);
begin
  Create(ADest, AOption.CompressionLevel);
  FOptions := AOption;
  if FOptions.Workers < 0 then FOptions.Workers := 0;
  if FOptions.Workers > FOptions.WorkersMax then FOptions.Workers := FOptions.WorkersMax;
end;

destructor TLZ4CompressStream.Destroy;
begin
  try
    Finish;
  finally
    if Assigned(FContext) then
      LZ4F_freeCompressionContext(FContext);
    if Assigned(FStreamOutBuffer) then
      FreeMem(FStreamOutBuffer);
  end;
  inherited Destroy;
end;

procedure TLZ4CompressStream.Finish;
var
  R: size_t;
begin
  if FFinished then Exit;
  FFinished := True; // also when something below fails
  if not Assigned(FContext) then Exit; // nothing was written

  // With worker threads there can be more data left than fits in the buffer: a full buffer means that there may be more.
  // The last parameter is LZ4F_compressOptions_t, not the preferences: nil = default options
  repeat
    R := LZ4FCheck(sLZ4F_flush, LZ4F_flush(FContext, FStreamOutBuffer, FStreamOutBufferSize, nil));
    if R > 0 then
      FDest.WriteBuffer(FStreamOutBuffer^, R);
  until R < FStreamOutBufferSize;

  repeat
    R := LZ4FCheck(sLZ4F_compressEnd, LZ4F_compressEnd(FContext, FStreamOutBuffer, FStreamOutBufferSize, nil));
    if R > 0 then
      FDest.WriteBuffer(FStreamOutBuffer^, R);
  until R < FStreamOutBufferSize;
end;

function TLZ4CompressStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
begin
  Result := 0; // Make compiler happy;
  RaiseLastOSError(ERROR_INVALID_FUNCTION);
end;

function TLZ4CompressStream.Read(var ABuffer; ACount: Longint): Longint;
begin
  Result := 0; // Make compiler happy;
  RaiseLastOSError(ERROR_INVALID_FUNCTION);
end;

function TLZ4CompressStream.Write(const ABuffer; ACount: Longint): Longint;
const
  BlockModes: array[Boolean] of LZ4F_blockMode_t = (LZ4F_blockLinked, LZ4F_blockIndependent);
  ContentChecksums: array[Boolean] of LZ4F_contentChecksum_t = (LZ4F_noContentChecksum, LZ4F_contentChecksumEnabled);
  BlockChecksums: array[Boolean] of LZ4F_blockChecksum_t = (LZ4F_noBlockChecksum, LZ4F_blockChecksumEnabled);
var
  Preferences: LZ4F_preferences_t;
  BufferIn: PByte;
  R: size_t;
  CopySize: Integer;
begin
  Result := ACount;
  if ACount = 0 then Exit;
  if FFinished then
    raise EWriteError.CreateRes(@SAlreadyFinished);
  FFinished := True; // stays so if something below fails: a frame with missing data can't be continued

  if not Assigned(FContext) then
    begin
      ZeroMemory(@Preferences, SizeOf(Preferences));
      Preferences.compressionLevel := FOptions.CompressionLevel;
      if (FOptions.BlockSize = 0) or (FOptions.BlockSize > BlockSize1MB) then
        Preferences.frameInfo.blockSizeID := LZ4F_max4MB
      else
      if FOptions.BlockSize > BlockSize256KB then
        Preferences.frameInfo.blockSizeID := LZ4F_max1MB
      else
      if FOptions.BlockSize > BlockSize64KB then
        Preferences.frameInfo.blockSizeID := LZ4F_max256KB
      else
        Preferences.frameInfo.blockSizeID := LZ4F_max64KB;
      Preferences.frameInfo.blockMode := BlockModes[FOptions.IndependentBlocks];
      Preferences.frameInfo.contentChecksumFlag := ContentChecksums[FOptions.ContentChecksum];
      Preferences.frameInfo.blockChecksumFlag := BlockChecksums[FOptions.BlockChecksum];
      Preferences.frameInfo.contentSize := FSourceSize;
      Preferences.nbWorkers := FOptions.Workers;

      if not Assigned(FStreamOutBuffer) then
        begin
          FStreamOutBufferSize := LZ4F_compressBound(CopyBufferSize, @Preferences) + 30 {LZ4_HEADER_SIZE + LZ4_FOOTER_SIZE};
          GetMem(FStreamOutBuffer, FStreamOutBufferSize);
        end;

      LZ4FCheck(sLZ4F_createCompressionContext, LZ4F_createCompressionContext(FContext, LZ4F_getVersion));
      if not Assigned(FContext) then
        raise EOutOfMemory.Create('');
      R := LZ4FCheck(sLZ4F_compressBegin, LZ4F_compressBegin(FContext, FStreamOutBuffer, FStreamOutBufferSize, @Preferences));
      if R > 0 then
        FDest.WriteBuffer(FStreamOutBuffer^, R);
    end;

  BufferIn := @ABuffer;
  while ACount > 0 do
    begin
      if ACount > CopyBufferSize then CopySize := CopyBufferSize
                                 else CopySize := ACount;
      // nil = default options: LZ4 must not expect that the caller's buffer stays unchanged after this call
      R := LZ4FCheck(sLZ4F_compressUpdate, LZ4F_compressUpdate(FContext, FStreamOutBuffer, FStreamOutBufferSize, BufferIn, CopySize, nil));
      if R > 0 then
        FDest.WriteBuffer(FStreamOutBuffer^, R);
      Dec(ACount, CopySize);
      Inc(BufferIn, CopySize);
    end;

  FFinished := False;
end;

//**************************************************************************************************
// TLZ4DecompressStream
//**************************************************************************************************

constructor TLZ4DecompressStream.Create(ASource: TStream);
begin
  inherited Create;
  FSource := ASource;
end;

destructor TLZ4DecompressStream.Destroy;
begin
  if Assigned(FContext) then
    LZ4F_freeDecompressionContext(FContext);
  if Assigned(FStreamInBuffer) then
    FreeMem(FStreamInBuffer);
  if Assigned(FStreamOutBuffer) then
    FreeMem(FStreamOutBuffer);
  if Assigned(FSeekBuffer) then
    FreeMem(FSeekBuffer);
  inherited Destroy;
end;

function TLZ4DecompressStream.Seek(const AOffset: Int64; AOrigin: TSeekOrigin): Int64;
const
  SeekBufferSize = 65536;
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
      if AOffset > 0 then
        begin
          if not Assigned(FSeekBuffer) then
            GetMem(FSeekBuffer, SeekBufferSize);
          SeekSizeTotal := AOffset;
          while SeekSizeTotal > 0 do
            begin
              if SeekSizeTotal >= SeekBufferSize then SeekSize := SeekBufferSize
                                                 else SeekSize := SeekSizeTotal;
              SeekSize := Read(FSeekBuffer^, SeekSize);
              if SeekSize = 0 then
                Break;
              Dec(SeekSizeTotal, SeekSize);
            end;
        end;
      Result := FPosition;
    end;
end;

function TLZ4DecompressStream.Read(var ABuffer; ACount: Longint): Longint;
var
  AvailableOutSize: size_t;
  Read: size_t;
  BufferOut: PByte;
begin
  Result := 0;
  if ACount = 0 then Exit;

  if not Assigned(FContext) then
    LZ4FCheck(sLZ4F_createDecompressionContext, LZ4F_createDecompressionContext(FContext, LZ4F_getVersion));

  if not Assigned(FStreamInBuffer) then
    begin
      FStreamInBufferSize := CopyBufferSize;
      GetMem(FStreamInBuffer, FStreamInBufferSize);
    end;

  if not Assigned(FStreamOutBuffer) then
    begin
      FStreamOutBufferSize := CopyBufferSize;
      GetMem(FStreamOutBuffer, FStreamOutBufferSize);
    end;

  BufferOut := @ABuffer;
  while ACount > 0 do
    begin
      AvailableOutSize := FStreamOutBufferAvailableSize;
      if AvailableOutSize > size_t(ACount) then
        AvailableOutSize := ACount;
      if AvailableOutSize > 0 then
        begin
          CopyMemory(BufferOut, FStreamOutBufferPos, AvailableOutSize);
          Dec(FStreamOutBufferAvailableSize, AvailableOutSize);
          Inc(FStreamOutBufferPos, AvailableOutSize);
          Inc(BufferOut, AvailableOutSize);
          Dec(ACount, AvailableOutSize);
          Inc(Result, AvailableOutSize);
          Inc(FPosition, AvailableOutSize);
          if ACount = 0 then Break;
        end;

      if FStreamInBufferAvailableSize = 0 then
        begin
          FStreamInBufferAvailableSize := FSource.Read(FStreamInBuffer^, FStreamInBufferSize);
          FStreamInBufferPos := FStreamInBuffer;
        end;
      if FStreamInBufferAvailableSize = 0 then
        begin
          if FInsideFrame then
            raise EReadError.CreateRes(@SIncompleteData);
          Break;
        end;

      Read := FStreamInBufferAvailableSize;
      AvailableOutSize := FStreamOutBufferSize - FStreamOutBufferAvailableSize;
      FInsideFrame := LZ4FCheck(sLZ4F_decompress,
        LZ4F_decompress(FContext, FStreamOutBuffer, AvailableOutSize, FStreamInBufferPos, Read, nil)) <> 0; // 0 = end of a frame
      Inc(FStreamInBufferPos, Read);
      FStreamInBufferAvailableSize := FStreamInBufferAvailableSize - Read;
      FStreamOutBufferPos := FStreamOutBuffer;
      FStreamOutBufferAvailableSize := AvailableOutSize;

      if FStreamOutBufferAvailableSize > 0 then
        begin
          AvailableOutSize := FStreamOutBufferAvailableSize;
          if AvailableOutSize > size_t(ACount) then
            AvailableOutSize := ACount;
          if AvailableOutSize > 0 then
            CopyMemory(BufferOut, FStreamOutBufferPos, AvailableOutSize);
          Dec(FStreamOutBufferAvailableSize, AvailableOutSize);
          Inc(FStreamOutBufferPos, AvailableOutSize);
          Inc(BufferOut, AvailableOutSize);
          Dec(ACount, AvailableOutSize);
          Inc(Result, AvailableOutSize);
          Inc(FPosition, AvailableOutSize);
        end;
    end;

end;

function TLZ4DecompressStream.Write(const ABuffer; ACount: Longint): Longint;
begin
  Result := 0; // Make compiler happy;
  RaiseLastOSError(ERROR_INVALID_FUNCTION);
end;

//**************************************************************************************************
// TLZ4ArchiveCompressor
//**************************************************************************************************

constructor TLZ4ArchiveCompressor.Create(ADefaultLevel: Integer; const ADllName: string);
begin
  if ADllName <> '' then
    LZ4LoadDll(ADllName); // first: checking the level needs the DLL
  inherited Create(ADefaultLevel);
end;

procedure TLZ4ArchiveCompressor.CheckLevel(ALevel: Integer);
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Options.Check;
end;

function TLZ4ArchiveCompressor.CreateCompressStream(ADest: TStream; ALevel: Integer): TCustomCompressStream;
var
  Options: TLZ4CompressOptions;
begin
  Options.Init; // checksums are on by default
  Options.CompressionLevel := ALevel;
  Result := TLZ4CompressStream.Create(ADest, Options);
end;

//**************************************************************************************************
// TLZ4ArchiveDecompressor
//**************************************************************************************************

constructor TLZ4ArchiveDecompressor.Create(const ADllName: string);
begin
  if ADllName <> '' then
    LZ4LoadDll(ADllName);
  inherited Create;
end;

function TLZ4ArchiveDecompressor.CreateDecompressStream(ASource: TStream): TStream;
begin
  Result := TLZ4DecompressStream.Create(ASource);
end;

end.
