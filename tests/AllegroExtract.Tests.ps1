$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$modulePath = Join-Path $repoRoot 'lib\AllegroExtract.psm1'

function New-ExtractionFixture {
    param([string]$Root)
    $source = Join-Path $Root 'main.brd'
    $work = Join-Path $Root 'work'
    $result = Join-Path $Root 'result'
    $views = Join-Path $Root 'views'
    New-Item -ItemType Directory -Path $work,$result,$views -Force | Out-Null
    Set-Content -LiteralPath $source -Value 'source-board' -Encoding ASCII
    $names = @('Board','Layer','Connectivity','NetRules','PadStack','Geometry','SymbolDefinitions','SymbolInstances')
    foreach ($name in $names) { Set-Content -LiteralPath (Join-Path $views ("Allegro{0}View.txt" -f $name)) -Value $name -Encoding ASCII }
    [pscustomobject]@{
        Job = [pscustomobject]@{ SourcePath=$source; WorkRoot=$work; ResultRoot=$result }
        Cadence = [pscustomobject]@{ Bin=$Root }
        ViewRoot = $views
        Profile = [pscustomobject]@{
            TimeoutSeconds=[pscustomobject]@{ ExtractView=5 }
            Cadence=[pscustomobject]@{ OmittedExtractViews=@('MultiStackup') }
        }
    }
}

Describe 'Allegro extraction' {
    BeforeEach {
        Remove-Module AllegroExtract -ErrorAction SilentlyContinue
        Import-Module $modulePath -Force
        $script:fixture = New-ExtractionFixture (Join-Path $TestDrive ([guid]::NewGuid().ToString('N')))
        Set-Content -LiteralPath (Join-Path $fixture.Cadence.Bin 'extracta.exe') -Value 'fixture' -Encoding ASCII
        $script:calls = New-Object Collections.Generic.List[object]
        $script:runner = {
            param($FilePath,$Arguments,$WorkingDirectory,$TimeoutSeconds)
            $script:calls.Add([pscustomobject]@{ FilePath=$FilePath; Arguments=$Arguments; WorkingDirectory=$WorkingDirectory })
            $viewName = [IO.Path]::GetFileNameWithoutExtension($Arguments[1])
            [IO.File]::WriteAllText($Arguments[2], ("A! {0}`r`nJ! record-{0}`r`n" -f $viewName), [Text.Encoding]::ASCII)
            [pscustomobject]@{ ExitCode=0; TimedOut=$false; StandardOutput=''; StandardError='' }
        }
    }

    It 'runs eight views separately and assembles them in deterministic order' {
        $result = Invoke-AllegroExtraction -Job $fixture.Job -Cadence $fixture.Cadence -Profile $fixture.Profile -ViewRoot $fixture.ViewRoot -CommandRunner $runner
        $result.Commands.Count | Should Be 8
        $content = Get-Content -LiteralPath $result.AlgPath -Raw -Encoding ASCII
        $content.IndexOf('AllegroBoardView') | Should BeLessThan $content.IndexOf('AllegroLayerView')
        $content.IndexOf('AllegroLayerView') | Should BeLessThan $content.IndexOf('AllegroConnectivityView')
        ($result.OmittedViews -contains 'MultiStackup') | Should Be $true
        $result.RecordCount | Should BeGreaterThan 8
    }

    It 'copies the source into the owned work directory' {
        Invoke-AllegroExtraction -Job $fixture.Job -Cadence $fixture.Cadence -Profile $fixture.Profile -ViewRoot $fixture.ViewRoot -CommandRunner $runner | Out-Null
        Test-Path -LiteralPath (Join-Path $fixture.Job.WorkRoot 'main.brd') | Should Be $true
        (Get-Content -LiteralPath $fixture.Job.SourcePath -Raw) | Should Match 'source-board'
    }

    It 'fails when extracta returns a nonzero exit code' {
        $failedRunner = { [pscustomobject]@{ ExitCode=3; TimedOut=$false; StandardOutput=''; StandardError='bad view' } }
        { Invoke-AllegroExtraction -Job $fixture.Job -Cadence $fixture.Cadence -Profile $fixture.Profile -ViewRoot $fixture.ViewRoot -CommandRunner $failedRunner } | Should Throw
    }

    It 'fails before execution when a required view file is missing' {
        Remove-Item -LiteralPath (Join-Path $fixture.ViewRoot 'AllegroPadStackView.txt')
        { Invoke-AllegroExtraction -Job $fixture.Job -Cadence $fixture.Cadence -Profile $fixture.Profile -ViewRoot $fixture.ViewRoot -CommandRunner $runner } | Should Throw
    }
}
