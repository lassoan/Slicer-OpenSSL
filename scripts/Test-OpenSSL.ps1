<#
.SYNOPSIS
  Check an OpenSSL install tree for Windows: the architecture of its DLLs, and a small
  program built against it (with the Release and Debug C runtimes) that computes a
  SHA-256 digest and creates a TLS context.

.DESCRIPTION
  The install tree must contain bin (DLLs), lib (libcrypto.lib, libssl.lib) and include.
  Needs Visual Studio with the C++ tools for the architecture, and a computer that can
  run its programs (an x64 computer cannot run arm64 programs; an arm64 computer runs
  x64 programs using emulation).

.EXAMPLE
  .\scripts\Test-OpenSSL.ps1 -Root C:\t\OpenSSL_3_5_10-win-arm64 -Arch arm64 -WorkDir C:\t\test
#>
param(
  [Parameter(Mandatory)][string]$Root,
  [Parameter(Mandatory)][ValidateSet('x64','arm64')][string]$Arch,
  [Parameter(Mandatory)][string]$WorkDir,
  # Expected OpenSSL version (for example 3.5.10); not checked if empty.
  [string]$Version
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 3.0

function Invoke-Native([string]$Exe, [string[]]$Arguments) {
  Write-Host "> $Exe $($Arguments -join ' ')"
  # Some tools write ordinary messages to standard error, which would stop Windows
  # PowerShell 5.1 with $ErrorActionPreference = 'Stop'. Failure is detected from the
  # exit code instead.
  $previousPreference = $ErrorActionPreference
  $ErrorActionPreference = 'Continue'
  try {
    $output = & $Exe @Arguments 2>&1 | ForEach-Object { "$_" }
    $exitCode = $LASTEXITCODE
  }
  finally {
    $ErrorActionPreference = $previousPreference
  }
  $output | Out-Host
  if ($exitCode -ne 0) { throw "'$Exe' failed with exit code $exitCode" }
  return $output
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

$Root = (Resolve-Path $Root).Path
foreach ($file in 'lib\libcrypto.lib', 'lib\libssl.lib', 'include\openssl\ssl.h', 'include\openssl\applink.c') {
  if (-not (Test-Path (Join-Path $Root $file))) { throw "Missing from ${Root}: $file" }
}
$dlls = @(Get-ChildItem (Join-Path $Root 'bin') -Filter '*.dll')
if ($dlls.Count -lt 2) { throw "Expected libcrypto and libssl DLLs in $Root\bin" }
foreach ($dll in $dlls) {
  $machine = Get-PeMachine $dll.FullName
  Write-Host "$($dll.Name): $machine"
  if ($machine -ne $Arch) { throw "$($dll.Name) is built for $machine, not $Arch" }
}

$hostArch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
if ($Arch -eq 'arm64' -and $hostArch -ne 'ARM64') { throw 'arm64 libraries can only be tested on an arm64 computer' }
. (Join-Path $PSScriptRoot 'Enter-VsDevEnv.ps1') -Arch $Arch

New-Item -ItemType Directory -Force $WorkDir | Out-Null
$testDir = Join-Path (Resolve-Path $WorkDir).Path "test-$Arch-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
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
  Copy-Item (Join-Path $Root 'bin\*.dll') $testDir
  foreach ($runtime in '/MD', '/MDd') {
    $null = Invoke-Native 'cl.exe' @('/nologo', $runtime, "/I$Root\include", 'check.c', '/Fecheck.exe',
      '/link', "/LIBPATH:$Root\lib", 'libcrypto.lib', 'libssl.lib')
    $output = Invoke-Native (Join-Path $testDir 'check.exe') @()
    if ($Version -and -not ($output -match "^OpenSSL $([regex]::Escape($Version)) ")) {
      throw "The libraries are not OpenSSL ${Version}: $($output -join ' ')"
    }
  }
}
finally {
  Pop-Location
}
# The test program may stay locked for a moment after it exits (for example under
# x64 emulation, or while an antivirus scans it); a leftover folder is not an error.
Remove-Item -Recurse -Force $testDir -ErrorAction SilentlyContinue
Write-Host "OpenSSL in $Root works ($Arch)"
