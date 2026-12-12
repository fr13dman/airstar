# Pause / seek audio-video sync

Space-to-pause made video and audio feel out of step. The same gap shows up after a seek that restarts packaging.

## Root cause

HLS packaging uses input `-ss` before `-i` so a seek can restart ffmpeg quickly. When video is **copied** and audio is **transcoded** (typical MKV: H.264 + AC3/DTS → AAC), ffmpeg’s default `-accurate_seek` treats the two streams differently:

> When used as an input option (before `-i`), seeks … to the closest seek point before position. When transcoding and -accurate_seek is enabled (the default), this extra segment between the seek point and position will be decoded and discarded. When doing stream copy or when -noaccurate_seek is used, it will be preserved.
>
> Use -noaccurate_seek … when copying some streams and transcoding the others.

Source: [ffmpeg-all, `-ss` and `-accurate_seek`](https://ffmpeg.org/ffmpeg-all.html)

Copied video therefore starts at the previous keyframe; transcoded audio starts at the requested time. On a 1 s GOP that was ~0.98 s of A/V skew in a probe of the current args (fMP4 local and MPEG-TS Cast). Pause/resume makes the player resync clocks, so the gap is obvious. `-avoid_negative_ts make_zero` does not close it: both streams keep their relative offset.

Start-from-zero (no `-ss`) first-packet delta was ~23 ms (AAC priming vs the first video PTS), which is not this bug.

## Approaches considered

| Option | Decision |
| --- | --- |
| `-avoid_negative_ts make_zero` | Rejected: measured gap unchanged (~0.98 s) |
| Always transcode video on seek | Rejected: expensive; GOP snap is already how copy-video seeks work |
| Output `-ss` (decode until exact time) | Rejected: slow for long MKVs |
| `-noaccurate_seek` when `startAt > 0` and one stream is copied while another is transcoded | Chosen: both streams keep the extra from the keyframe, matching ffmpeg’s mixed copy/transcode guidance |

Both-transcode seeks keep accurate seek. Both-copy already preserves extra on both streams.

## What shipped

`TranscodePlan.ffmpegArguments` inserts `-noaccurate_seek` immediately before `-ss` when `mixesCopyAndTranscode` is true:

```swift
if startAt > 0 {
    if mixesCopyAndTranscode {
        args.append("-noaccurate_seek")
    }
    args += ["-ss", String(format: "%.3f", startAt)]
}
```

Pause still only calls `AVPlayer.pause()` / Cast `PAUSE` / AirPlay rate 0. The lag was timestamps in the packaged HLS, not the pause command.

## Tests

- Copy + AAC transcode args at `startAt: 90.5` include `-noaccurate_seek -ss 90.500`.
- Both-transcode args at `startAt: 6` omit `-noaccurate_seek`.
- Packager restart at 6 s (H.264 copy + AC3→AAC): first audio PTS minus first video PTS is under 0.15 s (was ~0.98 s).

## Files

- `Sources/AirstarCore/Media/TranscodePlanner.swift`
- `Tests/AirstarCoreTests/MediaTests.swift`
- `Tests/AirstarCoreTests/HLSTests.swift`
