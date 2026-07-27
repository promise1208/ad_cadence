[CmdletBinding()]
param(
    [Parameter(Position=0)][string]$InputPath,
    [switch]$NonInteractive,
    [switch]$WhatIfConversion,
    [switch]$NoOpenOutput,
    [string]$AltiumPath,
    [string]$CadencePath,
    [string]$StateRoot
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'lib\Common.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\Discovery.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\Installer.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\Jobs.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $PSScriptRoot 'lib\AllegroExtract.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\AltiumImport.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\AltiumExport.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\CadenceImport.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib\Common.psm1') -Force

$messages = Read-JsonFile (Join-Path $PSScriptRoot 'config\messages.zh-CN.json')

function Write-StatusMessage {
    param([Parameter(Mandatory=$true)][string]$Key,[object[]]$Arguments=@(),[ConsoleColor]$Color=[ConsoleColor]::Gray)
    $template = [string]$messages.$Key
    $text = if ($Arguments.Count -gt 0) { [string]::Format($template, $Arguments) } else { $template }
    Write-Host $text -ForegroundColor $Color
}

function Show-InteractiveError {
    param([string]$Message)
    if ($NonInteractive) { return }
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show($Message, 'PCB Converter', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
}

if ([string]::IsNullOrWhiteSpace($InputPath)) {
    if ($NonInteractive) {
        throw 'InputPath is required in non-interactive mode.'
    }
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Filter = 'PCB boards (*.brd;*.PcbDoc)|*.brd;*.PcbDoc|Cadence Allegro (*.brd)|*.brd|Altium Designer (*.PcbDoc)|*.PcbDoc'
    $dialog.Multiselect = $false
    if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
        exit 1
    }
    $InputPath = $dialog.FileName
}

$resolvedInput = Resolve-InputBoard -Path $InputPath
if ($WhatIfConversion) {
    return [pscustomobject]@{ Mode='ValidationOnly'; Path=$resolvedInput.FullPath; Direction=$resolvedInput.Direction }
}

$lock = $null
$job = $null
$toolchain = $null
$intermediates = @()
$stage = 'Lock'
try {
    $lock = Enter-ConversionLock -TimeoutMilliseconds 0
}
catch {
    Write-StatusMessage -Key 'Concurrent' -Arguments @($_.Exception.Message) -Color Red
    Show-InteractiveError -Message $_.Exception.Message
    exit 3
}

try {
    $stage = 'Environment'
    Write-StatusMessage -Key 'Detecting' -Color Cyan
    $toolchain = Select-CompatibleToolchain -ToolkitRoot $PSScriptRoot -AltiumPath $AltiumPath -CadencePath $CadencePath
    if ($resolvedInput.Direction -eq 'AltiumToAllegro' -and -not $toolchain.Altium.IsDxpProtocolHandler) {
        throw ("DXPProcess is registered to {0}, not the selected Altium executable {1}. Repair or re-register the selected Altium installation." -f $toolchain.Altium.DxpProtocolExecutable,$toolchain.Altium.Executable)
    }
    Write-StatusMessage -Key 'Detected' -Arguments @($toolchain.Altium.Version,$toolchain.Altium.Root,$toolchain.Cadence.Version,$toolchain.Cadence.Root)
    $helperInstall = Install-ConverterHelpers -Toolchain $toolchain -StateRoot $StateRoot -ToolkitRoot $PSScriptRoot

    $job = New-ConversionJob -SourcePath $resolvedInput.FullPath -Direction $resolvedInput.Direction
    Write-Log -Path $job.LogPath -Message ("Job {0}; direction {1}; source {2}" -f $job.Id,$job.Direction,$job.SourcePath)
    Write-Log -Path $job.LogPath -Message ("Altium {0} at {1}" -f $toolchain.Altium.Version,$toolchain.Altium.Root)
    Write-Log -Path $job.LogPath -Message ("Cadence {0} at {1}" -f $toolchain.Cadence.Version,$toolchain.Cadence.Root)
    Write-Log -Path $job.LogPath -Message ("Helpers at {0}; changed={1}" -f $helperInstall.InstallRoot,$helperInstall.Changed)
    $warnings = New-Object Collections.Generic.List[string]
    $outputs = @()
    $intermediates = @()

    if ($job.Direction -eq 'AllegroToAltium') {
        $stage = 'AllegroExtraction'
        Write-StatusMessage -Key 'Extracting' -Color Cyan
        $viewRoot = Join-Path $toolchain.Altium.Root 'System'
        $extracted = Invoke-AllegroExtraction -Job $job -Cadence $toolchain.Cadence -Profile $toolchain.Profile -ViewRoot $viewRoot
        $intermediates += $extracted.AlgPath
        if (@($extracted.OmittedViews).Count -gt 0) {
            $warnings.Add('Cadence extraction omitted unsupported views: ' + (@($extracted.OmittedViews) -join ', '))
        }
        Write-Log -Path $job.LogPath -Message ("Allegro extraction records={0}; ALG={1}" -f $extracted.RecordCount,$extracted.AlgPath)

        $stage = 'AltiumImport'
        Write-StatusMessage -Key 'ImportingAltium' -Color Cyan
        $imported = Invoke-AltiumAllegroImport -AlgPath $extracted.AlgPath -ResultRoot $job.ResultRoot -Altium $toolchain.Altium -Profile $toolchain.Profile
        $outputs = @($imported.PcbDocPath,$imported.ProjectPath)
        foreach ($warning in @($imported.Warnings)) { if ($warning) { $warnings.Add([string]$warning) } }
    }
    else {
        $stage = 'AltiumExport'
        Write-StatusMessage -Key 'ExportingIpc' -Color Cyan
        $sourceCopy = New-JobSourceCopy -Job $job
        $intermediates += $sourceCopy.Path
        $ipcRoot = Join-Path $job.WorkRoot 'ipc2581'
        New-Item -ItemType Directory -Path $ipcRoot -Force | Out-Null
        $exported = Invoke-AltiumIpc2581Export -PcbDocPath $sourceCopy.Path -OutputDirectory $ipcRoot -Altium $toolchain.Altium -Profile $toolchain.Profile -HelperRoot $helperInstall.InstallRoot
        $intermediates += $exported.Ipc2581Path
        if ($exported.StatusReportPath) { $intermediates += $exported.StatusReportPath }
        foreach ($warning in @($exported.Warnings)) { if ($warning) { $warnings.Add([string]$warning) } }
        Write-Log -Path $job.LogPath -Message ("Altium IPC-2581={0}; status={1}" -f $exported.Ipc2581Path,$exported.DriverStatus)

        $stage = 'CadenceImport'
        Write-StatusMessage -Key 'ImportingCadence' -Color Cyan
        $baseName = [IO.Path]::GetFileNameWithoutExtension($job.SourcePath)
        $imported = Invoke-CadenceIpc2581Import -Ipc2581Path $exported.Ipc2581Path -ResultRoot $job.ResultRoot -Cadence $toolchain.Cadence -Profile $toolchain.Profile -OutputBaseName $baseName
        $outputs = @($imported.BrdPath)
        foreach ($warning in @($imported.Warnings)) { if ($warning) { $warnings.Add([string]$warning) } }
        $warnings.Add('IPC-2581 translation may not preserve every vendor-specific rule; run DRC and compare the layer stack, nets, components, copper, and constraints.')
        Write-Log -Path $job.LogPath -Message ("Cadence board={0}; warning lines={1}" -f $imported.BrdPath,$imported.WarningCount)
    }

    $stage = 'Verification'
    $report = Complete-ConversionJob -Job $job -OutputPaths $outputs -Warnings @($warnings) -IntermediatePaths $intermediates -Toolchain $toolchain
    Write-StatusMessage -Key 'Success' -Arguments @($job.ResultRoot) -Color Green
    foreach ($warning in @($warnings)) { Write-StatusMessage -Key 'Warning' -Arguments @($warning) -Color Yellow }
    if (-not $NonInteractive -and -not $NoOpenOutput) { Start-Process -FilePath $job.ResultRoot | Out-Null }
    exit 0
}
catch {
    $message = $_.Exception.Message
    if ($job) {
        try { Write-Log -Path $job.LogPath -Level ERROR -Message ("Stage {0}: {1}" -f $stage,$message) } catch { }
        $diagnosticLogs = @(Get-ChildItem -LiteralPath $job.ResultRoot -Recurse -File -Filter '*.log' -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        try { Fail-ConversionJob -Job $job -Stage $stage -Message $message -Toolchain $toolchain -IntermediatePaths $intermediates -LogPaths $diagnosticLogs | Out-Null } catch { }
    }
    Write-StatusMessage -Key 'Failed' -Arguments @($stage,$message) -Color Red
    Show-InteractiveError -Message ("{0}: {1}" -f $stage,$message)
    if ($stage -eq 'Environment') { exit 2 }
    exit 1
}
finally {
    if ($lock) { Exit-ConversionLock -Lock $lock }
}
