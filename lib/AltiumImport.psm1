Set-StrictMode -Version 2.0

Import-Module (Join-Path $PSScriptRoot 'UiAutomation.psm1') -Force

function Invoke-AltiumWizardNext {
    param($Window,$Profile)
    $root = [Windows.Automation.AutomationElement]::FromHandle($Window.Handle)
    $button = Find-AutomationElement -Root $root -Names @($Profile.Altium.NextLabels) -TimeoutSeconds 5 -RequireEnabled
    Invoke-AutomationClick -Element $button -OwnerHandle $Window.Handle
}

function Test-AltiumWindowProcessPath {
    param($Window,[string]$ExecutablePath)
    try { $candidate = (Get-Process -Id $Window.ProcessId -ErrorAction Stop).MainModule.FileName }
    catch { return $false }
    return ([IO.Path]::GetFullPath($candidate)).Equals([IO.Path]::GetFullPath($ExecutablePath), [StringComparison]::OrdinalIgnoreCase)
}

function Invoke-AltiumReadabilityCheck {
    param($PcbDocPath,$Altium,$Profile)
    $title = [IO.Path]::GetFileNameWithoutExtension($PcbDocPath)
    $started = Start-ManagedProcess -FilePath $Altium.Executable -Arguments @($PcbDocPath)
    $window = Wait-AutomationWindow -ProcessNames @('X2') -ExecutablePath $Altium.Executable -Titles @($title) -ClassNames @('TDocumentForm') -TimeoutSeconds ([int]$Profile.TimeoutSeconds.Startup)
    $stub = Get-Process -Id $started.Id -ErrorAction SilentlyContinue
    if ($stub -and $started.Id -ne $window.ProcessId -and $stub.MainWindowHandle -eq 0) {
        Stop-Process -Id $stub.Id -Force -ErrorAction SilentlyContinue
    }
    return $true
}

function Wait-AltiumSheetChange {
    param($Window,[string]$Previous,[int]$TimeoutSeconds)
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    do {
        try {
            $root = [Windows.Automation.AutomationElement]::FromHandle($Window.Handle)
            $sheet = Get-CurrentAutomationSheet -Root $root
            if ($sheet -and $sheet -ne $Previous) { return $sheet }
        }
        catch { return $null }
        Start-Sleep -Milliseconds 200
    } while ((Get-Date) -lt $deadline)
    throw "Altium importer did not leave page $Previous."
}

function Invoke-AltiumImportWizardDriver {
    param($AlgPath,$ResultRoot,$Altium,$Profile)

    $existing = @(Get-AutomationTopWindows -ProcessNames @('X2') | Where-Object { $_.ClassName -eq 'TImporterWizardFormAllegro' -and (Test-AltiumWindowProcessPath -Window $_ -ExecutablePath $Altium.Executable) })
    if ($existing.Count -gt 0) { throw 'An Allegro import wizard is already open. Close it before starting a conversion.' }
    $started = Start-ManagedProcess -FilePath $Altium.Executable -Arguments @($AlgPath)
    $window = Wait-AutomationWindow -ProcessNames @('X2') -ExecutablePath $Altium.Executable -ClassNames @('TImporterWizardFormAllegro') -TimeoutSeconds ([int]$Profile.TimeoutSeconds.Startup)
    $deadline = (Get-Date).AddSeconds([int]$Profile.TimeoutSeconds.Import)
    $clickedSheets = @{}
    $warnings = New-Object Collections.Generic.List[string]

    try {
        while ((Get-Date) -lt $deadline) {
            try { $root = [Windows.Automation.AutomationElement]::FromHandle($window.Handle) }
            catch { break }
            $sheet = Get-CurrentAutomationSheet -Root $root
            if (-not $sheet) { Start-Sleep -Milliseconds 250; continue }

            if ($sheet -eq 'Sheet_Analyze' -or $sheet -eq 'Sheet_Output') {
                Start-Sleep -Milliseconds 300
                continue
            }
            if ($sheet -eq 'Sheet_Finish') {
                $finishNames = if ($Profile.Altium.PSObject.Properties['FinishLabels']) { @($Profile.Altium.FinishLabels) } else { @('Finish') }
                try {
                    $finish = Find-AutomationElement -Root $root -Names $finishNames -TimeoutSeconds 2 -RequireEnabled
                    Invoke-AutomationClick -Element $finish -OwnerHandle $window.Handle
                }
                catch { }
                break
            }
            if (-not $clickedSheets.ContainsKey($sheet)) {
                $clickedSheets[$sheet] = $true
                Invoke-AltiumWizardNext -Window $window -Profile $Profile
                Wait-AltiumSheetChange -Window $window -Previous $sheet -TimeoutSeconds 120 | Out-Null
            }
            else { Start-Sleep -Milliseconds 250 }
        }
    }
    finally {
        Start-Sleep -Milliseconds 300
        $stub = Get-Process -Id $started.Id -ErrorAction SilentlyContinue
        if ($stub -and $started.Id -ne $window.ProcessId -and $stub.MainWindowHandle -eq 0) {
            Stop-Process -Id $stub.Id -Force -ErrorAction SilentlyContinue
        }
    }
    [pscustomobject]@{ Warnings=@($warnings | ForEach-Object { $_ }) }
}

function Invoke-AltiumAllegroImport {
    param(
        [Parameter(Mandatory=$true)][string]$AlgPath,
        [Parameter(Mandatory=$true)][string]$ResultRoot,
        [Parameter(Mandatory=$true)]$Altium,
        [Parameter(Mandatory=$true)]$Profile,
        [scriptblock]$ImportDriver,
        [scriptblock]$ReadabilityValidator
    )

    if (-not (Test-Path -LiteralPath $AlgPath -PathType Leaf)) { throw "ALG input not found: $AlgPath" }
    if (-not (Test-Path -LiteralPath $ResultRoot -PathType Container)) { throw "Result directory not found: $ResultRoot" }
    if (-not $ImportDriver) { $ImportDriver = ${function:Invoke-AltiumImportWizardDriver} }
    if (-not $ReadabilityValidator) { $ReadabilityValidator = ${function:Invoke-AltiumReadabilityCheck} }
    $driverResult = & $ImportDriver -AlgPath $AlgPath -ResultRoot $ResultRoot -Altium $Altium -Profile $Profile

    $pcb = @(Get-ChildItem -LiteralPath $ResultRoot -Recurse -File -Filter '*.PcbDoc' | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
    if (-not $pcb) { throw "Altium import created no PcbDoc under: $ResultRoot" }
    $project = @(Get-ChildItem -LiteralPath $ResultRoot -Recurse -File -Filter '*.PrjPcb' | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
    if (-not $project) { throw "Altium import created no PrjPcb under: $ResultRoot" }
    Wait-OutputFileStable -Path $pcb.FullName -TimeoutSeconds 30 | Out-Null
    Wait-OutputFileStable -Path $project.FullName -TimeoutSeconds 30 | Out-Null
    & $ReadabilityValidator -PcbDocPath $pcb.FullName -Altium $Altium -Profile $Profile | Out-Null
    [pscustomobject]@{
        PcbDocPath = $pcb.FullName
        ProjectPath = $project.FullName
        Warnings = @($driverResult.Warnings)
    }
}

Export-ModuleMember -Function Invoke-AltiumAllegroImport
