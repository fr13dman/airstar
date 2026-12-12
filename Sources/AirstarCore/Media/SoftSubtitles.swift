import Foundation

/// Soft (non-burned) WebVTT subtitles served beside the A/V HLS playlist.
/// Homebrew’s default ffmpeg has no libass, so the `subtitles` burn-in filter is unavailable;
/// extracting WebVTT with `-c:s webvtt` works without libass and AVPlayer can render it.
public enum SoftSubtitles: Sendable {
    public static let vttFileName = "subs.vtt"
    public static let vttPlaylistName = "subs.m3u8"
    public static let masterPlaylistName = "master.m3u8"

    /// ffmpeg args that write a WebVTT file for one subtitle stream (absolute container index).
    /// Extraction keeps source timestamps; `alignWebVTT` later shifts them onto the generation timeline.
    public static func extractArguments(
        input: URL,
        streamIndex: Int,
        output: URL
    ) -> [String] {
        [
            "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
            "-i", input.path,
            "-map", "0:\(streamIndex)",
            "-c:s", "webvtt",
            output.path,
        ]
    }

    /// Multivariant playlist that attaches a WebVTT rendition to `index.m3u8`.
    public static func masterPlaylist(subtitle: SubtitleStreamInfo) -> String {
        let name = subtitle.title ?? subtitle.language ?? "Subtitles"
        let language = subtitle.language ?? "und"
        let escapedName = name.replacingOccurrences(of: "\"", with: "'")
        let escapedLanguage = language.replacingOccurrences(of: "\"", with: "'")
        return """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="\(escapedName)",LANGUAGE="\(escapedLanguage)",DEFAULT=YES,AUTOSELECT=YES,URI="\(vttPlaylistName)"
        #EXT-X-STREAM-INF:BANDWIDTH=8000000,SUBTITLES="subs"
        \(HLSPackager.playlistName)

        """
    }

    /// Single-file WebVTT media playlist (VOD-style) referencing `subs.vtt`.
    public static func vttPlaylist(durationHint: Double = 36_000) -> String {
        let duration = max(1, durationHint.isFinite ? durationHint : 36_000)
        return """
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:\(Int(duration.rounded(.up)))
        #EXT-X-MEDIA-SEQUENCE:0
        #EXT-X-PLAYLIST-TYPE:VOD
        #EXTINF:\(String(format: "%.3f", duration)),
        \(vttFileName)
        #EXT-X-ENDLIST

        """
    }

    /// Drops cues that end at or before `startAt`, shifts the rest by `-startAt`,
    /// and writes the HLS `X-TIMESTAMP-MAP` header so cue time 0 matches the generation start.
    public static func alignWebVTT(_ text: String, startAt: Double) -> String {
        let offset = startAt.isFinite ? max(0, startAt) : 0
        var rendered = "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:0,LOCAL:00:00:00.000\n"
        for cue in parseCues(text) where cue.end > offset {
            let start = max(0, cue.start - offset)
            let end = max(start, cue.end - offset)
            rendered += "\n"
            if let identifier = cue.identifier, !identifier.isEmpty {
                rendered += identifier + "\n"
            }
            rendered += "\(formatTimestamp(start)) --> \(formatTimestamp(end))"
            if !cue.settings.isEmpty {
                rendered += " " + cue.settings
            }
            rendered += "\n"
            if !cue.payload.isEmpty {
                rendered += cue.payload.joined(separator: "\n") + "\n"
            }
        }
        return rendered
    }

    /// Writes `subs.vtt`, `subs.m3u8`, and `master.m3u8` into `directory`.
    public static func materialize(
        tools: FFmpegTools,
        input: URL,
        subtitle: SubtitleStreamInfo,
        directory: URL,
        startAt: Double,
        durationHint: Double
    ) async throws {
        let vttURL = directory.appendingPathComponent(vttFileName)
        let result = try await ProcessRunner.run(
            tools.ffmpeg,
            arguments: extractArguments(input: input, streamIndex: subtitle.index, output: vttURL)
        )
        guard result.status == 0 else {
            throw AirstarError.processFailed(
                tool: "ffmpeg",
                status: result.status,
                stderrTail: ProcessRunner.tail(result.stderr)
            )
        }
        guard FileManager.default.fileExists(atPath: vttURL.path) else {
            throw AirstarError.playbackFailed("ffmpeg did not write WebVTT for \(subtitle.label)")
        }
        let extracted = try String(contentsOf: vttURL, encoding: .utf8)
        try alignWebVTT(extracted, startAt: startAt).write(to: vttURL, atomically: true, encoding: .utf8)
        try vttPlaylist(durationHint: max(1, durationHint - startAt))
            .write(to: directory.appendingPathComponent(vttPlaylistName), atomically: true, encoding: .utf8)
        try masterPlaylist(subtitle: subtitle)
            .write(to: directory.appendingPathComponent(masterPlaylistName), atomically: true, encoding: .utf8)
    }

    struct Cue: Equatable {
        var identifier: String?
        var start: Double
        var end: Double
        var settings: String
        var payload: [String]
    }

    static func parseCues(_ text: String) -> [Cue] {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var cues: [Cue] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            if let parsed = parseTiming(line) {
                let identifier: String?
                if index > 0 {
                    let previous = lines[index - 1].trimmingCharacters(in: .whitespaces)
                    if !previous.isEmpty, parseTiming(previous) == nil, previous != "WEBVTT", !previous.hasPrefix("WEBVTT"),
                       !previous.contains("-->"), !previous.hasPrefix("NOTE"), !previous.hasPrefix("X-TIMESTAMP-MAP"),
                       !previous.hasPrefix("STYLE"), !previous.hasPrefix("REGION") {
                        identifier = previous
                    } else {
                        identifier = nil
                    }
                } else {
                    identifier = nil
                }
                var payload: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                    if parseTiming(lines[index]) != nil { break }
                    payload.append(lines[index])
                    index += 1
                }
                cues.append(Cue(identifier: identifier, start: parsed.start, end: parsed.end, settings: parsed.settings, payload: payload))
                continue
            }
            index += 1
        }
        return cues
    }

    static func parseTiming(_ line: String) -> (start: Double, end: Double, settings: String)? {
        guard let range = line.range(of: "-->") else { return nil }
        let startText = line[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
        let rest = line[range.upperBound...].trimmingCharacters(in: .whitespaces)
        let parts = rest.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
        guard let endToken = parts.first, let start = parseTimestamp(startText), let end = parseTimestamp(String(endToken)) else {
            return nil
        }
        let settings = parts.count > 1 ? String(parts[1]) : ""
        return (start, end, settings)
    }

    static func parseTimestamp(_ text: String) -> Double? {
        let pieces = text.split(separator: ":")
        guard pieces.count == 2 || pieces.count == 3 else { return nil }
        let secondsPart = pieces.last.map(String.init) ?? ""
        guard let seconds = Double(secondsPart) else { return nil }
        if pieces.count == 2 {
            guard let minutes = Double(pieces[0]) else { return nil }
            return minutes * 60 + seconds
        }
        guard let hours = Double(pieces[0]), let minutes = Double(pieces[1]) else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }

    static func formatTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds.isFinite ? seconds : 0)
        let totalMillis = Int((clamped * 1000).rounded())
        let millis = totalMillis % 1000
        let totalSeconds = totalMillis / 1000
        let s = totalSeconds % 60
        let m = (totalSeconds / 60) % 60
        let h = totalSeconds / 3600
        return String(format: "%02d:%02d:%02d.%03d", h, m, s, millis)
    }
}
