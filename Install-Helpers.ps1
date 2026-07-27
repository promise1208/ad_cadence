[CmdletBinding()]
param([switch]$NonInteractive)

$ErrorActionPreference = 'Stop'
$message = 'Helper installation is available after environment discovery is initialized.'
if (-not $NonInteractive) { Write-Host $message }
[pscustomobject]@{ Ready = $false; Message = $message }
