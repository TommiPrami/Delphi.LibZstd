program LibZstdTest;

uses
  Vcl.Forms,
  LZSForm.Main in 'LZSForm.Main.pas' {Form48};

{$R *.res}

{$IFDEF WIN32}
  // IMAGE_FILE_LARGE_ADDRESS_AWARE: 4 GB of address space instead of 2 GB on 64-bit Windows.
  // The highest compression levels need it when used with worker threads.
  {$SETPEFLAGS $0020}
{$ENDIF}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TForm48, Form48);
  Application.Run;
end.
