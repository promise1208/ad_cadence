Set-StrictMode -Version 2.0

Import-Module (Join-Path $PSScriptRoot 'Common.psm1') -Force

function Get-FullNormalizedPath {
    param([string]$Path)
    return [IO.Path]::GetFullPath($Path).TrimEnd('\')
}

function Assert-SafeOutputPath {
    param(
        [Parameter(Mandatory=$true)][string]$SourcePath,
        [Parameter(Mandatory=$true)][string]$OutputPath
    )
    $source = Get-FullNormalizedPath $SourcePath
    $output = Get-FullNormalizedPath $OutputPath
    if ($source.Equals($output, [StringComparison]::OrdinalIgnoreCase)) {
        throw "Output path must not overwrite the source: $output"
    }
    return $true
}

function New-ConversionJob {
    param(
        [Parameter(Mandatory=$true)][string]$SourcePath,
        [Parameter(Mandatory=$true)][ValidateSet('AllegroToAltium','AltiumToAllegro')][string]$Direction,
        [datetime]$Timestamp = (Get-Date)
    )

    $source = (Resolve-Path -LiteralPath $SourcePath -ErrorAction Stop).Path
    $sourceDirectory = Split-Path -Parent $source
    $sourceName = [IO.Path]::GetFileNameWithoutExtension($source)
    $convertedRoot = Join-Path $sourceDirectory 'Converted'
    New-Item -ItemType Directory -Path $convertedRoot -Force | Out-Null
    $baseName = '{0}-{1}' -f (Get-SafeFileName $sourceName), $Timestamp.ToString('yyyyMMdd-HHmmss')
    $resultRoot = Join-Path $convertedRoot $baseName
    $suffix = 0
    while (Test-Path -LiteralPath $resultRoot) {
        $suffix++
        $resultRoot = Join-Path $convertedRoot ('{0}-{1:D2}' -f $baseName, $suffix)
    }
    New-Item -ItemType Directory -Path $resultRoot -ErrorAction Stop | Out-Null
    $workRoot = Join-Path $resultRoot 'work'
    New-Item -ItemType Directory -Path $workRoot -ErrorAction Stop | Out-Null

    [pscustomobject]@{
        Id = [guid]::NewGuid().ToString('N')
        Direction = $Direction
        SourcePath = $source
        SourceHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
        CreatedAt = $Timestamp
        ResultRoot = $resultRoot
        WorkRoot = $workRoot
        LogPath = Join-Path $resultRoot 'conversion.log'
        ReportPath = Join-Path $resultRoot 'conversion-report.json'
    }
}

function New-JobSourceCopy {
    param([Parameter(Mandatory=$true)]$Job)
    $copyRoot = Join-Path $Job.WorkRoot 'source-copy'
    New-Item -ItemType Directory -Path $copyRoot -Force | Out-Null
    $copyPath = Join-Path $copyRoot ([IO.Path]::GetFileName($Job.SourcePath))
    if (Test-Path -LiteralPath $copyPath) { throw "Owned source copy already exists: $copyPath" }
    Copy-Item -LiteralPath $Job.SourcePath -Destination $copyPath
    $hash = (Get-FileHash -LiteralPath $copyPath -Algorithm SHA256).Hash
    if ($hash -ne $Job.SourceHash) { throw 'The owned source copy does not match the source hash.' }
    [pscustomobject]@{ Path=$copyPath; SHA256=$hash }
}

function Write-JobReport {
    param([string]$Path,$Report)
    $json = $Report | ConvertTo-Json -Depth 8
    $temporary = $Path + '.tmp'
    [IO.File]::WriteAllText($temporary, $json, (New-Object Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

function Complete-ConversionJob {
    param(
        [Parameter(Mandatory=$true)]$Job,
        [Parameter(Mandatory=$true)][string[]]$OutputPaths,
        [string[]]$Warnings = @(),
        [string[]]$IntermediatePaths = @(),
        $Toolchain
    )

    $currentSourceHash = (Get-FileHash -LiteralPath $Job.SourcePath -Algorithm SHA256).Hash
    if ($currentSourceHash -ne $Job.SourceHash) {
        throw 'The source board changed during conversion; success cannot be reported.'
    }

    $outputs = @()
    foreach ($path in $OutputPaths) {
        Assert-SafeOutputPath -SourcePath $Job.SourcePath -OutputPath $path | Out-Null
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Expected output is missing: $path" }
        $item = Get-Item -LiteralPath $path
        if ($item.Length -le 0) { throw "Expected output is empty: $path" }
        $outputs += [pscustomobject]@{
            Path = $item.FullName
            Size = $item.Length
            SHA256 = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
        }
    }

    $intermediates = @()
    foreach ($path in $IntermediatePaths) {
        if (-not $path) { continue }
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Expected intermediate is missing: $path" }
        $item = Get-Item -LiteralPath $path
        if ($item.Length -le 0) { throw "Expected intermediate is empty: $path" }
        $intermediates += [pscustomobject]@{
            Path = $item.FullName
            Size = $item.Length
            SHA256 = (Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash
        }
    }

    $tools = $null
    if ($Toolchain) {
        $tools = [pscustomobject]@{
            Profile = $Toolchain.Profile.Id
            Altium = [pscustomobject]@{ Version=$Toolchain.Altium.Version; Root=$Toolchain.Altium.Root }
            Cadence = [pscustomobject]@{ Version=$Toolchain.Cadence.Version; Root=$Toolchain.Cadence.Root }
        }
    }

    $report = [pscustomobject]@{
        FormatVersion = 1
        JobId = $Job.Id
        Status = 'Success'
        Direction = $Job.Direction
        Source = [pscustomobject]@{ Path=$Job.SourcePath; SHA256=$Job.SourceHash }
        Outputs = @($outputs)
        Intermediates = @($intermediates)
        Tools = $tools
        Warnings = @($Warnings)
        StartedAt = $Job.CreatedAt.ToString('o')
        CompletedAt = (Get-Date).ToString('o')
    }
    Write-JobReport -Path $Job.ReportPath -Report $report
    return $report
}

function Fail-ConversionJob {
    param(
        [Parameter(Mandatory=$true)]$Job,
        [Parameter(Mandatory=$true)][string]$Stage,
        [Parameter(Mandatory=$true)][string]$Message,
        $Toolchain,
        [string[]]$IntermediatePaths = @(),
        [string[]]$LogPaths = @()
    )
    $currentHash = $null
    try { $currentHash = (Get-FileHash -LiteralPath $Job.SourcePath -Algorithm SHA256).Hash } catch { }
    $sourceChanged = ($null -ne $currentHash -and $currentHash -ne $Job.SourceHash)
    $intermediates = @()
    foreach ($path in $IntermediatePaths) {
        if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) { continue }
        $item = Get-Item -LiteralPath $path
        $intermediates += [pscustomobject]@{ Path=$item.FullName; Size=$item.Length; SHA256=(Get-FileHash -LiteralPath $item.FullName -Algorithm SHA256).Hash }
    }
    $tools = $null
    if ($Toolchain) {
        $tools = [pscustomobject]@{
            Profile = $Toolchain.Profile.Id
            Altium = [pscustomobject]@{ Version=$Toolchain.Altium.Version; Root=$Toolchain.Altium.Root }
            Cadence = [pscustomobject]@{ Version=$Toolchain.Cadence.Version; Root=$Toolchain.Cadence.Root }
        }
    }
    $diagnosticLogs = @($LogPaths | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Leaf) } | ForEach-Object { (Resolve-Path -LiteralPath $_).Path })
    $report = [pscustomobject]@{
        FormatVersion = 1
        JobId = $Job.Id
        Status = 'Failed'
        Direction = $Job.Direction
        Stage = $Stage
        Error = $Message
        Source = [pscustomobject]@{ Path=$Job.SourcePath; SHA256=$Job.SourceHash; CurrentSHA256=$currentHash }
        SourceChanged = $sourceChanged
        Tools = $tools
        Intermediates = @($intermediates)
        DiagnosticLogs = @($diagnosticLogs)
        StartedAt = $Job.CreatedAt.ToString('o')
        CompletedAt = (Get-Date).ToString('o')
    }
    Write-JobReport -Path $Job.ReportPath -Report $report
    return $report
}

function Enter-ConversionLock {
    param([int]$TimeoutMilliseconds = 0)
    $mutex = New-Object Threading.Mutex($false, 'Local\AdCadenceConverter.SingleConversion')
    try { $acquired = $mutex.WaitOne($TimeoutMilliseconds) }
    catch [Threading.AbandonedMutexException] { $acquired = $true }
    if (-not $acquired) {
        $mutex.Dispose()
        throw 'Another PCB conversion is already running.'
    }
    [pscustomobject]@{ Acquired=$true; Mutex=$mutex }
}

function Exit-ConversionLock {
    param([Parameter(Mandatory=$true)]$Lock)
    if ($Lock.Acquired -and $Lock.Mutex) {
        $Lock.Mutex.ReleaseMutex()
        $Lock.Mutex.Dispose()
        $Lock.Acquired = $false
    }
}

Export-ModuleMember -Function Assert-SafeOutputPath,New-ConversionJob,New-JobSourceCopy,Complete-ConversionJob,Fail-ConversionJob,Enter-ConversionLock,Exit-ConversionLock
