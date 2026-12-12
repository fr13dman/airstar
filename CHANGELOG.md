# Changelog

## Unreleased

### Fixed
- Seeking and skipping while casting to a Google Cast receiver. Growing HLS playlists were treated as live, so skip keys did not move playback.
- `Connection failed` after a few minutes of Cast or AirPlay playback. Idle networks dropped the control socket and the next seek had nothing to talk to.
- Pause and seek A/V lag when video is copied and audio is transcoded. Input `-ss` discarded extra audio but kept extra video from the previous keyframe.

### Added
- Copy-paste examples on `airstar-cli --help` and every subcommand.
