[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$AlgPath)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $repoRoot 'lib\Discovery.psm1') -Force
Import-Module (Join-Path $repoRoot 'lib\AltiumImport.psm1') -Force

$alg = (Resolve-Path -LiteralPath $AlgPath).Path
$resultRoot = Split-Path -Parent $alg
$toolchain = Select-CompatibleToolchain -ToolkitRoot $repoRoot
$result = Invoke-AltiumAllegroImport -AlgPath $alg -ResultRoot $resultRoot -Altium $toolchain.Altium -Profile $toolchain.Profile
$result | Select-Object PcbDocPath,ProjectPath,Warnings
