# Cast seek, connection recovery, and `--help` examples

Fixes for three bugs: in-place seek/skip while casting, `Connection failed` after a few minutes of Cast playback, and `--help` with no examples.

## 1. Seeking and skipping while casting

**Root cause:** The Default Media Receiver treats an HLS playlist without `#EXT-X-ENDLIST` as live. ffmpeg writes `#EXT-X-PLAYLIST-TYPE:EVENT` so segments can grow; Cast then clamps `SEEK` to a live window (from the current playlist start to three target durations from the end). `LOAD` also omitted `media.duration`, which is what the receiver uses to treat the item as buffered VOD. `SEEK` additionally sent `resumeState: PLAYBACK_START`, which some receivers interpret as “restart playback” rather than “keep the current pause/play state.”

**Approaches considered:**

| Option | Decision |
| --- | --- |
| Finish the whole file as VOD before `LOAD` | Too slow for long MKVs |
| Rewrite playlists with `#EXT-X-ENDLIST` while ffmpeg is still writing | Lies to the player; stalls when it hits the fake end |
| Keep EVENT packaging, tell Cast it is `BUFFERED` with a duration, restart ffmpeg when an in-place seek is unsafe | Chosen |

**What shipped:**

- `CastClient.loadPayload` includes `media.duration` when the source duration is known.
- `CastTarget.restartsOnSeek` is true, so skip/seek keys restart packaging at the target instead of sending a live-window `SEEK`. That matches Cast’s documented live seek range (see [Web Receiver streaming protocols](https://developers.google.com/cast/docs/media/streaming_protocols): without `EXT-X-ENDLIST` the stream is live).
- In-place `SEEK` no longer sends `resumeState`.
- Existing `PlaybackController` seek verification still restarts if a receiver acknowledges a scrub but does not move.

## 2. Connection lost after a few minutes

**Root cause:** The Cast control socket (TLS :8009) had no TCP keepalive. After NAT/idle timeout the receiver closed the socket (or sent `CLOSE` on the virtual connection). `CastChannel` swallowed heartbeat send failures, ignored `CLOSE`, and never opened a new socket. The next seek then failed with `Connection failed: Cast connection closed`.

**Approaches considered:**

| Option | Decision |
| --- | --- |
| Periodic `GET_STATUS` as a keep-alive | Redundant with Cast heartbeat PINGs every 5s |
| TCP keepalive + reconnect on `CLOSE`/send failure + retry the command | Chosen |

**What shipped:**

- TCP keepalive on Cast and AirPlay sockets (`idle` 15s, `interval` 5s, `count` 3).
- Heartbeat send failures and Cast `CLOSE` mark the channel closed.
- `CastChannel.reconnect()` replaces the `NWConnection` (generation-tagged receive loop so the old socket cannot close the new one).
- `CastClient.reconnect()` relaunches the Default Media Receiver and re-`LOAD`s at the last known time.
- `PlaybackController` retries a command once after `AirstarError.connectionFailed` by calling `target.recover()`. Cast and AirPlay targets expose `recover()` only; they do not retry internally (avoids two `LAUNCH`+`LOAD` cycles).
- Cast reconnect reloads at the last known time and pauses again if playback was paused.
- AirPlay reconnect restores the last known position (`playback-info`, scrub, or the original start). AirPlay 1 converts that position to `Start-Position` using the last reported duration. If playback was paused, reconnect sets rate 0 again.

Technologies: CastV2 protobuf-over-TLS (`CastChannel`), Default Media Receiver `CC1AD845`, Network.framework `NWProtocolTCP.Options` keepalive.

## 3. `--help` examples

Swift Argument Parser `CommandConfiguration.discussion` is the supported place for examples ([Customizing Command Help](https://github.com/apple/swift-argument-parser/blob/main/Sources/ArgumentParser/Documentation.docc/Articles/CustomizingCommandHelp.md)). Copy lives in `AirstarHelp` so tests can lock the examples without importing the executable target.

## Tests

- `loadPayload` includes duration when provided; `SEEK` has no `resumeState`.
- Mock receiver drop + `CLOSE`: `CastTarget.seek` recovers, relaunches, and reports the new position.
- Mock AirPlay drop: `AirPlayTarget.seek` reconnects and restarts `/play` at the last known position.
- Controller: Cast-style seeks restart packaging; a `connectionFailed` seek recovers and retries.
- `AirstarHelp` examples for root, devices, info, play, cast, and pair.
- `airstar-cli --help` and `airstar-cli play --help` process smoke test (Argument Parser wiring, not just string constants).
- After a dropped Cast/AirPlay socket, `target.seek` throws until `recover()`; the controller retries once.

## Files

- `Sources/AirstarCore/GoogleCast/{CastChannel,CastClient,CastTarget}.swift`
- `Sources/AirstarCore/AirPlay/{AirPlayClient,AirPlayConnection}.swift`, `Discovery/AirPlayDevice.swift`
- `Sources/AirstarCore/Playback/{PlaybackController,PlaybackTarget}.swift`
- `Sources/AirstarCore/Support/AirstarHelp.swift`
- `Sources/airstar-cli/*.swift`
- `Tests/AirstarCoreTests/{GoogleCastTests,MockCastReceiver,PlaybackTests,MediaTests,AirPlayClientTests,MockAirPlayReceiver}.swift`
