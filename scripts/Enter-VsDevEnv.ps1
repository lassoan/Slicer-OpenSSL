<#
.SYNOPSIS
  Set up the Visual Studio C++ environment (compiler, nmake, libraries) for building
  for x64 or arm64, in the current PowerShell session.

.DESCRIPTION
  Dot-source this script, so that the environment variables stay set:

    . .\scripts\Enter-VsDevEnv.ps1 -Arch arm64

  The latest Visual Studio installation with the C++ tools for the architecture is used.
  Works on x64 and arm64 computers (x64 programs are built with the cross-compiler on an
  arm64 computer, and arm64 programs on an x64 computer).
#>
param(
  [Parameter(Mandatory)][ValidateSet('x64','arm64')][string]$Arch
)

$hostArch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
$hostIsArm64 = $hostArch -eq 'ARM64'
$vcvarsArch = switch ($Arch) {
  'x64'   { if ($hostIsArm64) { 'arm64_amd64' } else { 'amd64' } }
  'arm64' { if ($hostIsArm64) { 'arm64' } else { 'amd64_arm64' } }
}
$vcComponent = if ($Arch -eq 'arm64') { 'Microsoft.VisualStudio.Component.VC.Tools.ARM64' } else { 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64' }
$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
if (-not (Test-Path $vswhere)) { throw "vswhere.exe not found: $vswhere" }
$vsPath = & $vswhere -latest -products * -requires $vcComponent -property installationPath
if (-not $vsPath) { throw "No Visual Studio installation with component $vcComponent was found" }
$vcvarsall = Join-Path $vsPath 'VC\Auxiliary\Build\vcvarsall.bat'
# Messages of vcvarsall.bat are discarded: Windows PowerShell 5.1 would stop on its error output.
$envLines = cmd /c "`"$vcvarsall`" $vcvarsArch >nul 2>nul && set"
if ($LASTEXITCODE -ne 0) { throw "vcvarsall.bat $vcvarsArch failed" }
foreach ($line in $envLines) {
  if ($line -match '^([^=]+)=(.*)$') { [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2], 'Process') }
}
Write-Host "Visual Studio: $vsPath ($vcvarsArch)"
Write-Host "Compiler: $((Get-Command cl.exe).Source)"
