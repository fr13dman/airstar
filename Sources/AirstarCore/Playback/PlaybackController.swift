import Foundation

/// What the status line shows.
public struct PlayerSnapshot: Sendable, Equatable {
    public var state: PlaybackState
    /// Seconds into the source file.
    public var position: Double
    public var duration: Double
    public var volume: Double
    public var audioLabel: String?
    /// `"off"` or a subtitle track label.
    public var subtitleLabel: String
    public var targetName: String
    public var message: String?
}

/// Drives one playback session: packages the file with ffmpeg, serves it, and steers the target
/// (local window or AirPlay receiver) in response to keyboard commands.
public actor PlaybackController {
    let input: URL
    let media: MediaInfo
    let packager: HLSPackager
    let server: MediaHTTPServer
    let urlHost: String
    let target: PlaybackTarget
    let capabilities: ReceiverCapabilities

    public private(set) var plan: TranscodePlan
    private var audioSelection: AudioSelection
    private var subtitleSelection: SubtitleSelection
    public private(set) var state: PlaybackState = .idle
    private(set) var generation: HLSGeneration?
    private var position: Double = 0
    private var volume: Double = 1
    private var message: String?
    private var messageExpiry = Date.distantPast
    private var sawPlayback = false
    /// Pending check that an in-place seek actually moved the target.
    private var seekCheck: (target: Double, due: Date)?
    /// Set once the target ignores an in-place seek; later seeks restart ffmpeg instead.
    private(set) var inPlaceSeekUnreliable = false
    /// Sticky Shift+←/→ seek multiplier (2×→3×→4× of 10 s).
    private var shiftSeekRate = ShiftSeekRate()
    let seekVerificationDelay: Double

    public init(
        input: URL,
        media: MediaInfo,
        audio: AudioSelection,
        subtitle: SubtitleSelection = .off,
        capabilities: ReceiverCapabilities,
        packager: HLSPackager,
        server: MediaHTTPServer,
        urlHost: String,
        target: PlaybackTarget,
        seekVerificationDelay: Double = 1.5
    ) throws {
        self.input = input
        self.media = media
        self.capabilities = capabilities
        self.packager = packager
        self.server = server
        self.urlHost = urlHost
        self.target = target
        self.seekVerificationDelay = seekVerificationDelay
        self.audioSelection = audio
        self.subtitleSelection = subtitle
        self.plan = try TranscodePlanner.plan(
            for: media, audio: audio, subtitle: subtitle, capabilities: capabilities
        )
    }

    public func start() async throws {
        state = state.applying(.prepare)
        do {
            try await begin(at: 0)
        } catch {
            state = state.applying(.failed(error.localizedDescription))
            throw error
        }
    }

    /// Applies a keyboard command. Returns true when the session should end.
    public func handle(_ command: PlayerCommand) async -> Bool {
        do {
            switch command {
            case .quit:
                return true
            case .togglePause:
                try await togglePause()
            case .seek(let delta):
                shiftSeekRate.reset()
                try await seek(to: position + delta)
            case .shiftSeek(let forward):
                let delta = shiftSeekRate.advance(forward: forward)
                show("Seek \(shiftSeekRate.multiplier)×")
                try await seek(to: position + delta)
            case .jumpToPercent(let digit):
                shiftSeekRate.reset()
                guard media.duration.isFinite, media.duration > 0 else { break }
                let clamped = min(max(digit, 0), 9)
                try await seek(to: media.duration * Double(clamped) / 10.0)
            case .volume(let delta):
                try await changeVolume(by: delta)
            case .cycleAudio:
                try await cycleAudio()
            case .cycleSubtitle:
                try await cycleSubtitle()
            }
        } catch {
            show(error.localizedDescription)
        }
        return false
    }

    /// Polls the target and packager; call a couple of times per second.
    public func tick() async -> PlayerSnapshot {
        if let failure = await packager.failure() {
            state = state.applying(.failed(failure.localizedDescription))
        }
        if case .failed = state { return snapshot() }

        if let status = try? await currentStatus(), let generation {
            if let error = status.error {
                state = state.applying(.failed(error))
                return snapshot()
            }
            if status.isReady || status.position > 0 {
                position = generation.startOffset + status.position
            }
            if status.isPlaying {
                sawPlayback = true
                switch state {
                case .preparing: state = state.applying(.started)
                case .paused: state = state.applying(.resumed)
                case .seeking: state = state.applying(.seekEnded(playing: true))
                default: break
                }
            } else if status.isReady {
                switch state {
                case .playing: state = state.applying(.paused)
                case .seeking: state = state.applying(.seekEnded(playing: false))
                default: break
                }
            }
            let progress = await packager.progress()
            let atEnd = progress.isComplete && status.position >= progress.availableDuration - 1.5
            if sawPlayback && !status.isPlaying && (atEnd || status.isIdle) {
                state = state.applying(.reachedEnd)
            }
            await verifySeek()
        }
        return snapshot()
    }

    /// Reads target status, reconnecting once if the control connection has dropped.
    private func currentStatus() async throws -> TargetStatus {
        do {
            return try await target.status()
        } catch {
            guard Self.isConnectionLost(error) else { throw error }
            try await target.recover()
            return try await target.status()
        }
    }

    /// Some receivers (e.g. ones that treated the growing playlist as live) acknowledge `/scrub`
    /// but keep playing from the old position. Detect that and restart the stream at the target.
    private func verifySeek() async {
        guard let check = seekCheck, Date() >= check.due else { return }
        seekCheck = nil
        guard abs(position - check.target) > 5 else { return }
        inPlaceSeekUnreliable = true
        show("\(target.displayName) ignored the seek; restarting at \(StatusFormatter.time(check.target))…")
        state = state.applying(.seekBegan)
        do {
            try await withConnectionRecovery {
                try await begin(at: check.target)
            }
        } catch {
            state = state.applying(.failed(error.localizedDescription))
        }
    }

    public func snapshot() -> PlayerSnapshot {
        if Date() > messageExpiry { message = nil }
        return PlayerSnapshot(
            state: state,
            position: position,
            duration: media.duration,
            volume: volume,
            audioLabel: plan.audio?.label,
            subtitleLabel: plan.subtitle?.label ?? "off",
            targetName: target.displayName,
            message: message
        )
    }

    /// Stops the target, ffmpeg and the HTTP server, and deletes temporary files.
    public func shutdown() async {
        await target.stop()
        await packager.cleanup()
        server.stop()
        state = state.applying(.stopped)
    }

    // MARK: Commands

    private func begin(at offset: Double) async throws {
        let generation = try await packager.start(plan: plan, at: offset)
        self.generation = generation
        guard let url = server.url(for: generation.playlistPath, host: urlHost) else {
            throw AirstarError.playbackFailed("HTTP server is not running")
        }
        try await target.load(url: url, segmentFormat: generation.plan.segmentFormat)
        position = offset
        sawPlayback = false
        seekCheck = nil
    }

    private func togglePause() async throws {
        switch state {
        case .playing:
            try await withConnectionRecovery {
                try await target.pause()
            }
            state = state.applying(.paused)
        case .paused:
            try await withConnectionRecovery {
                try await target.play()
            }
            state = state.applying(.resumed)
        case .ended:
            state = state.applying(.prepare)
            try await withConnectionRecovery {
                try await begin(at: 0)
            }
        default:
            break
        }
    }

    private func seek(to absolute: Double) async throws {
        guard let generation else { return }
        let progress = await packager.progress()
        var decision = SeekPlanner.decide(
            target: absolute,
            mediaDuration: media.duration,
            generationStart: generation.startOffset,
            available: progress.availableDuration,
            complete: progress.isComplete
        )
        if (inPlaceSeekUnreliable || target.restartsOnSeek), case .inPlace(let relative) = decision {
            decision = .restart(generation.startOffset + relative)
        }
        state = state.applying(.seekBegan)
        switch decision {
        case .inPlace(let relative):
            // Seeking keeps the current rate on both AVPlayer and AirPlay receivers; sending a play/rate
            // right after a scrub makes some receivers resume from the old position.
            try await withConnectionRecovery {
                try await target.seek(to: relative)
            }
            position = generation.startOffset + relative
            seekCheck = (position, Date().addingTimeInterval(seekVerificationDelay))
        case .restart(let offset):
            show("Transcoding from \(StatusFormatter.time(offset))…")
            try await withConnectionRecovery {
                try await begin(at: offset)
            }
        }
    }

    /// Retries a command once after `target.recover()`. Targets do not retry themselves.
    private func withConnectionRecovery(_ operation: () async throws -> Void) async throws {
        do {
            try await operation()
        } catch {
            guard Self.isConnectionLost(error) else { throw error }
            try await target.recover()
            try await operation()
        }
    }

    static func isConnectionLost(_ error: Error) -> Bool {
        guard let error = error as? AirstarError else { return false }
        if case .connectionFailed = error { return true }
        return false
    }

    private func changeVolume(by delta: Double) async throws {
        let next = min(max(volume + delta, 0), 1)
        var accepted = false
        try await withConnectionRecovery {
            accepted = try await target.setVolume(next)
        }
        if accepted {
            volume = next
            show("Volume \(Int((next * 100).rounded()))%")
        } else {
            show("\(target.displayName) does not accept volume changes; use the TV remote")
        }
    }

    private func cycleAudio() async throws {
        let tracks = media.audioStreams
        guard tracks.count > 1 else {
            show("Only one audio track")
            return
        }
        let current = plan.audio?.trackNumber ?? 0
        let next = tracks.first(where: { $0.trackNumber > current }) ?? tracks[0]
        audioSelection = .track(next.trackNumber)
        plan = try TranscodePlanner.plan(
            for: media, audio: audioSelection, subtitle: subtitleSelection, capabilities: capabilities
        )
        show("Audio \(next.label)")
        state = state.applying(.seekBegan)
        try await withConnectionRecovery {
            try await begin(at: position)
        }
    }

    private func cycleSubtitle() async throws {
        let tracks = media.textSubtitles
        guard !tracks.isEmpty else {
            show("No text subtitle tracks")
            return
        }
        let current = plan.subtitle?.trackNumber ?? 0
        let nextSelection: SubtitleSelection
        let message: String
        if let next = tracks.first(where: { $0.trackNumber > current }) {
            nextSelection = .track(next.trackNumber)
            message = "Subtitles \(next.label)"
        } else {
            nextSelection = .off
            message = "Subtitles off"
        }
        subtitleSelection = nextSelection
        plan = try TranscodePlanner.plan(
            for: media, audio: audioSelection, subtitle: subtitleSelection, capabilities: capabilities
        )
        show(message)
        state = state.applying(.seekBegan)
        try await withConnectionRecovery {
            try await begin(at: position)
        }
    }

    private func show(_ text: String) {
        message = text
        messageExpiry = Date().addingTimeInterval(4)
    }
}

public enum StatusFormatter {
    public static func time(_ seconds: Double) -> String {
        let total = Int(max(0, seconds.isFinite ? seconds : 0))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    public static let keyHelp =
        "space pause  ←/→ 10s  ⇧+←/→ seek 2–4×  ↑/↓ 60s  0-9 jump%  +/- vol  a audio  s sub  q quit"

    /// Unicode progress bar, e.g. `[████░░░░]`. `width` is the inner fill width (excluding brackets).
    public static func bar(position: Double, duration: Double, width: Int) -> String {
        let inner = max(1, width)
        let ratio: Double
        if duration.isFinite, duration > 0, position.isFinite {
            ratio = min(max(position / duration, 0), 1)
        } else {
            ratio = 0
        }
        let filled = min(inner, Int((ratio * Double(inner)).rounded(.down)))
        let empty = inner - filled
        return "[" + String(repeating: "█", count: filled) + String(repeating: "░", count: empty) + "]"
    }

    /// One status line with an optional progress bar sized for `columns`.
    public static func line(_ snapshot: PlayerSnapshot, columns: Int = 100) -> String {
        let timePart = "\(snapshot.state.symbol) \(time(snapshot.position)) / \(time(snapshot.duration))"
        var meta: [String] = ["vol \(Int((snapshot.volume * 100).rounded()))%"]
        if let audio = snapshot.audioLabel { meta.append("audio \(audio)") }
        meta.append("sub \(snapshot.subtitleLabel)")
        meta.append("-> \(snapshot.targetName)")
        if case .failed(let reason) = snapshot.state {
            meta.append("error: \(reason)")
        } else if snapshot.state == .ended {
            meta.append("ended (space replays, q quits)")
        } else if let message = snapshot.message {
            meta.append(message)
        }
        let metaPart = meta.joined(separator: "  ")
        // Reserve space for time + meta + gaps; give the rest to the bar (capped).
        let reserved = timePart.count + metaPart.count + 6
        let barInner = min(40, max(8, columns - reserved - 2))
        let barPart = bar(position: snapshot.position, duration: snapshot.duration, width: barInner)
        return "\(timePart)  \(barPart)  \(metaPart)"
    }
}
