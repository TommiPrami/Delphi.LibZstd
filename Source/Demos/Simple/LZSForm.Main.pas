unit LZSForm.Main;

interface

uses
  Winapi.Windows, Winapi.Messages, System.SysUtils, System.Variants, System.Classes, Vcl.Graphics,
  Vcl.Controls, Vcl.Forms, Vcl.Dialogs, Vcl.StdCtrls, Vcl.ComCtrls, System.Threading;

type
  TCompressJob = record
    Level: Integer;
    Threads: Integer;
  end;

  TFormMain = class(TForm)
    ButtonBenchmark: TButton;
    ButtonCancel: TButton;
    ButtonCompress: TButton;
    EditFileName: TEdit;
    LabelCompressionLevel: TLabel;
    LabelThreadCount: TLabel;
    MemoLog: TMemo;
    TrackBarCompressionLevel: TTrackBar;
    TrackBarThreadCount: TTrackBar;
    procedure ButtonBenchmarkClick(Sender: TObject);
    procedure ButtonCancelClick(Sender: TObject);
    procedure ButtonCompressClick(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure FormCreate(Sender: TObject);
    procedure TrackBarCompressionLevelChange(Sender: TObject);
    procedure TrackBarThreadCountChange(Sender: TObject);
  private
    FCancelRequested: Boolean; // set in the UI thread, polled by the worker task
    FCloseRequested: Boolean;
    FSavedLevel: Integer;
    FSavedThreads: Integer;
    FSavedThreadsEnabled: Boolean;
    FTask: ITask;
    procedure FinishJobs(const ASummary: string);
    procedure QueueLog(const AText: string);
    procedure QueueShowJob(ALevel, AThreads: Integer);
    procedure SetWorkingUI(AWorking: Boolean);
    procedure StartJobs(const AJobs: TArray<TCompressJob>; AIsBenchmark: Boolean);
  public
    function IsWorking: Boolean;
    { Public declarations }
  end;

var
  FormMain: TFormMain;

implementation

uses
  System.Diagnostics, System.Math, ZSTD, ZSTDLib;

{$R *.dfm}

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
    Exit(ASize.ToString + ' ' + UNITS[0]);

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

// Compresses ASourceFileName to "<name>_[<level>-<threads>].zst" and returns True with the log line in ALogLine.
// Returns False when compression was cancelled (ALogLine = '') or failed (ALogLine = 'Error: ...');
// the partial output file is deleted in both cases. AOutOfMemory tells whether it failed for lack of memory.
// Runs in the worker task, so it must not touch any VCL control.
// Opening/creating the files can still raise (file locked, no access...); the caller catches that.
function CompressFileJob(const ASourceFileName: string; ALevel, AThreads: Integer; const AIsCancelled: TFunc<Boolean>;
  out ALogLine: string; out AOutOfMemory: Boolean): Boolean;
const
  BUFFER_SIZE = 32 * 1024 * 1024;
begin
  Result := False;
  ALogLine := '';
  AOutOfMemory := False;
  var LSourceStream := TBufferedFileStream.Create(ASourceFileName, fmOpenRead or fmShareDenyWrite, BUFFER_SIZE);
  try
    // data.bin -> data_[<level>-<threads>].zst
    var LDestinationFileName := ChangeFileExt(ASourceFileName, '') + '_[' + ALevel.ToString + '-' + AThreads.ToString + ']' + '.zst';

    if FileExists(LDestinationFileName) then
      if not DeleteFile(LDestinationFileName) then
        raise Exception.Create('Could not delete: ' + LDestinationFileName.QuotedString('"'));

    var LIncomplete := False;
    var LDestinationStream := TBufferedFileStream.Create(LDestinationFileName, fmCreate or fmShareDenyWrite, BUFFER_SIZE);
    try
      var LStopWatch := TStopwatch.StartNew;

      if not ZSTDCompressStream(LSourceStream, LDestinationStream, ALevel, AThreads, 0, AIsCancelled) then
      begin
        LIncomplete := True;

        if not ZSTDLastError.IsEmpty then // empty = cancelled
        begin
          ALogLine := Format('Error compressing with level %2d and %2d worker threads: %s', [ALevel, AThreads, ZSTDLastError]);
          AOutOfMemory := ZSTDLastError.StartsWith(EOutOfMemory.ClassName + ':'); // "<exception class>: <message>"
        end;

        Exit; // Result = False; the finally below frees the stream and deletes the partial file
      end;

      LStopWatch.Stop;

      // Everything was written from position 0, so Position = compressed size
      // (also counts data still in TBufferedFileStream's buffer, unlike the file on disk).
      var LSourceSize: Int64 := LSourceStream.Size;
      var LCompressedSize: Int64 := LDestinationStream.Position;

      var LRatioStr: string;

      if LCompressedSize > 0 then
        LRatioStr := FormatFloat('0.00', LSourceSize / LCompressedSize) + ':1'
      else
        LRatioStr := 'n/a';

      if LSourceSize > 0 then
      begin
        // One decimal is enough from 1 % up; below that keep up to 3 decimals so it doesn't show "0.0 %"
        var LPercent: Double := LCompressedSize / LSourceSize * 100;
        var LPercentFormat: string;
        if LPercent >= 1 then
          LPercentFormat := '0.0'
        else
          LPercentFormat := '0.0##';
        LRatioStr := LRatioStr + ' (' + FormatFloat(LPercentFormat, LPercent) + ' % of original)';
      end;

      // Fixed widths so the log lines up in the monospaced memo:
      // level and thread count 2 characters, elapsed time 3 whole-second digits ("  0.014").
      var LThreadsStr := Format('with %2d threads', [Max(AThreads, 1)]);

      ALogLine := ASourceFileName + ' compressed with level ' + Format('%2d', [ALevel]) + ' '
        + LThreadsStr + ' in ' + Format('%7.3f', [LStopWatch.Elapsed.TotalSeconds]) + ' s -> ' + LDestinationFileName
        + ',  Compressed size: ' + FormatFileSize(LCompressedSize) + ', ratio ' + LRatioStr;
      Result := True;
    finally
      LDestinationStream.Free;
      if LIncomplete then
        DeleteFile(LDestinationFileName); // don't leave a half-written .zst behind
    end;
  finally
    LSourceStream.Free;
  end;
end;

procedure TFormMain.ButtonCompressClick(Sender: TObject);
var
  LJobs: TArray<TCompressJob>;
begin
  SetLength(LJobs, 1);
  LJobs[0].Level := TrackBarCompressionLevel.Position;
  LJobs[0].Threads := TrackBarThreadCount.Position;
  StartJobs(LJobs, False);
end;

// Every compression level (1..22) for every thread count the DLL supports
// (only 0 with the official libzstd.dll). The trackbars follow along so the UI shows what is running.
procedure TFormMain.ButtonBenchmarkClick(Sender: TObject);
var
  LJobs: TArray<TCompressJob>;
begin
  for var LThreads := TrackBarThreadCount.Min to TrackBarThreadCount.Max do
    for var LLevel := TrackBarCompressionLevel.Min to TrackBarCompressionLevel.Max do
    begin
      SetLength(LJobs, Length(LJobs) + 1);
      LJobs[High(LJobs)].Level := LLevel;
      LJobs[High(LJobs)].Threads := LThreads;
    end;

  StartJobs(LJobs, True);
end;

procedure TFormMain.ButtonCancelClick(Sender: TObject);
begin
  if IsWorking and not FCancelRequested then
  begin
    FCancelRequested := True;
    ButtonCancel.Enabled := False;
    MemoLog.Lines.Add('Cancelling...');
  end;
end;

function TFormMain.IsWorking: Boolean;
begin
  Result := Assigned(FTask);
end;

// Runs the jobs one after another in a background task. The UI stays responsive;
// log lines and trackbar updates are sent back to the main thread with TThread.Queue.
procedure TFormMain.StartJobs(const AJobs: TArray<TCompressJob>; AIsBenchmark: Boolean);
begin
  if IsWorking or (Length(AJobs) = 0) then
    Exit;

  // Copy everything the task needs: it must not read VCL controls itself
  var LFileName := EditFileName.Text;
  if not FileExists(LFileName) then
  begin
    MemoLog.Lines.Add('File not found: ' + LFileName);
    Exit;
  end;

  if AIsBenchmark then
    MemoLog.Lines.Add(Format('Benchmark started: levels %d..%d, thread counts %d..%d',
      [TrackBarCompressionLevel.Min, TrackBarCompressionLevel.Max, TrackBarThreadCount.Min, TrackBarThreadCount.Max]));

  FCancelRequested := False;
  SetWorkingUI(True);

  var LIsCancelled: TFunc<Boolean> :=
    function: Boolean
    begin
      Result := FCancelRequested;
    end;

  FTask := TTask.Run(
    procedure
    begin
      var LStopWatch := TStopwatch.StartNew;
      var LSummary := '';
      var LCompleted := True;
      var LFailed := False;
      var LOutOfMemoryCount := 0;
      try
        for var LJob in AJobs do
        begin
          var LLogLine := '';
          var LOutOfMemory := False;

          if AIsBenchmark then
            QueueShowJob(LJob.Level, LJob.Threads);

          // False = cancelled (LLogLine empty) or failed (LLogLine has the error), before or during this job
          LCompleted := (not FCancelRequested) and CompressFileJob(LFileName, LJob.Level, LJob.Threads, LIsCancelled, LLogLine, LOutOfMemory);

          // High levels with many threads don't fit in a 32-bit process, but the next combinations may: log and go on
          if AIsBenchmark and LOutOfMemory then
          begin
            LCompleted := True;
            Inc(LOutOfMemoryCount);
          end;

          if not LCompleted then
          begin
            if not LLogLine.IsEmpty then
            begin
              LFailed := True;
              QueueLog(LLogLine);
            end;
            Break; // any other error would most likely repeat at the next level too, so stop the benchmark
          end;

          QueueLog(LLogLine);
        end;

        var LElapsedStr := Format('%.3f', [LStopWatch.Elapsed.TotalSeconds]) + ' s';
        if LCompleted then
        begin
          if AIsBenchmark then
            LSummary := 'Benchmark finished in ' + LElapsedStr;
          if LOutOfMemoryCount > 0 then
            LSummary := LSummary + Format(', %d of %d combinations ran out of memory', [LOutOfMemoryCount, Length(AJobs)]);
        end
        else if LFailed then
        begin
          if AIsBenchmark then
            LSummary := 'Benchmark stopped by an error after ' + LElapsedStr;
        end
        else if AIsBenchmark then
          LSummary := 'Benchmark cancelled after ' + LElapsedStr
        else
          LSummary := 'Compression cancelled after ' + LElapsedStr;
      except
        // Only file open/create errors get here (file locked, no access...); ZSTD errors come back as False
        on E: Exception do
          LSummary := 'Error: ' + E.ClassName + ': ' + E.Message;
      end;

      // Queued last, so it runs after all log lines above
      TThread.Queue(nil,
        procedure
        begin
          FinishJobs(LSummary);
        end);
    end);
end;

procedure TFormMain.QueueLog(const AText: string);
begin
  // Separate method so the anonymous procedure captures this call's AText, not a shared loop variable
  TThread.Queue(nil,
    procedure
    begin
      MemoLog.Lines.Add(AText);
    end);
end;

procedure TFormMain.QueueShowJob(ALevel, AThreads: Integer);
begin
  TThread.Queue(nil,
    procedure
    begin
      TrackBarThreadCount.Position := AThreads;
      TrackBarCompressionLevel.Position := ALevel;
    end);
end;

procedure TFormMain.FinishJobs(const ASummary: string);
begin
  FTask := nil;
  SetWorkingUI(False);

  if not ASummary.IsEmpty then
  begin
    MemoLog.Lines.Add(ASummary);
    MemoLog.Lines.Add('');
  end;

  // Form was closed while working: close now that the task has finished
  if FCloseRequested then
    Close;
end;

procedure TFormMain.SetWorkingUI(AWorking: Boolean);
begin
  if AWorking then
  begin
    FSavedLevel := TrackBarCompressionLevel.Position;
    FSavedThreads := TrackBarThreadCount.Position;
    FSavedThreadsEnabled := TrackBarThreadCount.Enabled;
    Screen.Cursor := crHourGlass;
  end
  else
  begin
    TrackBarCompressionLevel.Position := FSavedLevel;
    TrackBarThreadCount.Position := FSavedThreads;
    Screen.Cursor := crDefault;
  end;

  ButtonCompress.Enabled := not AWorking;
  ButtonBenchmark.Enabled := not AWorking;
  ButtonCancel.Enabled := AWorking;
  EditFileName.Enabled := not AWorking;
  TrackBarCompressionLevel.Enabled := not AWorking;
  TrackBarThreadCount.Enabled := (not AWorking) and FSavedThreadsEnabled;
end;

procedure TFormMain.FormCloseQuery(Sender: TObject; var CanClose: Boolean);
begin
  // The task still posts results to this form: cancel first, close when it has finished
  CanClose := not IsWorking;
  if IsWorking then
  begin
    FCancelRequested := True;
    FCloseRequested := True;
    ButtonCancel.Enabled := False;
    MemoLog.Lines.Add('Cancelling, the window closes when the current compression has stopped...');
  end;
end;

procedure TFormMain.FormCreate(Sender: TObject);
var
  LOptions: TZSTDCompressOptions;
  LWorkersMax: Integer;
begin
  // Something that always exists, so that the demo can be tried right away
  EditFileName.Text := ParamStr(0);

  // The DLL is loaded on the first call: libzstd.dll beside the exe, or if it isn't there, wherever Windows finds it
  try
    ZSTD_versionNumber;
  except
    on E: Exception do
    begin
      ButtonCompress.Enabled := False;
      ButtonBenchmark.Enabled := False;
      TrackBarThreadCount.Enabled := False;
      // With no DLL the exception only says "procedure could not be found"
      if GetModuleHandle(PChar(ZSTDDllName)) = 0 then
        MemoLog.Lines.Add('No ' + {$IFDEF WIN64}'64'{$ELSE}'32'{$ENDIF} + '-bit ' + ExtractFileName(ZSTDDllName) + ' found.')
      else
        MemoLog.Lines.Add('Could not use ' + GetModuleName(GetModuleHandle(PChar(ZSTDDllName))) + ': ' + E.Message);
      MemoLog.Lines.Add('Copy it to: ' + ExtractFilePath(ParamStr(0)));
      MemoLog.Lines.Add('See libzstd-dll\BuildScripts\README.md for how to build it.');
      Exit;
    end;
  end;

  // 0 = single-threaded (no worker threads). The official prebuilt libzstd.dll
  // is built without multi-threading, so it only accepts 0 here.
  LOptions.Init;
  LWorkersMax := LOptions.WorkersMax;
  TrackBarThreadCount.Min := 0;

  if LWorkersMax < TThread.ProcessorCount then
    TrackBarThreadCount.Max := LWorkersMax
  else
    TrackBarThreadCount.Max := TThread.ProcessorCount;

  // No multi-threading in this DLL: disable the thread count controls
  TrackBarThreadCount.Enabled := LWorkersMax > 0;
  LabelThreadCount.Enabled := TrackBarThreadCount.Enabled;

  if TrackBarThreadCount.Enabled then
    TrackBarThreadCountChange(TrackBarThreadCount)
  else
    LabelThreadCount.Caption := 'Thread count (not supported by this libzstd.dll)';

  MemoLog.Lines.Add('libzstd ' + string(AnsiString(ZSTD_versionString)) + ', max worker threads: ' + LWorkersMax.ToString);
  // It can also come from PATH, so show which DLL was found
  MemoLog.Lines.Add('Loaded from ' + GetModuleName(GetModuleHandle(PChar(ZSTDDllName))));

  if LWorkersMax = 0 then
    MemoLog.Lines.Add('This libzstd.dll is built without multi-threading support; compression runs single-threaded.');

  MemoLog.Lines.Add('');
end;

procedure TFormMain.TrackBarCompressionLevelChange(Sender: TObject);
begin
  LabelCompressionLevel.Caption := 'Compression level: ' + TrackBarCompressionLevel.Position.ToString
end;

procedure TFormMain.TrackBarThreadCountChange(Sender: TObject);
begin
  if TrackBarThreadCount.Position = 0 then
    LabelThreadCount.Caption := 'Worker threads: 0 (single-threaded)'
  else
    LabelThreadCount.Caption := 'Worker threads: ' + TrackBarThreadCount.Position.ToString;
end;
end.
