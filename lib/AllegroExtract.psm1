Set-StrictMode -Version 2.0

function ConvertTo-NativeArgument {
    param([string]$Value)
    if ($Value -notmatch '[\s"]') { return $Value }
    return '"' + ($Value -replace '(\\*)"', '$1$1\"' -replace '(\\+)$', '$1$1') + '"'
}

function Invoke-NativeProcess {
    param(
        [string]$FilePath,
        [string[]]$Arguments,
        [string]$WorkingDirectory,
        [int]$TimeoutSeconds
    )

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
    $stdout = $stdoutTask.Result
    $stderr = $stderrTask.Result
    $exitCode = if ($finished) { $process.ExitCode } else { -1 }
    $process.Dispose()
    [pscustomobject]@{ ExitCode=$exitCode; TimedOut=(-not $finished); StandardOutput=$stdout; StandardError=$stderr }
}

function Add-FileBytes {
    param([IO.Stream]$Destination,[string]$SourcePath)
    $source = [IO.File]::OpenRead($SourcePath)
    try { $source.CopyTo($Destination) }
    finally { $source.Dispose() }
}

function Invoke-AllegroExtraction {
    param(
        [Parameter(Mandatory=$true)]$Job,
        [Parameter(Mandatory=$true)]$Cadence,
        [Parameter(Mandatory=$true)]$Profile,
        [Parameter(Mandatory=$true)][string]$ViewRoot,
        [scriptblock]$CommandRunner
    )

    if (-not $CommandRunner) { $CommandRunner = ${function:Invoke-NativeProcess} }
    $extracta = Join-Path $Cadence.Bin 'extracta.exe'
    if (-not (Test-Path -LiteralPath $extracta -PathType Leaf)) { throw "extracta.exe not found: $extracta" }
    if (-not (Test-Path -LiteralPath $ViewRoot -PathType Container)) { throw "Allegro view directory not found: $ViewRoot" }

    $viewNames = @('Board','Layer','Connectivity','NetRules','PadStack','Geometry','SymbolDefinitions','SymbolInstances')
    $views = @()
    for ($index = 0; $index -lt $viewNames.Count; $index++) {
        $name = $viewNames[$index]
        $viewPath = Join-Path $ViewRoot ("Allegro{0}View.txt" -f $name)
        if (-not (Test-Path -LiteralPath $viewPath -PathType Leaf)) { throw "Required Allegro extraction view is missing: $viewPath" }
        $views += [pscustomobject]@{
            Name = $name
            ViewPath = $viewPath
            OutputPath = Join-Path $Job.WorkRoot ('{0:D2}-{1}.txt' -f ($index + 1), $name)
        }
    }

    $workingBoard = Join-Path $Job.WorkRoot ([IO.Path]::GetFileName($Job.SourcePath))
    Copy-Item -LiteralPath $Job.SourcePath -Destination $workingBoard -Force
    $commands = @()
    foreach ($view in $views) {
        $arguments = @($workingBoard, $view.ViewPath, $view.OutputPath)
        $commands += [pscustomobject]@{ FilePath=$extracta; Arguments=$arguments; View=$view.Name }
        $run = & $CommandRunner -FilePath $extracta -Arguments $arguments -WorkingDirectory $Job.WorkRoot -TimeoutSeconds ([int]$Profile.TimeoutSeconds.ExtractView)
        if ($run.TimedOut) { throw "extracta.exe timed out while reading view $($view.Name)." }
        if ($run.ExitCode -ne 0) { throw "extracta.exe failed for view $($view.Name) with exit code $($run.ExitCode): $($run.StandardError)" }
        if (-not (Test-Path -LiteralPath $view.OutputPath -PathType Leaf) -or (Get-Item -LiteralPath $view.OutputPath).Length -le 0) {
            throw "extracta.exe produced no data for view $($view.Name)."
        }
    }

    $algPath = Join-Path $Job.ResultRoot (([IO.Path]::GetFileName($Job.SourcePath)) + '.alg')
    $destination = [IO.File]::Open($algPath, [IO.FileMode]::Create, [IO.FileAccess]::Write, [IO.FileShare]::None)
    try {
        foreach ($view in $views) { Add-FileBytes -Destination $destination -SourcePath $view.OutputPath }
    }
    finally { $destination.Dispose() }

    $recordCount = 0
    foreach ($view in $views) {
        $recordCount += @(Get-Content -LiteralPath $view.OutputPath | Where-Object { $_ -and -not $_.StartsWith('#') }).Count
    }
    $omitted = @($Profile.Cadence.OmittedExtractViews | ForEach-Object { $_ })
    [pscustomobject]@{
        AlgPath = $algPath
        RecordCount = $recordCount
        OmittedViews = $omitted
        Commands = @($commands)
        WorkingBoard = $workingBoard
    }
}

Export-ModuleMember -Function Invoke-AllegroExtraction
