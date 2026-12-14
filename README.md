# Delphi.LibZstd

Delphi bindings for [Zstandard (zstd)](https://github.com/meta/zstd), the fast compression library, using `libzstd.dll`.

- `ZSTDLib.pas`: the C API of the DLL
- `ZSTD.pas`: stream classes and simple functions on top of it

Currently tested with zstd 1.6.0 and Delphi 13, on Win32 and Win64.

## Getting started

```
git clone --recurse-submodules https://github.com/TommiPrami/Delphi.LibZstd
```

1. Add `Source\LibZStd` to your project's search path.
2. Put the `libzstd.dll` for your platform next to your exe. Either:
   - build it with [these scripts](libzstd-dll/BuildScripts/README.md) to get multithreading, or
   - take it from the [official releases](https://github.com/meta/zstd/releases), which are single-threaded.

```pascal
uses
  System.Classes, System.SysUtils, ZSTDLib, ZSTD;

procedure CompressFile(const ASource, ADest: string);
begin
  ZSTDDllName := 'libzstd.dll';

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

## Folders

| Folder | Contents |
|---|---|
| `Source\LibZStd` | The library units |
| `Source\Demos\Simple` | Demo: compress a file, benchmark all levels and thread counts, cancel |
| `Source\Demos\Benchmark` | Command-line benchmark, makes tables like the one [below](#benchmark) |
| `libzstd-dll\libstd` | Official zstd sources (git submodule) |
| `libzstd-dll\BuildScripts` | Scripts and instructions for building the DLL |
| `Build` | All build output, ignored by git |

To run a demo, open its project (`Source\Demos\Simple\LibZstdTest.dproj` or `Source\Demos\Benchmark\LibZstdBenchmark.dproj`) and build it. The exe goes to `Build\Demos\<Demo>\<Platform>\<Config>`, and needs `libzstd.dll` in the same folder.

## Benchmark

The test file is a 2.98 GB Firebird database.

| Level | Ratio (file size), single-threaded | Ratio (file size), 8 or 28 threads | MB/s (time), single-threaded | MB/s (time), 8 threads | MB/s (time), 28 threads | Memory MB, single-threaded | Memory MB, 8 threads | Memory MB, 28 threads |
|--:|--:|--:|--:|--:|--:|--:|--:|--:|
| 1 | 3.02 (0.99 GB) | 2.99 (1.00 GB) | 808 (3.77s) | 2218 (1.37s) | 2117 (1.44s) | 81 | 122 | 168 |
| 3 | 3.51 (0.85 GB) | 3.60 (0.83 GB) | 451 (6.76s) | 2135 (1.43s) | 2219 (1.37s) | 85 | 216 | 408 |
| 6 | 3.68 (0.81 GB) | 3.77 (0.79 GB) | 204 (14.96s) | 1034 (2.95s) | 1438 (2.12s) | 85 | 233 | 507 |
| 9 | 3.87 (0.77 GB) | 3.99 (0.75 GB) | 140 (21.75s) | 563 (5.42s) | 605 (5.04s) | 94 | 402 | 1029 |
| 12 | 3.89 (0.76 GB) | 4.01 (0.74 GB) | 73.4 (41.52s) | 295 (10.32s) | 334 (9.11s) | 124 | 641 | 1867 |
| 15 | 3.94 (0.76 GB) | 4.04 (0.74 GB) | 23.9 (127.42s) | 118 (25.90s) | 202 (15.05s) | 148 | 834 | 2541 |
| 19 | 5.10 (0.58 GB) | 5.11 (0.58 GB) | 4.3 (707.91s) | 21.3 (143.12s) | 44.3 (68.81s) | 169 | 1177 | 3582 |
| 22 | 5.47 (0.54 GB) | 5.48 (0.54 GB) | 1.7 (1748.56s) | 5.3 (570.28s) | 5.3 (578.19s) | 913 | 7706 | 7707 |

- **Ratio:** original size / compressed size, so higher is better. The compressed file size is in parentheses.
- **MB/s:** uncompressed data per second, including reading and writing the files. The total elapsed time in seconds is in parentheses. Median of three runs for levels 1-9, one run for the higher levels.
- **Memory:** the most RAM the whole demo program used, including its 64 MB of file buffers.
- **Level 22** is no faster with 28 threads than with 8: zstd splits the data into 512 MB pieces at this level, so this file keeps only 6 threads busy. It also reserves much more memory than it uses: 14 GB with 8 threads and 24 GB with 28.

Measured with the compression code of the simple demo, built for Win64 with Delphi 13, and a multithreaded zstd 1.6.0 DLL from the [build scripts](libzstd-dll/BuildScripts/README.md). The PC has an Intel Core i7-14700 (20 cores, 28 threads), 64 GB of RAM and an NVMe SSD. Speeds vary between runs, the single-threaded ones the most.

### Run it yourself

`Source\Demos\Benchmark` makes the same table from any file:

```
LibZstdBenchmark C:\Data\test.bin
LibZstdBenchmark C:\Data\test.bin -levels 1,3,9 -threads 0,4,8 -runs 3
```

Without options it measures the levels of the table above, single-threaded, with 8 threads and with all CPU threads. With a file of several gigabytes that can take hours, mostly because of levels 19 and 22. Ctrl+C stops it and keeps the results so far.

The results are written beside the exe:

| File | Contents |
|---|---|
| `Benchmark_<date>_<time>.md` | The table, ready to paste into a Markdown document |
| `Benchmark_<date>_<time>.csv` | The same table with every number in its own column |
| `Benchmark_<date>_<time>.txt` | Name and size of the test file, CPU make, model and core count, zstd version |

The compressed file is also written beside the exe while measuring, so that disk needs free space for it. Every result is decompressed once and compared with the test file. The memory numbers are a few MB lower than in the table above, because this program has no GUI.

## Compatibility

The goal is to support Delphi 11 and later, and to keep up with new versions. Older versions are not a goal: full Unicode support is required, and most likely the Parallel Programming Library (PPL) too. Pull requests are welcome.

## To do

**DLL build scripts**
- [x] Win32 and Win64, with multithreading
- [ ] Win64 ARM

**Library**
- [ ] Support more of zstd's features
- [ ] Archives with multiple files
  - [ ] Different compression settings per file or file type, if the API and the format allow it
- [ ] Test with Delphi 11 and 12

**Lazarus / Free Pascal** (lower priority)
- [ ] Win32
- [ ] Win64
- [ ] Linux
- [ ] macOS

## License and credits

Based on [ZSTD.pas](https://github.com/DenisAnisimov/ZSTD.pas) by Denis Anisimov. The original repository has no license. This repository uses the permissive [MIT license](LICENSE), because many people can't use code that has no explicit license. If the original author objects, the license will be changed to another permissive one, or this repository will be removed and the work started again from scratch.

zstd itself is developed by Meta and has its own license, see `libzstd-dll\libstd\LICENSE`. `Source\LibZStd\LZ4Lib.pas` contains parts of LZ4 by Yann Collet, under the BSD 2-Clause license included in that file.
