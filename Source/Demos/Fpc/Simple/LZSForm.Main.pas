unit LZSForm.Main;

{$MODE DELPHI}

interface

uses
  SysUtils, Classes, Controls, Forms, StdCtrls, ComCtrls, LZSDemo.Compress;

type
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
    procedure FormDestroy(Sender: TObject);
    procedure TrackBarCompressionLevelChange(Sender: TObject);
    procedure TrackBarThreadCountChange(Sender: TObject);
  private
    FCloseRequested: Boolean;
    FIsWorking: Boolean;
    FSavedLevel: Integer;
    FSavedThreads: Integer;
    FSavedThreadsEnabled: Boolean;
    FThread: TCompressThread; // the last one, it can be ready already
    procedure AddLog(const AText: string);
    procedure JobsFinished(Sender: TObject);
    procedure SetWorkingUI(AWorking: Boolean);
    procedure ShowJob(const AJob: TCompressJob);
    procedure StartJobs(const AJobs: TArray<TCompressJob>; AIsBenchmark: Boolean);
  end;

var
  FormMain: TFormMain;

implementation

uses
  LZSDemo.Platform;

{$R *.lfm}

procedure TFormMain.ButtonCompressClick(Sender: TObject);
begin
  StartJobs(BenchmarkJobs(TrackBarCompressionLevel.Position, TrackBarCompressionLevel.Position,
    TrackBarThreadCount.Position, TrackBarThreadCount.Position), False);
end;

// Every compression level (1..22) for every thread count the library supports
// (only 0 with the official libzstd.dll). The trackbars follow along so the UI shows what is running.
procedure TFormMain.ButtonBenchmarkClick(Sender: TObject);
begin
  StartJobs(BenchmarkJobs(TrackBarCompressionLevel.Min, TrackBarCompressionLevel.Max,
    TrackBarThreadCount.Min, TrackBarThreadCount.Max), True);
end;

procedure TFormMain.ButtonCancelClick(Sender: TObject);
begin
  if FIsWorking then
  begin
    FThread.Terminate;
    ButtonCancel.Enabled := False;
    AddLog('Cancelling...');
  end;
end;

// Runs the jobs one after another in a background thread. The UI stays responsive,
// the thread calls AddLog, ShowJob and JobsFinished in the main thread.
procedure TFormMain.StartJobs(const AJobs: TArray<TCompressJob>; AIsBenchmark: Boolean);
begin
  if FIsWorking then
    Exit;

  if not FileExists(EditFileName.Text) then
  begin
    AddLog('File not found: ' + EditFileName.Text);
    Exit;
  end;

  if AIsBenchmark then
    AddLog(Format('Benchmark started: levels %d..%d, thread counts %d..%d',
      [TrackBarCompressionLevel.Min, TrackBarCompressionLevel.Max, TrackBarThreadCount.Min, TrackBarThreadCount.Max]));

  SetWorkingUI(True);
  FThread.Free; // the previous one
  FThread := TCompressThread.Create(EditFileName.Text, AJobs, AIsBenchmark, AddLog, ShowJob, JobsFinished);
  FThread.Start;
end;

procedure TFormMain.AddLog(const AText: string);
begin
  MemoLog.Lines.Add(AText);
{$IFNDEF MSWINDOWS}
  MemoLog.SelStart := Length(MemoLog.Text); // scrolls to the new line, in Windows the memo does that by itself
{$ENDIF}
end;

procedure TFormMain.ShowJob(const AJob: TCompressJob);
begin
  TrackBarThreadCount.Position := AJob.Threads;
  TrackBarCompressionLevel.Position := AJob.Level;
end;

procedure TFormMain.JobsFinished(Sender: TObject);
begin
  SetWorkingUI(False);

  if FThread.Summary <> '' then
  begin
    AddLog(FThread.Summary);
    AddLog('');
  end;

  // Form was closed while working: close now that the thread has finished
  if FCloseRequested then
    Close;
end;

procedure TFormMain.SetWorkingUI(AWorking: Boolean);
begin
  FIsWorking := AWorking;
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
  // The thread still sends results to this form: cancel first, close when it has finished
  CanClose := not FIsWorking;
  if FIsWorking then
  begin
    FThread.Terminate;
    FCloseRequested := True;
    ButtonCancel.Enabled := False;
    AddLog('Cancelling, the window closes when the current compression has stopped...');
  end;
end;

procedure TFormMain.FormCreate(Sender: TObject);
var
  LMaxThreads: Integer;
begin
  // Something that always exists, so that the demo can be tried right away
  EditFileName.Text := ExeFileName;
{$IFNDEF MSWINDOWS}
  MemoLog.Font.Name := 'Monospace'; // Consolas is only in Windows
{$ENDIF}

  if not PrepareLibrary(MemoLog.Lines, LMaxThreads) then
  begin
    ButtonCompress.Enabled := False;
    ButtonBenchmark.Enabled := False;
  end;

  // No multi-threading in this library: disable the thread count controls
  TrackBarThreadCount.Max := LMaxThreads;
  TrackBarThreadCount.Enabled := LMaxThreads > 0;
  LabelThreadCount.Enabled := TrackBarThreadCount.Enabled;

  if TrackBarThreadCount.Enabled then
    TrackBarThreadCountChange(TrackBarThreadCount)
  else if ButtonCompress.Enabled then
    LabelThreadCount.Caption := 'Thread count (not supported by this ' + ZSTD_FILE + ')';
end;

procedure TFormMain.FormDestroy(Sender: TObject);
begin
  FThread.Free;
end;

procedure TFormMain.TrackBarCompressionLevelChange(Sender: TObject);
begin
  LabelCompressionLevel.Caption := 'Compression level: ' + IntToStr(TrackBarCompressionLevel.Position);
end;

procedure TFormMain.TrackBarThreadCountChange(Sender: TObject);
begin
  if TrackBarThreadCount.Position = 0 then
    LabelThreadCount.Caption := 'Worker threads: 0 (single-threaded)'
  else
    LabelThreadCount.Caption := 'Worker threads: ' + IntToStr(TrackBarThreadCount.Position);
end;

end.
