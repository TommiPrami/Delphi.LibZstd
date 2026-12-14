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
| `libzstd-dll\libstd` | Official zstd sources (git submodule) |
| `libzstd-dll\BuildScripts` | Scripts and instructions for building the DLL |
| `Build` | All build output, ignored by git |

To run the demo, open `Source\Demos\Simple\LibZstdTest.dproj` and build it. The exe goes to `Build\Demos\Simple\<Platform>\<Config>`, and needs `libzstd.dll` in the same folder.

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

Based on [ZSTD.pas](https://github.com/DenisAnisimov/ZSTD.pas) by Denis Anisimov. The original repository has no license. This repository uses the permissive MIT license, because many people can't use code that has no explicit license. If the original author objects, the license will be changed to another permissive one, or this repository will be removed and the work started again from scratch.

zstd itself is developed by Meta and has its own license, see `libzstd-dll\libstd\LICENSE`.
