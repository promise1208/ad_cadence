[CmdletBinding()]
param(
    [Parameter(Position=0)][string]$InputPath,
    [switch]$NonInteractive
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib\Common.psm1') -Force

if ([string]::IsNullOrWhiteSpace($InputPath)) {
    if ($NonInteractive) {
        throw 'InputPath is required in non-interactive mode.'
    }
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Filter = 'PCB boards (*.brd;*.PcbDoc)|*.brd;*.PcbDoc'
    $dialog.Multiselect = $false
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
        exit 1
    }
    $InputPath = $dialog.FileName
}

Resolve-InputBoard -Path $InputPath
