$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)

Describe 'Compatibility warning entry points' {
    foreach ($relativePath in @('Install-Helpers.ps1','Convert-PCB.ps1')) {
        It "preserves discovery warnings in $relativePath" {
            $tokens = $null
            $parseErrors = $null
            $path = Join-Path $repoRoot $relativePath
            $ast = [Management.Automation.Language.Parser]::ParseFile(
                $path,
                [ref]$tokens,
                [ref]$parseErrors
            )
            @($parseErrors).Count | Should Be 0

            $commands = @($ast.FindAll({
                param($node)
                $node -is [Management.Automation.Language.CommandAst] -and
                $node.GetCommandName() -eq 'Select-CompatibleToolchain'
            }, $true))

            $commands.Count | Should Be 1
            $commands[0].Redirections.Count | Should Be 0
        }
    }
}
