# Portable PCB Converter Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a portable, one-file-at-a-time Windows tool that discovers local Cadence and Altium installations and converts `.brd` and `.PcbDoc` files in either direction without overwriting the source.

**Architecture:** A small pair of CMD launchers call a PowerShell 5.1 orchestrator. Focused PowerShell modules handle discovery, helper deployment, job isolation, vendor command execution, and Altium UI Automation; version-specific behavior is data-driven through JSON compatibility profiles.

**Tech Stack:** Windows PowerShell 5.1, Pester 3.4, .NET Framework registry/process/UI Automation APIs, Cadence `extracta.exe`/`pads_in.exe`, and Altium Designer import/export modules.

## Global Constraints

- Toolkit root is `D:\chr18\Documents\ad_cadence` during development but no runtime path may be hard-coded.
- The first verified combination is Cadence SPB 16.6 and Altium Designer 20.
- Other versions are detected and rejected unless their required components and a compatible profile are present.
- Source files are never modified or overwritten.
- Output is `<source-directory>\Converted\<source-name>-<timestamp>\`.
- Vendor DLLs, executables, installers, and license data are not copied or distributed.
- PADS software is not required; PADS ASCII is an intermediate format only.
- Only one conversion may run at a time.
- All production scripts remain compatible with Windows PowerShell 5.1.

---

### Task 1: Launchers, Configuration, and Common Utilities

**Files:**
- Create: `Convert-PCB.cmd`
- Create: `Convert-PCB.ps1`
- Create: `Install-Helpers.cmd`
- Create: `Install-Helpers.ps1`
- Create: `config/settings.json`
- Create: `config/compatibility.json`
- Create: `lib/Common.psm1`
- Create: `tests/Common.Tests.ps1`

**Interfaces:**
- Produces: `Get-ToolkitRoot`, `Read-JsonFile`, `Write-Log`, `Get-SafeFileName`, and `Resolve-InputBoard`.
- Produces: compatibility profile objects with `AltiumMajor`, `CadenceVersionPattern`, `Languages`, and `TimeoutSeconds` properties.

- [ ] **Step 1: Write the failing utility tests**

```powershell
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path (Split-Path $here -Parent) 'lib\Common.psm1') -Force

Describe 'Common utilities' {
    It 'resolves only supported board extensions' {
        (Resolve-InputBoard 'C:\boards\main.brd').Direction | Should Be 'AllegroToAltium'
        (Resolve-InputBoard 'C:\boards\main.PcbDoc').Direction | Should Be 'AltiumToAllegro'
        { Resolve-InputBoard 'C:\boards\main.txt' } | Should Throw
    }

    It 'sanitizes names without removing normal PCB characters' {
        Get-SafeFileName 'main:board/v1' | Should Be 'main_board_v1'
    }
}
```

- [ ] **Step 2: Run the tests and verify the initial failure**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\Common.Tests.ps1"`

Expected: FAIL because `lib\Common.psm1` does not exist.

- [ ] **Step 3: Implement the launchers, defaults, and common functions**

`Convert-PCB.cmd` and `Install-Helpers.cmd` use `%~dp0` and pass all arguments to their sibling `.ps1` files with `-ExecutionPolicy Bypass`. `settings.json` contains empty `AltiumPath` and `CadencePath` overrides. `compatibility.json` contains explicit AD20/Cadence 16.6 profiles and bilingual automation labels.

```powershell
function Resolve-InputBoard {
    param([Parameter(Mandatory=$true)][string]$Path)
    $extension = [IO.Path]::GetExtension($Path)
    switch -Regex ($extension) {
        '^\.brd$'    { [pscustomobject]@{ Path=$Path; Direction='AllegroToAltium' }; break }
        '^\.PcbDoc$' { [pscustomobject]@{ Path=$Path; Direction='AltiumToAllegro' }; break }
        default       { throw "Unsupported board extension: $extension" }
    }
}

function Get-SafeFileName {
    param([string]$Name)
    return ($Name -replace '[\\/:*?""<>|]', '_')
}
```

- [ ] **Step 4: Run utility tests**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\Common.Tests.ps1"`

Expected: all tests PASS.

- [ ] **Step 5: Commit the foundation**

```powershell
git add Convert-PCB.cmd Convert-PCB.ps1 Install-Helpers.cmd Install-Helpers.ps1 config lib/Common.psm1 tests/Common.Tests.ps1
git commit -m "feat: add portable converter foundation"
```

### Task 2: Version and Component Discovery

**Files:**
- Create: `lib/Discovery.psm1`
- Create: `tests/Discovery.Tests.ps1`
- Modify: `config/compatibility.json`

**Interfaces:**
- Consumes: `Read-JsonFile` from `lib/Common.psm1`.
- Produces: `Find-AltiumInstallations`, `Find-CadenceInstallations`, `Test-AltiumInstallation`, `Test-CadenceInstallation`, and `Select-CompatibleToolchain`.
- `Select-CompatibleToolchain` returns `{ Altium, Cadence, Profile, Diagnostics }`.

- [ ] **Step 1: Write failing discovery tests with temporary fake installations**

```powershell
Describe 'Tool discovery' {
    It 'validates all required AD20 files' {
        $root = Join-Path $TestDrive 'AD20'
        New-Item "$root\System" -ItemType Directory -Force | Out-Null
        'x' | Set-Content "$root\X2.exe"
        'x' | Set-Content "$root\System\LoadAllegro.IWZ"
        'x' | Set-Content "$root\System\Allegro2Altium.bat"
        'x' | Set-Content "$root\System\OUT_PADS_ASCII.dll"
        (Test-AltiumInstallation $root).IsValid | Should Be $true
    }

    It 'reports a missing Cadence importer' {
        $root = Join-Path $TestDrive 'SPB_16.6'
        New-Item "$root\tools\pcb\bin" -ItemType Directory -Force | Out-Null
        'x' | Set-Content "$root\tools\pcb\bin\extracta.exe"
        (Test-CadenceInstallation $root).Missing | Should Contain 'pads_in.exe'
    }
}
```

- [ ] **Step 2: Verify discovery tests fail**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\Discovery.Tests.ps1"`

Expected: FAIL because discovery commands are undefined.

- [ ] **Step 3: Implement candidate discovery and validation**

Search explicit config overrides first, then uninstall registry keys, running process executable paths, and bounded common roots. Read real versions with `[Diagnostics.FileVersionInfo]::GetVersionInfo()` and validate exact component paths. Do not recursively scan an entire drive.

```powershell
function Test-CadenceInstallation {
    param([string]$Root)
    $bin = Join-Path $Root 'tools\pcb\bin'
    $required = @('allegro.exe','extracta.exe','pads_in.exe')
    $missing = @($required | Where-Object { -not (Test-Path (Join-Path $bin $_)) })
    [pscustomobject]@{ Root=$Root; Bin=$bin; Missing=$missing; IsValid=($missing.Count -eq 0) }
}
```

- [ ] **Step 4: Run discovery tests and an actual-machine diagnostic**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\Discovery.Tests.ps1; Import-Module .\lib\Discovery.psm1 -Force; Select-CompatibleToolchain -ToolkitRoot $PWD | Format-List"`

Expected: tests PASS and diagnostics select `C:\Program Files\Altium\AD20` plus `D:\Cadence\SPB_16.6` on the development machine.

- [ ] **Step 5: Commit discovery**

```powershell
git add config/compatibility.json lib/Discovery.psm1 tests/Discovery.Tests.ps1
git commit -m "feat: discover compatible Altium and Cadence versions"
```

### Task 3: Idempotent Helper Installation

**Files:**
- Create: `lib/Installer.psm1`
- Create: `helpers/altium/README.txt`
- Create: `helpers/cadence/README.txt`
- Create: `helpers/cadence/pads_in.template.ini`
- Create: `tests/Installer.Tests.ps1`
- Modify: `Install-Helpers.ps1`

**Interfaces:**
- Consumes: the selected toolchain object from `Select-CompatibleToolchain`.
- Produces: `Install-ConverterHelpers -Toolchain <object> -StateRoot <path>` returning `{ Changed, ManifestPath, InstalledFiles }`.

- [ ] **Step 1: Write failing idempotence tests**

```powershell
Describe 'Helper installation' {
    It 'does not change an identical second installation' {
        $toolchain = [pscustomobject]@{ Altium=[pscustomobject]@{Version='20.0'}; Cadence=[pscustomobject]@{Version='16.6'} }
        $first = Install-ConverterHelpers -Toolchain $toolchain -StateRoot $TestDrive
        $second = Install-ConverterHelpers -Toolchain $toolchain -StateRoot $TestDrive
        $first.Changed | Should Be $true
        $second.Changed | Should Be $false
        Test-Path $second.ManifestPath | Should Be $true
    }
}
```

- [ ] **Step 2: Verify installer tests fail**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\Installer.Tests.ps1"`

Expected: FAIL because `Install-ConverterHelpers` is undefined.

- [ ] **Step 3: Implement user-level deployment with SHA-256 manifests**

Deploy authored helper files under `%LOCALAPPDATA%\AdCadenceConverter\<profile-id>`. Compare content hashes before writing, create `manifest.json`, and never write into the detected vendor installation. `Install-Helpers.ps1` discovers the toolchain, calls the module, prints component diagnostics, and exits nonzero when vendor components are missing.

- [ ] **Step 4: Run installer tests twice and inspect the actual manifest**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\Installer.Tests.ps1; .\Install-Helpers.ps1 -NonInteractive"`

Expected: tests PASS; the first actual run reports installed files and the second reports no changes.

- [ ] **Step 5: Commit helper installation**

```powershell
git add Install-Helpers.ps1 helpers lib/Installer.psm1 tests/Installer.Tests.ps1
git commit -m "feat: install converter helpers per user"
```

### Task 4: Isolated Conversion Jobs, Locking, and Reports

**Files:**
- Create: `lib/Jobs.psm1`
- Create: `tests/Jobs.Tests.ps1`

**Interfaces:**
- Produces: `New-ConversionJob`, `Enter-ConversionLock`, `Exit-ConversionLock`, `Complete-ConversionJob`, and `Fail-ConversionJob`.
- `New-ConversionJob` returns `{ Id, Direction, SourcePath, SourceHash, ResultRoot, WorkRoot, LogPath, ReportPath }`.

- [ ] **Step 1: Write failing job-safety tests**

```powershell
Describe 'Conversion jobs' {
    It 'creates a timestamped result beside the source' {
        $source = Join-Path $TestDrive 'main.brd'
        'board' | Set-Content $source
        $job = New-ConversionJob -SourcePath $source -Direction AllegroToAltium -Timestamp ([datetime]'2026-07-27T23:00:01')
        $job.ResultRoot | Should Match 'Converted\\main-20260727-230001$'
        Test-Path $job.WorkRoot | Should Be $true
    }

    It 'never accepts the source path as an output path' {
        { Assert-SafeOutputPath -SourcePath 'C:\a\main.brd' -OutputPath 'C:\a\main.brd' } | Should Throw
    }
}
```

- [ ] **Step 2: Verify job tests fail**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\Jobs.Tests.ps1"`

Expected: FAIL because job functions are undefined.

- [ ] **Step 3: Implement job creation, mutex ownership, hashing, and JSON reports**

Use a named local mutex `Local\AdCadenceConverter.SingleConversion`. Calculate SHA-256 before conversion and again at completion. The completion function throws if the source hash changed, records warnings and output hashes, and writes `conversion-report.json` atomically.

- [ ] **Step 4: Run the job tests**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\Jobs.Tests.ps1"`

Expected: all tests PASS.

- [ ] **Step 5: Commit job isolation**

```powershell
git add lib/Jobs.psm1 tests/Jobs.Tests.ps1
git commit -m "feat: isolate and report conversion jobs"
```

### Task 5: Allegro Extraction Adapter

**Files:**
- Create: `lib/AllegroExtract.psm1`
- Create: `tests/AllegroExtract.Tests.ps1`
- Create: `helpers/cadence/views/Board.txt`
- Create: `helpers/cadence/views/Layers.txt`
- Create: `helpers/cadence/views/Connectivity.txt`
- Create: `helpers/cadence/views/NetRules.txt`
- Create: `helpers/cadence/views/PadStack.txt`
- Create: `helpers/cadence/views/Geometry.txt`
- Create: `helpers/cadence/views/SymbolDefinitions.txt`
- Create: `helpers/cadence/views/SymbolInstances.txt`
- Create: `helpers/cadence/views/AdditionalGeometry.txt`

**Interfaces:**
- Consumes: Cadence installation object and conversion job.
- Produces: `Invoke-AllegroExtraction -Job <object> -Cadence <object> -Profile <object>` returning `{ AlgPath, RecordCount, OmittedViews, Commands }`.

- [ ] **Step 1: Write a failing adapter test using a fake `extracta.exe`**

```powershell
Describe 'Allegro extraction' {
    It 'runs each view separately and assembles outputs in profile order' {
        $result = Invoke-AllegroExtraction -Job $job -Cadence $fakeCadence -Profile $profile -CommandRunner $fakeRunner
        $result.Commands.Count | Should Be 9
        (Get-Content $result.AlgPath -Raw) | Should Match 'BOARD.*LAYERS.*CONNECTIVITY'
        $result.OmittedViews | Should Contain 'MultiStackup'
    }
}
```

- [ ] **Step 2: Verify extraction tests fail**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\AllegroExtract.Tests.ps1"`

Expected: FAIL because `Invoke-AllegroExtraction` is undefined.

- [ ] **Step 3: Implement per-view extraction and deterministic assembly**

Copy the source `.brd` into the owned work directory, call `extracta.exe <working.brd> <view-file> <view-output>` once per supported view, enforce per-command timeouts, reject empty view output, then concatenate exact bytes in compatibility-profile order into `<source-name>.brd.alg`. Cadence 16.6 omits `MultiStackup` with a report warning.

- [ ] **Step 4: Run unit tests and a real extraction regression**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\AllegroExtract.Tests.ps1"`

Run: `powershell.exe -NoProfile -File .\tests\Invoke-RealExtraction.ps1 -Board 'D:\chr18\Documents\cadence\sc1718\SC1718V-MB-V01-22052301.brd'`

Expected: unit tests PASS; real extraction creates a non-empty `.alg`, reports nine successful views, and leaves the source SHA-256 unchanged.

- [ ] **Step 5: Commit extraction support**

```powershell
git add helpers/cadence/views lib/AllegroExtract.psm1 tests/AllegroExtract.Tests.ps1 tests/Invoke-RealExtraction.ps1
git commit -m "feat: extract Allegro boards for Altium import"
```

### Task 6: Altium UI Automation and Allegro Import

**Files:**
- Create: `lib/UiAutomation.psm1`
- Create: `lib/AltiumImport.psm1`
- Create: `tests/UiAutomation.Tests.ps1`
- Create: `tests/AltiumImport.Tests.ps1`
- Modify: `config/compatibility.json`

**Interfaces:**
- Produces: `Start-ManagedProcess`, `Wait-AutomationWindow`, `Find-AutomationElement`, `Invoke-AutomationClick`, and `Wait-OutputFileStable`.
- Produces: `Invoke-AltiumAllegroImport -AlgPath <path> -ResultRoot <path> -Altium <object> -Profile <object>` returning `{ PcbDocPath, ProjectPath, Warnings }`.

- [ ] **Step 1: Write failing timeout and profile tests**

```powershell
Describe 'UI Automation primitives' {
    It 'times out with the expected window identity in the error' {
        { Wait-AutomationWindow -ProcessId 999999 -Titles @('Allegro Import Wizard','Allegro导入向导') -TimeoutSeconds 1 } | Should Throw '*Allegro*'
    }
}

Describe 'Altium import profiles' {
    It 'contains both Chinese and English AD20 labels' {
        $profile.Altium.ImportWizardTitles | Should Contain 'Allegro Import Wizard'
        $profile.Altium.ImportWizardTitles | Should Contain 'Allegro导入向导'
    }
}
```

- [ ] **Step 2: Verify automation tests fail**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\UiAutomation.Tests.ps1, .\tests\AltiumImport.Tests.ps1"`

Expected: FAIL because automation functions are undefined.

- [ ] **Step 3: Implement property-based UI Automation and the AD20 import flow**

Load `UIAutomationClient` and `UIAutomationTypes`. Identify windows by process ID and title candidates. Locate controls by `AutomationId`, name candidates, enabled state, and relative wizard role; obtain `GetClickablePoint()` and focus the owning window before sending a click. Never use fixed screen coordinates. The AD20 profile covers file selection, analysis, default PCB options, layer mapping, output directory, conversion progress, and finish. Keep direct-connect and optimization defaults.

- [ ] **Step 4: Run automation tests and import the real extracted board**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\UiAutomation.Tests.ps1, .\tests\AltiumImport.Tests.ps1"`

Run: `powershell.exe -NoProfile -File .\tests\Invoke-RealAltiumImport.ps1 -AlgPath '<real-extraction-path>'`

Expected: tests PASS; AD20 creates a readable `.PcbDoc` and `.PrjPcb` in the requested result directory.

- [ ] **Step 5: Commit Altium import automation**

```powershell
git add config/compatibility.json lib/UiAutomation.psm1 lib/AltiumImport.psm1 tests/UiAutomation.Tests.ps1 tests/AltiumImport.Tests.ps1 tests/Invoke-RealAltiumImport.ps1
git commit -m "feat: automate Altium Allegro import"
```

### Task 7: Altium PADS ASCII Export and Cadence Import

**Files:**
- Create: `lib/AltiumExport.psm1`
- Create: `lib/CadenceImport.psm1`
- Create: `tests/AltiumExport.Tests.ps1`
- Create: `tests/CadenceImport.Tests.ps1`
- Modify: `helpers/cadence/pads_in.template.ini`
- Modify: `config/compatibility.json`

**Interfaces:**
- Produces: `Invoke-AltiumPadsExport -PcbDocPath <path> -OutputPath <path> -Altium <object> -Profile <object>` returning `{ AscPath, ProcessId, Warnings }`.
- Produces: `Invoke-CadencePadsImport -AscPath <path> -ResultRoot <path> -Cadence <object> -MappingPath <path>` returning `{ BrdPath, LogPath, Warnings }`.

- [ ] **Step 1: Write failing command-construction and output tests**

```powershell
Describe 'Cadence PADS import' {
    It 'passes explicit output and mapping paths' {
        $result = Invoke-CadencePadsImport -AscPath $asc -ResultRoot $TestDrive -Cadence $cadence -MappingPath $ini -CommandRunner $fakeRunner
        $fakeRunner.Arguments | Should Contain '-outfile'
        $fakeRunner.Arguments | Should Contain '-opt'
        $result.BrdPath | Should Match '\.brd$'
    }
}
```

- [ ] **Step 2: Verify reverse-conversion tests fail**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\AltiumExport.Tests.ps1, .\tests\CadenceImport.Tests.ps1"`

Expected: FAIL because adapter functions are undefined.

- [ ] **Step 3: Implement AD20 PADS ASCII export and `pads_in.exe` execution**

Open the requested `.PcbDoc` in the selected Altium process, invoke the PADS ASCII PCB export command through the AD20 profile, set an explicit `.asc` path in the owned job directory, and wait for stable output. Then invoke `pads_in.exe <input.asc> -outfile <result-directory> -opt <mapping.ini> -nostat`, enforce a timeout, parse `pads_in.log`, and reject a missing or zero-length `.brd`.

- [ ] **Step 4: Run tests and a real round-trip smoke test**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\AltiumExport.Tests.ps1, .\tests\CadenceImport.Tests.ps1"`

Run: `powershell.exe -NoProfile -File .\tests\Invoke-RealReverseConversion.ps1 -PcbDoc 'D:\chr18\Documents\cadence\sc1718\Imported SC1718V-MB-V01-22052301.brd.PrjPcb\SC1718V-MB-V01-22052301.brd.PcbDoc'`

Expected: unit tests PASS; the smoke test creates non-empty `.asc` and `.brd` files, Allegro opens the `.brd`, and the report carries the advanced-rule-loss warning.

- [ ] **Step 5: Commit reverse conversion**

```powershell
git add config/compatibility.json helpers/cadence/pads_in.template.ini lib/AltiumExport.psm1 lib/CadenceImport.psm1 tests/AltiumExport.Tests.ps1 tests/CadenceImport.Tests.ps1 tests/Invoke-RealReverseConversion.ps1
git commit -m "feat: convert Altium boards through PADS ASCII"
```

### Task 8: End-to-End Orchestration and User Documentation

**Files:**
- Modify: `Convert-PCB.ps1`
- Create: `README.md`
- Create: `tests/Convert-PCB.Tests.ps1`
- Create: `tests/Run-Tests.ps1`
- Create: `.gitignore`

**Interfaces:**
- Consumes: all preceding public module functions.
- Produces: the user-facing one-click workflow and documented exit codes `0` success, `1` conversion failure, `2` environment failure, and `3` concurrent-run refusal.

- [ ] **Step 1: Write failing orchestration tests**

```powershell
Describe 'Convert-PCB entry point' {
    It 'selects direction from the input extension' {
        $result = & $entry -InputPath $fakeBrd -NonInteractive -WhatIfConversion
        $result.Direction | Should Be 'AllegroToAltium'
    }

    It 'returns environment failure when a vendor component is absent' {
        & $entry -InputPath $fakeBrd -NonInteractive -DiscoveryFixture $missingPadsFixture
        $LASTEXITCODE | Should Be 2
    }
}
```

- [ ] **Step 2: Verify orchestration tests fail**

Run: `powershell.exe -NoProfile -Command "Invoke-Pester .\tests\Convert-PCB.Tests.ps1"`

Expected: FAIL because the entry point does not orchestrate the modules.

- [ ] **Step 3: Implement the complete entry point and file picker**

Import modules from paths relative to `$PSScriptRoot`, acquire the conversion lock, open a single-select `OpenFileDialog` when no input argument is supplied, discover and validate the toolchain, install helpers, create a job, execute the selected direction, verify source/output hashes, write the report, open the output folder, and release the lock in `finally`. Print concise Chinese status messages and keep detailed bilingual diagnostics in the log.

- [ ] **Step 4: Add usage, limitations, recovery, and test documentation**

Document drag-and-drop, double-click selection, path overrides, supported versions, component repair messages, output layout, AD-to-Allegro loss warnings, log locations, and how to run `tests\Run-Tests.ps1`.

- [ ] **Step 5: Run the complete automated suite**

Run: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1`

Expected: all Pester suites PASS with zero failed tests.

- [ ] **Step 6: Run both real conversion directions and inspect reports**

Run: `Convert-PCB.cmd "D:\chr18\Documents\cadence\sc1718\SC1718V-MB-V01-22052301.brd"`

Run: `Convert-PCB.cmd "D:\chr18\Documents\cadence\sc1718\Imported SC1718V-MB-V01-22052301.brd.PrjPcb\SC1718V-MB-V01-22052301.brd.PcbDoc"`

Expected: each command creates a new timestamped directory, preserves its source hash, produces a readable target board, and writes a complete `conversion-report.json`.

- [ ] **Step 7: Commit the integrated tool**

```powershell
git add Convert-PCB.ps1 README.md tests/Convert-PCB.Tests.ps1 tests/Run-Tests.ps1 .gitignore
git commit -m "feat: deliver one-click bidirectional PCB converter"
```

### Task 9: Final Compatibility and Portability Verification

**Files:**
- Modify: `README.md`
- Modify: `config/compatibility.json`

**Interfaces:**
- Consumes: complete toolkit.
- Produces: a clean, portable repository with verified AD20/Cadence 16.6 profile and no machine-specific runtime paths.

- [ ] **Step 1: Scan tracked files for development-machine paths and vendor binaries**

Run: `git grep -n -E 'D:\\chr18|C:\\Program Files\\Altium|D:\\Cadence' -- ':!docs/superpowers/**'`

Expected: no output.

Run: `git ls-files | Select-String -Pattern '\.(exe|dll|iwz)$'`

Expected: no output.

- [ ] **Step 2: Copy the tracked toolkit to a path containing spaces and run tests**

Run: `git archive --format=zip HEAD -o "$env:TEMP\ad-cadence-portable.zip"`, extract it to a temporary `Portable PCB Converter` directory, then run its `tests\Run-Tests.ps1`.

Expected: all tests PASS from the relocated path.

- [ ] **Step 3: Verify repeat helper installation and missing-component diagnostics**

Run the installer twice against the real toolchain, then run discovery against fixtures missing `LoadAllegro.IWZ`, `OUT_PADS_ASCII.dll`, `extracta.exe`, and `pads_in.exe`.

Expected: second installation makes no changes; every fixture identifies the exact missing component and exits with code `2`.

- [ ] **Step 4: Run final Git and artifact checks**

Run: `git status --short`

Expected: no uncommitted files.

Run: `Get-ChildItem -Recurse -File | Where-Object { $_.FullName -notmatch '\\.git\\' } | Measure-Object`

Expected: toolkit, tests, configuration, helper sources, README, design, and implementation plan are present.

- [ ] **Step 5: Commit compatibility adjustments when needed**

```powershell
git add README.md config/compatibility.json
git commit -m "docs: finalize converter compatibility guidance"
```
