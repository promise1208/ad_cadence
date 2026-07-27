$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$entry = Join-Path $repoRoot 'Convert-PCB.ps1'

Describe 'Convert-PCB entry point' {
    It 'selects Allegro to Altium for a BRD input without starting vendor tools' {
        $board = Join-Path $TestDrive 'main.brd'
        Set-Content -LiteralPath $board -Value 'board' -Encoding ASCII
        $result = & $entry -InputPath $board -NonInteractive -WhatIfConversion
        $result.Direction | Should Be 'AllegroToAltium'
        $result.Mode | Should Be 'ValidationOnly'
    }

    It 'selects Altium to Allegro for a PcbDoc input without starting vendor tools' {
        $board = Join-Path $TestDrive 'main.PcbDoc'
        Set-Content -LiteralPath $board -Value 'board' -Encoding ASCII
        $result = & $entry -InputPath $board -NonInteractive -WhatIfConversion
        $result.Direction | Should Be 'AltiumToAllegro'
        $result.Mode | Should Be 'ValidationOnly'
    }
}
