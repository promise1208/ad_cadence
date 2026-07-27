[CmdletBinding()]
param([Parameter(Mandatory=$true)][string]$Board)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
Import-Module (Join-Path $repoRoot 'lib\Discovery.psm1') -Force
Import-Module (Join-Path $repoRoot 'lib\Jobs.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $repoRoot 'lib\AllegroExtract.psm1') -Force

$before = (Get-FileHash -LiteralPath $Board -Algorithm SHA256).Hash
$toolchain = Select-CompatibleToolchain -ToolkitRoot $repoRoot
$job = New-ConversionJob -SourcePath $Board -Direction AllegroToAltium
$viewRoot = Join-Path $toolchain.Altium.Root 'System'
$result = Invoke-AllegroExtraction -Job $job -Cadence $toolchain.Cadence -Profile $toolchain.Profile -ViewRoot $viewRoot
$after = (Get-FileHash -LiteralPath $Board -Algorithm SHA256).Hash
if ($before -ne $after) { throw 'Source board hash changed during extraction.' }
if (-not (Test-Path -LiteralPath $result.AlgPath) -or (Get-Item -LiteralPath $result.AlgPath).Length -le 0) {
    throw 'Real extraction did not create a non-empty ALG file.'
}
$result | Select-Object AlgPath,RecordCount,OmittedViews,@{Name='Size';Expression={(Get-Item -LiteralPath $_.AlgPath).Length}}
