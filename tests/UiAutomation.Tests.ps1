$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$modulePath = Join-Path $repoRoot 'lib\UiAutomation.psm1'

Describe 'UI Automation primitives' {
    BeforeEach {
        Remove-Module UiAutomation -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
    }

    It 'times out with the expected window class in the error' {
        $message = $null
        try { Wait-AutomationWindow -ProcessIds @(999999) -ClassNames @('TImporterWizardFormAllegro') -TimeoutSeconds 1 }
        catch { $message = $_.Exception.Message }
        $message | Should Match 'TImporterWizardFormAllegro'
    }

    It 'waits until a file has a stable nonzero size' {
        $path = Join-Path $TestDrive 'output.PcbDoc'
        Set-Content -LiteralPath $path -Value 'board' -Encoding ASCII
        $item = Wait-OutputFileStable -Path $path -TimeoutSeconds 2 -PollMilliseconds 20 -StablePolls 2
        $item.Length | Should BeGreaterThan 0
    }

    It 'allows process-id lookup without any process names' {
        { @(Get-AutomationTopWindows -ProcessIds @(999999)) | Out-Null } | Should Not Throw
    }

    It 'provides a window-message click for legacy native controls' {
        ([AdCadenceNativeUi].GetMethod('ClickControl') -ne $null) | Should Be $true
    }
}
