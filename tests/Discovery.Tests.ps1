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
    New-FakeFile (Join-Path $Root 'System\OUT_ExtensionOutputJobAdapter.dll')
    New-FakeFile (Join-Path $Root 'Extensions\IPC2581\IPC2581.OUT')
    foreach ($name in @('Board','Layer','Connectivity','NetRules','PadStack','Geometry','SymbolDefinitions','SymbolInstances')) {
        New-FakeFile (Join-Path $Root ("System\Allegro{0}View.txt" -f $name))
    }
}

function New-FakeCadence {
    param([string]$Root)
    New-FakeFile (Join-Path $Root 'tools\pcb\bin\allegro.exe')
    New-FakeFile (Join-Path $Root 'tools\pcb\bin\extracta.exe')
    New-FakeFile (Join-Path $Root 'tools\pcb\bin\ipc2581_in.exe')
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

    It 'reports the exact missing Altium output-job adapter' {
        $root = Join-Path $TestDrive 'AD20-missing'
        New-FakeAltium $root
        Remove-Item -LiteralPath (Join-Path $root 'System\OUT_ExtensionOutputJobAdapter.dll')
        ((Test-AltiumInstallation -Root $root -VersionOverride '20.0').Missing -contains 'System\OUT_ExtensionOutputJobAdapter.dll') | Should Be $true
    }

    It 'reports a missing Altium IPC-2581 extension' {
        $root = Join-Path $TestDrive 'AD20-no-ipc'
        New-FakeAltium $root
        Remove-Item -LiteralPath (Join-Path $root 'Extensions\IPC2581\IPC2581.OUT')
        ((Test-AltiumInstallation -Root $root -VersionOverride '20.0' -Ipc2581SearchRoots @($root)).Missing -contains 'IPC2581 extension (IPC2581.OUT)') | Should Be $true
    }

    It 'reports a missing required Allegro extraction view' {
        $root = Join-Path $TestDrive 'AD20-no-view'
        New-FakeAltium $root
        Remove-Item -LiteralPath (Join-Path $root 'System\AllegroGeometryView.txt')
        ((Test-AltiumInstallation -Root $root -VersionOverride '20.0').Missing -contains 'System\AllegroGeometryView.txt') | Should Be $true
    }

    It 'maps IPC-2581 to the profile declared by the selected installation' {
        $root = Join-Path $TestDrive 'AD20-profile'
        New-FakeAltium $root
        Remove-Item -LiteralPath (Join-Path $root 'Extensions\IPC2581\IPC2581.OUT')
        $programData = Join-Path $TestDrive 'ProgramData'
        $profilePath = Join-Path $programData 'Altium\Profile-A\Extensions\IPC2581\IPC2581.OUT'
        New-FakeFile $profilePath
        @('Version=20.0.13','Application=Altium\Profile-A') | Set-Content -LiteralPath (Join-Path $root 'System\PrefFolder.ini') -Encoding ASCII
        (Find-AltiumIpc2581Extension -Root $root -ProgramDataRoot $programData) | Should Be $profilePath
    }

    It 'parses the executable registered for the DXP protocol' {
        InModuleScope Discovery {
            (Get-DxpExecutableFromCommand -Command '"C:\EDA\AD20\X2.exe" "%1"') | Should Be 'C:\EDA\AD20\X2.exe'
        }
    }

    It 'reports a missing Cadence IPC-2581 importer' {
        $root = Join-Path $TestDrive 'SPB_16.6'
        New-FakeCadence $root
        Remove-Item -LiteralPath (Join-Path $root 'tools\pcb\bin\ipc2581_in.exe')
        ((Test-CadenceInstallation -Root $root -VersionOverride '16.6').Missing -contains 'tools\pcb\bin\ipc2581_in.exe') | Should Be $true
    }

    It 'uses explicit paths to select a verified profile' {
        $altium = Join-Path $TestDrive 'AD20'
        $cadence = Join-Path $TestDrive 'SPB_16.6'
        New-FakeAltium $altium
        New-FakeCadence $cadence
        $compatibilityWarnings = @()
        $result = Select-CompatibleToolchain -ToolkitRoot $repoRoot -AltiumPath $altium -CadencePath $cadence -AltiumVersionOverride '20.0.13' -CadenceVersionOverride '16.6.112' -WarningVariable compatibilityWarnings
        $result.Profile.Id | Should Be 'ad20-cadence16.6'
        $result.SupportLevel | Should Be 'Verified'
        $result.CompatibilityWarning | Should BeNullOrEmpty
        @($compatibilityWarnings).Count | Should Be 0
        $result.Altium.Root | Should Be $altium
        $result.Cadence.Root | Should Be $cadence
    }

    It 'uses the AD20 profile experimentally for AD25' {
        $altium = Join-Path $TestDrive 'AD25'
        $cadence = Join-Path $TestDrive 'SPB_16.6'
        New-FakeAltium $altium
        New-FakeCadence $cadence
        $compatibilityWarnings = @()
        $result = Select-CompatibleToolchain -ToolkitRoot $repoRoot -AltiumPath $altium -CadencePath $cadence -AltiumVersionOverride '25.5.2' -CadenceVersionOverride '16.6.112' -WarningVariable compatibilityWarnings -WarningAction SilentlyContinue
        $result.Profile.Id | Should Be 'ad20-cadence16.6'
        $result.SupportLevel | Should Be 'Experimental'
        $result.CompatibilityWarning | Should Match 'Altium 25\.5\.2'
        $result.CompatibilityWarning | Should Match 'experimental'
        @($compatibilityWarnings).Count | Should Be 1
        [string]$compatibilityWarnings[0] | Should Match 'Altium 25\.5\.2'
    }

    It 'rejects Altium versions older than the verified baseline' {
        $altium = Join-Path $TestDrive 'AD19'
        $cadence = Join-Path $TestDrive 'SPB_16.6'
        New-FakeAltium $altium
        New-FakeCadence $cadence
        {
            Select-CompatibleToolchain -ToolkitRoot $repoRoot -AltiumPath $altium -CadencePath $cadence -AltiumVersionOverride '19.1' -CadenceVersionOverride '16.6'
        } | Should Throw
    }

    It 'does not relax the Cadence version pattern for experimental Altium' {
        $altium = Join-Path $TestDrive 'AD25'
        $cadence = Join-Path $TestDrive 'SPB_17.2'
        New-FakeAltium $altium
        New-FakeCadence $cadence
        {
            Select-CompatibleToolchain -ToolkitRoot $repoRoot -AltiumPath $altium -CadencePath $cadence -AltiumVersionOverride '25.5.2' -CadenceVersionOverride '17.2'
        } | Should Throw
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

    It 'formats exact missing components for discovered invalid candidates' {
        InModuleScope Discovery {
            $candidate = [pscustomobject]@{ Root='C:\AD20'; Version='20.0'; Missing=@('IPC2581 extension (IPC2581.OUT)','System\AllegroGeometryView.txt') }
            $message = Format-InstallationDiagnostics -Product Altium -Candidates @($candidate)
            $message | Should Match 'IPC2581\.OUT'
            $message | Should Match 'AllegroGeometryView\.txt'
            $message | Should Match 'C:\\AD20'
        }
    }
}
