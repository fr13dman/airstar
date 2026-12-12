import AirstarCore
import ArgumentParser
import Foundation

struct InfoCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "info",
        abstract: "Show streams in a media file and how they would be streamed.",
        discussion: AirstarHelp.infoDiscussion
    )

    @Argument(help: "Path to an MKV (or any ffmpeg-readable) file.", completion: .file())
    var file: String

    @OptionGroup var audio: AudioOptions
    @OptionGroup var subtitles: SubtitleOptions

    @Flag(help: "Plan for a receiver without HEVC support (forces H.264).")
    var forceH264 = false

    func run() async throws {
        let tools = try FFmpegTools.locate()
        let url = URL(fileURLWithPath: file)
        let info = try await MediaProbe.probe(url, tools: tools)
        print("\(url.lastPathComponent)  (\(info.container), \(StatusFormatter.time(info.duration)))")
        for (i, video) in info.videoStreams.enumerated() {
            let fps = video.frameRate.map { String(format: " %.3g fps", $0) } ?? ""
            print("  video #\(i + 1) (stream \(video.index)): \(video.codec) \(video.profile ?? "") \(video.width)x\(video.height) \(video.pixelFormat ?? "")\(fps)")
        }
        if info.audioStreams.isEmpty {
            print("  audio: (none)")
        } else {
            for track in info.audioStreams {
                print("  audio \(track.label)\(track.isDefault ? " (default)" : "")")
            }
        }
        if info.subtitleStreams.isEmpty {
            print("  subtitles: (none)")
        } else {
            for track in info.subtitleStreams {
                print("  subtitles \(track.label)\(track.isDefault ? " (default)" : "")")
            }
        }
        let plan = try TranscodePlanner.plan(
            for: info,
            audio: audio.selection,
            subtitle: subtitles.selection,
            capabilities: forceH264 ? ReceiverCapabilities(supportsHEVC: false) : .local
        )
        print("Plan:")
        for line in plan.summary { print("  \(line)") }
    }
}

struct AudioOptions: ParsableArguments {
    @Option(name: .customLong("audio-track"), help: "Audio track number (1-based, see `info`).")
    var track: Int?

    @Option(name: .customLong("audio-lang"), help: "Audio language code, e.g. eng.")
    var language: String?

    func validate() throws {
        if track != nil && language != nil {
            throw ValidationError("Use either --audio-track or --audio-lang, not both.")
        }
    }

    var selection: AudioSelection {
        if let track { return .track(track) }
        if let language { return .language(language) }
        return .automatic
    }
}

struct SubtitleOptions: ParsableArguments {
    @Option(name: .customLong("sub-track"), help: "Text subtitle track number as soft WebVTT (1-based, see `info`). Default: off.")
    var track: Int?

    @Option(name: .customLong("sub-lang"), help: "Text subtitle language as soft WebVTT, e.g. eng. Default: off.")
    var language: String?

    func validate() throws {
        if track != nil && language != nil {
            throw ValidationError("Use either --sub-track or --sub-lang, not both.")
        }
    }

    var selection: SubtitleSelection {
        if let track { return .track(track) }
        if let language { return .language(language) }
        return .off
    }
}
