[CmdletBinding()]
param(
    [switch]$NonInteractive,
    [string]$AltiumPath,
    [string]$CadencePath,
    [string]$StateRoot
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib\Discovery.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\Installer.psm1') -Force

try {
    $toolchain = Select-CompatibleToolchain -ToolkitRoot $PSScriptRoot -AltiumPath $AltiumPath -CadencePath $CadencePath
    $result = Install-ConverterHelpers -Toolchain $toolchain -StateRoot $StateRoot -ToolkitRoot $PSScriptRoot
    if (-not $NonInteractive) {
        Write-Host ("Altium {0}: {1}" -f $toolchain.Altium.Version, $toolchain.Altium.Root)
        Write-Host ("Cadence {0}: {1}" -f $toolchain.Cadence.Version, $toolchain.Cadence.Root)
        Write-Host ("Helpers: {0}" -f $result.InstallRoot)
    }
    $result
    exit 0
}
catch {
    if (-not $NonInteractive) {
        Add-Type -AssemblyName System.Windows.Forms
        [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, 'PCB Converter Setup', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
    Write-Error $_.Exception.Message
    exit 2
}
