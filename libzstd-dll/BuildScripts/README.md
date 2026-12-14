# Building libzstd.dll

These scripts build `libzstd.dll` for Win32 and Win64 from the official sources, with **multithreading enabled**.

Why build it yourself: the prebuilt DLLs in the [official releases](https://github.com/meta/zstd/releases) (checked with 1.6.0) are built without multithreading. They work with this library, but accept only 0 worker threads.

## 1. Get the sources

The zstd sources are a git submodule in `libzstd-dll\libstd`, pinned to release **v1.6.0**. If the folder is empty:

```
git submodule update --init
```

## 2. Install a C compiler

Any MinGW-w64 based Clang or GCC works. [llvm-mingw](https://github.com/mstorsjo/llvm-mingw) is recommended, because one package builds both platforms:

```
winget install MartinStorsjo.LLVM-MinGW.UCRT
```

Or download the `ucrt-x86_64` zip from its releases page and unpack it, for example to `C:\llvm-mingw`.

GCC toolchains usually build only one platform each. With MSYS2 you need both `mingw-w64-i686-gcc` (Win32) and `mingw-w64-ucrt-x86_64-gcc` (Win64).

## 3. Build

```
libzstd-dll\BuildScripts\Build-LibZstd.cmd
```

The result is in:

```
Build\libzstd-dll\Win32\libzstd.dll
Build\libzstd-dll\Win64\libzstd.dll
```

Both files have the same name, so keep them in separate folders. Put the one that matches your application's platform next to its exe.

| Parameter | Meaning |
|---|---|
| `-Platform Win32` | Build only one platform (`Win32` or `Win64`). Default: both. |
| `-Toolchain <folder>` | Use this compiler folder instead of searching for one. |
| `-OutputDir <folder>` | Write the DLLs somewhere else. |
| `-CopyToDemo` | Also copy the DLLs to `Build\Demos\Simple`, replacing the ones there. |
| `-SkipTest` | Don't test the DLLs after building. |

Example:

```
libzstd-dll\BuildScripts\Build-LibZstd.cmd -Platform Win64 -Toolchain C:\llvm-mingw -CopyToDemo
```

Without `-Toolchain`, the script looks in this order: the `LIBZSTD_TOOLCHAIN` environment variable, `libzstd-dll\toolchain` (ignored by git), `PATH`, winget packages, and the usual folders such as `C:\llvm-mingw`, `C:\msys64` and `C:\w64devkit`.

## The test

After building, each DLL is checked by `Test-LibZstd.ps1`: it must load, allow worker threads, and compress and decompress 16 MB correctly with 0, 1 and 4 workers. The build fails if the test fails.

To test any DLL yourself, use the PowerShell that matches its platform:

```
rem Win64
C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe -ExecutionPolicy Bypass -File Test-LibZstd.ps1 -Dll <file>

rem Win32
C:\Windows\SysWOW64\WindowsPowerShell\v1.0\powershell.exe -ExecutionPolicy Bypass -File Test-LibZstd.ps1 -Dll <file>
```

The official prebuilt DLLs fail this test on purpose: "built without multithreading".

## Build options used

| Option | Why |
|---|---|
| `-DZSTD_MULTITHREAD` | Enables worker threads (`ZSTD_c_nbWorkers`). |
| `-DZSTD_DLL_EXPORT=1` | Exports the API functions. |
| `-DZSTD_LEGACY_SUPPORT=0` | zstd's own default: files from versions before 0.8 can't be read. |
| `-O3 -s -DNDEBUG` | Optimized, without debug symbols. |
| `-static` | The DLL doesn't need the compiler's runtime DLLs. |
| `-mstackrealign` (Win32) | Delphi aligns the Win32 stack to 4 bytes, GCC expects 16. |

DLLs built with a UCRT toolchain use the Universal C Runtime, which is part of Windows 10 and later.

## Win32 memory limit

A 32-bit process has only 2 GB of address space by default, and every worker thread needs its own buffers. At the highest levels zstd runs out of it and reports "Allocation error : not enough memory". Measured with zstd 1.6.0 from Delphi:

| Level | Worker threads that work (2 GB) | With `{$SETPEFLAGS $20}` in the .dpr (4 GB) |
| --- | --- | --- |
| up to 19 | 28 (the most tested) | 28 |
| 20 | 6, fails with 7 | 12, fails with 13 |
| 21 and 22 | 0 (single-threaded only) | 4, fails with 5 |

The 4 GB setting works on 64-bit Windows. The demo uses it, and its benchmark logs the combinations that run out of memory and continues with the next one. On Win64 every combination worked.

## Updating zstd

```
cd libzstd-dll\libstd
git fetch --tags
git checkout v<new version>
cd ..\..
git add libzstd-dll/libstd
```

Then rebuild, check that the test passes, and compare `lib\zstd.h` with `Source\LibZStd\ZSTDLib.pas` for API changes.
