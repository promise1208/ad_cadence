$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$modulePath = Join-Path $repoRoot 'lib\AltiumImport.psm1'

Describe 'Altium Allegro import adapter' {
    BeforeEach {
        Remove-Module AltiumImport -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $root -Force | Out-Null
        $script:alg = Join-Path $root 'main.brd.alg'
        Set-Content -LiteralPath $alg -Value 'allegro-ascii' -Encoding ASCII
        $script:altium = [pscustomobject]@{ Root='C:\AD20'; Executable='C:\AD20\X2.exe'; Version='20.0.13' }
        $script:profile = [pscustomobject]@{ TimeoutSeconds=[pscustomobject]@{Startup=5;Import=20}; Altium=[pscustomobject]@{NextLabels=@('Next')} }
        $script:validator = { param($PcbDocPath,$Altium,$Profile) $true }
    }

    It 'returns only stable PcbDoc and project outputs from the requested directory' {
        $driver = {
            param($AlgPath,$ResultRoot,$Altium,$Profile)
            $projectRoot = Join-Path $ResultRoot 'Imported main.brd.PrjPcb'
            New-Item -ItemType Directory -Path $projectRoot -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $projectRoot 'main.brd.PcbDoc') -Value 'pcb' -Encoding ASCII
            Set-Content -LiteralPath (Join-Path $projectRoot 'main.brd.PrjPcb') -Value 'project' -Encoding ASCII
            [pscustomobject]@{ Warnings=@('fixture warning') }
        }
        $result = Invoke-AltiumAllegroImport -AlgPath $alg -ResultRoot $root -Altium $altium -Profile $profile -ImportDriver $driver -ReadabilityValidator $validator
        $result.PcbDocPath | Should Match '\.PcbDoc$'
        $result.ProjectPath | Should Match '\.PrjPcb$'
        ($result.Warnings -contains 'fixture warning') | Should Be $true
    }

    It 'rejects a driver that creates no PcbDoc' {
        $driver = { [pscustomobject]@{ Warnings=@() } }
        { Invoke-AltiumAllegroImport -AlgPath $alg -ResultRoot $root -Altium $altium -Profile $profile -ImportDriver $driver } | Should Throw
    }

    It 'rejects an output that Altium cannot reopen' {
        $driver = {
            param($AlgPath,$ResultRoot,$Altium,$Profile)
            $projectRoot = Join-Path $ResultRoot 'Imported main.brd.PrjPcb'
            New-Item -ItemType Directory -Path $projectRoot -Force | Out-Null
            Set-Content -LiteralPath (Join-Path $projectRoot 'main.brd.PcbDoc') -Value 'pcb' -Encoding ASCII
            Set-Content -LiteralPath (Join-Path $projectRoot 'main.brd.PrjPcb') -Value 'project' -Encoding ASCII
            [pscustomobject]@{ Warnings=@() }
        }
        $badValidator = { throw 'unreadable PcbDoc' }
        { Invoke-AltiumAllegroImport -AlgPath $alg -ResultRoot $root -Altium $altium -Profile $profile -ImportDriver $driver -ReadabilityValidator $badValidator } | Should Throw
    }
}
