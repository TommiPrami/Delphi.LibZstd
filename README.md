# Delphi.LibZstd

Delphi and Free Pascal bindings for [Zstandard (zstd)](https://github.com/meta/zstd), the fast compression library, using `libzstd.dll`, or `libzstd.so.1` in Linux.

- `ZSTDLib.pas`: the C API of the DLL
- `ZSTD.pas`: stream classes and simple functions for streams and [data in memory](#data-in-memory)
- `ArchiveBase.pas`: common base classes for [archives with several files](#archives-with-several-files)
- `LZ4Lib.pas` and `LZ4.pas`: the same for [LZ4](https://github.com/lz4/lz4), using `liblz4.dll`
- `CompressionBase.pas`: what `ZSTD.pas` and `LZ4.pas` have in common
- `CompressionPlatform.pas` and `CompressionPlatform.inc`: everything that is different in Delphi and Free Pascal, or in Windows and Linux

Currently tested with:

| Compiler | Win32 | Win64 | Linux64 |
|---|---|---|---|
| Delphi 13 | Yes | Yes | No |
| Free Pascal 3.2.2 (the one in the Lazarus release) | Yes | Yes | Yes |
| Free Pascal 3.3.1 (trunk) | Yes | Yes | Yes |

In Windows with zstd 1.6.0, and in Linux with the versions that come with Ubuntu 24.04 (1.5.5) and 26.04 (1.5.7). For Free Pascal there is [more information below](#lazarus-and-free-pascal).

## Getting started

```
git clone --recurse-submodules https://github.com/TommiPrami/Delphi.LibZstd
```

1. Add `Source\LibZStd` to your project's search path.
2. Put the `libzstd.dll` for your platform next to your exe. Either:
   - build it with [these scripts](libzstd-dll/BuildScripts/README.md) to get multithreading, or
   - take it from the [official releases](https://github.com/meta/zstd/releases), which are single-threaded.

The `libzstd.dll` beside the exe is used by default. If there isn't one, Windows searches for it, for example in `PATH`. To use another DLL, set `ZSTDDllName` (in `ZSTDLib.pas`) to its path and file name before anything else, or call `ZSTDLoadDll`. The DLL is loaded only once, so the whole program uses the same one. LZ4 works the same way, with `liblz4.dll`, `LZ4DllName` and `LZ4LoadDll`.

```pascal
uses
  System.Classes, System.SysUtils, ZSTD;

procedure CompressFile(const ASource, ADest: string);
begin
  var LSource := TFileStream.Create(ASource, fmOpenRead or fmShareDenyWrite);
  try
    var LDest := TFileStream.Create(ADest, fmCreate);
    try
      // Level 3, 4 worker threads (runs single-threaded if the DLL has no multithreading)
      if not ZSTDCompressStream(LSource, LDest, 3, 4) then
        raise Exception.Create(ZSTDLastError);
    finally
      LDest.Free;
    end;
  finally
    LSource.Free;
  end;
end;
```

`ZSTDCompressStream` and `ZSTDDecompressStream` don't raise exceptions. They return `True` when everything was processed, and `False` when the work failed or was cancelled. `ZSTDLastError` then has the reason, or is empty if it was cancelled.

## Data in memory

`ZSTDCompressMemory` and `ZSTDDecompressMemory` take a pointer and the number of bytes. The result goes to a `TStream`, a `TBytes` array or your own buffer:

```pascal
uses
  System.Classes, System.SysUtils, ZSTD;

procedure MemoryExample(AData: Pointer; ASize: NativeInt; ADestStream: TStream);
var
  LCompressed, LBuffer: TBytes;
  LBufferUsed: NativeInt;
begin
  // To a stream, level 3
  if not ZSTDCompressMemory(AData, ASize, ADestStream, 3) then
    raise Exception.Create(ZSTDLastError);

  // To a byte array, which gets the right length
  if not ZSTDCompressMemory(AData, ASize, LCompressed, 3) then
    raise Exception.Create(ZSTDLastError);

  // To your own buffer. You must know how big the result can be.
  SetLength(LBuffer, ASize);
  if not ZSTDDecompressMemory(Pointer(LCompressed), Length(LCompressed), Pointer(LBuffer), Length(LBuffer), LBufferUsed) then
    raise Exception.Create(ZSTDLastError);
end;
```

- They return `True` or `False` like the stream functions, and the reason is in `ZSTDLastError`.
- The compressed data is in the same format as with streams, so you can mix them.
- The memory blocks can start at any address, so any memory manager will do: they don't have to be aligned.
- `ZSTDMaxCompressedSize` tells how big your own buffer must be for compressing. If the result doesn't fit in the buffer, the function returns `False` and writes nothing outside it.
- Your own buffer is the fastest way to decompress big data. It also limits the size, which is important if the data comes from an untrusted source: a few bytes can decompress to gigabytes.
- For LZ4 there are `LZ4CompressMemory`, `LZ4DecompressMemory` and `LZ4MaxCompressedSize`. To compress with several threads, set `Workers` in `TLZ4CompressOptions`. It also works with `LZ4CompressStream`. It needs `liblz4.dll` 1.11 or newer, where it is still marked experimental.

## Archives with several files

The archive classes pack files and folders into normal `.tar.zst` and `.tar.lz4` files. Other programs can open them too: for example 7-Zip and the `tar` of Windows 11 open `.tar.zst`, and the `lz4` program with any `tar` opens `.tar.lz4`.

| | ZSTD (`ZSTD.pas`) | LZ4 (`LZ4.pas`) | Base class (`ArchiveBase.pas`) |
|---|---|---|---|
| Make archives | `TZSTDArchiveCompressor` | `TLZ4ArchiveCompressor` | `TCustomArchiveCompressor` |
| List and extract | `TZSTDArchiveDecompressor` | `TLZ4ArchiveDecompressor` | `TCustomArchiveDecompressor` |

```pascal
uses
  System.SysUtils, ArchiveBase, ZSTD;

procedure Backup;
begin
  var LCompressor := TZSTDArchiveCompressor.Create(6); // default compression level
  try
    LCompressor.ThreadCount := 4; // only in the ZSTD class
    LCompressor.RegisterLevel(['txt', 'csv', 'sql'], 19);
    LCompressor.RegisterLevel(['jpg', 'zip', 'mp4'], 1); // already compressed

    if not (LCompressor.CreateArchive('backup.tar.zst') and LCompressor.AddFolder('C:\Data') and
      LCompressor.AddFile('C:\Temp\notes.txt', 'extra/notes.txt') and LCompressor.CloseArchive)
    then
      raise Exception.Create(LCompressor.LastError);
  finally
    LCompressor.Free;
  end;
end;

procedure Restore;
begin
  var LDecompressor := TZSTDArchiveDecompressor.Create;
  try
    if not LDecompressor.ExtractArchive('backup.tar.zst', 'C:\Restore') then
      raise Exception.Create(LDecompressor.LastError);
  finally
    LDecompressor.Free;
  end;
end;
```

- The compressor's constructor and `RegisterLevel` raise an exception if the format doesn't have that compression level. The other functions return `True` or `False`, and `LastError` has the reason.
- The constructors have an optional last parameter for the DLL, for example `TZSTDArchiveCompressor.Create(6, 'C:\Libs\libzstd.dll')` or `TZSTDArchiveDecompressor.Create('C:\Libs\libzstd.dll')`. They raise an exception if it can't be loaded, or if the program already uses another DLL of the same library.
- The compressors also have `AddStream`, and the decompressors `ListArchive` and `ExtractFile`. Archives can be read from and written to a `TStream` instead of a file. Set `IsCancelled` to cancel from your own code.
- File names, sizes and modification times are stored, but not attributes or access rights. Links are left out and listed in `Skipped`.
- The formats have no index, so listing the files reads through the whole archive, and extracting one file reads up to that file.
- The LZ4 classes need `liblz4.dll`, which this repository doesn't have.

## Lazarus and Free Pascal

Everything in `Source\LibZStd` works with Free Pascal 3.2.2 and newer. Add the folder to both the unit and the include file search path (`-Fu` and `-Fi`). The [demos](#demos) are for both Delphi and Lazarus.

In Linux the libraries come from the system, for example in Ubuntu:

```
sudo apt install libzstd1 liblz4-1
```

A `libzstd.so.1` beside the program is used first, if there is one.

The differences to Delphi:

- **Cancelling:** Free Pascal 3.2 has no anonymous functions, so the function that cancels must be a method. In 3.3.1 also anonymous functions work.

```pascal
// function TMyForm.IsCancelled: Boolean;
ZSTDCompressStream(LSource, LDest, 3, 4, 0, IsCancelled); // in {$MODE OBJFPC}: @IsCancelled
```

- **Letters of other languages in file names:** strings must be UTF-8. In programs made with Lazarus they already are. A Windows program without Lazarus needs these lines at the start. Otherwise files whose names have letters outside the character set of Windows can't be read or written, and the functions return an error.

```pascal
SetMultiByteConversionCodePage(CP_UTF8);
SetMultiByteRTLFileSystemCodePage(CP_UTF8);
```

- **Threads in Linux:** if your own program uses the library from several threads, it needs `cthreads` as the first unit, like every Free Pascal program with threads. The worker threads of zstd and LZ4 work without it.

Archives work the same way in Windows and Linux, and can be moved from one to the other. In Linux:

- `a.txt` and `A.txt` are two different files, and names that Windows doesn't allow are allowed. Extracting such an archive in Windows fails with an error if a name is not allowed there. If only upper and lower case are different, the later file overwrites the earlier one.
- Links to files are followed. Links to folders, pipes and devices are left out, and listed in `Skipped`.
- Owners and permissions are not stored, so a program must be made executable again after extracting.

## Folders

| Folder | Contents |
|---|---|
| `Source\LibZStd` | The library units |
| `Source\Demos\Delphi` | The projects of the [demos](#demos) for Delphi |
| `Source\Demos\Fpc` | The same demos for Lazarus and Free Pascal |
| `Source\Demos\Common` | The code that both of them use |
| `Source\UnitTests` | [Unit tests](#unit-tests), for Free Pascal in the folder `Lazarus` |
| `Source\3RdParty` | Other libraries as git submodules, and a script that updates them |
| `libzstd-dll\libstd` | Official zstd sources (git submodule) |
| `libzstd-dll\BuildScripts` | Scripts and instructions for building the DLL |
| `Build` | All build output, ignored by git |

## Demos

| Demo | What it does | Delphi project | Lazarus project |
|---|---|---|---|
| Simple | Has a window: compress a file, benchmark all levels and thread counts, cancel | `Source\Demos\Delphi\Simple\LibZstdTest.dproj` | `Source\Demos\Fpc\Simple\LibZstdTest.lpi` |
| Benchmark | Command-line program, makes tables like the one [below](#benchmark) | `Source\Demos\Delphi\Benchmark\LibZstdBenchmark.dproj` | `Source\Demos\Fpc\Benchmark\LibZstdBenchmark.lpi` |

Open the project and build it. The program goes to `Build\Demos\<Demo>\<Platform>\<Config>` from Delphi, and to `Build\Demos\<Demo>\<CPU>-<OS>` from Lazarus. In Windows it needs `libzstd.dll` in the same folder.

The Lazarus demos work in Win32, Win64 and Linux64. They are tested with the release version and trunk of Free Pascal, in Linux with GTK 2. The command-line benchmark can also be compiled without Lazarus, for example in Linux:

```
cd Source/Demos/Fpc/Benchmark
fpc -Fu../../../LibZStd -Fi../../../LibZStd -Fu../../Common -FE/tmp LibZstdBenchmark.lpr
/tmp/LibZstdBenchmark /data/test.bin -levels 1,3,9
```

## Unit tests

The tests use [DUnitX](https://github.com/VSoftTechnologies/DUnitX), which is a git submodule in `Source\3RdParty\DUnitX`. If the folder is empty:

```
git submodule update --init
```

Open `Source\UnitTests\LibZstdTests.dproj` and run it. The exit code is 0 only if every test passed. For build servers, `-xmlfile:results.xml` also writes the results in the NUnit format.

The tests use the `libzstd.dll` made by the [build scripts](libzstd-dll/BuildScripts/README.md), or one that is beside the exe in `Build\UnitTests\<Platform>\<Config>`. To test LZ4 too, put `liblz4.dll` beside the exe. Without it the LZ4 tests are left out, and the program says so.

`Source\3RdParty\Update-3RdParty.bat` updates all submodules in that folder to their newest versions. It doesn't commit anything.

**Free Pascal** has its own tests, because DUnitX is only for Delphi. They use FPCUnit, which comes with Free Pascal. Open `Source\UnitTests\Lazarus\LibZstdFpcTests.lpi` in Lazarus and run it. The program goes to `Build\UnitTests\<CPU>-<OS>`, and in Windows `libzstd.dll` must be copied there. They can also be compiled without Lazarus, for example in Linux:

```
cd Source/UnitTests/Lazarus
mkdir -p /tmp/tests
fpc -Fu../../LibZStd -Fi../../LibZStd -FU/tmp/tests -FE/tmp/tests LibZstdFpcTests.lpr
/tmp/tests/LibZstdFpcTests
```

## Benchmark

The test file is a 2.98 GB Firebird database. zstd is compared with LZ4, and with 7-Zip using its default method LZMA2. Only the compression level and the thread count were set, all other settings are defaults.

Computer used has Intel Core i7-14700, with 28 logical cores and 64GB of memory. 

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Images/Benchmark-dark.svg">
  <img alt="Time, memory and compression ratio of zstd, LZ4 and 7z LZMA2 at each compression level, single-threaded and with 8 and 28 threads. The numbers are in the table below." src="Images/Benchmark-light.svg">
</picture>

The level numbers of zstd (1-22), LZ4 (1-12) and 7-Zip (1-9) are different scales, so compare the results, not the same level. All numbers are in the table:

| Algorithm | Level | Ratio (file size), single-threaded | Ratio (file size), 8 or 28 threads | MB/s (time), single-threaded | MB/s (time), 8 threads | MB/s (time), 28 threads | Memory MB, single-threaded | Memory MB, 8 threads | Memory MB, 28 threads |
|---|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| zstd | 1 | 3.02 (0.99 GB) | 2.99 (1.00 GB) | 808 (3.77s) | 2218 (1.37s) | 2117 (1.44s) | 81 | 122 | 168 |
| zstd | 3 | 3.51 (0.85 GB) | 3.60 (0.83 GB) | 451 (6.76s) | 2135 (1.43s) | 2219 (1.37s) | 85 | 216 | 408 |
| zstd | 6 | 3.68 (0.81 GB) | 3.77 (0.79 GB) | 204 (14.96s) | 1034 (2.95s) | 1438 (2.12s) | 85 | 233 | 507 |
| zstd | 9 | 3.87 (0.77 GB) | 3.99 (0.75 GB) | 140 (21.75s) | 563 (5.42s) | 605 (5.04s) | 94 | 402 | 1029 |
| zstd | 12 | 3.89 (0.76 GB) | 4.01 (0.74 GB) | 73.4 (41.52s) | 295 (10.32s) | 334 (9.11s) | 124 | 641 | 1867 |
| zstd | 15 | 3.94 (0.76 GB) | 4.04 (0.74 GB) | 23.9 (127.42s) | 118 (25.90s) | 202 (15.05s) | 148 | 834 | 2541 |
| zstd | 19 | 5.10 (0.58 GB) | 5.11 (0.58 GB) | 4.3 (707.91s) | 21.3 (143.12s) | 44.3 (68.81s) | 169 | 1177 | 3582 |
| zstd | 22 | 5.47 (0.54 GB) | 5.48 (0.54 GB) | 1.7 (1748.56s) | 5.3 (570.28s) | 5.3 (578.19s) | 913 | 7706 | 7707 |
| LZ4 | 1 | 2.11 (1.41 GB) | 2.11 (1.41 GB) | 828 (3.68s) | 1469 (2.07s) | 1473 (2.07s) | 80 | 162 | 272 |
| LZ4 | 3 | 2.51 (1.19 GB) | 2.51 (1.19 GB) | 145 (21.07s) | 960 (3.17s) | 1050 (2.90s) | 81 | 175 | 359 |
| LZ4 | 6 | 2.53 (1.18 GB) | 2.53 (1.18 GB) | 108 (28.12s) | 664 (4.59s) | 954 (3.20s) | 81 | 175 | 359 |
| LZ4 | 9 | 2.53 (1.18 GB) | 2.53 (1.18 GB) | 84.6 (36.01s) | 483 (6.31s) | 805 (3.78s) | 81 | 175 | 358 |
| LZ4 | 12 | 2.53 (1.18 GB) | 2.53 (1.18 GB) | 28.1 (108.30s) | 173 (17.58s) | 307 (9.92s) | 81 | 175 | 359 |
| 7z LZMA2 | 1 | 4.39 (0.68 GB) | 4.37 (0.68 GB) | 54.2 (56.20s) | 256 (11.92s) | 320 (9.52s) | 13 | 48 | 138 |
| 7z LZMA2 | 3 | 5.02 (0.59 GB) | 4.97 (0.60 GB) | 22.1 (138.02s) | 96.6 (31.53s) | 134 (22.73s) | 38 | 398 | 1297 |
| 7z LZMA2 | 5 | 6.26 (0.48 GB) | 6.23 (0.48 GB) | 4.4 (699.32s) | 21.0 (144.97s) | 34.3 (88.82s) | 376 | 1952 | 6712 |
| 7z LZMA2 | 7 | 6.47 (0.46 GB) | 6.43 (0.46 GB) | 2.5 (1240.16s) | 12.7 (239.10s) | 26.3 (115.99s) | 1352 | 5886 | 17420 |
| 7z LZMA2 | 9 | 6.52 (0.46 GB) | 6.44 (0.46 GB) | 2.3 (1317.97s) | 13.8 (220.94s) | 28.4 (107.20s) | 2696 | 10498 | 31043 |

- **Ratio:** original size / compressed size, so higher is better. The compressed file size is in parentheses.
- **MB/s:** uncompressed data per second, including reading and writing the files. The total elapsed time in seconds is in parentheses. Median of three runs for levels 1-9, one run for the higher levels and for single-threaded 7-Zip.
- **Memory:** the most RAM the whole program used. For zstd and LZ4 that is a demo program of this repository, including its 64 MB of file buffers. For 7-Zip it is `7z.exe`.
- **zstd level 22** is no faster with 28 threads than with 8: zstd splits the data into 512 MB pieces at this level, so this file keeps only 6 threads busy. It also reserves much more memory than it uses: 14 GB with 8 threads and 24 GB with 28.

zstd was measured with the compression code of the simple demo, built for Win64 with Delphi 13, and a multithreaded zstd 1.6.0 DLL from the [build scripts](libzstd-dll/BuildScripts/README.md). LZ4 is version 1.11.1, its DLL built from the official sources with multithreading. 7-Zip is version 26.06 (x64). Both were measured later on the same PC with the benchmark program below. The table has only compression, decompression speed is in the next section. The PC has an Intel Core i7-14700 (20 cores, 28 threads), 64 GB of RAM and an NVMe SSD. Times vary between runs, even by 30-40 %, so small differences mean nothing.

### Win32 and Win64

The same file and computer, single-threaded. Higher is better:

| Algorithm | Level | Compress MB/s, Win32 | Compress MB/s, Win64 | Win64 is faster | Decompress MB/s, Win32 | Decompress MB/s, Win64 | Win64 is faster |
|---|--:|--:|--:|--:|--:|--:|--:|
| zstd | 1 | 704 | 985 | 40 % | 1768 | 2404 | 36 % |
| zstd | 3 | 333 | 473 | 42 % | 1485 | 2015 | 36 % |
| zstd | 9 | 104 | 127 | 22 % | 1251 | 1688 | 35 % |
| LZ4 | 1 | 761 | 1201 | 58 % | 2651 | 2728 | no real difference |
| LZ4 | 3 | 125 | 136 | 9 % | 1975 | 2008 | no real difference |

- **How it was measured:** the average of the best 5 of 10 runs, Win32 and Win64 alternately. Reading and writing files is not included, so the numbers are higher than in the table above.
- **Compressed files** are the same from both, except LZ4 level 1: it searches differently in Win32, and makes a smaller file (ratio 2.26, Win64 2.11).
- **Why Win64 is faster:** mostly because zstd and LZ4 handle 8 bytes at a time in 64-bit code. zstd also has special code for the BMI2 instructions of newer CPUs. It makes decompression 15 % faster in Win64, but compression only 2-4 %. The DLL checks the CPU and uses it automatically.
- **Building the DLLs for AVX2** (`-march=x86-64-v3`) is not worth it: zstd compressed 3 % faster in Win64 and no faster in Win32, and LZ4 became clearly slower in both.

### Run it yourself

The command-line benchmark in [Demos](#demos) makes the same table from any file:

```
LibZstdBenchmark C:\Data\test.bin
LibZstdBenchmark C:\Data\test.bin -levels 1,3,9 -threads 0,4,8 -runs 3
LibZstdBenchmark C:\Data\test.bin -lz4 -7z "C:\Program Files\7-Zip\7z.exe"
```

Without options it measures the zstd levels of the table above, single-threaded, with 8 threads and with all CPU threads. With a file of several gigabytes that can take hours, mostly because of levels 19 and 22. Ctrl+C stops it and keeps the results so far.

To measure LZ4 too, add `-lz4`. It needs `liblz4.dll` beside the exe, and version 1.11 or newer for several threads. The levels are 1, 3, 6, 9 and 12, or the ones in `-lz4levels`.

To measure 7-Zip too, give the path and file name of `7z.exe` with `-7z`. It is measured with the same thread counts as zstd. All settings except the level and the thread count are 7-Zip's defaults. The levels are 1, 3, 5, 7 and 9, or the ones in `-7zlevels`. `-levels none` leaves zstd out. The high levels of 7-Zip need a lot of RAM, and they are slow with a single thread, see the table above.

The results are written beside the exe:

| File | Contents |
|---|---|
| `Benchmark_<date>_<time>.md` | The table, ready to paste into a Markdown document |
| `Benchmark_<date>_<time>.csv` | The same table with every number in its own column |
| `Benchmark_<date>_<time>.txt` | Name and size of the test file, CPU make, model and core count, zstd, LZ4 and 7-Zip versions |

The compressed file is also written beside the exe while measuring, so that disk needs free space for it. Every zstd and LZ4 result is decompressed once and compared with the test file. 7-Zip archives are tested once with 7-Zip's own test command. The memory numbers of zstd are a few MB lower than in the table above, because this program has no GUI. In the Free Pascal version the memory numbers of zstd and LZ4 are about 64 MB lower still, because it has no big file buffers.

## Compatibility

The goal is to support Delphi 11 and later, and to keep up with new versions. Older versions are not a goal: full Unicode support is required, and most likely the Parallel Programming Library (PPL) too. It is tested only with Delphi 13. If you have Delphi 11 or 12, you can test it with them, and pull requests are welcome if something needs fixing.

## To do

**Support for Win64 ARM and macOS is gladly accepted** if someone provides a pull request for it. They have to wait otherwise, because there is no hardware to test them with.

**DLL build scripts**
- [x] Win32 and Win64, with multithreading
- [ ] Win64 ARM (pull requests welcome)

**Library**
- [x] Support more of zstd's features
- [x] Archives with multiple files
  - [x] Different compression level per file type

**Lazarus / Free Pascal** (lower priority)
- [x] Win32
- [x] Win64
- [x] Linux
- [x] Demos
- [ ] macOS (pull requests welcome)

## License and credits

Based on [ZSTD.pas](https://github.com/DenisAnisimov/ZSTD.pas) by Denis Anisimov. The original repository has no license. This repository uses the permissive [MIT license](LICENSE), because many people can't use code that has no explicit license. If the original author objects, the license will be changed to another permissive one, or this repository will be removed and the work started again from scratch.

zstd itself is developed by Meta and has its own license, see `libzstd-dll\libstd\LICENSE`. `Source\LibZStd\LZ4Lib.pas` contains parts of LZ4 by Yann Collet, under the BSD 2-Clause license included in that file.

DUnitX is only used by the unit tests. It is developed by Vincent Parrett and contributors, under the Apache License 2.0.
