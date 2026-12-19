program LibZstdTests;

// Unit tests of the library, made with DUnitX (git submodule in Source\3RdParty\DUnitX).
// Run with -? to see the options. The exit code is 0 only when every test passed.

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  DUnitX.Loggers.Console,
  DUnitX.Loggers.Xml.NUnit,
  DUnitX.TestFramework,
  LZSTests.Archive in 'LZSTests.Archive.pas',
  LZSTests.Blocks in 'LZSTests.Blocks.pas',
  LZSTests.Common in 'LZSTests.Common.pas',
  LZSTests.Memory in 'LZSTests.Memory.pas',
  LZSTests.Streams in 'LZSTests.Streams.pas';

{$R *.res}

procedure RunTests;
begin
  TDUnitX.CheckCommandLine; // ends the program if the options are not valid

  LoadLibraries;
  RegisterStreamTests;
  RegisterMemoryTests;
  RegisterArchiveTests;

  var LRunner := TDUnitX.CreateRunner;
  LRunner.FailsOnNoAsserts := True;

  if TDUnitX.Options.ConsoleMode <> TDunitXConsoleMode.Off then
    LRunner.AddLogger(TDUnitXConsoleLogger.Create(TDUnitX.Options.ConsoleMode = TDunitXConsoleMode.Quiet));
  // Only when asked with -xmlfile:<name>, for build servers
  if not TDUnitX.Options.XMLOutputFile.IsEmpty then
    LRunner.AddLogger(TDUnitXXMLNUnitFileLogger.Create(TDUnitX.Options.XMLOutputFile));

  ExitCode := TDUnitX.ExitCodeFor(LRunner.Execute);
end;

begin
  ReportMemoryLeaksOnShutdown := True;
  try
    RunTests;
  except
    on E: Exception do
    begin
      Writeln(E.ClassName, ': ', E.Message);
      ExitCode := EXIT_ERRORS;
    end;
  end;

  // Started from the IDE: keep the window open
  if (DebugHook <> 0) or (TDUnitX.Options.ExitBehavior = TDUnitXExitBehavior.Pause) then
  begin
    Write('Press Enter to quit.');
    Readln;
  end;
end.
