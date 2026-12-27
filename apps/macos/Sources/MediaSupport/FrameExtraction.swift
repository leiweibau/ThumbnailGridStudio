import Foundation

public enum FrameExtraction {
    public static func isElementaryM4V(_ url: URL) -> Bool {
        // MP4 containers also use .m4v. Only raw MPEG-4 starts with a start code.
        guard url.pathExtension.lowercased() == "m4v", let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        guard let header = try? file.read(upToCount: 8), header.starts(with: [0, 0, 1]) else { return false }
        return header.dropFirst(4) != Data("ftyp".utf8)
    }

    public static let countArguments = [
        "-v", "error", "-count_frames", "-select_streams", "V:0",
        "-show_entries", "stream=nb_read_frames,avg_frame_rate", "-of", "json"
    ]

    public static func countedDuration(_ data: Data) throws -> Double {
        struct Count: Decodable {
            struct Stream: Decodable {
                let nb_read_frames: String?
                let avg_frame_rate: String?
            }
            let streams: [Stream]
        }
        let stream = try JSONDecoder().decode(Count.self, from: data).streams.first
        let rate = stream?.avg_frame_rate?.split(separator: "/").compactMap { Double($0) } ?? []
        guard let frames = stream?.nb_read_frames.flatMap(Double.init), frames > 0,
              rate.count == 2, rate[0] > 0, rate[1] > 0 else { return 0 }
        return frames * rate[1] / rate[0]
    }

    public static func single(url: URL, time: Double, filter: String?, linear: Bool) -> [String] {
        let seek = ["-ss", decimal(time)]
        var args = ["-v", "error", "-nostdin"]
        if !linear { args += seek }
        args += ["-i", url.path, "-map", "0:V:0"]
        if linear { args += seek }
        if let filter { args += ["-vf", filter] }
        return args + ["-frames:v", "1", "-c:v", "bmp", "-f", "image2pipe", "pipe:1"]
    }

    // Only batch closely spaced samples or streams without a usable seek index.
    // Avoid buffering an entire grid of original-resolution images.
    public static func batch(url: URL, times: [Double], filter: String, size: CGSize, linear: Bool) -> [String]? {
        guard times.count > 1, let last = times.last, size.width > 0, size.height > 0,
              size.width * size.height * Double(times.count) <= 12_000_000 else { return nil }
        let step = times[1] - times[0]
        guard linear || (step <= 0.75 && last <= 30) else { return nil }
        let select = "select='gte(t,\(decimal(times[0]))+selected_n*\(decimal(step)))'"
        return ["-v", "error", "-nostdin", "-i", url.path, "-map", "0:V:0",
                "-vf", select + "," + filter, "-fps_mode", "passthrough",
                "-frames:v", String(times.count), "-c:v", "bmp", "-f", "image2pipe", "pipe:1"]
    }

    public static func splitBMPs(_ data: Data, count: Int) -> [Data]? {
        var offset = 0
        var images: [Data] = []
        while offset < data.count {
            guard images.count < count, data.count - offset >= 14,
                  data[offset] == 0x42, data[offset + 1] == 0x4D else { return nil }
            let length = data.withUnsafeBytes {
                Int(UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset + 2, as: UInt32.self)))
            }
            guard length >= 14, length <= data.count - offset else { return nil }
            images.append(data.subdata(in: offset..<(offset + length)))
            offset += length
        }
        return images.count == count ? images : nil
    }

    private static func decimal(_ time: Double) -> String {
        String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), time)
    }
}
