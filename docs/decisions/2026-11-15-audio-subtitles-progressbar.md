# Audio, subtitles, and progress bar — decisions

| Decision | Choice | Why | Revisit when |
|---|---|---|---|
| Sync base | Reset feature branch onto `origin/main` | Branch was empty; main has the merged CLI | n/a |
| Audio | Polish existing track selection only | `--audio-*` / `a` already exist; surround passthrough deferred | surround passthrough is wanted |
| Subs delivery | Soft WebVTT HLS (not burn-in); cues aligned to the generation start with `X-TIMESTAMP-MAP` | Homebrew ffmpeg has no libass/`subtitles` filter | libass-enabled ffmpeg is standard |
| Sub UX | `--sub-track` / `--sub-lang` + `s` cycle incl. off; default **off** | Mirrors audio | interactive pre-play picker |
| Sub formats | Text only (SRT/ASS/mov_text/webvtt-style); no PGS/VobSub | First shippable slice | image-based OCR/burn-in |
| Progress UI | Single status line with Unicode block bar | Matches `SessionRunner` `\r` redraw | multi-line TUI |
| %-jump | Keys `0`–`9` → 0%–90% of duration | Absolute “jump to” without mouse | mouse click seek |
| Seek multipliers | Shift+←/→ sticky rate 2×→3×→4× of 10s; Alt/Ctrl+←/→ unused (Ctrl+arrow = macOS Spaces); ↑/↓ stay ±60s | Avoid Spaces conflict; ramp on repeat | different bindings |
| Progress library | None — pure `StatusFormatter` bar | Noora / Progress.swift own task-step lifecycle and conflict with raw stdin | pre-play prompts only |

## Open / deferred

- Image-based subtitles (PGS/VobSub) — deferred.
- Optional libass burn-in when the filter exists — deferred.
- Surround / channel-layout control — deferred (audio still downmixed to stereo AAC when needed).
- Noora for pre-play track pickers — optional later; not used during playback.
