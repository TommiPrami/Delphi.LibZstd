<#
.SYNOPSIS
  Builds libzstd.dll for Win32 and Win64 with multithreading support, from the zstd submodule.

.DESCRIPTION
  Needs a MinGW-w64 based C compiler (Clang or GCC); llvm-mingw can build both platforms.
  See README.md in this folder.

  Output: Build\libzstd-dll\<Platform>\libzstd.dll

.PARAMETER Platform
  Win32, Win64 or both (default).

.PARAMETER Toolchain
  Folder of the C toolchain, or its bin folder. When omitted, the script searches the LIBZSTD_TOOLCHAIN
  environment variable, libzstd-dll\toolchain, PATH, winget packages and the usual install folders.

.PARAMETER OutputDir
  Where the <Platform> folders are created. Default: Build\libzstd-dll in the repository.

.PARAMETER CopyToDemo
  Also copies the DLLs next to the demo executables (Build\Demos\Simple\<Platform>\Debug and Release).
  Replaces the libzstd.dll files that are there.

.PARAMETER SkipTest
  Do not run Test-LibZstd.ps1 on the built DLLs.

.EXAMPLE
  .\Build-LibZstd.ps1

.EXAMPLE
  .\Build-LibZstd.ps1 -Platform Win64 -Toolchain C:\llvm-mingw -CopyToDemo
#>
[CmdletBinding()]
param(
  [string[]]$Platform = @('Win32', 'Win64'),
  [string]$Toolchain = '',
  [string]$OutputDir = '',
  [switch]$CopyToDemo,
  [switch]$SkipTest
)

$ErrorActionPreference = 'Stop'

# A plain message instead of a PowerShell stack trace
trap { Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red; exit 1 }

$RepoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
$LibDir = Join-Path $RepoRoot 'libzstd-dll\libstd\lib'
if (-not $OutputDir) { $OutputDir = Join-Path $RepoRoot 'Build\libzstd-dll' }
$OutputDir = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDir)

# Triplet = compiler name prefix, Target = what "-dumpmachine" must print, Machine = value in the DLL's PE header
$PlatformInfo = @{
  Win32 = @{ Triplet = 'i686-w64-mingw32';   Target = '^i[3-6]86-.*(mingw|windows-gnu)'; Machine = 0x014C }
  Win64 = @{ Triplet = 'x86_64-w64-mingw32'; Target = '^x86_64-.*(mingw|windows-gnu)';   Machine = 0x8664 }
}

function Get-ToolchainBinDirs {
  # An explicitly given toolchain is the only one that is used
  $explicit = $Toolchain
  if (-not $explicit) { $explicit = $env:LIBZSTD_TOOLCHAIN }
  if ($explicit) {
    if (-not (Test-Path -LiteralPath $explicit -PathType Container)) { throw "Toolchain folder not found: $explicit" }
    $patterns = @($explicit, (Join-Path $explicit 'bin'))
  }
  else {
    $patterns = @(
      (Join-Path $RepoRoot 'libzstd-dll\toolchain\bin'),
      (Join-Path $RepoRoot 'libzstd-dll\toolchain\*\bin')
    )
    $patterns += @($env:PATH -split ';' | Where-Object { $_ })
    $patterns += @(
      "$env:LOCALAPPDATA\Microsoft\WinGet\Packages\MartinStorsjo.LLVM-MinGW.*\*\bin",
      "$env:ProgramFiles\WinGet\Packages\MartinStorsjo.LLVM-MinGW.*\*\bin",
      'C:\llvm-mingw*\bin', 'C:\llvm-mingw*\*\bin',
      'C:\msys64\mingw32\bin', 'C:\msys64\ucrt64\bin', 'C:\msys64\mingw64\bin', 'C:\msys64\clang64\bin',
      'C:\w64devkit*\bin', 'C:\mingw32\bin', 'C:\mingw64\bin'
    )
  }

  foreach ($pattern in $patterns) {
    Get-Item -Path $pattern -ErrorAction SilentlyContinue | Where-Object { $_.PSIsContainer } | ForEach-Object { $_.FullName }
  }
}

function Find-Compiler([hashtable]$Info, [string[]]$BinDirs) {
  foreach ($dir in $BinDirs) {
    foreach ($name in "$($Info.Triplet)-clang.exe", "$($Info.Triplet)-gcc.exe", 'clang.exe', 'gcc.exe') {
      $exe = Join-Path $dir $name
      if (-not (Test-Path -LiteralPath $exe)) { continue }
      $target = ''
      try { $target = [string](& $exe -dumpmachine | Select-Object -Last 1) } catch { }
      if ($target -match $Info.Target) { return $exe }
    }
  }
  return $null
}

function Get-PEMachine([string]$FileName) {
  $bytes = [IO.File]::ReadAllBytes($FileName)
  return [int][BitConverter]::ToUInt16($bytes, [BitConverter]::ToInt32($bytes, 0x3C) + 4)
}

function Get-PowerShellFor([string]$PlatformName) {
  # A DLL can only be loaded by a process of the same bitness
  if ($PlatformName -eq 'Win32') {
    $dir = if ([Environment]::Is64BitOperatingSystem) { 'SysWOW64' } else { 'System32' }
  }
  else {
    if (-not [Environment]::Is64BitOperatingSystem) { return $null }
    $dir = if ([Environment]::Is64BitProcess) { 'System32' } else { 'SysNative' }
  }
  return "$env:windir\$dir\WindowsPowerShell\v1.0\powershell.exe"
}

# --- check the arguments and find everything before building anything

# "powershell -File" passes "Win32,Win64" as one string
$platforms = @($Platform | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ } | Select-Object -Unique)
foreach ($p in $platforms) {
  if (-not $PlatformInfo.ContainsKey($p)) { throw "Unknown platform: $p (use Win32 and/or Win64)" }
}

if (-not (Test-Path -LiteralPath (Join-Path $LibDir 'zstd.h'))) {
  throw "zstd sources not found in $LibDir. Run: git submodule update --init"
}

$binDirs = @(Get-ToolchainBinDirs | Select-Object -Unique)
$compilers = @{}
foreach ($p in $platforms) {
  $compilers[$p] = Find-Compiler $PlatformInfo[$p] $binDirs
  if (-not $compilers[$p]) {
    throw ("No C compiler for $p found. Install llvm-mingw, which builds both platforms:`n" +
      "  winget install MartinStorsjo.LLVM-MinGW.UCRT`n" +
      "or give its folder: -Toolchain <folder>. See libzstd-dll\BuildScripts\README.md.")
  }
}

$header = [IO.File]::ReadAllText((Join-Path $LibDir 'zstd.h'))
$version = (@('MAJOR', 'MINOR', 'RELEASE') | ForEach-Object {
  [regex]::Match($header, "#define\s+ZSTD_VERSION_$_\s+(\d+)").Groups[1].Value }) -join '.'

# --- build

foreach ($p in $platforms) {
  $cc = $compilers[$p]
  $targetDir = Join-Path $OutputDir $p
  $dll = Join-Path $targetDir 'libzstd.dll'
  Write-Host "Building zstd $version for $p with $cc"

  New-Item -ItemType Directory -Force -Path $targetDir | Out-Null
  if (Test-Path -LiteralPath $dll) { Remove-Item -LiteralPath $dll }

  $sources = @('common', 'compress', 'decompress', 'dictBuilder' | ForEach-Object {
    Get-ChildItem -LiteralPath (Join-Path $LibDir $_) -Filter '*.c' } | ForEach-Object { $_.FullName })

  $arguments = @(
    '-shared', '-O3', '-s',
    '-static',                  # no dependency on the compiler's own runtime DLLs
    '-DZSTD_MULTITHREAD',       # the official prebuilt DLLs are built without this
    '-DZSTD_DLL_EXPORT=1',
    '-DZSTD_LEGACY_SUPPORT=0',  # same as the official default: no formats older than v0.8
    '-DNDEBUG'
  )
  if ($p -eq 'Win32') {
    # Delphi keeps the Win32 stack 4-byte aligned, but GCC expects 16 for SSE code
    $arguments += '-mstackrealign'
  }
  else {
    $sources += Join-Path $LibDir 'decompress\huf_decompress_amd64.S'
  }
  $arguments += @('-I', $LibDir) + $sources + @('-o', $dll)

  $oldPath = $env:PATH
  try {
    # GCC needs the DLLs in its own bin folder
    $env:PATH = (Split-Path $cc) + ';' + $env:PATH
    & $cc @arguments
    if ($LASTEXITCODE -ne 0) { throw "Compiling for $p failed, exit code $LASTEXITCODE" }
  }
  finally {
    $env:PATH = $oldPath
  }

  if ((Get-PEMachine $dll) -ne $PlatformInfo[$p].Machine) { throw "$dll is not a $p DLL" }
  Write-Host ("  {0} ({1:N0} bytes)" -f $dll, (Get-Item -LiteralPath $dll).Length)

  if (-not $SkipTest) {
    $powershell = Get-PowerShellFor $p
    if ($powershell) {
      & $powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'Test-LibZstd.ps1') -Dll $dll
      if ($LASTEXITCODE -ne 0) { throw "The test of $dll failed" }
    }
    else { Write-Warning "$p DLL not tested: this Windows cannot run it" }
  }
}

# Only after every platform was built and tested
if ($CopyToDemo) {
  foreach ($p in $platforms) {
    foreach ($config in 'Debug', 'Release') {
      $demoDir = Join-Path $RepoRoot "Build\Demos\Simple\$p\$config"
      New-Item -ItemType Directory -Force -Path $demoDir | Out-Null
      Copy-Item -LiteralPath (Join-Path $OutputDir "$p\libzstd.dll") -Destination $demoDir -Force
      Write-Host "Copied to $demoDir"
    }
  }
}

Write-Host 'Done.'
