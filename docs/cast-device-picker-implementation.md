# Cast device picker implementation

## Goal

When `airstar-cli cast <file>` is run **without** `--device` / `-d`, scan for receivers, print a numbered list, and let the user pick one interactively.

## Behavior

1. Scan AirPlay and/or Google Cast according to `--via` (same as named cast).
2. Build candidates via `MediaReceiver.candidates`:
   - `.googlecast` — video Cast devices only
   - `.airplay` — AirPlay devices that advertise HLS video (`supportsHLSVideo`)
   - `.auto` — Cast video devices plus AirPlay devices with HLS video whose names are not already covered by Cast (dedupe prefers Cast)
3. If the list is empty → `AirstarError.noReceiversFound`.
4. If stdin is not a TTY → ask for `--device` (`invalidDeviceSelection`).
5. In `.auto`, resolve `preferringGoogleCast()` before the prompt so the listed protocol matches the connection. Print `N. name  [protocol]  capability`, read a 1-based index, then continue with the existing connect / playback path.

Named `-d` selection is unchanged.

## Files

| File | Role |
|---|---|
| `Sources/AirstarCore/Discovery/MediaReceiver.swift` | `candidates`, `pickerLabel` |
| `Sources/airstar-cli/DevicePicker.swift` | stdin numbered prompt |
| `Sources/airstar-cli/CastCommand.swift` | optional `--device` |
| `Tests/AirstarCoreTests/GoogleCastTests.swift` | candidate list tests |

## Technologies

Plain `readLine()` on a TTY — no TUI library. Playback later owns raw mode via `TerminalInput`; the picker runs before that session starts.
