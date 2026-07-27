Set-StrictMode -Version 2.0

function Get-RelativeHelperPath {
    param([string]$Root,[string]$FullName)
    $prefix = $Root.TrimEnd('\') + '\'
    if (-not $FullName.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Helper path is outside source root: $FullName"
    }
    return $FullName.Substring($prefix.Length)
}

function Write-Utf8NoBom {
    param([string]$Path,[string]$Content)
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false)))
}

function Install-ConverterHelpers {
    param(
        [Parameter(Mandatory=$true)]$Toolchain,
        [string]$StateRoot,
        [string]$ToolkitRoot
    )

    if (-not $ToolkitRoot) { $ToolkitRoot = Split-Path -Parent $PSScriptRoot }
    if (-not $StateRoot) { $StateRoot = Join-Path $env:LOCALAPPDATA 'AdCadenceConverter' }
    $sourceRoot = Join-Path $ToolkitRoot 'helpers'
    if (-not (Test-Path -LiteralPath $sourceRoot -PathType Container)) {
        throw "Helper source directory not found: $sourceRoot"
    }

    $installRoot = Join-Path $StateRoot $Toolchain.Profile.Id
    New-Item -ItemType Directory -Path $installRoot -Force | Out-Null
    $updated = New-Object Collections.Generic.List[string]
    $manifestFiles = New-Object Collections.Generic.List[object]

    foreach ($source in @(Get-ChildItem -LiteralPath $sourceRoot -Recurse -File | Sort-Object FullName)) {
        $relative = Get-RelativeHelperPath -Root $sourceRoot -FullName $source.FullName
        $destination = Join-Path $installRoot $relative
        $destinationParent = Split-Path -Parent $destination
        New-Item -ItemType Directory -Path $destinationParent -Force | Out-Null
        $sourceHash = (Get-FileHash -LiteralPath $source.FullName -Algorithm SHA256).Hash
        $destinationHash = if (Test-Path -LiteralPath $destination) { (Get-FileHash -LiteralPath $destination -Algorithm SHA256).Hash } else { $null }
        if ($sourceHash -ne $destinationHash) {
            Copy-Item -LiteralPath $source.FullName -Destination $destination -Force
            $updated.Add($relative)
        }
        $manifestFiles.Add([pscustomobject]@{ Path=$relative; SHA256=$sourceHash })
    }

    $manifestFileArray = @($manifestFiles | ForEach-Object { $_ })
    $manifest = [ordered]@{
        FormatVersion = 1
        ProfileId = $Toolchain.Profile.Id
        AltiumVersion = $Toolchain.Altium.Version
        CadenceVersion = $Toolchain.Cadence.Version
        Files = $manifestFileArray
    }
    $manifestPath = Join-Path $installRoot 'manifest.json'
    $manifestJson = $manifest | ConvertTo-Json -Depth 6
    $currentManifest = if (Test-Path -LiteralPath $manifestPath) { Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8 } else { $null }
    if ($currentManifest -ne $manifestJson) {
        Write-Utf8NoBom -Path $manifestPath -Content $manifestJson
        $updated.Add('manifest.json')
    }

    $installedFileArray = @($manifestFileArray | ForEach-Object { Join-Path $installRoot $_.Path })
    $updatedFileArray = @($updated | ForEach-Object { $_ })
    [pscustomobject]@{
        Changed = ($updated.Count -gt 0)
        InstallRoot = $installRoot
        ManifestPath = $manifestPath
        InstalledFiles = $installedFileArray
        UpdatedFiles = $updatedFileArray
    }
}

Export-ModuleMember -Function Install-ConverterHelpers
