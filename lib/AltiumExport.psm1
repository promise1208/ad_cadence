Set-StrictMode -Version 2.0

Import-Module (Join-Path $PSScriptRoot 'UiAutomation.psm1') -Force

function ConvertTo-DelphiStringLiteral {
    param([Parameter(Mandatory=$true)][string]$Value)
    return ($Value -replace "'", "''")
}

function Write-Utf8NoBomFile {
    param([Parameter(Mandatory=$true)][string]$Path,[Parameter(Mandatory=$true)][string]$Content)
    # AD20's DelphiScript loader silently rejects UTF-8 files that contain a BOM.
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false)))
}

function ConvertTo-DxpQueryValue {
    param([Parameter(Mandatory=$true)][string]$Value)
    return ([Uri]::EscapeUriString($Value)).Replace('#','%23').Replace('?','%3F')
}

function Get-RegisteredDxpExecutable {
    try {
        $command = (Get-ItemProperty -LiteralPath 'Registry::HKEY_CLASSES_ROOT\DXPProcess\shell\open\command' -ErrorAction Stop).'(default)'
        if ($command -match '^\s*"([^"]+\.exe)"') { return [Environment]::ExpandEnvironmentVariables($Matches[1]) }
        if ($command -match '^\s*([^\s]+\.exe)') { return [Environment]::ExpandEnvironmentVariables($Matches[1]) }
    }
    catch { }
    return $null
}

function Assert-AltiumDxpProtocolHandler {
    param([Parameter(Mandatory=$true)]$Altium,[string]$ProtocolExecutable)
    if (-not $ProtocolExecutable) { throw 'The DXPProcess protocol is not registered. Repair the selected Altium installation.' }
    $selected = [IO.Path]::GetFullPath([string]$Altium.Executable)
    $registered = [IO.Path]::GetFullPath($ProtocolExecutable)
    if (-not $selected.Equals($registered, [StringComparison]::OrdinalIgnoreCase)) {
        throw "DXPProcess is registered to another Altium installation: $registered; selected: $selected"
    }
    return $true
}

function New-AltiumAsciiStagingDirectory {
    $candidates = @()
    if ($env:PUBLIC) { $candidates += (Join-Path $env:PUBLIC 'Documents\AdCadenceConverter\staging') }
    if ($env:SystemDrive) { $candidates += (Join-Path $env:SystemDrive 'Users\Public\Documents\AdCadenceConverter\staging') }
    foreach ($root in @($candidates | Select-Object -Unique)) {
        if ($root -match '[^\x00-\x7F]' -or $root -match '[#?%|]') { continue }
        try {
            $path = Join-Path $root ([guid]::NewGuid().ToString('N'))
            New-Item -ItemType Directory -Path $path -Force -ErrorAction Stop | Out-Null
            return $path
        }
        catch { }
    }
    throw 'No writable ASCII-only Altium staging directory is available under the public user profile.'
}

function Invoke-AltiumIpc2581ScriptDriver {
    param($PcbDocPath,$OutputDirectory,$Altium,$Profile,$HelperRoot)

    $protocolExecutable = if ($Altium.PSObject.Properties['DxpProtocolExecutable']) { $Altium.DxpProtocolExecutable } else { Get-RegisteredDxpExecutable }
    Assert-AltiumDxpProtocolHandler -Altium $Altium -ProtocolExecutable $protocolExecutable | Out-Null

    $templatePath = Join-Path $HelperRoot 'altium\ExportIpc2581.pas.template'
    $outJobTemplate = Join-Path $HelperRoot 'altium\IPC2581.OutJob'
    foreach ($required in @($templatePath,$outJobTemplate)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Altium helper not found: $required" }
    }

    $stagingRoot = New-AltiumAsciiStagingDirectory
    $stagingPcb = Join-Path $stagingRoot 'source.PcbDoc'
    $outJobPath = Join-Path $stagingRoot 'IPC2581.OutJob'
    $scriptPath = Join-Path $stagingRoot 'ExportIpc2581.generated.pas'
    $statusPath = Join-Path $stagingRoot 'ipc2581-export.status'
    $status = $null
    try {
        Copy-Item -LiteralPath $PcbDocPath -Destination $stagingPcb
        Copy-Item -LiteralPath $outJobTemplate -Destination $outJobPath

        $tokens = [ordered]@{
            '__PCB_PATH__' = ConvertTo-DelphiStringLiteral $stagingPcb
            '__PCB_BASENAME__' = 'source.PcbDoc'
            '__OUTJOB_PATH__' = ConvertTo-DelphiStringLiteral $outJobPath
            '__OUTPUT_DIR__' = ConvertTo-DelphiStringLiteral $stagingRoot
            '__STATUS_PATH__' = ConvertTo-DelphiStringLiteral $statusPath
        }
        $content = Get-Content -LiteralPath $templatePath -Raw -Encoding UTF8
        foreach ($token in $tokens.Keys) { $content = $content.Replace($token, $tokens[$token]) }
        if ($content -match '__[A-Z_]+__') { throw 'The Altium export helper contains an unresolved template token.' }
        Write-Utf8NoBomFile -Path $scriptPath -Content $content

        $encodedScriptPath = ConvertTo-DxpQueryValue $scriptPath
        $uri = 'DXPProcess://ScriptingSystem:RunScriptFile?FileName={0}|ProcName=ExportIpc2581' -f $encodedScriptPath
        Start-Process -FilePath $uri | Out-Null

        $deadline = (Get-Date).AddSeconds([int]$Profile.TimeoutSeconds.Export)
        while ((Get-Date) -lt $deadline) {
            if (Test-Path -LiteralPath $statusPath -PathType Leaf) {
                $status = (Get-Content -LiteralPath $statusPath -Raw -Encoding UTF8).Trim()
                if ($status -like 'generated|*') { break }
                throw "Altium IPC-2581 export failed: $status"
            }
            Start-Sleep -Milliseconds 500
        }
        if (-not $status) { throw "Altium IPC-2581 export timed out after $($Profile.TimeoutSeconds.Export) seconds." }

        $stagedIpc = @(Get-ChildItem -LiteralPath $stagingRoot -File -Filter '*.cvg') | Select-Object -First 1
        if (-not $stagedIpc) { throw 'Altium reported success but created no staged IPC-2581 file.' }
        $targetName = [IO.Path]::GetFileNameWithoutExtension($PcbDocPath) + '.cvg'
        Copy-Item -LiteralPath $stagedIpc.FullName -Destination (Join-Path $OutputDirectory $targetName)
        $stagedReport = Join-Path $stagingRoot 'Status Report.Txt'
        if (Test-Path -LiteralPath $stagedReport) { Copy-Item -LiteralPath $stagedReport -Destination (Join-Path $OutputDirectory 'Status Report.Txt') }
    }
    finally {
        foreach ($diagnostic in @($scriptPath,$outJobPath,$statusPath)) {
            if (Test-Path -LiteralPath $diagnostic -PathType Leaf) {
                Copy-Item -LiteralPath $diagnostic -Destination (Join-Path $OutputDirectory ([IO.Path]::GetFileName($diagnostic))) -Force -ErrorAction SilentlyContinue
            }
        }
        try { Remove-Item -LiteralPath $stagingRoot -Recurse -Force -ErrorAction Stop } catch { }
    }
    return [pscustomobject]@{ Status=$status; Warnings=@(); ScriptPath=(Join-Path $OutputDirectory 'ExportIpc2581.generated.pas'); OutJobPath=(Join-Path $OutputDirectory 'IPC2581.OutJob') }
}

function Invoke-AltiumIpc2581Export {
    param(
        [Parameter(Mandatory=$true)][string]$PcbDocPath,
        [Parameter(Mandatory=$true)][string]$OutputDirectory,
        [Parameter(Mandatory=$true)]$Altium,
        [Parameter(Mandatory=$true)]$Profile,
        [Parameter(Mandatory=$true)][string]$HelperRoot,
        [scriptblock]$ExportDriver
    )

    if (-not (Test-Path -LiteralPath $PcbDocPath -PathType Leaf)) { throw "PcbDoc input not found: $PcbDocPath" }
    if (-not (Test-Path -LiteralPath $OutputDirectory -PathType Container)) { throw "IPC-2581 output directory not found: $OutputDirectory" }
    if (-not $ExportDriver) { $ExportDriver = ${function:Invoke-AltiumIpc2581ScriptDriver} }
    $driverResult = & $ExportDriver -PcbDocPath $PcbDocPath -OutputDirectory $OutputDirectory -Altium $Altium -Profile $Profile -HelperRoot $HelperRoot

    $ipc = @(Get-ChildItem -LiteralPath $OutputDirectory -File -Filter '*.cvg' | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
    if (-not $ipc) { throw "Altium export created no IPC-2581 CVG file under: $OutputDirectory" }
    Wait-OutputFileStable -Path $ipc.FullName -TimeoutSeconds 30 | Out-Null
    $statusReport = @(Get-ChildItem -LiteralPath $OutputDirectory -File | Where-Object { $_.Name -ieq 'Status Report.Txt' }) | Select-Object -First 1
    $warnings = New-Object Collections.Generic.List[string]
    foreach ($warning in @($driverResult.Warnings)) { if ($warning) { $warnings.Add([string]$warning) } }
    if (-not $statusReport) { $warnings.Add('Altium did not create an IPC-2581 status report.') }

    [pscustomobject]@{
        Ipc2581Path = $ipc.FullName
        StatusReportPath = if ($statusReport) { $statusReport.FullName } else { $null }
        Warnings = @($warnings | ForEach-Object { $_ })
        DriverStatus = $driverResult.Status
    }
}

Export-ModuleMember -Function Invoke-AltiumIpc2581Export
