Set-StrictMode -Version 2.0

Import-Module (Join-Path $PSScriptRoot 'UiAutomation.psm1') -Force

function ConvertTo-NativeArgument {
    param([string]$Value)
    if ($Value -notmatch '[\s"]') { return $Value }
    return '"' + ($Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

function Invoke-NativeProcess {
    param([string]$FilePath,[string[]]$Arguments,[string]$WorkingDirectory,[int]$TimeoutSeconds)
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $FilePath
    $info.Arguments = (($Arguments | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' ')
    $info.WorkingDirectory = $WorkingDirectory
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    if (-not $process.Start()) { throw "Failed to start process: $FilePath" }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    $finished = $process.WaitForExit($TimeoutSeconds * 1000)
    if (-not $finished) {
        try { $process.Kill() } catch { }
        $process.WaitForExit()
    }
    $result = [pscustomobject]@{
        ExitCode = if ($finished) { $process.ExitCode } else { -1 }
        TimedOut = (-not $finished)
        StandardOutput = $stdoutTask.Result
        StandardError = $stderrTask.Result
    }
    $process.Dispose()
    return $result
}

function Write-Utf8NoBom {
    param([string]$Path,[string]$Content)
    [IO.File]::WriteAllText($Path, $Content, (New-Object Text.UTF8Encoding($false)))
}

function Invoke-CadenceIpc2581Import {
    param(
        [Parameter(Mandatory=$true)][string]$Ipc2581Path,
        [Parameter(Mandatory=$true)][string]$ResultRoot,
        [Parameter(Mandatory=$true)]$Cadence,
        [Parameter(Mandatory=$true)]$Profile,
        [Parameter(Mandatory=$true)][string]$OutputBaseName,
        [scriptblock]$CommandRunner,
        [scriptblock]$ValidationRunner
    )

    if (-not (Test-Path -LiteralPath $Ipc2581Path -PathType Leaf)) { throw "IPC-2581 input not found: $Ipc2581Path" }
    if (-not (Test-Path -LiteralPath $ResultRoot -PathType Container)) { throw "Cadence result directory not found: $ResultRoot" }
    $executable = Join-Path $Cadence.Bin 'ipc2581_in.exe'
    if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) { throw "ipc2581_in.exe not found: $executable" }
    if (-not $CommandRunner) { $CommandRunner = ${function:Invoke-NativeProcess} }
    if (-not $ValidationRunner) { $ValidationRunner = ${function:Invoke-NativeProcess} }

    $safeName = [IO.Path]::GetFileName($OutputBaseName)
    if ([IO.Path]::GetExtension($safeName) -ieq '.brd') { $safeName = [IO.Path]::GetFileNameWithoutExtension($safeName) }
    if ([string]::IsNullOrWhiteSpace($safeName)) { throw 'Cadence output base name is empty.' }
    $brdPath = Join-Path $ResultRoot ($safeName + '.brd')
    $arguments = @($Ipc2581Path, '-xg', '-o', $brdPath)
    $run = & $CommandRunner -FilePath $executable -Arguments $arguments -WorkingDirectory $ResultRoot -TimeoutSeconds ([int]$Profile.TimeoutSeconds.CadenceImport)
    $consolePath = Join-Path $ResultRoot 'ipc2581_in.console.log'
    Write-Utf8NoBom -Path $consolePath -Content (($run.StandardOutput + [Environment]::NewLine + $run.StandardError).Trim())
    if ($run.TimedOut) { throw 'Cadence IPC-2581 import timed out.' }
    $logPath = Join-Path $ResultRoot 'ipc2581_in.log'
    $hasBoard = (Test-Path -LiteralPath $brdPath -PathType Leaf) -and ((Get-Item -LiteralPath $brdPath).Length -gt 0)
    $hasCompletionMarker = (Test-Path -LiteralPath $logPath -PathType Leaf) -and
        [bool](Select-String -LiteralPath $logPath -Pattern 'ipc2581 import complete\.' -Quiet -ErrorAction SilentlyContinue)
    $legacyExitWarning = $null
    if ($run.ExitCode -ne 0) {
        if ($run.ExitCode -eq 1 -and $hasBoard -and $hasCompletionMarker) {
            $legacyExitWarning = 'Cadence IPC-2581 importer returned legacy exit code 1 after reporting completion.'
        }
        else { throw "Cadence IPC-2581 import failed with exit code $($run.ExitCode). See $consolePath" }
    }
    if (-not $hasBoard) {
        throw "Cadence IPC-2581 import created no board: $brdPath"
    }
    if (-not $hasCompletionMarker) {
        throw "Cadence IPC-2581 import did not report completion. See $logPath"
    }
    Wait-OutputFileStable -Path $brdPath -TimeoutSeconds 30 | Out-Null

    $extracta = Join-Path $Cadence.Bin 'extracta.exe'
    if (-not (Test-Path -LiteralPath $extracta -PathType Leaf)) { throw "extracta.exe not found: $extracta" }
    $validation = & $ValidationRunner -FilePath $extracta -Arguments @('-P','all',$brdPath) -WorkingDirectory $ResultRoot -TimeoutSeconds ([int]$Profile.TimeoutSeconds.CadenceImport)
    $validationLogPath = Join-Path $ResultRoot 'extracta-validation.log'
    Write-Utf8NoBom -Path $validationLogPath -Content (($validation.StandardOutput + [Environment]::NewLine + $validation.StandardError).Trim())
    if ($validation.TimedOut) { throw 'Cadence output readability validation timed out.' }
    if ($validation.ExitCode -ne 0) { throw "Cadence could not parse the generated board. See $validationLogPath" }

    $warningCount = 0
    if (Test-Path -LiteralPath $logPath -PathType Leaf) {
        $warningCount = @(Select-String -LiteralPath $logPath -Pattern '^WARNING:' -ErrorAction SilentlyContinue).Count
    }
    $warnings = @()
    if ($legacyExitWarning) { $warnings += $legacyExitWarning }
    if ($warningCount -gt 0) {
        $warnings += "Cadence IPC-2581 importer reported $warningCount warning lines; review $logPath"
    }
    [pscustomobject]@{
        BrdPath = $brdPath
        LogPath = if (Test-Path -LiteralPath $logPath) { $logPath } else { $null }
        ConsoleLogPath = $consolePath
        ValidationLogPath = $validationLogPath
        WarningCount = $warningCount
        Warnings = @($warnings)
        Arguments = @($arguments)
    }
}

Export-ModuleMember -Function Invoke-CadenceIpc2581Import
