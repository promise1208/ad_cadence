Set-StrictMode -Version 2.0

Import-Module (Join-Path $PSScriptRoot 'Common.psm1') -Force

function Get-NormalizedFileVersion {
    param(
        [Parameter(Mandatory=$true)][string]$Path,
        [string]$Override
    )

    if ($Override) { return $Override }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($Path)
        $candidate = if ($info.ProductVersion) { $info.ProductVersion } else { $info.FileVersion }
        if ($candidate -match '\d+(?:\.\d+){1,3}') { return $Matches[0] }
    }
    catch { }
    return $null
}

function Get-AltiumVersion {
    param([string]$Root,[string]$Override)
    if ($Override) { return $Override }
    $version = Get-NormalizedFileVersion -Path (Join-Path $Root 'X2.exe')
    if ($version) { return $version }
    $prefPath = Join-Path $Root 'System\PrefFolder.ini'
    if (Test-Path -LiteralPath $prefPath -PathType Leaf) {
        $match = Get-Content -LiteralPath $prefPath -Encoding UTF8 -ErrorAction SilentlyContinue |
            Where-Object { $_ -match '^Version=(\d+(?:\.\d+){1,3})' } |
            Select-Object -First 1
        if ($match -and $match -match '^Version=(\d+(?:\.\d+){1,3})') { return $Matches[1] }
    }
    return $null
}

function Get-DxpExecutableFromCommand {
    param([string]$Command)
    if ([string]::IsNullOrWhiteSpace($Command)) { return $null }
    if ($Command -match '^\s*"([^"]+\.exe)"') { return [Environment]::ExpandEnvironmentVariables($Matches[1]) }
    if ($Command -match '^\s*([^\s]+\.exe)') { return [Environment]::ExpandEnvironmentVariables($Matches[1]) }
    return $null
}

function Get-DxpProcessExecutable {
    try {
        $command = (Get-ItemProperty -LiteralPath 'Registry::HKEY_CLASSES_ROOT\DXPProcess\shell\open\command' -ErrorAction Stop).'(default)'
        return Get-DxpExecutableFromCommand -Command $command
    }
    catch { return $null }
}

function Find-AltiumIpc2581Extension {
    param(
        [Parameter(Mandatory=$true)][string]$Root,
        [string[]]$SearchRoots,
        [string]$ProgramDataRoot = $env:ProgramData
    )

    $direct = Join-Path $Root 'Extensions\IPC2581\IPC2581.OUT'
    if (Test-Path -LiteralPath $direct -PathType Leaf) { return (Resolve-Path -LiteralPath $direct).Path }

    $prefPath = Join-Path $Root 'System\PrefFolder.ini'
    if (Test-Path -LiteralPath $prefPath -PathType Leaf) {
        $application = Get-Content -LiteralPath $prefPath -Encoding UTF8 -ErrorAction SilentlyContinue |
            Where-Object { $_ -match '^Application=(.+)$' } | Select-Object -First 1
        if ($application -and $application -match '^Application=(.+)$') {
            $profileRoot = Join-Path $ProgramDataRoot $Matches[1]
            $profileExtension = Join-Path $profileRoot 'Extensions\IPC2581\IPC2581.OUT'
            if (Test-Path -LiteralPath $profileExtension -PathType Leaf) { return (Resolve-Path -LiteralPath $profileExtension).Path }
            return $null
        }
    }

    $roots = @()
    if ($PSBoundParameters.ContainsKey('SearchRoots')) {
        $roots = @($SearchRoots | Where-Object { $_ })
    }
    elseif ($ProgramDataRoot) {
        $roots = @(Join-Path $ProgramDataRoot 'Altium')
    }
    foreach ($searchRoot in $roots) {
        $pattern = Join-Path $searchRoot 'Altium Designer *\Extensions\IPC2581\IPC2581.OUT'
        $match = @(Get-ChildItem -Path $pattern -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending) | Select-Object -First 1
        if ($match) { return $match.FullName }
    }
    return $null
}

function Test-AltiumInstallation {
    param(
        [Parameter(Mandatory=$true)][string]$Root,
        [string]$VersionOverride,
        [string[]]$Ipc2581SearchRoots
    )

    $required = @(
        'X2.exe',
        'System\LoadAllegro.IWZ',
        'System\Allegro2Altium.bat',
        'System\OUT_ExtensionOutputJobAdapter.dll',
        'System\AllegroBoardView.txt',
        'System\AllegroLayerView.txt',
        'System\AllegroConnectivityView.txt',
        'System\AllegroNetRulesView.txt',
        'System\AllegroPadStackView.txt',
        'System\AllegroGeometryView.txt',
        'System\AllegroSymbolDefinitionsView.txt',
        'System\AllegroSymbolInstancesView.txt'
    )
    $missing = @($required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Root $_) -PathType Leaf) })
    if ($PSBoundParameters.ContainsKey('Ipc2581SearchRoots')) {
        $ipc2581 = Find-AltiumIpc2581Extension -Root $Root -SearchRoots $Ipc2581SearchRoots
    }
    else {
        $ipc2581 = Find-AltiumIpc2581Extension -Root $Root
    }
    if (-not $ipc2581) { $missing += 'IPC2581 extension (IPC2581.OUT)' }
    $executable = Join-Path $Root 'X2.exe'
    $dxpExecutable = Get-DxpProcessExecutable
    $isDxpHandler = $false
    if ($dxpExecutable) {
        try { $isDxpHandler = ([IO.Path]::GetFullPath($executable)).Equals([IO.Path]::GetFullPath($dxpExecutable), [StringComparison]::OrdinalIgnoreCase) }
        catch { }
    }
    [pscustomobject]@{
        Product = 'Altium'
        Root = $Root
        Executable = $executable
        Version = Get-AltiumVersion -Root $Root -Override $VersionOverride
        Ipc2581ExtensionPath = $ipc2581
        DxpProtocolExecutable = $dxpExecutable
        IsDxpProtocolHandler = $isDxpHandler
        Missing = $missing
        IsValid = ($missing.Count -eq 0)
    }
}

function Test-CadenceInstallation {
    param(
        [Parameter(Mandatory=$true)][string]$Root,
        [string]$VersionOverride
    )

    $required = @(
        'tools\pcb\bin\allegro.exe',
        'tools\pcb\bin\extracta.exe',
        'tools\pcb\bin\ipc2581_in.exe'
    )
    $missing = @($required | Where-Object { -not (Test-Path -LiteralPath (Join-Path $Root $_) -PathType Leaf) })
    [pscustomobject]@{
        Product = 'Cadence'
        Root = $Root
        Bin = Join-Path $Root 'tools\pcb\bin'
        Executable = Join-Path $Root 'tools\pcb\bin\allegro.exe'
        Version = Get-NormalizedFileVersion -Path (Join-Path $Root 'tools\pcb\bin\allegro.exe') -Override $VersionOverride
        Missing = $missing
        IsValid = ($missing.Count -eq 0)
    }
}

function Get-UninstallLocations {
    param([Parameter(Mandatory=$true)][ValidateSet('Altium','Cadence')][string]$Product)

    $roots = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($root in $roots) {
        Get-ItemProperty -Path $root -ErrorAction SilentlyContinue |
            Where-Object {
                $_.PSObject.Properties['DisplayName'] -and
                $_.PSObject.Properties['InstallLocation'] -and
                $_.DisplayName -match $Product -and
                $_.InstallLocation
            } |
            ForEach-Object { $_.InstallLocation }
    }
}

function Get-ProcessExecutablePaths {
    param([Parameter(Mandatory=$true)][string[]]$Names)

    foreach ($name in $Names) {
        foreach ($process in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            try { if ($process.MainModule.FileName) { $process.MainModule.FileName } } catch { }
        }
    }
}

function Get-AltiumCandidateRoots {
    param([string]$ExplicitPath)

    $candidates = New-Object Collections.Generic.List[string]
    if ($ExplicitPath) { $candidates.Add($ExplicitPath) }
    foreach ($path in @(Get-UninstallLocations -Product Altium)) { $candidates.Add($path) }
    foreach ($exe in @(Get-ProcessExecutablePaths -Names @('X2'))) { $candidates.Add((Split-Path -Parent $exe)) }
    foreach ($base in @($env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (-not $base) { continue }
        foreach ($path in @(Get-ChildItem -Path (Join-Path $base 'Altium\AD*') -Directory -ErrorAction SilentlyContinue)) {
            $candidates.Add($path.FullName)
        }
    }
    return @($candidates | Where-Object { $_ } | Select-Object -Unique)
}

function Get-CadenceCandidateRoots {
    param([string]$ExplicitPath)

    $candidates = New-Object Collections.Generic.List[string]
    if ($ExplicitPath) { $candidates.Add($ExplicitPath) }
    foreach ($variable in @('CDSROOT','ALLEGRO_HOME')) {
        $value = [Environment]::GetEnvironmentVariable($variable)
        if ($value) { $candidates.Add($value) }
    }
    foreach ($path in @(Get-UninstallLocations -Product Cadence)) { $candidates.Add($path) }
    foreach ($exe in @(Get-ProcessExecutablePaths -Names @('allegro'))) {
        $root = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $exe)))
        $candidates.Add($root)
    }
    foreach ($drive in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
        foreach ($pattern in @('Cadence\SPB*','Cadence\SPB_*')) {
            foreach ($path in @(Get-ChildItem -Path (Join-Path $drive.Root $pattern) -Directory -ErrorAction SilentlyContinue)) {
                $candidates.Add($path.FullName)
            }
        }
    }
    return @($candidates | Where-Object { $_ } | Select-Object -Unique)
}

function Find-AltiumInstallations {
    param([string]$ExplicitPath)
    return @(Get-AltiumCandidateRoots -ExplicitPath $ExplicitPath | ForEach-Object { Test-AltiumInstallation -Root $_ })
}

function Find-CadenceInstallations {
    param([string]$ExplicitPath)
    return @(Get-CadenceCandidateRoots -ExplicitPath $ExplicitPath | ForEach-Object { Test-CadenceInstallation -Root $_ })
}

function ConvertTo-SortableVersion {
    param([string]$Version)
    try { return [version]$Version } catch { return [version]'0.0' }
}

function Format-InstallationDiagnostics {
    param([string]$Product,[object[]]$Candidates)
    if (@($Candidates).Count -eq 0) { return "$Product candidates: none" }
    $lines = @($Candidates | ForEach-Object {
        $missing = if (@($_.Missing).Count -gt 0) { @($_.Missing) -join ', ' } else { 'none' }
        '{0} (version {1}; missing: {2})' -f $_.Root,$_.Version,$missing
    })
    return "$Product candidates: " + ($lines -join '; ')
}

function Select-CompatibleToolchain {
    param(
        [Parameter(Mandatory=$true)][string]$ToolkitRoot,
        [string]$AltiumPath,
        [string]$CadencePath,
        [string]$AltiumVersionOverride,
        [string]$CadenceVersionOverride
    )

    $settingsPath = Join-Path $ToolkitRoot 'config\settings.json'
    if (Test-Path -LiteralPath $settingsPath) {
        $settings = Read-JsonFile $settingsPath
        if (-not $AltiumPath -and $settings.AltiumPath) { $AltiumPath = $settings.AltiumPath }
        if (-not $CadencePath -and $settings.CadencePath) { $CadencePath = $settings.CadencePath }
    }

    if ($AltiumPath) {
        $altiumCandidates = @(Test-AltiumInstallation -Root $AltiumPath -VersionOverride $AltiumVersionOverride)
    }
    else {
        $altiumCandidates = @(Find-AltiumInstallations)
    }
    if ($CadencePath) {
        $cadenceCandidates = @(Test-CadenceInstallation -Root $CadencePath -VersionOverride $CadenceVersionOverride)
    }
    else {
        $cadenceCandidates = @(Find-CadenceInstallations)
    }

    $invalidExplicit = @()
    if ($AltiumPath -and -not $altiumCandidates[0].IsValid) { $invalidExplicit += $altiumCandidates[0].Missing }
    if ($CadencePath -and -not $cadenceCandidates[0].IsValid) { $invalidExplicit += $cadenceCandidates[0].Missing }
    if ($invalidExplicit.Count -gt 0) { throw "Required conversion components are missing: $($invalidExplicit -join ', ')" }

    $altiumValid = @($altiumCandidates | Where-Object { $_.IsValid -and $_.Version } | Sort-Object @{Expression={$_.IsDxpProtocolHandler};Descending=$true},@{Expression={ConvertTo-SortableVersion $_.Version};Descending=$true})
    $cadenceValid = @($cadenceCandidates | Where-Object { $_.IsValid -and $_.Version } | Sort-Object @{Expression={ConvertTo-SortableVersion $_.Version};Descending=$true})
    if ($altiumValid.Count -eq 0) { throw ('No compatible Altium installation with all required components was found. ' + (Format-InstallationDiagnostics -Product Altium -Candidates $altiumCandidates)) }
    if ($cadenceValid.Count -eq 0) { throw ('No compatible Cadence installation with all required components was found. ' + (Format-InstallationDiagnostics -Product Cadence -Candidates $cadenceCandidates)) }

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

                if ($compatibilityWarning) {
                    Write-Warning $compatibilityWarning
                }

                return [pscustomobject]@{
                    Altium = $altium
                    Cadence = $cadence
                    Profile = $profile
                    SupportLevel = $supportLevel
                    CompatibilityWarning = $compatibilityWarning
                    Diagnostics = [pscustomobject]@{ AltiumCandidates=$altiumCandidates; CadenceCandidates=$cadenceCandidates }
                }
            }
        }
    }
    throw 'Installed Altium and Cadence versions do not match a verified compatibility profile.'
}

Export-ModuleMember -Function Find-AltiumIpc2581Extension,Test-AltiumInstallation,Test-CadenceInstallation,Find-AltiumInstallations,Find-CadenceInstallations,Select-CompatibleToolchain
