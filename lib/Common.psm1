Set-StrictMode -Version 2.0

function Get-ToolkitRoot {
    return (Split-Path -Parent $PSScriptRoot)
}

function Read-JsonFile {
    param([Parameter(Mandatory=$true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "JSON file not found: $Path"
    }

    $content = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 -ErrorAction Stop
    if ([string]::IsNullOrWhiteSpace($content)) {
        throw "JSON file is empty: $Path"
    }
    return ($content | ConvertFrom-Json -ErrorAction Stop)
}

function Write-Log {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [ValidateSet('DEBUG','INFO','WARN','ERROR')][string]$Level = 'INFO',
        [Parameter(Mandatory=$true)][string]$Message
    )

    $parent = Split-Path -Parent $Path
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }
    $line = '{0} [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $Level, $Message
    Add-Content -LiteralPath $Path -Value $line -Encoding UTF8
}

function Get-SafeFileName {
    param([Parameter(Mandatory=$true)][string]$Name)
    return ($Name -replace '[\\/:*?"<>|]', '_')
}

function Resolve-InputBoard {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [switch]$SkipExistsCheck
    )

    if (-not $SkipExistsCheck -and -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Input board not found: $Path"
    }

    $extension = [IO.Path]::GetExtension($Path)
    if ($extension -ieq '.brd') {
        $direction = 'AllegroToAltium'
    }
    elseif ($extension -ieq '.PcbDoc') {
        $direction = 'AltiumToAllegro'
    }
    else {
        throw "Unsupported board extension: $extension"
    }

    [pscustomobject]@{
        Path = $Path
        FullPath = if ($SkipExistsCheck) { $Path } else { (Resolve-Path -LiteralPath $Path).Path }
        Direction = $direction
    }
}

Export-ModuleMember -Function Get-ToolkitRoot,Read-JsonFile,Write-Log,Get-SafeFileName,Resolve-InputBoard
