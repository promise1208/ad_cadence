$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$modulePath = Join-Path $repoRoot 'lib\Installer.psm1'

Describe 'Helper installation' {
    BeforeEach {
        Remove-Module Installer -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        $script:toolchain = [pscustomobject]@{
            Altium = [pscustomobject]@{ Version='20.0.13'; Root='C:\AD20' }
            Cadence = [pscustomobject]@{ Version='16.6'; Root='D:\SPB_16.6' }
            Profile = [pscustomobject]@{ Id='ad20-cadence16.6' }
        }
    }

    It 'installs managed files and a hash manifest' {
        $result = Install-ConverterHelpers -Toolchain $toolchain -StateRoot $TestDrive -ToolkitRoot $repoRoot
        $result.Changed | Should Be $true
        Test-Path -LiteralPath $result.ManifestPath | Should Be $true
        $result.InstalledFiles.Count | Should BeGreaterThan 2
        (Get-Content -LiteralPath $result.ManifestPath -Raw -Encoding UTF8) | Should Match 'ad20-cadence16\.6'
    }

    It 'does not change an identical second installation' {
        Install-ConverterHelpers -Toolchain $toolchain -StateRoot $TestDrive -ToolkitRoot $repoRoot | Out-Null
        $second = Install-ConverterHelpers -Toolchain $toolchain -StateRoot $TestDrive -ToolkitRoot $repoRoot
        $second.Changed | Should Be $false
        $second.UpdatedFiles.Count | Should Be 0
    }

    It 'keeps Altium and Cadence helpers in separate directories' {
        $result = Install-ConverterHelpers -Toolchain $toolchain -StateRoot $TestDrive -ToolkitRoot $repoRoot
        Test-Path -LiteralPath (Join-Path $result.InstallRoot 'altium\ExportIpc2581.pas.template') | Should Be $true
        Test-Path -LiteralPath (Join-Path $result.InstallRoot 'cadence\README.txt') | Should Be $true
    }
}
