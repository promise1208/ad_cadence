$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$modulePath = Join-Path $repoRoot 'lib\Discovery.psm1'

function New-FakeFile {
    param([string]$Path)
    $parent = Split-Path -Parent $Path
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
    Set-Content -LiteralPath $Path -Value 'fixture' -Encoding ASCII
}

function New-FakeAltium {
    param([string]$Root)
    New-FakeFile (Join-Path $Root 'X2.exe')
    New-FakeFile (Join-Path $Root 'System\LoadAllegro.IWZ')
    New-FakeFile (Join-Path $Root 'System\Allegro2Altium.bat')
    New-FakeFile (Join-Path $Root 'System\OUT_PADS_ASCII.dll')
}

function New-FakeCadence {
    param([string]$Root)
    New-FakeFile (Join-Path $Root 'tools\pcb\bin\allegro.exe')
    New-FakeFile (Join-Path $Root 'tools\pcb\bin\extracta.exe')
    New-FakeFile (Join-Path $Root 'tools\pcb\bin\pads_in.exe')
}

Describe 'Installation validation' {
    BeforeEach {
        Remove-Module Discovery -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    It 'validates all required AD20 components' {
        $root = Join-Path $TestDrive 'AD20'
        New-FakeAltium $root
        $result = Test-AltiumInstallation -Root $root -VersionOverride '20.0.13'
        $result.IsValid | Should Be $true
        $result.Missing.Count | Should Be 0
        $result.Version | Should Be '20.0.13'
    }

    It 'reads Altium version from PrefFolder when X2 has no version resource' {
        $root = Join-Path $TestDrive 'AD20-pref'
        New-FakeAltium $root
        'Version=20.0.13.296' | Set-Content -LiteralPath (Join-Path $root 'System\PrefFolder.ini') -Encoding ASCII
        (Test-AltiumInstallation -Root $root).Version | Should Be '20.0.13.296'
    }

    It 'reports the exact missing Altium exporter' {
        $root = Join-Path $TestDrive 'AD20-missing'
        New-FakeAltium $root
        Remove-Item -LiteralPath (Join-Path $root 'System\OUT_PADS_ASCII.dll')
        ((Test-AltiumInstallation -Root $root -VersionOverride '20.0').Missing -contains 'System\OUT_PADS_ASCII.dll') | Should Be $true
    }

    It 'reports a missing Cadence PADS importer' {
        $root = Join-Path $TestDrive 'SPB_16.6'
        New-FakeCadence $root
        Remove-Item -LiteralPath (Join-Path $root 'tools\pcb\bin\pads_in.exe')
        ((Test-CadenceInstallation -Root $root -VersionOverride '16.6').Missing -contains 'tools\pcb\bin\pads_in.exe') | Should Be $true
    }

    It 'uses explicit paths to select a compatible profile' {
        $altium = Join-Path $TestDrive 'AD20'
        $cadence = Join-Path $TestDrive 'SPB_16.6'
        New-FakeAltium $altium
        New-FakeCadence $cadence
        $result = Select-CompatibleToolchain -ToolkitRoot $repoRoot -AltiumPath $altium -CadencePath $cadence -AltiumVersionOverride '20.0.13' -CadenceVersionOverride '16.6.112'
        $result.Profile.Id | Should Be 'ad20-cadence16.6'
        $result.Altium.Root | Should Be $altium
        $result.Cadence.Root | Should Be $cadence
    }

    It 'rejects an explicit path with a missing component' {
        $altium = Join-Path $TestDrive 'AD20'
        $cadence = Join-Path $TestDrive 'SPB_16.6'
        New-FakeAltium $altium
        New-FakeCadence $cadence
        Remove-Item -LiteralPath (Join-Path $cadence 'tools\pcb\bin\extracta.exe')
        $message = $null
        try {
            Select-CompatibleToolchain -ToolkitRoot $repoRoot -AltiumPath $altium -CadencePath $cadence -AltiumVersionOverride '20.0' -CadenceVersionOverride '16.6'
        }
        catch { $message = $_.Exception.Message }
        $message | Should Match 'extracta\.exe'
    }
}

Describe 'Registry discovery resilience' {
    BeforeEach {
        Remove-Module Discovery -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    It 'skips uninstall entries without display-name properties' {
        InModuleScope Discovery {
            Mock Get-ItemProperty { [pscustomobject]@{ Unrelated = 'value' } }
            { @(Get-UninstallLocations -Product Altium) } | Should Not Throw
        }
    }
}
