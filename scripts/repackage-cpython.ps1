<#
.SYNOPSIS
  Repackage the OpenSSL build that CPython uses on Windows (x64 or arm64) for Slicer.

.DESCRIPTION
  CPython's Windows builds of OpenSSL are published in the python/cpython-bin-deps
  repository, with one tag per OpenSSL version (for example "openssl-bin-3.5.10"). This
  script gets the files of one architecture at a pinned commit, checks them, and creates
  OpenSSL_<version>-win-<arch>.tar.gz with this layout:

    OpenSSL_<version>-win-<arch>/
      bin/      libcrypto and libssl DLLs and their .pdb files
      lib/      libcrypto.lib, libssl.lib (import libraries)
      include/  headers (include/openssl/*.h), and applink.c in include/ and include/openssl/
      LICENSE.txt
      SOURCE.txt  where the files come from

  The DLL names are kept as CPython builds them (the import libraries refer to them):
  libcrypto-3.dll and libssl-3.dll for x64, libcrypto-3-arm64.dll and libssl-3-arm64.dll
  for arm64. Only Release builds are available; OpenSSL has a C interface, so they can be
  used in all build configurations.

  Used by the "Package OpenSSL for Windows" GitHub Actions workflow, and can be run locally
  from Windows PowerShell 5.1 or PowerShell 7.

.EXAMPLE
  .\scripts\repackage-cpython.ps1 -Arch arm64 -WorkDir C:\t\ossl -OutDir C:\t\ossl\dist
#>
param(
  [Parameter(Mandatory)][ValidateSet('x64','arm64')][string]$Arch,
  [Parameter(Mandatory)][string]$WorkDir,
  [Parameter(Mandatory)][string]$OutDir,
  [string]$Tag = 'openssl-bin-3.5.10',
  [string]$Commit = 'ef8a8d56d8eb5285bef39a1c6c9887f48b9b9d58',
  # Build and run a small program that uses the libraries. Needs Visual Studio with the
  # C++ tools for the architecture, and a computer that can run it (an x64 computer
  # cannot run arm64 programs).
  [switch]$Test,
  # Fail if the DLLs do not have a valid Authenticode signature.
  [switch]$RequireSignature
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0

function Write-Step([string]$Message) { Write-Host "=== $Message" }

function Invoke-Native([string]$Exe, [string[]]$Arguments) {
  Write-Host "> $Exe $($Arguments -join ' ')"
  # Some tools write ordinary messages to standard error, which would stop Windows
  # PowerShell 5.1 with $ErrorActionPreference = 'Stop'. Failure is detected from the
  # exit code instead.
  $previousPreference = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    & $Exe @Arguments 2>&1 | ForEach-Object { "$_" } | Out-Host
    $exitCode = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $previousPreference
  }
  if ($exitCode -ne 0) { throw "'$Exe' failed with exit code $exitCode" }
}

function Get-PeMachine([string]$Path) {
  $bytes = [IO.File]::ReadAllBytes($Path)
  $peOffset = [BitConverter]::ToInt32($bytes, 60)
  switch ([BitConverter]::ToUInt16($bytes, $peOffset + 4)) {
    0x8664 { 'x64' }
    0xAA64 { 'arm64' }
    0x014C { 'x86' }
    default { 'unknown' }
  }
}

if ($Tag -notmatch '^openssl-bin-(\d+\.\d+\.\d+[a-z]?)$') { throw "Unexpected tag name: $Tag" }
$version = $Matches[1]
$sourceArch = if ($Arch -eq 'x64') { 'amd64' } else { 'arm64' }
$dllSuffix = if ($Arch -eq 'x64') { '-3' } else { '-3-arm64' }
$name = "OpenSSL_$($version.Replace('.', '_'))-win-$Arch"

New-Item -ItemType Directory -Force $WorkDir, $OutDir | Out-Null
$WorkDir = (Resolve-Path $WorkDir).Path
$OutDir = (Resolve-Path $OutDir).Path

#-----------------------------------------------------------------------------
Write-Step "Get $Tag ($sourceArch) from python/cpython-bin-deps"

$checkout = Join-Path $WorkDir "cpython-bin-deps-$Arch"
if (Test-Path $checkout) { Remove-Item -Recurse -Force $checkout }
Invoke-Native 'git' @('clone', '--quiet', '--depth', '1', '--branch', $Tag, '--filter=blob:none', '--no-checkout',
  'https://github.com/python/cpython-bin-deps.git', $checkout)
Invoke-Native 'git' @('-C', $checkout, 'sparse-checkout', 'set', '--no-cone', "/$sourceArch/")
Invoke-Native 'git' @('-C', $checkout, 'checkout', '--quiet')
$headCommit = (& git -C $checkout rev-parse HEAD).Trim()
if ($headCommit -ne $Commit) {
  throw "Tag $Tag points to commit $headCommit, not the expected $Commit. Check the tag before updating the pinned commit."
}
Write-Host "Commit OK: $headCommit"
$source = Join-Path $checkout $sourceArch

#-----------------------------------------------------------------------------
Write-Step 'Check files'

$dlls = @("libcrypto$dllSuffix.dll", "libssl$dllSuffix.dll")
$required = $dlls + @('libcrypto.lib', 'libssl.lib', 'LICENSE.txt', 'include\applink.c', 'include\openssl\ssl.h', 'include\openssl\opensslv.h')
foreach ($file in $required) {
  if (-not (Test-Path (Join-Path $source $file))) { throw "Missing from ${Tag}/${sourceArch}: $file" }
}

$opensslv = Get-Content -Raw (Join-Path $source 'include\openssl\opensslv.h')
if ($opensslv -notmatch '#\s*define\s+OPENSSL_VERSION_STR\s+"([^"]+)"') { throw 'OPENSSL_VERSION_STR not found in opensslv.h' }
if ($Matches[1] -ne $version) { throw "Headers are for OpenSSL $($Matches[1]), not $version" }
Write-Host "Headers: OpenSSL $version"

# Not named $isWindows: PowerShell 7 has a read-only automatic variable with that name.
$onWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
foreach ($dll in $dlls) {
  $path = Join-Path $source $dll
  $machine = Get-PeMachine $path
  if ($machine -ne $Arch) { throw "$dll is built for $machine, not $Arch" }
  $signature = 'not checked (not on Windows)'
  if ($onWindows) {
    $sig = Get-AuthenticodeSignature $path
    $signer = if ($sig.SignerCertificate) { $sig.SignerCertificate.Subject } else { 'none' }
    $signature = "$($sig.Status), signer: $signer"
    if ($RequireSignature -and $sig.Status -ne 'Valid') { throw "$dll does not have a valid signature: $signature" }
  }
  Write-Host "${dll}: $machine, signature $signature"
}

#-----------------------------------------------------------------------------
Write-Step "Create $name"

$staging = Join-Path $WorkDir "staging-$Arch"
if (Test-Path $staging) { Remove-Item -Recurse -Force $staging }
$root = Join-Path $staging $name
New-Item -ItemType Directory (Join-Path $root 'bin'), (Join-Path $root 'lib') | Out-Null
Copy-Item (Join-Path $source '*.dll'), (Join-Path $source '*.pdb') (Join-Path $root 'bin')
Copy-Item (Join-Path $source '*.lib') (Join-Path $root 'lib')
Copy-Item -Recurse (Join-Path $source 'include') $root
# CPython's include folder also contains the templates the headers are generated from.
Get-ChildItem -Recurse (Join-Path $root 'include') -Filter '*.h.in' | Remove-Item -Force
# Python's "_ssl" extension (python-cmake-buildsystem) expects applink.c in include/openssl.
Copy-Item (Join-Path $source 'include\applink.c') (Join-Path $root 'include\openssl\applink.c')
Copy-Item (Join-Path $source 'LICENSE.txt') $root
Set-Content -Encoding ascii (Join-Path $root 'SOURCE.txt') @"
OpenSSL $version for Windows $Arch, built by the CPython project.

Files of the "$sourceArch" folder of https://github.com/python/cpython-bin-deps
tag $Tag, commit $Commit
https://github.com/python/cpython-bin-deps/tree/$Commit/$sourceArch

Repackaged by https://github.com/Slicer/Slicer-OpenSSL (scripts/repackage-cpython.ps1).
"@

$archive = Join-Path $OutDir "$name.tar.gz"
if (Test-Path $archive) { Remove-Item -Force $archive }
Invoke-Native 'tar' @('-czf', $archive, '-C', $staging, $name)
$hash = (Get-FileHash -Algorithm SHA256 $archive).Hash.ToLowerInvariant()
Write-Host "$archive"
Write-Host "  size: $([math]::Round((Get-Item $archive).Length / 1MB, 1)) MB"
Write-Host "  SHA256: $hash"

#-----------------------------------------------------------------------------
if ($Test) {
  Write-Step 'Test'

  $hostArch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
  $hostIsArm64 = $hostArch -eq 'ARM64'
  if ($Arch -eq 'arm64' -and -not $hostIsArm64) { throw 'arm64 libraries can only be tested on an arm64 computer' }
  $vcvarsArch = switch ($Arch) {
    'x64'   { if ($hostIsArm64) { 'arm64_amd64' } else { 'amd64' } }
    'arm64' { 'arm64' }
  }
  $vcComponent = if ($Arch -eq 'arm64') { 'Microsoft.VisualStudio.Component.VC.Tools.ARM64' } else { 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64' }
  $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
  $vsPath = & $vswhere -latest -products * -requires $vcComponent -property installationPath
  if (-not $vsPath) { throw "No Visual Studio installation with component $vcComponent was found" }
  # Messages of vcvarsall.bat are discarded: Windows PowerShell 5.1 would stop on its error output.
  $envLines = cmd /c "`"$(Join-Path $vsPath 'VC\Auxiliary\Build\vcvarsall.bat')`" $vcvarsArch >nul 2>nul && set"
  if ($LASTEXITCODE -ne 0) { throw "vcvarsall.bat $vcvarsArch failed" }
  foreach ($line in $envLines) {
    if ($line -match '^([^=]+)=(.*)$') { [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process') }
  }
  Write-Host "Compiler: $((Get-Command cl.exe).Source)"

  $testDir = Join-Path $WorkDir "test-$Arch"
  if (Test-Path $testDir) { Remove-Item -Recurse -Force $testDir }
  New-Item -ItemType Directory $testDir | Out-Null
  Set-Content -Encoding ascii (Join-Path $testDir 'check.c') @'
#include <stdio.h>
#include <string.h>
#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/ssl.h>
int main(void)
{
  static const char expected[] = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad";
  unsigned char digest[EVP_MAX_MD_SIZE];
  unsigned int length = 0;
  char hex[2 * EVP_MAX_MD_SIZE + 1];
  unsigned int i;
  SSL_CTX* context;
  printf("%s\n", OpenSSL_version(OPENSSL_VERSION));
  if (!EVP_Digest("abc", 3, digest, &length, EVP_sha256(), NULL)) { printf("EVP_Digest failed\n"); return 1; }
  for (i = 0; i < length; ++i) { sprintf(hex + 2 * i, "%02x", digest[i]); }
  if (strcmp(hex, expected) != 0) { printf("Wrong SHA-256: %s\n", hex); return 1; }
  context = SSL_CTX_new(TLS_client_method());
  if (!context) { printf("SSL_CTX_new failed\n"); return 1; }
  SSL_CTX_free(context);
  printf("SHA-256 and TLS context OK\n");
  return 0;
}
'@
  Push-Location $testDir
  try {
    # Built in Debug mode too, to check that the release libraries work in Debug builds.
    foreach ($runtime in '/MD', '/MDd') {
      Invoke-Native 'cl.exe' @('/nologo', $runtime, "/I$root\include", 'check.c', '/Fecheck.exe',
        '/link', "/LIBPATH:$root\lib", 'libcrypto.lib', 'libssl.lib')
      Copy-Item (Join-Path $root 'bin\*.dll') $testDir
      Invoke-Native (Join-Path $testDir 'check.exe') @()
    }
  }
  finally {
    Pop-Location
  }
}

Write-Step "Done: $archive"
