# Audio, subtitles, and progress-bar implementation

## Goal

Let users select audio tracks and text subtitles when present, and give the CLI a one-line progress bar with absolute %-jumps and Shift+←/→ seek-rate ramping during playback.

## Subtitles: soft WebVTT (not burn-in)

**Root cause of burn-in failures:** Homebrew’s default `ffmpeg` (including 9.x) is built **without libass**, so `-vf subtitles=…` fails with `No such filter: 'subtitles'`. Paths with parentheses also broke an earlier unquoted filter form.

**Approach:** extract the selected text subtitle to WebVTT (`-c:s webvtt`, no libass) and serve it via an HLS multivariant playlist:

```
gen-N/
  index.m3u8     # A/V EVENT playlist (unchanged packaging)
  subs.vtt
  subs.m3u8
  master.m3u8    # STREAM-INF + EXT-X-MEDIA TYPE=SUBTITLES → loaded by the player
```

Extraction keeps source timestamps (`-i` before any seek). `alignWebVTT` drops cues that end at or before the generation start, shifts the rest by `-startAt`, and writes `X-TIMESTAMP-MAP=MPEGTS:0,LOCAL:00:00:00.000` so cue time 0 matches the generation timeline. A failed extract stops the A/V ffmpeg process before the error is rethrown.

`LocalTarget` waits for `AVPlayerItem` ready, then selects the legible media option so subtitles appear in the window. Soft subtitles are reliable for local playback. Cast and AirPlay load the same `master.m3u8` URL, and whether the sidecar WebVTT is shown depends on the receiver honoring HLS subtitle renditions.

Image-based tracks (PGS/VobSub) remain listed but not selectable.

## Progress bar / seeks

- In-house `StatusFormatter` bar (no Noora/Progress.swift — they own stdin/task UI).
- `0`–`9` %-jumps; Shift+←/→ sticky 2×→3×→4× of 10 s (Ctrl/Alt unused — macOS Spaces).

## Audio

Existing `--audio-track` / `--audio-lang` / `a` cycle; `info` listing polished.

## Files

- `Sources/AirstarCore/Media/SoftSubtitles.swift` — extract, generation-relative WebVTT alignment, playlist writers
- `Sources/AirstarCore/Media/{MediaInfo,TranscodePlanner,HLSPackager}.swift`
- `Sources/AirstarCore/Playback/{LocalTarget,PlaybackController,PlayerCommand}.swift`
- `Sources/AirstarCore/Server/MediaHTTPServer.swift` — `text/vtt`
- Docs under `docs/decisions/` and this file
