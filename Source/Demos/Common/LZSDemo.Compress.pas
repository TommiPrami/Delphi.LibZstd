unit LZSDemo.Compress;

// What the Simple demo does, without its window: compressing a file in the background with one or more settings

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}

interface

uses
  SysUtils, Classes;

type
  TCompressJob = record
    Level: Integer;
    Threads: Integer;
  end;

  TLogEvent = procedure(const AText: string) of object;
  TJobEvent = procedure(const AJob: TCompressJob) of object;

  // Runs the jobs one after another. Terminate cancels them.
  // All events run in the main thread. OnTerminate is the last one, and Summary is ready then.
  TCompressThread = class(TThread)
  private
    FFileName: string;
    FIsBenchmark: Boolean;
    FJob: TCompressJob;
    FJobs: TArray<TCompressJob>;
    FLogText: string;
    FOnJobStarted: TJobEvent;
    FOnLog: TLogEvent;
    FSummary: string;
    procedure DoJobStarted;
    procedure DoLog;
    function IsCancelled: Boolean;
    procedure Log(const AText: string);
    function RunJobs: string;
  protected
    procedure Execute; override;
  public
    constructor Create(const AFileName: string; const AJobs: TArray<TCompressJob>; AIsBenchmark: Boolean;
      AOnLog: TLogEvent; AOnJobStarted: TJobEvent; AOnFinished: TNotifyEvent);
    property Summary: string read FSummary; // '' = nothing to add to the log
  end;

// Every level with every thread count
function BenchmarkJobs(AMinLevel, AMaxLevel, AMinThreads, AMaxThreads: Integer): TArray<TCompressJob>;

// Loads libzstd and writes to ALog which one it is, or why it can't be used (Result = False).
// AMaxThreads: 0 = the library is built without multithreading. Otherwise not more than the CPU has.
function PrepareLibrary(ALog: TStrings; out AMaxThreads: Integer): Boolean;

implementation

uses
  Math, LZSDemo.Platform, CompressionPlatform, ZSTD, ZSTDLib;

function BenchmarkJobs(AMinLevel, AMaxLevel, AMinThreads, AMaxThreads: Integer): TArray<TCompressJob>;
var
  LIndex, LLevel, LThreads: Integer;
begin
  Result := nil;
  SetLength(Result, (AMaxLevel - AMinLevel + 1) * (AMaxThreads - AMinThreads + 1));
  LIndex := 0;
  for LThreads := AMinThreads to AMaxThreads do
    for LLevel := AMinLevel to AMaxLevel do
    begin
      Result[LIndex].Level := LLevel;
      Result[LIndex].Threads := LThreads;
      Inc(LIndex);
    end;
end;

function PrepareLibrary(ALog: TStrings; out AMaxThreads: Integer): Boolean;
var
  LOptions: TZSTDCompressOptions;
  LWorkersMax: Integer;
begin
  Result := False;
  AMaxThreads := 0;

  // The library is loaded on the first call: the one beside the program, or if it isn't there, the one that the system finds
  try
    ZSTD_versionNumber;
  except
    on E: Exception do
    begin
      ALog.Add(E.Message);
      ALog.Add('Copy the ' + PLATFORM_NAME + ' version of ' + ZSTD_FILE + ' to: ' + ExtractFilePath(ExeFileName));
      ALog.Add(ZSTD_HELP);
      Exit;
    end;
  end;

  // 0 = single-threaded (no worker threads). The official prebuilt libzstd.dll
  // is built without multi-threading, so it only accepts 0 here.
  LOptions.Init;
  LWorkersMax := LOptions.WorkersMax;
  AMaxThreads := Min(LWorkersMax, CpuThreadCount);

  ALog.Add('libzstd ' + string(AnsiString(ZSTD_versionString)) + ', max worker threads: ' + IntToStr(LWorkersMax));
  // It can also come from another folder, so show which one was found
  ALog.Add('Loaded from ' + LoadedFrom(ZSTDDllName));
  if LWorkersMax = 0 then
    ALog.Add('This ' + ZSTD_FILE + ' is built without multi-threading support; compression runs single-threaded.');
  ALog.Add('');
  Result := True;
end;

// Formats a byte count for humans: 1023 -> "1023 bytes", 1536 -> "1.50 KB", 3221225472 -> "3.00 GB".
// Uses 1024-based units, same as Windows Explorer.
function FormatFileSize(const ASize: Int64): string;
const
  UNITS: array[0..6] of string = ('bytes', 'KB', 'MB', 'GB', 'TB', 'PB', 'EB');
var
  LSize: Double;
  LUnitIndex: Integer;
begin
  if ASize = 1 then
    Exit('1 byte');
  if Abs(ASize) < 1024 then
    Exit(IntToStr(ASize) + ' ' + UNITS[0]);

  LSize := ASize;
  LUnitIndex := 0;
  // 1023.995 instead of 1024 so a value that would round to "1024.00 KB" is shown as "1.00 MB"
  while (Abs(LSize) >= 1023.995) and (LUnitIndex < High(UNITS)) do
  begin
    LSize := LSize / 1024;
    Inc(LUnitIndex);
  end;

  Result := FormatFloat('0.00', LSize) + ' ' + UNITS[LUnitIndex];
end;

// '3.15:1 (31.7 % of original)'
function FormatRatio(ASourceSize, ACompressedSize: Int64): string;
var
  LPercent: Double;
  LPercentFormat: string;
begin
  if ACompressedSize > 0 then
    Result := FormatFloat('0.00', ASourceSize / ACompressedSize) + ':1'
  else
    Result := 'n/a';

  if ASourceSize > 0 then
  begin
    // One decimal is enough from 1 % up; below that keep up to 3 decimals so it doesn't show "0.0 %"
    LPercent := ACompressedSize / ASourceSize * 100;
    if LPercent >= 1 then
      LPercentFormat := '0.0'
    else
      LPercentFormat := '0.0##';
    Result := Result + ' (' + FormatFloat(LPercentFormat, LPercent) + ' % of original)';
  end;
end;

// Compresses ASourceFileName to "<name>_[<level>-<threads>].zst" and returns True with the log line in ALogLine.
// Returns False when compression was cancelled (ALogLine = '') or failed (ALogLine = 'Error: ...');
// the partial output file is deleted in both cases. AOutOfMemory tells whether it failed for lack of memory.
// Opening/creating the files can still raise (file locked, no access...); the caller catches that.
function CompressFileJob(const ASourceFileName: string; const AJob: TCompressJob; const AIsCancelled: TIsCancelledFunc;
  out ALogLine: string; out AOutOfMemory: Boolean): Boolean;
const
  BUFFER_SIZE = 32 * 1024 * 1024;
var
  LDestinationFileName: string;
  LDestinationStream, LSourceStream: TStream;
  LSeconds, LStarted: Double;
begin
  Result := False;
  ALogLine := '';
  AOutOfMemory := False;
  LSourceStream := OpenSourceFile(ASourceFileName, BUFFER_SIZE);
  try
    // data.bin -> data_[<level>-<threads>].zst
    LDestinationFileName := ChangeFileExt(ASourceFileName, '') + Format('_[%d-%d].zst', [AJob.Level, AJob.Threads]);

    if FileExists(LDestinationFileName) then
      if not SysUtils.DeleteFile(LDestinationFileName) then
        raise Exception.Create('Could not delete: "' + LDestinationFileName + '"');

    LDestinationStream := CreateDestinationFile(LDestinationFileName, BUFFER_SIZE);
    try
      LStarted := SecondsNow;
      if ZSTDCompressStream(LSourceStream, LDestinationStream, AJob.Level, AJob.Threads, 0, AIsCancelled) then
      begin
        LSeconds := SecondsNow - LStarted;

        // Fixed widths so the log lines up in the monospaced memo: level and thread count 2 characters,
        // elapsed time 3 whole-second digits ("  0.014"). Everything was written from position 0, so Position =
        // compressed size (also counts data that is still in the buffer of the stream, unlike the file on disk).
        ALogLine := ASourceFileName + Format(' compressed with level %2d with %2d threads in %7.3f s -> ',
          [AJob.Level, Max(AJob.Threads, 1), LSeconds]) + LDestinationFileName + ',  Compressed size: '
          + FormatFileSize(LDestinationStream.Position) + ', ratio ' + FormatRatio(LSourceStream.Size, LDestinationStream.Position);
        Result := True;
      end
      else if ZSTDLastError <> '' then // empty = cancelled
      begin
        ALogLine := Format('Error compressing with level %2d and %2d worker threads: %s', [AJob.Level, AJob.Threads, ZSTDLastError]);
        AOutOfMemory := Pos(EOutOfMemory.ClassName + ':', ZSTDLastError) = 1; // "<exception class>: <message>"
      end;
    finally
      LDestinationStream.Free;
      if not Result then
        SysUtils.DeleteFile(LDestinationFileName); // don't leave a half-written .zst behind
    end;
  finally
    LSourceStream.Free;
  end;
end;

//**************************************************************************************************
// TCompressThread
//**************************************************************************************************

constructor TCompressThread.Create(const AFileName: string; const AJobs: TArray<TCompressJob>; AIsBenchmark: Boolean;
  AOnLog: TLogEvent; AOnJobStarted: TJobEvent; AOnFinished: TNotifyEvent);
begin
  inherited Create(True);

  FFileName := AFileName;
  FJobs := AJobs;
  FIsBenchmark := AIsBenchmark;
  FOnLog := AOnLog;
  FOnJobStarted := AOnJobStarted;
  OnTerminate := AOnFinished;
end;

procedure TCompressThread.Execute;
begin
  try
    FSummary := RunJobs;
  except
    // Only file open/create errors get here (file locked, no access...); ZSTD errors come back as False
    on E: Exception do
      FSummary := 'Error: ' + E.ClassName + ': ' + E.Message;
  end;
end;

// Returns the summary
function TCompressThread.RunJobs: string;
var
  LElapsed, LLogLine: string;
  LIsCompleted, LIsFailed, LIsOutOfMemory: Boolean;
  LJob: TCompressJob;
  LOutOfMemoryCount: Integer;
  LStarted: Double;
begin
  Result := '';
  LStarted := SecondsNow;
  LIsCompleted := True;
  LIsFailed := False;
  LOutOfMemoryCount := 0;

  for LJob in FJobs do
  begin
    FJob := LJob;
    Synchronize(DoJobStarted);

    // False = cancelled (LLogLine empty) or failed (LLogLine has the error), before or during this job
    LLogLine := '';
    LIsOutOfMemory := False;
    LIsCompleted := not Terminated and CompressFileJob(FFileName, LJob, IsCancelled, LLogLine, LIsOutOfMemory);

    if LLogLine <> '' then
      Log(LLogLine);

    // High levels with many threads don't fit in a 32-bit process, but the next combinations may: go on
    if FIsBenchmark and LIsOutOfMemory then
    begin
      LIsCompleted := True;
      Inc(LOutOfMemoryCount);
    end;

    if not LIsCompleted then
    begin
      LIsFailed := LLogLine <> '';
      Break; // any other error would most likely repeat at the next level too, so stop the benchmark
    end;
  end;

  LElapsed := Format('%.3f s', [SecondsNow - LStarted]);
  if LIsCompleted then
  begin
    if FIsBenchmark then
      Result := 'Benchmark finished in ' + LElapsed;
    if LOutOfMemoryCount > 0 then
      Result := Result + Format(', %d of %d combinations ran out of memory', [LOutOfMemoryCount, Length(FJobs)]);
  end
  else if LIsFailed then
  begin
    if FIsBenchmark then
      Result := 'Benchmark stopped by an error after ' + LElapsed;
  end
  else if FIsBenchmark then
    Result := 'Benchmark cancelled after ' + LElapsed
  else
    Result := 'Compression cancelled after ' + LElapsed;
end;

function TCompressThread.IsCancelled: Boolean;
begin
  Result := Terminated;
end;

procedure TCompressThread.Log(const AText: string);
begin
  FLogText := AText;
  Synchronize(DoLog);
end;

procedure TCompressThread.DoLog;
begin
  FOnLog(FLogText);
end;

procedure TCompressThread.DoJobStarted;
begin
  FOnJobStarted(FJob);
end;

end.
