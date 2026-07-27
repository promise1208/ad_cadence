$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$modulePath = Join-Path $repoRoot 'lib\CadenceImport.psm1'

Describe 'Cadence IPC-2581 import adapter' {
    BeforeEach {
        Remove-Module CadenceImport -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $script:ipc = Join-Path $root 'main.cvg'
        Set-Content -LiteralPath $ipc -Value '<IPC-2581/>' -Encoding ASCII
        $script:cadence = [pscustomobject]@{ Bin=$root; Version='16.6' }
        Set-Content -LiteralPath (Join-Path $root 'ipc2581_in.exe') -Value 'fixture' -Encoding ASCII
        Set-Content -LiteralPath (Join-Path $root 'extracta.exe') -Value 'fixture' -Encoding ASCII
        $script:profile = [pscustomobject]@{ TimeoutSeconds=[pscustomobject]@{ CadenceImport=20 } }
        $script:captured = $null
        $script:validationRunner = { [pscustomobject]@{ ExitCode=0; TimedOut=$false; StandardOutput='properties'; StandardError='' } }
    }

    It 'passes layer/features flags and an explicit board output path' {
        $runner = {
            param($FilePath,$Arguments,$WorkingDirectory,$TimeoutSeconds)
            $script:captured = [pscustomobject]@{ FilePath=$FilePath; Arguments=$Arguments; WorkingDirectory=$WorkingDirectory }
            $outputPath = $Arguments[$Arguments.IndexOf('-o') + 1]
            Set-Content -LiteralPath $outputPath -Value 'brd' -Encoding ASCII
            Set-Content -LiteralPath (Join-Path $WorkingDirectory 'ipc2581_in.log') -Value @('WARNING: fixture warning','ipc2581 import complete.') -Encoding ASCII
            [pscustomobject]@{ ExitCode=0; TimedOut=$false; StandardOutput='done'; StandardError='' }
        }
        $result = Invoke-CadenceIpc2581Import -Ipc2581Path $ipc -ResultRoot $root -Cadence $cadence -Profile $profile -OutputBaseName 'converted' -CommandRunner $runner -ValidationRunner $validationRunner
        ($captured.Arguments -contains '-xg') | Should Be $true
        ($captured.Arguments -contains '-o') | Should Be $true
        $result.BrdPath | Should Match 'converted\.brd$'
        $result.WarningCount | Should Be 1
    }

    It 'rejects a successful exit that creates no board' {
        $missingBoard = Join-Path $root 'missing.brd'
        if (Test-Path -LiteralPath $missingBoard) { Remove-Item -LiteralPath $missingBoard -Force }
        $runner = { [pscustomobject]@{ ExitCode=0; TimedOut=$false; StandardOutput=''; StandardError='' } }
        { Invoke-CadenceIpc2581Import -Ipc2581Path $ipc -ResultRoot $root -Cadence $cadence -Profile $profile -OutputBaseName 'missing' -CommandRunner $runner -ValidationRunner $validationRunner } | Should Throw
    }

    It 'accepts the legacy exit code one only with a board and completion marker' {
        $runner = {
            param($FilePath,$Arguments,$WorkingDirectory,$TimeoutSeconds)
            $outputPath = $Arguments[$Arguments.IndexOf('-o') + 1]
            Set-Content -LiteralPath $outputPath -Value 'brd' -Encoding ASCII
            Set-Content -LiteralPath (Join-Path $WorkingDirectory 'ipc2581_in.log') -Value 'ipc2581 import complete.' -Encoding ASCII
            [pscustomobject]@{ ExitCode=1; TimedOut=$false; StandardOutput=''; StandardError='' }
        }
        $result = Invoke-CadenceIpc2581Import -Ipc2581Path $ipc -ResultRoot $root -Cadence $cadence -Profile $profile -OutputBaseName 'legacy' -CommandRunner $runner -ValidationRunner $validationRunner
        $result.BrdPath | Should Match 'legacy\.brd$'
        ($result.Warnings -join ' ') | Should Match 'exit code 1'
    }

    It 'requires a completion marker even when the importer exits zero' {
        $runner = {
            param($FilePath,$Arguments,$WorkingDirectory,$TimeoutSeconds)
            $outputPath = $Arguments[$Arguments.IndexOf('-o') + 1]
            Set-Content -LiteralPath $outputPath -Value 'brd' -Encoding ASCII
            Set-Content -LiteralPath (Join-Path $WorkingDirectory 'ipc2581_in.log') -Value 'stopped early' -Encoding ASCII
            [pscustomobject]@{ ExitCode=0; TimedOut=$false; StandardOutput=''; StandardError='' }
        }
        { Invoke-CadenceIpc2581Import -Ipc2581Path $ipc -ResultRoot $root -Cadence $cadence -Profile $profile -OutputBaseName 'incomplete' -CommandRunner $runner -ValidationRunner $validationRunner } | Should Throw
    }

    It 'rejects a board that Cadence extracta cannot parse' {
        $runner = {
            param($FilePath,$Arguments,$WorkingDirectory,$TimeoutSeconds)
            $outputPath = $Arguments[$Arguments.IndexOf('-o') + 1]
            Set-Content -LiteralPath $outputPath -Value 'brd' -Encoding ASCII
            Set-Content -LiteralPath (Join-Path $WorkingDirectory 'ipc2581_in.log') -Value 'ipc2581 import complete.' -Encoding ASCII
            [pscustomobject]@{ ExitCode=0; TimedOut=$false; StandardOutput=''; StandardError='' }
        }
        $badValidator = { [pscustomobject]@{ ExitCode=2; TimedOut=$false; StandardOutput=''; StandardError='bad database' } }
        { Invoke-CadenceIpc2581Import -Ipc2581Path $ipc -ResultRoot $root -Cadence $cadence -Profile $profile -OutputBaseName 'invalid' -CommandRunner $runner -ValidationRunner $badValidator } | Should Throw
    }
}
