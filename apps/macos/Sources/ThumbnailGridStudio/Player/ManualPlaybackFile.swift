import Foundation

/// Keeps the temporary movie alive until AVPlayer has detached its item.
final class ManualPlaybackFile: Sendable {
    let url: URL

    private let tick: TimeInterval
    private let origin: TimeInterval
    private let roundingBound: TimeInterval

    private init(tick: TimeInterval, origin: TimeInterval, roundingBound: TimeInterval) throws {
        self.tick = tick
        self.origin = origin
        self.roundingBound = roundingBound
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        url = directory.appendingPathComponent("playback.mp4")
    }

    deinit {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    func captureTime(_ display: TimeInterval) -> TimeInterval {
        // Recover the source tick when uniquely identifiable. For finer time
        // bases use the upper edge of the encoder's rounding interval.
        let original = tick > 2 * roundingBound
            ? origin + ((display - origin) / tick).rounded() * tick
            : display + roundingBound
        // Both FFmpeg's AVTB export and a seek back into the proxy must
        // land on or after the respective presentation timestamp.
        return (max(display, original) * 1_000_000).rounded(.up) / 1_000_000
    }

    enum Mode: CaseIterable { case original, remux, preview }

    static func prepare(_ source: URL, mode: Mode) async throws -> ManualPlaybackFile? {
        guard mode != .original else { return nil }
        var arguments = [
            "-nostdin", "-v", "error", "-i", source.path,
            "-map", "0:V:0", "-map", "0:a:0?", "-sn", "-dn"
        ]
        struct Probe: Decodable {
            struct Stream: Decodable {
                let codec_type: String?
                let codec_name: String?
                let time_base: String?
            }
            struct Format: Decodable { let start_time: String? }
            let streams: [Stream]
            let format: Format?
        }
        let data = try await VideoProcessingService.runTool("ffprobe", arguments: [
            "-v", "error", "-show_entries", "stream=codec_type,codec_name,time_base:format=start_time",
            "-of", "json", source.path
        ])
        let probe = try JSONDecoder().decode(Probe.self, from: data)
        let streams = probe.streams
        let video = streams.first { $0.codec_type == "video" }
        let parts = video?.time_base?.split(separator: "/").compactMap { Int($0) } ?? []
        guard parts.count == 2, parts[0] > 0, parts[1] > 0 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let scale = parts[1] <= 65535 ? parts[1] : 60000
        let movie = try ManualPlaybackFile(
            tick: Double(parts[0]) / Double(parts[1]),
            origin: -(probe.format?.start_time.flatMap(Double.init) ?? 0),
            roundingBound: mode == .preview && scale != parts[1] ? 0.5 / Double(scale) : 0
        )
        if mode == .remux {
            guard let codec = video?.codec_name, ["h264", "hevc", "mpeg4"].contains(codec) else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            arguments += ["-c:v", "copy"]
            if codec == "hevc" { arguments += ["-tag:v", "hvc1"] }
            let audio = streams.first { $0.codec_type == "audio" }?.codec_name
            arguments += audio == "aac" ? ["-c:a", "copy"] : ["-c:a", "aac", "-ac", "2"]
        } else {
            // No H.264 encoder in the bundled build. Preserve VFR timestamps
            // within MPEG-4 Part 2's 16-bit time base; omit problematic audio.
            arguments += [
                "-an", "-vf", "scale=w='min(960,iw)':h='min(720,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2",
                "-fps_mode:v", "passthrough", "-enc_time_base:v", "1:\(scale)",
                "-c:v", "mpeg4", "-bf", "0", "-g", "12", "-q:v", "4", "-pix_fmt", "yuv420p"
            ]
        }
        _ = try await VideoProcessingService.runTool("ffmpeg", arguments: arguments + [movie.url.path], timeout: 3600)
        return movie
    }
}
