program LibZstdFpcTests;

// Unit tests of the library for Free Pascal and Lazarus, made with FPCUnit, which comes with Free Pascal.
// Without options everything is run. --help shows the options. The exit code is 0 only when every test passed.

{$MODE DELPHI}

uses
  {$IFDEF UNIX}cthreads, cwstring,{$ENDIF}
  SysUtils, consoletestrunner, testregistry,
  LZSFpcTests.Common, LZSFpcTests.Data, LZSFpcTests.Archive;

var
  Runner: TTestRunner;
  HasLZ4: Boolean;
begin
  // All strings are UTF-8, like in programs made with Lazarus
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);

  try
    LoadLibraries(HasLZ4);
  except
    on E: Exception do
    begin
      Writeln(E.ClassName, ': ', E.Message);
      Halt(1);
    end;
  end;

  RegisterTests('ZSTD', [TZSTDStreamTests, TZSTDMemoryTests, TZSTDArchiveTests]);
  if HasLZ4 then
    RegisterTests('LZ4', [TLZ4StreamTests, TLZ4MemoryTests, TLZ4ArchiveTests]);

  DefaultRunAllTests := True;
  DefaultFormat := fPlain;
  Runner := TTestRunner.Create(nil);
  try
    Runner.Initialize;
    Runner.Title := 'LibZstd tests';
    Runner.Run;
  finally
    Runner.Free;
  end;
end.
