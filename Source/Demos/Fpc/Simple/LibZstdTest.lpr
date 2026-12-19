program LibZstdTest;

{$MODE DELPHI}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, // the widgetset of Lazarus
  Forms,
  LZSForm.Main in 'LZSForm.Main.pas' {FormMain};

{$R *.res}

{$IFDEF WIN32}
  // IMAGE_FILE_LARGE_ADDRESS_AWARE: 4 GB of address space instead of 2 GB on 64-bit Windows.
  // The highest compression levels need it when used with worker threads.
  {$SETPEFLAGS $0020}
{$ENDIF}

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.CreateForm(TFormMain, FormMain);
  Application.Run;
end.
