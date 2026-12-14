<#
.SYNOPSIS
  Checks that a libzstd.dll loads, supports multithreading and compresses/decompresses correctly.

.DESCRIPTION
  Must run in a PowerShell of the same bitness as the DLL: for Win32 that is
  C:\Windows\SysWOW64\WindowsPowerShell\v1.0\powershell.exe. Build-LibZstd.ps1 takes care of that.

  Exit code 0 = OK, 1 = failed. The official prebuilt DLLs fail, because they have no multithreading.

.PARAMETER Dll
  The DLL to test.
#>
[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$Dll)

$ErrorActionPreference = 'Stop'

try {
  $Dll = (Resolve-Path -LiteralPath $Dll).ProviderPath

  $code = @'
using System;
using System.Runtime.InteropServices;

public static class LibZstdTest
{
    const string Dll = @"%DLL%";
    const CallingConvention CC = CallingConvention.Cdecl;

    [StructLayout(LayoutKind.Sequential)]
    public struct Bounds { public UIntPtr Error; public int Lower; public int Upper; }

    [DllImport(Dll, CallingConvention = CC)] static extern IntPtr ZSTD_versionString();
    [DllImport(Dll, CallingConvention = CC)] static extern Bounds ZSTD_cParam_getBounds(int param);
    [DllImport(Dll, CallingConvention = CC)] static extern IntPtr ZSTD_createCCtx();
    [DllImport(Dll, CallingConvention = CC)] static extern UIntPtr ZSTD_freeCCtx(IntPtr cctx);
    [DllImport(Dll, CallingConvention = CC)] static extern UIntPtr ZSTD_CCtx_setParameter(IntPtr cctx, int param, int value);
    [DllImport(Dll, CallingConvention = CC)] static extern UIntPtr ZSTD_compressBound(UIntPtr size);
    [DllImport(Dll, CallingConvention = CC)] static extern UIntPtr ZSTD_compress2(IntPtr cctx, byte[] dst, UIntPtr dstSize, byte[] src, UIntPtr srcSize);
    [DllImport(Dll, CallingConvention = CC)] static extern UIntPtr ZSTD_decompress(byte[] dst, UIntPtr dstSize, byte[] src, UIntPtr srcSize);
    [DllImport(Dll, CallingConvention = CC)] static extern uint ZSTD_isError(UIntPtr code);
    [DllImport(Dll, CallingConvention = CC)] static extern IntPtr ZSTD_getErrorName(UIntPtr code);

    const int CompressionLevel = 100, NbWorkers = 400, JobSize = 401;

    static UIntPtr Check(string what, UIntPtr code)
    {
        if (ZSTD_isError(code) != 0)
            throw new Exception(what + " failed: " + Marshal.PtrToStringAnsi(ZSTD_getErrorName(code)));
        return code;
    }

    public static string Version() { return Marshal.PtrToStringAnsi(ZSTD_versionString()); }
    public static int MaxWorkers() { return ZSTD_cParam_getBounds(NbWorkers).Upper; }

    // Compresses in 1 MB jobs with the given number of worker threads; returns the compressed size
    public static long RoundTrip(int sizeMB, int level, int workers)
    {
        byte[] source = new byte[sizeMB * 1024 * 1024];
        Random random = new Random(1);
        for (int i = 0; i < source.Length; i++)
            source[i] = (byte)(random.Next(4) == 0 ? random.Next(256) : i / 64);

        byte[] packed = new byte[(long)ZSTD_compressBound((UIntPtr)source.Length)];
        long packedSize;
        IntPtr cctx = ZSTD_createCCtx();
        try
        {
            Check("Set level", ZSTD_CCtx_setParameter(cctx, CompressionLevel, level));
            Check("Set workers", ZSTD_CCtx_setParameter(cctx, NbWorkers, workers));
            if (workers > 0)
                Check("Set job size", ZSTD_CCtx_setParameter(cctx, JobSize, 1024 * 1024));
            packedSize = (long)Check("Compress", ZSTD_compress2(cctx, packed, (UIntPtr)packed.Length, source, (UIntPtr)source.Length));
        }
        finally { ZSTD_freeCCtx(cctx); }

        byte[] unpacked = new byte[source.Length];
        long size = (long)Check("Decompress", ZSTD_decompress(unpacked, (UIntPtr)unpacked.Length, packed, (UIntPtr)packedSize));
        if (size != source.Length) throw new Exception("Wrong size after decompression");
        for (int i = 0; i < source.Length; i++)
            if (source[i] != unpacked[i]) throw new Exception("Data differs after decompression at " + i);
        return packedSize;
    }
}
'@
  Add-Type -TypeDefinition $code.Replace('%DLL%', $Dll.Replace('"', '""'))

  Write-Host "  Testing in a $([IntPtr]::Size * 8)-bit process: zstd $([LibZstdTest]::Version())"
  $maxWorkers = [LibZstdTest]::MaxWorkers()

  $size = [LibZstdTest]::RoundTrip(16, 3, 0)
  Write-Host "  Round trip, single-threaded:   OK (16 MB -> $($size.ToString('N0')) bytes)"

  if ($maxWorkers -lt 1) { throw 'this DLL was built without multithreading (max worker threads: 0)' }
  Write-Host "  Max worker threads: $maxWorkers"

  foreach ($workers in 1, 4) {
    $size = [LibZstdTest]::RoundTrip(16, 3, $workers)
    Write-Host "  Round trip, $workers worker thread(s): OK (16 MB -> $($size.ToString('N0')) bytes)"
  }
  exit 0
}
catch {
  $e = $_.Exception
  while ($e.InnerException) { $e = $e.InnerException }
  Write-Host "  FAILED: $($e.Message)" -ForegroundColor Red
  exit 1
}
