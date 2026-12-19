unit LZ4;

{$I CompressionPlatform.inc}

interface

uses
  Classes, SysUtils, LZ4Lib, CompressionPlatform, CompressionBase, ArchiveBase;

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
  const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;
function LZ4CompressStream(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;
function LZ4DecompressStream(ASource, ADest: TStream; ACount: Int64 = 0;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;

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
  const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ALevel: Integer;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; const AOption: TLZ4CompressOptions;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; ALevel: Integer;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AOption: TLZ4CompressOptions; const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;
function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;

// ASource must have whole compressed data: anything missing from the end, or extra after it, is an error.
// A few bytes can decompress to gigabytes. If the data isn't from a trusted source, use your own buffer: it sets the limit.
function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;
function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;
function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AIsCancelled: TIsCancelledFunc = nil): Boolean; overload;

// The most bytes that ASourceSize bytes can take when compressed. 0 = failed, see LZ4LastError.
function LZ4MaxCompressedSize(ASourceSize: NativeInt): NativeInt;

// Why the last call of the functions above on the current thread returned False ("ExceptionClass: message"),
// or '' when it succeeded or was cancelled. Kept per thread, like GetLastError.
function LZ4LastError: string;

type
  TLZ4CompressStream = class(TFrameCompressStream)
  private
    FOptions: TLZ4CompressOptions;
    FContext: LZ4F_cctx;
  protected
    procedure StartFrame; override;
    procedure CompressData(const ABuffer; ACount: Integer); override;
    procedure EndFrame; override;
  public
    class function MaxLevel: Integer;
    // The constructors raise an exception if the level or another option is not valid
    constructor Create(ADest: TStream; ALevel: Integer); overload;
    constructor Create(ADest: TStream; const AOption: TLZ4CompressOptions); overload;
    destructor Destroy; override;
  end;

  TLZ4DecompressStream = class(TFrameDecompressStream)
  private
    FContext: LZ4F_dctx;
  protected
    procedure StartDecompress; override;
    function DecompressData(ASource: Pointer; var ASourceSize: size_t; ADest: Pointer; var ADestSize: size_t): Boolean; override;
  public
    destructor Destroy; override;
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

const
  BlockSize64KB  = 64 * 1024;
  BlockSize256KB = 256 * 1024;
  BlockSize1MB   = 1024 * 1024;

resourcestring
  SNoMultiThreading = 'Incorrect parameter Workers with value: %d. The loaded liblz4 is older than 1.11 and has ' +
    'no multi-threading support, only 0 (single-threaded) is allowed';

threadvar
  GLZ4LastError: TLastError;

function LZ4LastError: string;
begin
  Result := GLZ4LastError.Text;
end;

function LZ4CompressStream(ASource, ADest: TStream; const AOption: TLZ4CompressOptions; ACount: Int64 = 0;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;
begin
  GLZ4LastError.Clear;
  try
    Result := CompressFromStream(TLZ4CompressStream.Create(ADest, AOption), ASource, ACount, AIsCancelled);
  except
    on E: Exception do
      Result := GLZ4LastError.Failed(E);
  end;
end;

function LZ4CompressStream(ASource, ADest: TStream; ALevel: Integer; ACount: Int64 = 0;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Result := LZ4CompressStream(ASource, ADest, Options, ACount, AIsCancelled);
end;

function LZ4DecompressStream(ASource, ADest: TStream; ACount: Int64 = 0;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;
begin
  GLZ4LastError.Clear;
  try
    Result := DecompressToStream(TLZ4DecompressStream.Create(ASource), ADest, ACount, AIsCancelled);
  except
    on E: Exception do
      Result := GLZ4LastError.Failed(E);
  end;
end;

//**************************************************************************************************
// Data in memory
//**************************************************************************************************

function DoCompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; const AOption: TLZ4CompressOptions;
  const AIsCancelled: TIsCancelledFunc): Boolean;
var
  Options: TLZ4CompressOptions;
begin
  CheckMemory(ASource, ASourceSize);
  Options := AOption;
  if (Options.BlockSize = 0) and (ASourceSize < Options.BlockSizeMax) then
    Options.BlockSize := ASourceSize; // rounded up. Smaller blocks need less memory, and one is enough for all the data
  Result := CompressFromMemory(TLZ4CompressStream.Create(ADest, Options), ASource, ASourceSize, AIsCancelled);
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; const AOption: TLZ4CompressOptions;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;
begin
  GLZ4LastError.Clear;
  try
    Result := DoCompressMemory(ASource, ASourceSize, ADest, AOption, AIsCancelled);
  except
    on E: Exception do
      Result := GLZ4LastError.Failed(E);
  end;
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream; ALevel: Integer;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Result := LZ4CompressMemory(ASource, ASourceSize, ADest, Options, AIsCancelled);
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; const AOption: TLZ4CompressOptions;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;
var
  Dest: TResultStream;
begin
  GLZ4LastError.Clear;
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
      Result := GLZ4LastError.Failed(E);
  end;
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes; ALevel: Integer;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Result := LZ4CompressMemory(ASource, ASourceSize, ADest, Options, AIsCancelled);
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AOption: TLZ4CompressOptions; const AIsCancelled: TIsCancelledFunc = nil): Boolean;
var
  Dest: TBufferStream;
begin
  ADestSize := 0;
  GLZ4LastError.Clear;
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
      Result := GLZ4LastError.Failed(E);
  end;
end;

function LZ4CompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; ALevel: Integer; const AIsCancelled: TIsCancelledFunc = nil): Boolean;
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Result := LZ4CompressMemory(ASource, ASourceSize, ADest, ADestCapacity, ADestSize, Options, AIsCancelled);
end;

function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: TStream;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;
begin
  GLZ4LastError.Clear;
  try
    Result := DecompressMemoryToStream(TLZ4DecompressStream.Create(nil), ASource, ASourceSize, ADest, AIsCancelled);
  except
    on E: Exception do
      Result := GLZ4LastError.Failed(E);
  end;
end;

function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; var ADest: TBytes;
  const AIsCancelled: TIsCancelledFunc = nil): Boolean;
var
  Dest: TResultStream;
begin
  GLZ4LastError.Clear;
  try
    Dest := TResultStream.Create;
    try
      Result := DecompressMemoryToStream(TLZ4DecompressStream.Create(nil), ASource, ASourceSize, Dest, AIsCancelled);
      if Result then
        Dest.MoveTo(ADest);
    finally
      Dest.Free;
    end;
  except
    on E: Exception do
      Result := GLZ4LastError.Failed(E);
  end;
end;

function LZ4DecompressMemory(ASource: Pointer; ASourceSize: NativeInt; ADest: Pointer; ADestCapacity: NativeInt;
  out ADestSize: NativeInt; const AIsCancelled: TIsCancelledFunc = nil): Boolean;
begin
  GLZ4LastError.Clear;
  try
    Result := DecompressMemoryToBuffer(TLZ4DecompressStream.Create(nil), ASource, ASourceSize, ADest, ADestCapacity, ADestSize,
      AIsCancelled);
  except
    on E: Exception do
    begin
      ADestSize := 0;
      Result := GLZ4LastError.Failed(E);
    end;
  end;
end;

function LZ4MaxCompressedSize(ASourceSize: NativeInt): NativeInt;
var
  Preferences: LZ4F_preferences_t;
begin
  GLZ4LastError.Clear;
  try
    if ASourceSize < 0 then
      raise EArgumentException.CreateRes(@SInvalidMemory);
    // The options that add the most extra data
    FillChar(Preferences, SizeOf(Preferences), 0);
    Preferences.frameInfo.blockSizeID := LZ4F_max64KB;
    Preferences.frameInfo.contentChecksumFlag := LZ4F_contentChecksumEnabled;
    Preferences.frameInfo.blockChecksumFlag := LZ4F_blockChecksumEnabled;
    Result := LZ4FCheck(sLZ4F_compressFrameBound, LZ4F_compressFrameBound(ASourceSize, @Preferences));
  except
    on E: Exception do
    begin
      GLZ4LastError.Failed(E);
      Result := 0;
    end;
  end;
end;

//**************************************************************************************************
// TLZ4CompressOptions
//**************************************************************************************************

procedure TLZ4CompressOptions.Init;
begin
  FillChar(Self, SizeOf(Self), 0);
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
    Result := {$IF SizeOf(Pointer) = 8}1024{$ELSE}128{$IFEND};
end;

procedure TLZ4CompressOptions.Check;
begin
  CheckParameter('CompressionLevel', CompressionLevel, CompressionLevelMin, CompressionLevelMax);
  CheckParameter('BlockSize',        BlockSize,        BlockSizeMin,        BlockSizeMax);
  if (Workers > 0) and (WorkersMax = 0) then
    raise Exception.CreateResFmt(@SNoMultiThreading, [Workers]);
  CheckParameter('Workers',          Workers,          WorkersMin,          WorkersMax);
end;

//**************************************************************************************************
// TLZ4CompressStream
//**************************************************************************************************

class function TLZ4CompressStream.MaxLevel: Integer;
begin
  Result := LZ4F_compressionLevel_max;
end;

constructor TLZ4CompressStream.Create(ADest: TStream; ALevel: Integer);
var
  Options: TLZ4CompressOptions;
begin
  Options.Init;
  Options.CompressionLevel := ALevel;
  Create(ADest, Options);
end;

constructor TLZ4CompressStream.Create(ADest: TStream; const AOption: TLZ4CompressOptions);
begin
  inherited Create;
  AOption.Check; // liblz4 itself accepts any level, so a wrong one would go unnoticed
  FOptions := AOption;
  FDest := ADest; // last: Destroy writes nothing if the constructor failed before this
end;

destructor TLZ4CompressStream.Destroy;
begin
  try
    inherited Destroy; // may still write the end of the frame
  finally
    if Assigned(FContext) then
      LZ4F_freeCompressionContext(FContext);
  end;
end;

procedure TLZ4CompressStream.StartFrame;
const
  BlockModes: array[Boolean] of LZ4F_blockMode_t = (LZ4F_blockLinked, LZ4F_blockIndependent);
  ContentChecksums: array[Boolean] of LZ4F_contentChecksum_t = (LZ4F_noContentChecksum, LZ4F_contentChecksumEnabled);
  BlockChecksums: array[Boolean] of LZ4F_blockChecksum_t = (LZ4F_noBlockChecksum, LZ4F_blockChecksumEnabled);
var
  Preferences: LZ4F_preferences_t;
begin
  FillChar(Preferences, SizeOf(Preferences), 0);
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

  CreateOutBuffer(LZ4F_compressBound(CopyBufferSize, @Preferences) + 30 {LZ4_HEADER_SIZE + LZ4_FOOTER_SIZE});

  LZ4FCheck(sLZ4F_createCompressionContext, LZ4F_createCompressionContext(FContext, LZ4F_getVersion));
  if not Assigned(FContext) then
    OutOfMemoryError;
  WriteOutBuffer(LZ4FCheck(sLZ4F_compressBegin, LZ4F_compressBegin(FContext, FOutBuffer, FOutBufferSize, @Preferences)));
end;

procedure TLZ4CompressStream.CompressData(const ABuffer; ACount: Integer);
var
  BufferIn: PByte;
  CopySize: Integer;
begin
  BufferIn := @ABuffer;
  while ACount > 0 do
    begin
      if ACount > CopyBufferSize then CopySize := CopyBufferSize
                                 else CopySize := ACount;
      // nil = default options: LZ4 must not expect that the caller's buffer stays unchanged after this call
      WriteOutBuffer(LZ4FCheck(sLZ4F_compressUpdate,
        LZ4F_compressUpdate(FContext, FOutBuffer, FOutBufferSize, BufferIn, CopySize, nil)));
      Dec(ACount, CopySize);
      Inc(BufferIn, CopySize);
    end;
end;

procedure TLZ4CompressStream.EndFrame;
var
  R: size_t;
begin
  // With worker threads there can be more data left than fits in the buffer: a full buffer means that there may be more.
  // The last parameter is LZ4F_compressOptions_t, not the preferences: nil = default options
  repeat
    R := LZ4FCheck(sLZ4F_flush, LZ4F_flush(FContext, FOutBuffer, FOutBufferSize, nil));
    WriteOutBuffer(R);
  until R < FOutBufferSize;

  repeat
    R := LZ4FCheck(sLZ4F_compressEnd, LZ4F_compressEnd(FContext, FOutBuffer, FOutBufferSize, nil));
    WriteOutBuffer(R);
  until R < FOutBufferSize;
end;

//**************************************************************************************************
// TLZ4DecompressStream
//**************************************************************************************************

destructor TLZ4DecompressStream.Destroy;
begin
  if Assigned(FContext) then
    LZ4F_freeDecompressionContext(FContext);
  inherited Destroy;
end;

procedure TLZ4DecompressStream.StartDecompress;
begin
  if not Assigned(FContext) then
    LZ4FCheck(sLZ4F_createDecompressionContext, LZ4F_createDecompressionContext(FContext, LZ4F_getVersion));
end;

function TLZ4DecompressStream.DecompressData(ASource: Pointer; var ASourceSize: size_t; ADest: Pointer;
  var ADestSize: size_t): Boolean;
begin
  Result := LZ4FCheck(sLZ4F_decompress,
    LZ4F_decompress(FContext, ADest, ADestSize, ASource, ASourceSize, nil)) <> 0; // 0 = end of a frame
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
