$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$modulePath = Join-Path $repoRoot 'lib\AltiumExport.psm1'

Describe 'Altium IPC-2581 export adapter' {
    BeforeEach {
        Remove-Module AltiumExport -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        $script:root = Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
        $script:output = Join-Path $root 'ipc'
        New-Item -ItemType Directory -Path $output -Force | Out-Null
        $script:pcb = Join-Path $root 'main.PcbDoc'
        Set-Content -LiteralPath $pcb -Value 'pcb' -Encoding ASCII
        $script:altium = [pscustomobject]@{ Root='C:\AD20'; Executable='C:\AD20\X2.exe'; Version='20.0.13' }
        $script:profile = [pscustomobject]@{ TimeoutSeconds=[pscustomobject]@{ Export=20 } }
    }

    It 'returns the generated IPC-2581 file and status report' {
        $driver = {
            param($PcbDocPath,$OutputDirectory,$Altium,$Profile,$HelperRoot)
            Set-Content -LiteralPath (Join-Path $OutputDirectory 'main.cvg') -Value '<IPC-2581/>' -Encoding ASCII
            Set-Content -LiteralPath (Join-Path $OutputDirectory 'Status Report.Txt') -Value 'Finished' -Encoding ASCII
            [pscustomobject]@{ Status='generated|IPC2581|IPC2581'; Warnings=@('fixture warning') }
        }
        $result = Invoke-AltiumIpc2581Export -PcbDocPath $pcb -OutputDirectory $output -Altium $altium -Profile $profile -HelperRoot $root -ExportDriver $driver
        $result.Ipc2581Path | Should Match '\.cvg$'
        $result.StatusReportPath | Should Match 'Status Report\.Txt$'
        ($result.Warnings -contains 'fixture warning') | Should Be $true
    }

    It 'rejects an export driver that creates no IPC-2581 file' {
        Get-ChildItem -LiteralPath $output -Filter '*.cvg' -ErrorAction SilentlyContinue | Remove-Item -Force
        $driver = { [pscustomobject]@{ Status='generation-failed'; Warnings=@() } }
        { Invoke-AltiumIpc2581Export -PcbDocPath $pcb -OutputDirectory $output -Altium $altium -Profile $profile -HelperRoot $root -ExportDriver $driver } | Should Throw
    }

    It 'encodes URI fragment and query characters in script paths' {
        InModuleScope AltiumExport {
            $encoded = ConvertTo-DxpQueryValue 'D:\jobs\a # b\x?.pas'
            $encoded | Should Match '%23'
            $encoded | Should Match '%3F'
            $encoded | Should Not Match '#'
        }
    }

    It 'rejects a DXP protocol handler from another Altium installation' {
        InModuleScope AltiumExport {
            $selected = [pscustomobject]@{ Executable='C:\AD20\X2.exe' }
            { Assert-AltiumDxpProtocolHandler -Altium $selected -ProtocolExecutable 'C:\AD25\X2.exe' } | Should Throw
        }
    }
}
