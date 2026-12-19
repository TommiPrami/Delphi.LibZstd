program LibZstdTest;

uses
  Vcl.Forms,
  LZSDemo.Compress in '..\..\Common\LZSDemo.Compress.pas',
  LZSDemo.Platform in '..\..\Common\LZSDemo.Platform.pas',
  LZSForm.Main in 'LZSForm.Main.pas' {FormMain};

{$R *.res}

{$IFDEF WIN32}
  // IMAGE_FILE_LARGE_ADDRESS_AWARE: 4 GB of address space instead of 2 GB on 64-bit Windows.
  // The highest compression levels need it when used with worker threads.
  {$SETPEFLAGS $0020}
{$ENDIF}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(TFormMain, FormMain);
  Application.Run;
end.
