program LibZstdBenchmark;

// Command-line benchmark: compresses one file with several levels and thread counts, and writes
// the results beside the exe as a Markdown table, as CSV and as a text file with the test details.
// It can also measure LZ4 and 7-Zip with the same file, for comparison.
// Run it without parameters to see the options.

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  LZSBenchmark.Main in 'LZSBenchmark.Main.pas',
  LZSBenchmark.Report in 'LZSBenchmark.Report.pas',
  LZSBenchmark.Worker in 'LZSBenchmark.Worker.pas';

{$R *.res}

{$IFDEF WIN32}
  // IMAGE_FILE_LARGE_ADDRESS_AWARE: 4 GB of address space instead of 2 GB on 64-bit Windows.
  // The highest compression levels need it when used with worker threads.
  {$SETPEFLAGS $0020}
{$ENDIF}

begin
  try
    if IsWorkerProcess then
      RunWorkerProcess
    else
      RunBenchmark;
  except
    on E: Exception do
    begin
      Writeln('Error: ', E.Message);
      ExitCode := 1;
    end;
  end;
end.
