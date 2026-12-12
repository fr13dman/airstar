# airstar-cli

Play MKV files on your Mac, or stream them from the terminal to TVs over Google Cast (Chromecast, Google TV, and TVs with Chromecast built in) or AirPlay (Apple TV and AirPlay 1 receivers).

Many smart TVs (for example TCL Google TVs) advertise AirPlay 2 but only accept video from Apple devices. `cast` uses their Google Cast side automatically.

## Requirements

- macOS 14 or later, with Xcode or the Swift 6 toolchain
- ffmpeg: `brew install ffmpeg` (text subtitles are extracted to WebVTT and do not need libass)

## Install

```sh
./install.sh                          # build and install to /usr/local/sbin for all users (asks for sudo)
./install.sh --prefix /usr/local/bin  # somewhere else
./install.sh --uninstall
```

`/usr/local/sbin` isn't on macOS's default PATH, so the installer adds it to `/etc/paths.d/airstar-cli`. Open a new terminal afterwards. Use `--no-path` to skip this step and `--skip-build` to reuse an existing release build. See [docs/installer-script-implementation.md](docs/installer-script-implementation.md) for details.

To build without installing, run `swift build -c release`; the binary is written to `.build/release/airstar-cli`.

## Usage

```sh
airstar-cli devices [--verbose] [--json]           # list AirPlay and Google Cast receivers
airstar-cli info movie.mkv                         # streams and the copy/transcode plan
airstar-cli play movie.mkv [--audio-lang jpn] [--sub-lang eng]
airstar-cli cast movie.mkv                         # scan receivers and pick interactively
airstar-cli cast movie.mkv -d "Living Room"        # stream to a named TV (Google Cast if available, else AirPlay)
airstar-cli cast movie.mkv -d "Living Room" --via airplay
airstar-cli pair "Apple TV"                        # one-time PIN pairing (AirPlay 2 receivers)
```

During playback the status line shows a progress bar, time, volume, audio, and subtitle labels.

| Key | Action |
| --- | --- |
| space | pause / resume |
| ← / → | seek −10 s / +10 s |
| Shift+← / → | seek at 2× (20 s), then 3×, then 4× (40 s max) on each repeat in that direction; switches direction restart at 2× |
| ↑ / ↓ | seek +60 s / −60 s |
| 0–9 | jump to 0%–90% of the file |
| + / - | volume |
| a | next audio track |
| s | cycle soft subtitles (off → each text track → off) |
| q or Ctrl-C | quit (stops playback on the TV and deletes temp files) |

Useful `play` / `cast` / `info` options:

- Omitting `--device` on `cast` scans the network and prompts you to pick a numbered receiver (requires a TTY).
- `--audio-track N` or `--audio-lang eng` picks the audio track.
- `--sub-track N` or `--sub-lang eng` enables a **text** subtitle track as soft WebVTT (SRT/ASS/mov_text, …). Default is off. Image-based tracks (PGS/VobSub) are listed but not selectable. Soft subtitles are reliable for local playback; Cast and AirPlay show them only when the receiver honors HLS subtitle renditions.
- `--force-h264` transcodes HEVC for TVs that can't play it.
- `--segment-format mpegts|fmp4` overrides the HLS segment container.
- `--port` fixes the media server port, for firewall rules.

Set `AIRSTAR_DEBUG=1` to log the AirPlay and Google Cast protocol exchanges.

## Test

```sh
swift test                  # library tests; the ffmpeg integration tests are skipped if ffmpeg isn't installed
scripts/test-install.sh     # installer tests (temporary prefix, no root needed)
```

See [docs/airplay-mkv-streaming-implementation.md](docs/airplay-mkv-streaming-implementation.md), [docs/google-cast-implementation.md](docs/google-cast-implementation.md), and [docs/audio-subtitles-progressbar-implementation.md](docs/audio-subtitles-progressbar-implementation.md) for design details.
