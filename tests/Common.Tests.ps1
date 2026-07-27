$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$modulePath = Join-Path $repoRoot 'lib\Common.psm1'

Describe 'Common utilities' {
    BeforeEach {
        Remove-Module Common -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    It 'selects Allegro to Altium for a brd extension' {
        $result = Resolve-InputBoard 'C:\boards\main.brd' -SkipExistsCheck
        $result.Direction | Should Be 'AllegroToAltium'
    }

    It 'selects Altium to Allegro without extension case sensitivity' {
        $result = Resolve-InputBoard 'C:\boards\main.PCBDOC' -SkipExistsCheck
        $result.Direction | Should Be 'AltiumToAllegro'
    }

    It 'rejects unsupported board extensions' {
        { Resolve-InputBoard 'C:\boards\main.txt' -SkipExistsCheck } | Should Throw
    }

    It 'rejects a missing input file by default' {
        { Resolve-InputBoard (Join-Path $TestDrive 'missing.brd') } | Should Throw
    }

    It 'sanitizes invalid file-name characters' {
        Get-SafeFileName 'main:board/v1' | Should Be 'main_board_v1'
    }

    It 'round-trips JSON configuration' {
        $jsonPath = Join-Path $TestDrive 'settings.json'
        '{"AltiumPath":"C:\\AD20","CadencePath":""}' | Set-Content -LiteralPath $jsonPath -Encoding UTF8
        (Read-JsonFile $jsonPath).AltiumPath | Should Be 'C:\AD20'
    }

    It 'reads UTF-8 JSON without a byte-order mark' {
        $jsonPath = Join-Path $TestDrive 'labels.json'
        $label = ([char]0x4E0B).ToString() + [char]0x4E00 + [char]0x6B65
        $json = '{"Next":"' + $label + '"}'
        [IO.File]::WriteAllText($jsonPath, $json, (New-Object Text.UTF8Encoding($false)))
        (Read-JsonFile $jsonPath).Next | Should Be $label
    }

    It 'writes a timestamped log line' {
        $logPath = Join-Path $TestDrive 'run.log'
        Write-Log -Path $logPath -Level INFO -Message 'started'
        (Get-Content -LiteralPath $logPath -Raw) | Should Match '\[INFO\] started'
    }
}
