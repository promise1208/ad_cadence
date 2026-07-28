# AD20+ Compatibility Policy Design

Date: 2026-07-28

## Objective

Allow Altium Designer major versions newer than 20 to run with Cadence SPB 16.6 without presenting those combinations as verified. Altium Designer 20 remains the only verified Altium baseline.

## Compatibility Policy

- Altium Designer 20 with Cadence SPB 16.6 is `Verified`.
- Altium Designer 21 or newer with Cadence SPB 16.6 is `Experimental`.
- Altium Designer 19 or older remains unsupported.
- Cadence versions that do not match the existing `^16\.6` pattern remain unsupported.
- Installation component checks remain mandatory for every detected version. Version policy never bypasses missing executable, importer, extraction-view, or IPC-2581 checks.

## Configuration

Keep `AltiumMajor: 20` as the verified baseline on the existing `ad20-cadence16.6` profile. Add `AllowNewerAltiumMajors: true` to express the best-effort policy without enumerating every future Altium release.

Profiles without `AllowNewerAltiumMajors` retain the current exact-major behavior. This preserves compatibility with future exact-version profiles.

## Selection Flow

`Select-CompatibleToolchain` continues to validate installed components first. For each valid Altium and Cadence pair, it then:

1. Requires the Cadence version to match `CadenceVersionPattern`.
2. Selects the profile as `Verified` when the detected Altium major equals `AltiumMajor`.
3. Selects the profile as `Experimental` when the detected major is greater and `AllowNewerAltiumMajors` is true.
4. Rejects the pair otherwise.

The returned toolchain includes `SupportLevel` and a compatibility warning for experimental selections. Existing `Altium`, `Cadence`, `Profile`, and `Diagnostics` fields remain unchanged.

## User Feedback

Both `Install-Helpers.ps1` and `Convert-PCB.ps1` surface the experimental warning before installing helpers or starting conversion. The warning states that only AD20 was verified and instructs the user to inspect the converted result.

Verified AD20 runs do not emit this warning. Unsupported combinations continue to fail with the existing compatibility error.

## Testing

Discovery tests cover these boundaries:

- AD20 + Cadence 16.6 selects the profile as `Verified`.
- AD25 + Cadence 16.6 selects the same profile as `Experimental` and returns a warning.
- AD19 + Cadence 16.6 is rejected.
- AD25 with a non-matching Cadence version is rejected.

Entry-point tests verify that experimental warnings are surfaced. The complete PowerShell test suite must remain green under Windows PowerShell 5.1/Pester 3.4.

## Non-Goals

- Claiming AD21+ combinations are verified.
- Relaxing required-component validation.
- Supporting Cadence versions other than those explicitly matched by a profile.
- Adding version-specific automation behavior before a real incompatibility is observed.
