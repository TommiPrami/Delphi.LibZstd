program LibZstdBenchmark;

// Command-line benchmark: compresses one file with several levels and thread counts, and writes
// the results beside the program as a Markdown table, as CSV and as a text file with the test details.
// It can also measure LZ4 and 7-Zip with the same file, for comparison.
// Run it without parameters to see the options. The code is in the folder Common.

{$MODE DELPHI}

uses
  LZSBenchmark.Main;

{$IFDEF WIN32}
  // IMAGE_FILE_LARGE_ADDRESS_AWARE: 4 GB of address space instead of 2 GB on 64-bit Windows.
  // The highest compression levels need it when used with worker threads.
  {$SETPEFLAGS $0020}
{$ENDIF}

begin
  // All strings are UTF-8, like in programs made with Lazarus
  SetMultiByteConversionCodePage(CP_UTF8);
  SetMultiByteRTLFileSystemCodePage(CP_UTF8);

  RunBenchmarkProgram;
end.
