# Allegro-Altium Portable Converter Design

Date: 2026-07-27

## Objective

Build a portable Windows conversion toolkit in `D:\chr18\Documents\ad_cadence` that converts PCB files in either direction:

- Cadence Allegro `.brd` to Altium Designer `.PcbDoc`
- Altium Designer `.PcbDoc` to Cadence Allegro `.brd`

The toolkit must discover locally installed application versions and paths at runtime. It must not embed paths from the development computer or distribute commercial vendor binaries.

## Supported Environment

The first release is verified against Cadence SPB 16.6 and Altium Designer 20. Other versions are detected and checked for compatible conversion components, but are treated as best-effort until explicitly verified.

Required vendor capabilities are:

- Allegro to Altium: Cadence `extracta.exe` and the Altium Allegro importer resources.
- Altium to Allegro: the Altium IPC-2581 output-job extension and Cadence `ipc2581_in.exe`.

PADS software is not required. IPC-2581 Revision B is the verified intermediate format.

## User Experience

The primary launcher is `Convert-PCB.cmd`.

- Double-clicking the launcher opens a file picker.
- Dropping one `.brd` or `.PcbDoc` file onto the launcher converts that file immediately.
- The first run performs environment discovery and installs the toolkit's user-level helper scripts.
- A separate `Install-Helpers.cmd` allows setup or repair without converting a file.
- Only one conversion runs at a time to avoid conflicting Altium or Cadence processes.

The launcher displays the detected software versions, conversion direction, active step, result directory, and final status. Detailed diagnostics go to a log file.

## Portable Directory Layout

```text
ad_cadence/
  Convert-PCB.cmd
  Convert-PCB.ps1
  Install-Helpers.cmd
  helpers/
    altium/
    cadence/
  config/
    settings.json
    compatibility.json
  lib/
  logs/
  docs/
```

Generated boards are written beside the source file rather than into the toolkit directory:

```text
<source-directory>/Converted/<source-name>-<timestamp>/
```

Each result directory contains the converted board, any generated project file, intermediate files needed for diagnosis, and a conversion report. Source files are never overwritten.

## Application Discovery

Discovery runs in this order:

1. Read an explicit path override from `config\settings.json`.
2. Inspect relevant Windows uninstall and vendor registry keys.
3. Inspect running Altium and Cadence processes.
4. Search known installation roots and executable locations.

Candidates are validated by reading executable file-version metadata and checking for the required conversion components. If multiple valid versions are installed, the highest compatible version is selected. The report records every candidate and explains the selection.

No decision relies only on a directory name.

## Helper Installation

The toolkit installs only scripts and configuration files authored for this project.

- Altium helpers are deployed to a per-user writable scripts directory and registered or launched for each detected compatible version.
- Cadence SKILL and command helpers are deployed to an isolated per-user directory and loaded through the user environment.
- Installation is idempotent: rerunning it updates the managed files and does not duplicate registrations.
- Vendor DLLs, executables, installers, and license material are never copied or bundled.

If an application is missing, the setup reports that the commercial application must be installed. If an application exists but a vendor conversion module is missing, setup reports the exact missing component and directs the user to repair or modify that application's official installation.

## Conversion Flows

### Allegro to Altium

1. Validate the `.brd` input and create a timestamped result directory.
2. Select a compatible Cadence installation and Altium installation.
3. Invoke the selected Cadence `extracta.exe` to generate Allegro ASCII data.
4. For versions affected by combined-view extraction problems, run supported views separately and assemble the intermediate file in a deterministic order.
5. Launch the Altium Allegro importer with the generated intermediate file.
6. Preserve the imported `.PcbDoc` and `.PrjPcb` in the result directory.
7. Reopen the generated `.PcbDoc` in Altium as the final readability check.

Unsupported optional extraction views, such as multi-stackup data on Cadence versions that do not expose the required fields, are omitted with a warning in the report rather than silently failing.

### Altium to Allegro

1. Validate the `.PcbDoc` input and create a timestamped result directory.
2. Select a compatible Altium installation and Cadence installation.
3. Open the board in Altium and generate IPC-2581 Revision B through the installed output-job helper.
4. Invoke the selected Cadence `ipc2581_in.exe` with layer-stack and layer-feature import enabled.
5. Preserve the generated Allegro `.brd`, IPC-2581 intermediate, output-job status report, and Cadence logs.
6. Reopen the generated `.brd` in Allegro as the final readability check.

The source `.PcbDoc` is hash-verified and copied into the owned job before export. Altium scripting runs from an ASCII-only staging path for compatibility with AD20's URI and DelphiScript path handling. The selected Altium executable must match the registered `DXPProcess` handler.

The report explicitly warns that translation may not preserve all advanced constraints, differential-pair definitions, impedance rules, or vendor-specific objects. Every target board requires DRC and structural comparison.

## Automation Strategy

The orchestrator is PowerShell because it is available on the target Windows systems and supports registry inspection, process management, file hashing, logging, and guarded GUI automation.

Software-side helpers are preferred for export and import operations. When a supported version does not expose an automation command, the orchestrator may use UI Automation as a version-specific fallback. UI interaction must locate controls by automation properties and window identity, not fixed screen coordinates. Every fallback is declared in `compatibility.json` and rejected on unrecognized versions rather than guessed.

## Error Handling and Recovery

Each conversion is a sequence of named stages. A failure stops subsequent stages and records:

- stage name and command or automation action;
- selected software path and version;
- process exit code and relevant log output;
- input and intermediate file hashes;
- missing component or user action required.

Intermediate files remain in the timestamped result directory after failure. Temporary data outside that directory is removed only when its resolved path is known to be owned by the current conversion.

The toolkit prevents concurrent runs with a named mutex or lock file. It waits for software processes with explicit timeouts and never terminates an unrelated user session.

## Verification

Setup verification checks discovery, component presence, helper installation, and repeat installation behavior.

Conversion verification checks:

- source file remains unchanged by comparing pre- and post-conversion hashes;
- expected output exists, is non-empty, and has a new timestamp;
- selected application can reopen the converted board without an import or file-format error;
- conversion report contains direction, versions, paths, warnings, file sizes, and hashes.

Test fixtures include a small board for both directions and the existing SC1718 Allegro board for the verified Allegro-to-Altium path. Destructive overwrite and missing-component cases are tested separately.

## Scope Boundaries

The toolkit does not install Cadence or Altium, bypass licensing, distribute vendor components, guarantee lossless Altium-to-Allegro rule conversion, batch-convert multiple boards in the first release, or silently use an unverified software version.
