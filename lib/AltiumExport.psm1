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

function Invoke-AltiumIpc2581ScriptDriver {
    param($PcbDocPath,$OutputDirectory,$Altium,$Profile,$HelperRoot)

    $templatePath = Join-Path $HelperRoot 'altium\ExportIpc2581.pas.template'
    $outJobTemplate = Join-Path $HelperRoot 'altium\IPC2581.OutJob'
    foreach ($required in @($templatePath,$outJobTemplate)) {
        if (-not (Test-Path -LiteralPath $required -PathType Leaf)) { throw "Altium helper not found: $required" }
    }

    $outJobPath = Join-Path $OutputDirectory 'IPC2581.OutJob'
    $scriptPath = Join-Path $OutputDirectory 'ExportIpc2581.generated.pas'
    $statusPath = Join-Path $OutputDirectory 'ipc2581-export.status'
    Copy-Item -LiteralPath $outJobTemplate -Destination $outJobPath -Force

    $tokens = [ordered]@{
        '__PCB_PATH__' = ConvertTo-DelphiStringLiteral ([IO.Path]::GetFullPath($PcbDocPath))
        '__PCB_BASENAME__' = ConvertTo-DelphiStringLiteral ([IO.Path]::GetFileName($PcbDocPath))
        '__OUTJOB_PATH__' = ConvertTo-DelphiStringLiteral ([IO.Path]::GetFullPath($outJobPath))
        '__OUTPUT_DIR__' = ConvertTo-DelphiStringLiteral ([IO.Path]::GetFullPath($OutputDirectory))
        '__STATUS_PATH__' = ConvertTo-DelphiStringLiteral ([IO.Path]::GetFullPath($statusPath))
    }
    $content = Get-Content -LiteralPath $templatePath -Raw -Encoding UTF8
    foreach ($token in $tokens.Keys) { $content = $content.Replace($token, $tokens[$token]) }
    if ($content -match '__[A-Z_]+__') { throw 'The Altium export helper contains an unresolved template token.' }
    Write-Utf8NoBomFile -Path $scriptPath -Content $content

    $encodedScriptPath = [Uri]::EscapeUriString($scriptPath)
    $uri = 'DXPProcess://ScriptingSystem:RunScriptFile?FileName={0}|ProcName=ExportIpc2581' -f $encodedScriptPath
    Start-Process -FilePath $uri | Out-Null

    $deadline = (Get-Date).AddSeconds([int]$Profile.TimeoutSeconds.Export)
    while ((Get-Date) -lt $deadline) {
        if (Test-Path -LiteralPath $statusPath -PathType Leaf) {
            $status = (Get-Content -LiteralPath $statusPath -Raw -Encoding UTF8).Trim()
            if ($status -like 'generated|*') {
                return [pscustomobject]@{ Status=$status; Warnings=@(); ScriptPath=$scriptPath; OutJobPath=$outJobPath }
            }
            throw "Altium IPC-2581 export failed: $status"
        }
        Start-Sleep -Milliseconds 500
    }
    throw "Altium IPC-2581 export timed out after $($Profile.TimeoutSeconds.Export) seconds."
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
