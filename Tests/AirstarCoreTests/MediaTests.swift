import Foundation
import Testing
@testable import AirstarCore

func fixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"))
    return try Data(contentsOf: url)
}

@Suite struct AirstarHelpTests {
    @Test func rootAndSubcommandHelpIncludeExamples() {
        #expect(AirstarHelp.rootDiscussion.contains("airstar-cli cast movie.mkv -d \"Living Room\""))
        #expect(AirstarHelp.rootDiscussion.contains("airstar-cli play movie.mkv --audio-lang eng --sub-lang eng"))
        #expect(AirstarHelp.castDiscussion.contains("--via googlecast"))
        #expect(AirstarHelp.devicesDiscussion.contains("airstar-cli devices --json"))
        #expect(AirstarHelp.infoDiscussion.contains("airstar-cli info movie.mkv"))
        #expect(AirstarHelp.playDiscussion.contains("--audio-track 2"))
        #expect(AirstarHelp.pairDiscussion.contains("--forget"))
    }

    @Test func airstarCLIHelpProcessPrintsWiredExamples() async throws {
        let cli = try #require(Self.locateAirstarCLI(), "airstar-cli product not built")
        let root = try await ProcessRunner.run(cli, arguments: ["--help"])
        #expect(root.status == 0)
        let rootText = String(decoding: root.stdout, as: UTF8.self)
        #expect(rootText.contains("airstar-cli cast movie.mkv -d \"Living Room\""))
        #expect(rootText.contains("airstar-cli play movie.mkv --audio-lang eng --sub-lang eng"))

        let play = try await ProcessRunner.run(cli, arguments: ["play", "--help"])
        #expect(play.status == 0)
        #expect(String(decoding: play.stdout, as: UTF8.self).contains("--audio-track 2"))
    }

    private static func locateAirstarCLI() -> URL? {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let fm = FileManager.default
        let build = root.appendingPathComponent(".build")
        guard let enumerator = fm.enumerator(at: build, includingPropertiesForKeys: [.isRegularFileKey]) else {
            return nil
        }
        while let url = enumerator.nextObject() as? URL {
            guard url.lastPathComponent == "airstar-cli", !url.path.contains(".dSYM") else { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            if fm.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }
}

@Suite struct MediaInfoTests {
    @Test func parsesH264WithTwoAudioTracks() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("h264_ac3_aac"))
        #expect(info.container == "matroska,webm")
        #expect(abs(info.duration - 5.023) < 0.001)
        let video = try #require(info.primaryVideo)
        #expect(video.codec == "h264")
        #expect(video.pixelFormat == "yuv420p")
        #expect(video.width == 640 && video.height == 360)
        #expect(video.frameRate == 24)
        #expect(info.audioStreams.count == 2)
        let english = info.audioStreams[0]
        #expect(english.trackNumber == 1 && english.index == 1)
        #expect(english.codec == "ac3" && english.channels == 6)
        #expect(english.language == "eng" && english.title == "English 5.1" && english.isDefault)
        #expect(info.audioStreams[1].language == "jpn")
        #expect(english.label == "#1 eng ac3 6ch \"English 5.1\"")
    }

    @Test func rejectsInvalidJSON() {
        #expect(throws: AirstarError.self) { try MediaInfo.parse(ffprobeJSON: Data("{}".utf8)) }
    }

    @Test func skipsAttachedPictures() throws {
        let json = """
        {"streams":[
          {"index":0,"codec_type":"video","codec_name":"mjpeg","disposition":{"attached_pic":1}},
          {"index":1,"codec_type":"video","codec_name":"h264","width":1920,"height":1080,"pix_fmt":"yuv420p"}
        ],"format":{"format_name":"matroska,webm","duration":"10.0"}}
        """
        let info = try MediaInfo.parse(ffprobeJSON: Data(json.utf8))
        #expect(info.videoStreams.map(\.index) == [1])
        #expect(info.subtitleStreams.isEmpty)
    }

    @Test func parsesTextAndImageSubtitles() throws {
        let json = """
        {"streams":[
          {"index":0,"codec_type":"video","codec_name":"h264","width":640,"height":360,"pix_fmt":"yuv420p"},
          {"index":1,"codec_type":"audio","codec_name":"aac","channels":2,"tags":{"language":"eng"},"disposition":{"default":1}},
          {"index":2,"codec_type":"subtitle","codec_name":"subrip","tags":{"language":"eng","title":"English"},"disposition":{"default":1}},
          {"index":3,"codec_type":"subtitle","codec_name":"ass","tags":{"language":"jpn"}},
          {"index":4,"codec_type":"subtitle","codec_name":"hdmv_pgs_subtitle","tags":{"language":"eng","title":"Forced"}}
        ],"format":{"format_name":"matroska,webm","duration":"10.0"}}
        """
        let info = try MediaInfo.parse(ffprobeJSON: Data(json.utf8))
        #expect(info.subtitleStreams.count == 3)
        #expect(info.textSubtitles.count == 2)
        let eng = info.subtitleStreams[0]
        #expect(eng.trackNumber == 1 && eng.index == 2 && eng.isText && eng.isDefault)
        #expect(eng.label == "#1 eng subrip \"English\"")
        #expect(info.subtitleStreams[1].codec == "ass" && info.subtitleStreams[1].isText)
        #expect(info.subtitleStreams[2].isText == false)
        #expect(info.subtitleStreams[2].label.contains("not WebVTT"))
    }
}

@Suite struct SubtitleSelectionTests {
    let info: MediaInfo

    init() throws {
        let json = """
        {"streams":[
          {"index":0,"codec_type":"video","codec_name":"h264","width":640,"height":360,"pix_fmt":"yuv420p"},
          {"index":1,"codec_type":"subtitle","codec_name":"subrip","tags":{"language":"eng"},"disposition":{"default":1}},
          {"index":2,"codec_type":"subtitle","codec_name":"ass","tags":{"language":"jpn"}},
          {"index":3,"codec_type":"subtitle","codec_name":"hdmv_pgs_subtitle","tags":{"language":"fre"}}
        ],"format":{"format_name":"matroska,webm","duration":"10.0"}}
        """
        info = try MediaInfo.parse(ffprobeJSON: Data(json.utf8))
    }

    @Test func offResolvesToNil() throws {
        #expect(try SubtitleSelection.off.resolve(in: info) == nil)
    }

    @Test func selectsByTrackAndLanguage() throws {
        #expect(try SubtitleSelection.track(2).resolve(in: info)?.language == "jpn")
        #expect(try SubtitleSelection.language("en").resolve(in: info)?.trackNumber == 1)
    }

    @Test func rejectsImageAndUnknown() {
        #expect(throws: AirstarError.subtitleNotRenderable("#3 fre hdmv_pgs_subtitle (image, not WebVTT)")) {
            try SubtitleSelection.track(3).resolve(in: info)
        }
        #expect(throws: AirstarError.noSubtitleTrackMatching("track 9")) {
            try SubtitleSelection.track(9).resolve(in: info)
        }
        #expect(throws: AirstarError.noSubtitleTrackMatching("fre")) {
            try SubtitleSelection.language("fre").resolve(in: info)
        }
    }
}

@Suite struct AudioSelectionTests {
    let info: MediaInfo

    init() throws {
        info = try MediaInfo.parse(ffprobeJSON: fixture("h264_ac3_aac"))
    }

    @Test func automaticPrefersDefaultTrack() throws {
        #expect(try AudioSelection.automatic.resolve(in: info)?.language == "eng")
    }

    @Test func selectsByTrackNumberAndLanguage() throws {
        #expect(try AudioSelection.track(2).resolve(in: info)?.language == "jpn")
        #expect(try AudioSelection.language("JPN").resolve(in: info)?.trackNumber == 2)
        #expect(try AudioSelection.language("en").resolve(in: info)?.trackNumber == 1)
    }

    @Test func unknownSelectionsThrow() {
        #expect(throws: AirstarError.noAudioTrackMatching("track 3")) { try AudioSelection.track(3).resolve(in: info) }
        #expect(throws: AirstarError.noAudioTrackMatching("fre")) { try AudioSelection.language("fre").resolve(in: info) }
    }
}

@Suite struct TranscodePlannerTests {
    @Test func h264WithAC3CopiesVideoAndTranscodesAudio() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("h264_ac3_aac"))
        let plan = try TranscodePlanner.plan(for: info, capabilities: .local)
        #expect(plan.videoAction == .copy(tagAsHVC1: false))
        #expect(plan.audioAction == .transcodeAAC(channels: 2, bitrateKbps: 192))
    }

    @Test func aacTrackIsCopied() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("h264_ac3_aac"))
        let plan = try TranscodePlanner.plan(for: info, audio: .track(2), capabilities: .local)
        #expect(plan.audioAction == .copy)
        #expect(plan.audio?.index == 2)
    }

    @Test func hevcTenBitIsCopiedWithHVC1TagWhenSupported() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("hevc10_dts"))
        let plan = try TranscodePlanner.plan(for: info, capabilities: .local)
        #expect(plan.videoAction == .copy(tagAsHVC1: true))
        #expect(plan.audioAction == .transcodeAAC(channels: 1, bitrateKbps: 192))
    }

    @Test func hevcIsTranscodedWhenReceiverLacksHEVC() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("hevc10_dts"))
        let plan = try TranscodePlanner.plan(for: info, capabilities: ReceiverCapabilities(supportsHEVC: false))
        #expect(plan.videoAction == .transcodeH264(bitrateKbps: 2_500))
    }

    @Test func vp9AndOpusAreTranscoded() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("vp9_opus"))
        let plan = try TranscodePlanner.plan(for: info, capabilities: .local)
        #expect(plan.videoAction == .transcodeH264(bitrateKbps: 2_500))
        #expect(plan.audioAction == .transcodeAAC(channels: 1, bitrateKbps: 192))
    }

    @Test func tenBitH264IsTranscoded() {
        let video = VideoStreamInfo(index: 0, codec: "h264", profile: "High 10", pixelFormat: "yuv420p10le", width: 1920, height: 1080, frameRate: 24)
        #expect(TranscodePlanner.videoAction(for: video, capabilities: .local) == .transcodeH264(bitrateKbps: 8_000))
    }

    @Test func bitrateLadder() {
        #expect(TranscodePlanner.bitrate(forHeight: 480) == 2_500)
        #expect(TranscodePlanner.bitrate(forHeight: 720) == 5_000)
        #expect(TranscodePlanner.bitrate(forHeight: 1080) == 8_000)
        #expect(TranscodePlanner.bitrate(forHeight: 2160) == 20_000)
    }

    @Test func ffmpegArgumentsForCopyPlan() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("hevc10_dts"))
        let plan = try TranscodePlanner.plan(for: info, capabilities: .local)
        let out = URL(fileURLWithPath: "/tmp/out")
        let args = plan.ffmpegArguments(input: URL(fileURLWithPath: "/m/movie.mkv"), outputDirectory: out, startAt: 90.5)
        let joined = args.joined(separator: " ")
        // Mixed copy/transcode: disable accurate seek so audio is not trimmed to -ss while
        // copied video keeps the extra from the previous keyframe (ffmpeg -accurate_seek).
        #expect(joined.contains("-noaccurate_seek -ss 90.500 -i /m/movie.mkv"))
        #expect(joined.contains("-map 0:0 -map 0:1"))
        #expect(joined.contains("-c:v copy -tag:v hvc1"))
        #expect(joined.contains("-c:a aac -ac 1 -b:a 192k"))
        #expect(joined.contains("-hls_segment_type fmp4"))
        #expect(joined.contains("-hls_playlist_type event"))
        #expect(args.last == "/tmp/out/index.m3u8")
    }

    @Test func ffmpegArgumentsForTranscodePlanOmitSeekAtZero() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("vp9_opus"))
        let plan = try TranscodePlanner.plan(for: info, capabilities: .local)
        let args = plan.ffmpegArguments(input: URL(fileURLWithPath: "/m/a.mkv"), outputDirectory: URL(fileURLWithPath: "/tmp/o"))
        #expect(!args.contains("-ss"))
        let joined = args.joined(separator: " ")
        #expect(joined.contains("-c:v h264_videotoolbox"))
        #expect(joined.contains("-g 96"))
        #expect(!args.contains("-noaccurate_seek"))
    }

    @Test func ffmpegArgumentsForTranscodePlanKeepAccurateSeek() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("vp9_opus"))
        let plan = try TranscodePlanner.plan(for: info, capabilities: .local)
        let args = plan.ffmpegArguments(
            input: URL(fileURLWithPath: "/m/a.mkv"),
            outputDirectory: URL(fileURLWithPath: "/tmp/o"),
            startAt: 6
        )
        let joined = args.joined(separator: " ")
        #expect(joined.contains("-ss 6.000 -i /m/a.mkv"))
        #expect(!args.contains("-noaccurate_seek"))
    }

    @Test func summaryDescribesEachStream() throws {
        let info = try MediaInfo.parse(ffprobeJSON: fixture("h264_ac3_aac"))
        let plan = try TranscodePlanner.plan(for: info, capabilities: .local)
        #expect(plan.summary == [
            "video: h264 640x360 -> copy",
            "audio: #1 eng ac3 6ch \"English 5.1\" -> aac 2ch 192 kbps",
            "subtitles: off",
        ])
    }

    @Test func softSubtitlesKeepVideoCopyAndUpdateSummary() throws {
        let json = """
        {"streams":[
          {"index":0,"codec_type":"video","codec_name":"h264","width":640,"height":360,"pix_fmt":"yuv420p","avg_frame_rate":"24/1"},
          {"index":1,"codec_type":"audio","codec_name":"aac","channels":2,"tags":{"language":"eng"},"disposition":{"default":1}},
          {"index":2,"codec_type":"subtitle","codec_name":"subrip","tags":{"language":"eng","title":"English"}}
        ],"format":{"format_name":"matroska,webm","duration":"10.0"}}
        """
        let info = try MediaInfo.parse(ffprobeJSON: Data(json.utf8))
        let plan = try TranscodePlanner.plan(for: info, subtitle: .track(1), capabilities: .local)
        #expect(plan.videoAction == .copy(tagAsHVC1: false))
        #expect(plan.subtitle?.index == 2)
        let args = plan.ffmpegArguments(
            input: URL(fileURLWithPath: "/Movies/My Film.mkv"),
            outputDirectory: URL(fileURLWithPath: "/tmp/out")
        )
        #expect(!args.contains("-vf"))
        #expect(plan.summary.contains { $0.contains("soft WebVTT") })
    }

    @Test func softSubtitlePlaylistsReferenceWebVTT() {
        let sub = SubtitleStreamInfo(
            index: 3, trackNumber: 1, codec: "subrip", language: "eng",
            title: "English", isDefault: true, isText: true
        )
        let master = SoftSubtitles.masterPlaylist(subtitle: sub)
        #expect(master.contains("TYPE=SUBTITLES"))
        #expect(master.contains("URI=\"subs.m3u8\""))
        #expect(master.contains("index.m3u8"))
        let vtt = SoftSubtitles.vttPlaylist(durationHint: 120)
        #expect(vtt.contains("subs.vtt"))
        #expect(vtt.contains("#EXT-X-ENDLIST"))
        let extract = SoftSubtitles.extractArguments(
            input: URL(fileURLWithPath: "/Movies/Blind Game (2026).mkv"),
            streamIndex: 3,
            output: URL(fileURLWithPath: "/tmp/subs.vtt")
        )
        #expect(!extract.contains("-ss"))
        #expect(extract.contains("-i"))
        #expect(extract.contains("0:3"))
        #expect(extract.contains("webvtt"))
        if let inputIndex = extract.firstIndex(of: "-i"), let mapIndex = extract.firstIndex(of: "-map") {
            #expect(inputIndex < mapIndex)
        }
    }

    @Test func alignWebVTTShiftsCuesOntoGenerationTimeline() {
        let source = """
        WEBVTT

        1
        00:00:00.000 --> 00:00:01.000
        Early

        overlap
        00:00:04.000 --> 00:00:06.000 align:start
        Overlap line

        00:00:07.000 --> 00:00:08.000
        Later
        """
        let aligned = SoftSubtitles.alignWebVTT(source, startAt: 5)
        #expect(aligned.contains("X-TIMESTAMP-MAP=MPEGTS:0,LOCAL:00:00:00.000"))
        #expect(!aligned.contains("Early"))
        #expect(aligned.contains("overlap"))
        #expect(aligned.contains("00:00:00.000 --> 00:00:01.000 align:start"))
        #expect(aligned.contains("Overlap line"))
        #expect(aligned.contains("00:00:02.000 --> 00:00:03.000"))
        #expect(aligned.contains("Later"))
    }

    @Test func alignWebVTTKeepsSourceTimesAtStart() {
        let source = """
        WEBVTT

        00:00.000 --> 00:01.000
        Early
        """
        let aligned = SoftSubtitles.alignWebVTT(source, startAt: 0)
        #expect(aligned.hasPrefix("WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:0,LOCAL:00:00:00.000\n"))
        #expect(aligned.contains("00:00:00.000 --> 00:00:01.000"))
        #expect(aligned.contains("Early"))
    }

    @Test func alignWebVTTDropsCueEndingAtStart() {
        let source = """
        WEBVTT

        00:00:04.000 --> 00:00:05.000
        Done
        """
        let aligned = SoftSubtitles.alignWebVTT(source, startAt: 5)
        #expect(!aligned.contains("Done"))
        #expect(aligned.contains("X-TIMESTAMP-MAP"))
    }
}
