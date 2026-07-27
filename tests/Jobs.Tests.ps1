$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$modulePath = Join-Path $repoRoot 'lib\Jobs.psm1'

Describe 'Conversion jobs' {
    BeforeEach {
        Remove-Module Jobs -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force -DisableNameChecking
        $caseRoot = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $caseRoot | Out-Null
        $script:source = Join-Path $caseRoot 'main.brd'
        Set-Content -LiteralPath $source -Value 'board-source' -Encoding ASCII
    }

    It 'creates a timestamped result directory beside the source' {
        $job = New-ConversionJob -SourcePath $source -Direction AllegroToAltium -Timestamp ([datetime]'2026-07-27T23:00:01')
        $job.ResultRoot | Should Match 'Converted\\main-20260727-230001$'
        Test-Path -LiteralPath $job.WorkRoot | Should Be $true
        $job.SourceHash.Length | Should Be 64
    }

    It 'adds a suffix instead of reusing an existing result directory' {
        $first = New-ConversionJob -SourcePath $source -Direction AllegroToAltium -Timestamp ([datetime]'2026-07-27T23:00:01')
        $second = New-ConversionJob -SourcePath $source -Direction AllegroToAltium -Timestamp ([datetime]'2026-07-27T23:00:01')
        $second.ResultRoot | Should Match 'main-20260727-230001-01$'
        $second.ResultRoot | Should Not Be $first.ResultRoot
    }

    It 'never accepts the source as an output path' {
        { Assert-SafeOutputPath -SourcePath $source -OutputPath $source } | Should Throw
    }

    It 'writes hashes and warnings to a successful report' {
        $job = New-ConversionJob -SourcePath $source -Direction AllegroToAltium -Timestamp ([datetime]'2026-07-27T23:00:01')
        $output = Join-Path $job.ResultRoot 'main.PcbDoc'
        Set-Content -LiteralPath $output -Value 'converted-board' -Encoding ASCII
        $result = Complete-ConversionJob -Job $job -OutputPaths @($output) -Warnings @('stackup omitted')
        $result.Status | Should Be 'Success'
        Test-Path -LiteralPath $job.ReportPath | Should Be $true
        (Get-Content -LiteralPath $job.ReportPath -Raw -Encoding UTF8) | Should Match 'stackup omitted'
        $result.Outputs[0].SHA256.Length | Should Be 64
    }

    It 'refuses completion when the source changed' {
        $job = New-ConversionJob -SourcePath $source -Direction AllegroToAltium -Timestamp ([datetime]'2026-07-27T23:00:01')
        $output = Join-Path $job.ResultRoot 'main.PcbDoc'
        Set-Content -LiteralPath $output -Value 'converted-board' -Encoding ASCII
        Add-Content -LiteralPath $source -Value 'changed'
        $message = $null
        try { Complete-ConversionJob -Job $job -OutputPaths @($output) }
        catch { $message = $_.Exception.Message }
        $message | Should Match 'source board changed'
    }

    It 'records selected tool versions and intermediate hashes' {
        $job = New-ConversionJob -SourcePath $source -Direction AllegroToAltium
        $output = Join-Path $job.ResultRoot 'main.PcbDoc'
        $intermediate = Join-Path $job.WorkRoot 'main.alg'
        Set-Content -LiteralPath $output -Value 'pcb' -Encoding ASCII
        Set-Content -LiteralPath $intermediate -Value 'alg' -Encoding ASCII
        $toolchain = [pscustomobject]@{
            Altium=[pscustomobject]@{Version='20.0.13';Root='C:\AD20'}
            Cadence=[pscustomobject]@{Version='16.6';Root='D:\SPB_16.6'}
            Profile=[pscustomobject]@{Id='ad20-cadence16.6'}
        }
        $report = Complete-ConversionJob -Job $job -OutputPaths @($output) -IntermediatePaths @($intermediate) -Toolchain $toolchain
        $report.Tools.Altium.Version | Should Be '20.0.13'
        $report.Intermediates.Count | Should Be 1
        $report.Intermediates[0].SHA256 | Should Not BeNullOrEmpty
    }

    It 'copies and hash-verifies the source into the owned work directory' {
        $job = New-ConversionJob -SourcePath $source -Direction AltiumToAllegro
        $copy = New-JobSourceCopy -Job $job
        $copy.Path | Should Not Be $source
        $copy.SHA256 | Should Be $job.SourceHash
        (Get-FileHash -LiteralPath $copy.Path -Algorithm SHA256).Hash | Should Be $job.SourceHash
    }

    It 'records source changes tools and existing diagnostics on failure' {
        $job = New-ConversionJob -SourcePath $source -Direction AltiumToAllegro
        $intermediate = Join-Path $job.WorkRoot 'partial.cvg'
        Set-Content -LiteralPath $intermediate -Value 'partial' -Encoding ASCII
        Add-Content -LiteralPath $source -Value 'changed'
        $toolchain = [pscustomobject]@{
            Altium=[pscustomobject]@{Version='20.0.13';Root='C:\AD20'}
            Cadence=[pscustomobject]@{Version='16.6';Root='D:\SPB_16.6'}
            Profile=[pscustomobject]@{Id='ad20-cadence16.6'}
        }
        $report = Fail-ConversionJob -Job $job -Stage Export -Message 'failed' -Toolchain $toolchain -IntermediatePaths @($intermediate) -LogPaths @($job.LogPath)
        $report.SourceChanged | Should Be $true
        $report.Tools.Altium.Version | Should Be '20.0.13'
        $report.Intermediates.Count | Should Be 1
    }

    It 'acquires and releases the named conversion lock' {
        $lock = Enter-ConversionLock -TimeoutMilliseconds 10
        $lock.Acquired | Should Be $true
        { Exit-ConversionLock -Lock $lock } | Should Not Throw
    }
}
