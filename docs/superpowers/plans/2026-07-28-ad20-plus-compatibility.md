# AD20+ Compatibility Policy Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Allow Altium Designer 21 and newer to use the AD20/Cadence 16.6 profile experimentally while keeping AD20 verified and rejecting older or incompatible combinations.

**Architecture:** Extend the existing data-driven profile with an opt-in `AllowNewerAltiumMajors` flag. `Select-CompatibleToolchain` will prefer an exact verified profile, fall back to the newest eligible experimental baseline, return compatibility metadata, and emit a PowerShell warning that naturally reaches both existing entry points.

**Tech Stack:** Windows PowerShell 5.1, Pester 3.4, JSON compatibility profiles, Git.

---

## File Map

- Modify `config/compatibility.json`: opt the AD20/Cadence 16.6 profile into experimental use by newer Altium majors.
- Modify `lib/Discovery.psm1`: select exact profiles before experimental baselines and return compatibility metadata.
- Modify `tests/Discovery.Tests.ps1`: cover verified, experimental, lower-bound, Cadence-pattern, and warning-stream behavior.
- Create `tests/CompatibilityEntryPoints.Tests.ps1`: verify both launchers preserve the selection warning stream.
- Modify `README.md`: document the verified AD20 baseline and experimental AD21+ policy.

### Task 1: Select Verified and Experimental Profiles

**Files:**
- Modify: `tests/Discovery.Tests.ps1:98`
- Modify: `config/compatibility.json:5`
- Modify: `lib/Discovery.psm1:296-311`

- [ ] **Step 1: Write failing profile-selection tests**

Extend the existing explicit-path test and add the AD25 case:

```powershell
It 'uses explicit paths to select a verified profile' {
    $altium = Join-Path $TestDrive 'AD20'
    $cadence = Join-Path $TestDrive 'SPB_16.6'
    New-FakeAltium $altium
    New-FakeCadence $cadence

    $result = Select-CompatibleToolchain `
        -ToolkitRoot $repoRoot `
        -AltiumPath $altium `
        -CadencePath $cadence `
        -AltiumVersionOverride '20.0.13' `
        -CadenceVersionOverride '16.6.112'

    $result.Profile.Id | Should Be 'ad20-cadence16.6'
    $result.SupportLevel | Should Be 'Verified'
    $result.CompatibilityWarning | Should BeNullOrEmpty
}

It 'uses the AD20 profile experimentally for AD25' {
    $altium = Join-Path $TestDrive 'AD25'
    $cadence = Join-Path $TestDrive 'SPB_16.6'
    New-FakeAltium $altium
    New-FakeCadence $cadence

    $result = Select-CompatibleToolchain `
        -ToolkitRoot $repoRoot `
        -AltiumPath $altium `
        -CadencePath $cadence `
        -AltiumVersionOverride '25.5.2' `
        -CadenceVersionOverride '16.6.112' `
        -WarningAction SilentlyContinue

    $result.Profile.Id | Should Be 'ad20-cadence16.6'
    $result.SupportLevel | Should Be 'Experimental'
    $result.CompatibilityWarning | Should Match 'Altium 25\.5\.2'
    $result.CompatibilityWarning | Should Match 'experimental'
}
```

- [ ] **Step 2: Run the focused test and verify RED**

Run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Pester -Script '.\tests\Discovery.Tests.ps1'"
```

Expected: the AD20 assertion fails because `SupportLevel` does not exist, and the AD25 selection throws the current compatibility-profile error.

- [ ] **Step 3: Opt the existing profile into newer Altium majors**

Add the flag without changing the verified baseline or Cadence pattern:

```json
{
  "Id": "ad20-cadence16.6",
  "AltiumMajor": 20,
  "AllowNewerAltiumMajors": true,
  "CadenceVersionPattern": "^16\\.6"
}
```

Keep all existing timeout, Altium UI-label, and Cadence extraction settings unchanged.

- [ ] **Step 4: Implement exact-first profile selection**

Replace the profile-matching block in `Select-CompatibleToolchain` with:

```powershell
$profiles = @(Read-JsonFile (Join-Path $ToolkitRoot 'config\compatibility.json')).Profiles
foreach ($altium in $altiumValid) {
    $major = [int](($altium.Version -split '\.')[0])
    foreach ($cadence in $cadenceValid) {
        $cadenceProfiles = @($profiles | Where-Object {
            $cadence.Version -match $_.CadenceVersionPattern
        })

        $profile = @($cadenceProfiles | Where-Object {
            [int]$_.AltiumMajor -eq $major
        }) | Select-Object -First 1
        $supportLevel = 'Verified'

        if (-not $profile) {
            $profile = @($cadenceProfiles | Where-Object {
                $_.PSObject.Properties['AllowNewerAltiumMajors'] -and
                [bool]$_.AllowNewerAltiumMajors -and
                $major -gt [int]$_.AltiumMajor
            } | Sort-Object @{Expression={ [int]$_.AltiumMajor };Descending=$true}) |
                Select-Object -First 1
            $supportLevel = 'Experimental'
        }

        if ($profile) {
            $compatibilityWarning = if ($supportLevel -eq 'Experimental') {
                "Altium $($altium.Version) is newer than the verified Altium $($profile.AltiumMajor) baseline. Compatibility is experimental; inspect the converted result."
            }
            else { $null }

            return [pscustomobject]@{
                Altium = $altium
                Cadence = $cadence
                Profile = $profile
                SupportLevel = $supportLevel
                CompatibilityWarning = $compatibilityWarning
                Diagnostics = [pscustomobject]@{
                    AltiumCandidates = $altiumCandidates
                    CadenceCandidates = $cadenceCandidates
                }
            }
        }
    }
}
throw 'Installed Altium and Cadence versions do not match a verified compatibility profile.'
```

Exact profiles are checked before experimental profiles so a later AD25-specific profile will override the AD20 baseline automatically. Sorting experimental profiles descending selects the closest baseline if several opt in.

- [ ] **Step 5: Add lower-bound and Cadence-pattern regression tests**

```powershell
It 'rejects Altium versions older than the verified baseline' {
    $altium = Join-Path $TestDrive 'AD19'
    $cadence = Join-Path $TestDrive 'SPB_16.6'
    New-FakeAltium $altium
    New-FakeCadence $cadence

    {
        Select-CompatibleToolchain `
            -ToolkitRoot $repoRoot `
            -AltiumPath $altium `
            -CadencePath $cadence `
            -AltiumVersionOverride '19.1' `
            -CadenceVersionOverride '16.6' `
            -WarningAction SilentlyContinue
    } | Should Throw
}

It 'does not relax the Cadence version pattern for experimental Altium' {
    $altium = Join-Path $TestDrive 'AD25'
    $cadence = Join-Path $TestDrive 'SPB_17.2'
    New-FakeAltium $altium
    New-FakeCadence $cadence

    {
        Select-CompatibleToolchain `
            -ToolkitRoot $repoRoot `
            -AltiumPath $altium `
            -CadencePath $cadence `
            -AltiumVersionOverride '25.5.2' `
            -CadenceVersionOverride '17.2' `
            -WarningAction SilentlyContinue
    } | Should Throw
}
```

- [ ] **Step 6: Run the focused test and verify GREEN**

Run the command from Step 2.

Expected: every test in `Discovery.Tests.ps1` passes with zero failures.

- [ ] **Step 7: Commit profile selection**

```powershell
git add config/compatibility.json lib/Discovery.psm1 tests/Discovery.Tests.ps1
git commit -m "fix: allow experimental Altium versions above AD20"
```

### Task 2: Emit the Experimental Compatibility Warning

**Files:**
- Modify: `tests/Discovery.Tests.ps1`
- Modify: `lib/Discovery.psm1`
- Create: `tests/CompatibilityEntryPoints.Tests.ps1`

- [ ] **Step 1: Make the AD25 test require a warning-stream record**

Change the AD25 invocation and assertions to:

```powershell
$compatibilityWarnings = @()
$result = Select-CompatibleToolchain `
    -ToolkitRoot $repoRoot `
    -AltiumPath $altium `
    -CadencePath $cadence `
    -AltiumVersionOverride '25.5.2' `
    -CadenceVersionOverride '16.6.112' `
    -WarningVariable compatibilityWarnings

$result.SupportLevel | Should Be 'Experimental'
$result.CompatibilityWarning | Should Match 'experimental'
@($compatibilityWarnings).Count | Should Be 1
[string]$compatibilityWarnings[0] | Should Match 'Altium 25\.5\.2'
```

Also add `-WarningVariable compatibilityWarnings` to the AD20 test and assert `@($compatibilityWarnings).Count | Should Be 0`.

- [ ] **Step 2: Run the focused test and verify RED**

Run the command from Task 1, Step 2.

Expected: AD25 returns metadata but records no warning because `Write-Warning` has not been called.

- [ ] **Step 3: Emit the warning from the selection boundary**

Immediately before returning the selected toolchain:

```powershell
if ($compatibilityWarning) {
    Write-Warning $compatibilityWarning
}
```

Both `Install-Helpers.ps1` and `Convert-PCB.ps1` already call `Select-CompatibleToolchain` without redirecting or suppressing warning stream 3, so the warning is visible from both entry points without duplicated policy logic.

- [ ] **Step 4: Add entry-point warning propagation coverage**

Create `tests/CompatibilityEntryPoints.Tests.ps1`:

```powershell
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
```

This checks the actual script syntax rather than duplicating the scripts in a test harness. Together with the warning-variable assertion, it proves the emitted warning reaches both launchers.

- [ ] **Step 5: Run the focused tests and verify GREEN**

Run:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "Invoke-Pester -Script @('.\tests\Discovery.Tests.ps1','.\tests\CompatibilityEntryPoints.Tests.ps1')"
```

Expected: all focused tests pass; AD25 records exactly one warning, AD20 records none, and both entry points preserve warning stream 3.

- [ ] **Step 6: Commit warning behavior**

```powershell
git add lib/Discovery.psm1 tests/Discovery.Tests.ps1 tests/CompatibilityEntryPoints.Tests.ps1
git commit -m "feat: warn for unverified Altium compatibility"
```

### Task 3: Document and Verify the Policy

**Files:**
- Modify: `README.md:7`
- Modify: `README.md:38-48`

- [ ] **Step 1: Update user-facing compatibility documentation**

Keep the existing real-board verification claim limited to AD20/Cadence 16.6. Replace the generic other-version paragraph with:

```markdown
Altium Designer 20 是当前完成真实板卡验证的版本。Altium Designer 21 及以上版本在所需组件完整、Cadence 版本仍为 16.6 时会按实验性兼容模式运行，并显示未经实际验证的警告；必须在目标软件中执行 DRC 并核对转换结果。Altium Designer 19 及以下版本不会使用该兼容配置。
```

- [ ] **Step 2: Run documentation and repository checks**

Run:

```powershell
git diff --check
rg -n "AD20|AD21|实验性|实际验证" README.md docs/superpowers/specs/2026-07-28-ad20-plus-compatibility-design.md
```

Expected: `git diff --check` exits 0; the search output shows verified AD20 and experimental AD21+ wording with no claim that AD21+ is verified.

- [ ] **Step 3: Run the complete test suite**

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\Run-Tests.ps1
```

Expected: Pester exits 0 with `Failed: 0`.

- [ ] **Step 4: Commit documentation**

```powershell
git add README.md
git commit -m "docs: explain experimental AD21+ support"
```

- [ ] **Step 5: Verify the final Git state and remote update**

```powershell
git status --short --branch
git log -4 --oneline --decorate
git push origin main
git fetch --prune origin
git rev-parse HEAD
git rev-parse origin/main
```

Expected: the worktree is clean, `main` tracks `origin/main`, the push succeeds, and the two final hashes are identical.
