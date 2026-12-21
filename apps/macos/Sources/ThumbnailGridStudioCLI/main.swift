import AppKit
import Foundation
import ThumbnailGridStudioLocalization

private let localization = Localization.commandLine

private enum CLIError: LocalizedError {
    case invalidArgument(String)
    case missingValue(String)
    case missingRequired(String)
    case toolNotFound(String)
    case executionFailed(String)
    case executionTimedOut(String)

    var errorDescription: String? {
        switch self {
        case .invalidArgument(let message),
             .missingValue(let message),
             .missingRequired(let message),
             .toolNotFound(let message),
             .executionFailed(let message),
             .executionTimedOut(let message):
            return message
        }
    }
}

private struct CLIOptions {
    var inputFiles: [String] = []
    var outputDirectory: String?
    var columns: Int?
    var rows: Int?
    var format: String?
    var width: Int?
    var height: Int?
    var spacing: Int?
    var backgroundHex: String?
    var metadataTextHex: String?
    var showFileName: Bool?
    var showDuration: Bool?
    var showFileSize: Bool?
    var showResolution: Bool?
    var showTimestamp: Bool?
    var showBitrate: Bool?
    var showVideoCodec: Bool?
    var showAudioCodec: Bool?
    var fileNameFontSize: CGFloat?
    var durationFontSize: CGFloat?
    var fileSizeFontSize: CGFloat?
    var resolutionFontSize: CGFloat?
    var timestampFontSize: CGFloat?
    var bitrateFontSize: CGFloat?
    var videoCodecFontSize: CGFloat?
    var audioCodecFontSize: CGFloat?
    var showHelp = false
}

private struct GUISettingsFallback {
    var columns: Int?
    var rows: Int?
    var exportFormat: String?
    var thumbnailWidthText: String?
    var thumbnailHeightText: String?
    var spacing: Int?
    var backgroundHex: String?
    var metadataTextHex: String?
    var showFileName: Bool?
    var showDuration: Bool?
    var showFileSize: Bool?
    var showResolution: Bool?
    var showTimestamp: Bool?
    var showBitrate: Bool?
    var showVideoCodec: Bool?
    var showAudioCodec: Bool?
    var fileNameFontSize: CGFloat?
    var durationFontSize: CGFloat?
    var fileSizeFontSize: CGFloat?
    var resolutionFontSize: CGFloat?
    var timestampFontSize: CGFloat?
    var bitrateFontSize: CGFloat?
    var videoCodecFontSize: CGFloat?
    var audioCodecFontSize: CGFloat?
}

private struct VideoInfo {
    let duration: Double
    let width: Int
    let height: Int
    let fileSizeBytes: Int64
    let bitrateBitsPerSecond: Int64
    let videoCodec: String
    let audioCodecs: [String]
}

private struct ResolvedRenderOptions {
    let columns: Int
    let rows: Int
    let format: String
    let thumbnailWidth: Int
    let thumbnailHeight: Int
    let spacing: Int
    let backgroundHex: String
    let metadataTextHex: String
    let showFileName: Bool
    let showDuration: Bool
    let showFileSize: Bool
    let showResolution: Bool
    let showTimestamp: Bool
    let showBitrate: Bool
    let showVideoCodec: Bool
    let showAudioCodec: Bool
    let fileNameFontSize: CGFloat
    let durationFontSize: CGFloat
    let fileSizeFontSize: CGFloat
    let resolutionFontSize: CGFloat
    let timestampFontSize: CGFloat
    let bitrateFontSize: CGFloat
    let videoCodecFontSize: CGFloat
    let audioCodecFontSize: CGFloat
}

private struct ThumbnailFrame {
    let image: NSImage
    let timestamp: Double
}

private enum CLIRunner {
    private static let cliVersion = "2.0.0"

    @MainActor
    static func run() throws {

        let options = try parseArguments(Array(CommandLine.arguments.dropFirst()))
        if options.showHelp {
            printHelp()
            return
        }

        guard !options.inputFiles.isEmpty else {
            throw CLIError.missingRequired(localization.format("cli.error.required", "--input"))
        }
        guard let outputDirectory = options.outputDirectory else {
            throw CLIError.missingRequired(localization.format("cli.error.required", "--output-dir"))
        }

        configureHeadlessAppKit()
        let fallback = loadGUISettingsFallback()
        let outputDirectoryURL = URL(fileURLWithPath: outputDirectory, isDirectory: true)
        try FileManager.default.createDirectory(at: outputDirectoryURL, withIntermediateDirectories: true)

        for inputFile in options.inputFiles {
            let inputURL = URL(fileURLWithPath: inputFile)
            guard FileManager.default.fileExists(atPath: inputURL.path) else {
                throw CLIError.invalidArgument(localization.format("cli.error.missing_file", inputURL.path))
            }
            try renderContactSheet(for: inputURL, options: options, fallback: fallback, outputDirectory: outputDirectoryURL)
        }
    }

    @MainActor
    private static func configureHeadlessAppKit() {
        setenv("LSUIElement", "1", 1)
        setenv("LSBackgroundOnly", "1", 1)
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.deactivate()
    }

    private static func parseArguments(_ args: [String]) throws -> CLIOptions {
        var options = CLIOptions()
        guard !args.isEmpty else {
            options.showHelp = true
            return options
        }
        var index = 0

        while index < args.count {
            let argument = args[index]
            switch argument {
            case "--h", "-h", "--help":
                options.showHelp = true
                index += 1
            case "--input":
                options.inputFiles.append(try argumentValue(args, index: &index, name: "--input"))
            case "--output-dir":
                options.outputDirectory = try argumentValue(args, index: &index, name: "--output-dir")
            case "--columns":
                options.columns = try parsePositiveInt(try argumentValue(args, index: &index, name: "--columns"), name: "--columns")
            case "--rows":
                options.rows = try parsePositiveInt(try argumentValue(args, index: &index, name: "--rows"), name: "--rows")
            case "--format":
                let value = try argumentValue(args, index: &index, name: "--format").lowercased()
                guard value == "jpg" || value == "png" else {
                    throw CLIError.invalidArgument(invalidValue("--format", value, expected: localization.text("cli.expected.format")))
                }
                options.format = value
            case "--width":
                options.width = try parsePositiveInt(try argumentValue(args, index: &index, name: "--width"), name: "--width")
            case "--height":
                options.height = try parsePositiveInt(try argumentValue(args, index: &index, name: "--height"), name: "--height")
            case "--spacing":
                options.spacing = try parseNonNegativeInt(try argumentValue(args, index: &index, name: "--spacing"), name: "--spacing")
            case "--background":
                options.backgroundHex = try parseHex(try argumentValue(args, index: &index, name: "--background"), name: "--background")
            case "--metadata-color":
                options.metadataTextHex = try parseHex(try argumentValue(args, index: &index, name: "--metadata-color"), name: "--metadata-color")
            case "--show-title":
                options.showFileName = try parseBool(try argumentValue(args, index: &index, name: "--show-title"), name: "--show-title")
            case "--show-duration":
                options.showDuration = try parseBool(try argumentValue(args, index: &index, name: "--show-duration"), name: "--show-duration")
            case "--show-file-size":
                options.showFileSize = try parseBool(try argumentValue(args, index: &index, name: "--show-file-size"), name: "--show-file-size")
            case "--show-resolution":
                options.showResolution = try parseBool(try argumentValue(args, index: &index, name: "--show-resolution"), name: "--show-resolution")
            case "--show-timestamp":
                options.showTimestamp = try parseBool(try argumentValue(args, index: &index, name: "--show-timestamp"), name: "--show-timestamp")
            case "--show-bitrate":
                options.showBitrate = try parseBool(try argumentValue(args, index: &index, name: "--show-bitrate"), name: "--show-bitrate")
            case "--show-video-codec":
                options.showVideoCodec = try parseBool(try argumentValue(args, index: &index, name: "--show-video-codec"), name: "--show-video-codec")
            case "--show-audio-codec":
                options.showAudioCodec = try parseBool(try argumentValue(args, index: &index, name: "--show-audio-codec"), name: "--show-audio-codec")
            case "--file-name-font-size":
                options.fileNameFontSize = try parsePositiveCGFloat(try argumentValue(args, index: &index, name: "--file-name-font-size"), name: "--file-name-font-size")
            case "--duration-font-size":
                options.durationFontSize = try parsePositiveCGFloat(try argumentValue(args, index: &index, name: "--duration-font-size"), name: "--duration-font-size")
            case "--file-size-font-size":
                options.fileSizeFontSize = try parsePositiveCGFloat(try argumentValue(args, index: &index, name: "--file-size-font-size"), name: "--file-size-font-size")
            case "--resolution-font-size":
                options.resolutionFontSize = try parsePositiveCGFloat(try argumentValue(args, index: &index, name: "--resolution-font-size"), name: "--resolution-font-size")
            case "--timestamp-font-size":
                options.timestampFontSize = try parsePositiveCGFloat(try argumentValue(args, index: &index, name: "--timestamp-font-size"), name: "--timestamp-font-size")
            case "--bitrate-font-size":
                options.bitrateFontSize = try parsePositiveCGFloat(try argumentValue(args, index: &index, name: "--bitrate-font-size"), name: "--bitrate-font-size")
            case "--video-codec-font-size":
                options.videoCodecFontSize = try parsePositiveCGFloat(try argumentValue(args, index: &index, name: "--video-codec-font-size"), name: "--video-codec-font-size")
            case "--audio-codec-font-size":
                options.audioCodecFontSize = try parsePositiveCGFloat(try argumentValue(args, index: &index, name: "--audio-codec-font-size"), name: "--audio-codec-font-size")
            default:
                if argument.hasPrefix("-") {
                    throw CLIError.invalidArgument(localization.format("cli.error.unknown_option", argument))
                }
                options.inputFiles.append(argument)
                index += 1
            }
        }

        return options
    }

    private static func invalidValue(_ option: String, _ value: String, expected: String) -> String {
        localization.format("cli.error.invalid_value", option, value, expected)
    }

    private static func argumentValue(_ args: [String], index: inout Int, name: String) throws -> String {
        let nextIndex = index + 1
        guard nextIndex < args.count else {
            throw CLIError.missingValue(localization.format("cli.error.missing_value", name))
        }
        index += 2
        return args[nextIndex]
    }

    private static func parseBool(_ raw: String, name: String) throws -> Bool {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes", "on":
            return true
        case "0", "false", "no", "off":
            return false
        default:
            throw CLIError.invalidArgument(invalidValue(name, raw, expected: localization.text("cli.expected.boolean")))
        }
    }

    private static func parsePositiveInt(_ raw: String, name: String) throws -> Int {
        guard let value = Int(raw), value > 0 else {
            throw CLIError.invalidArgument(invalidValue(name, raw, expected: localization.text("cli.expected.positive_integer")))
        }
        return value
    }

    private static func parseNonNegativeInt(_ raw: String, name: String) throws -> Int {
        guard let value = Int(raw), value >= 0 else {
            throw CLIError.invalidArgument(invalidValue(name, raw, expected: localization.text("cli.expected.nonnegative_integer")))
        }
        return value
    }

    private static func parsePositiveCGFloat(_ raw: String, name: String) throws -> CGFloat {
        guard let value = Double(raw), value > 0 else {
            throw CLIError.invalidArgument(invalidValue(name, raw, expected: localization.text("cli.expected.positive_number")))
        }
        return CGFloat(value)
    }

    private static func parseHex(_ raw: String, name: String) throws -> String {
        let value = raw.replacingOccurrences(of: "#", with: "").uppercased()
        guard value.range(of: "^[0-9A-F]{6}$", options: .regularExpression) != nil else {
            throw CLIError.invalidArgument(invalidValue(name, value, expected: localization.text("cli.expected.hex")))
        }
        return value
    }

    private static func renderContactSheet(
        for inputURL: URL,
        options: CLIOptions,
        fallback: GUISettingsFallback,
        outputDirectory: URL
    ) throws {
        print(localization.format("cli.processing", inputURL.lastPathComponent))
        fflush(stdout)

        let ffprobePath = try resolveToolPath(explicitEnvName: "THUMBNAIL_GRID_STUDIO_FFPROBE", toolName: "ffprobe")
        let ffmpegPath = try resolveToolPath(explicitEnvName: "THUMBNAIL_GRID_STUDIO_FFMPEG", toolName: "ffmpeg")

        let info = try readVideoInfo(inputURL: inputURL, ffprobePath: ffprobePath)
        let resolved = resolveRenderOptions(cli: options, fallback: fallback, video: info)

        let baseName = inputURL.deletingPathExtension().lastPathComponent
        let outputURL = outputDirectory.appendingPathComponent("\(baseName).\(resolved.format)")

        let timestamps = frameTimes(duration: max(info.duration, 0.1), count: max(resolved.columns * resolved.rows, 1))
        let tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        var frames: [ThumbnailFrame] = []
        frames.reserveCapacity(timestamps.count)

        for (index, timestamp) in timestamps.enumerated() {
            let frameURL = tempDirectory.appendingPathComponent("thumb-\(index).bmp")
            let filter =
                "scale=w=\(resolved.thumbnailWidth):h=\(resolved.thumbnailHeight):force_original_aspect_ratio=decrease," +
                "pad=\(resolved.thumbnailWidth):\(resolved.thumbnailHeight):(ow-iw)/2:(oh-ih)/2:color=black"

            let (_, _, stderr) = try runProcess(
                executable: ffmpegPath,
                arguments: [
                    "-y",
                    "-hide_banner",
                    "-loglevel", "error",
                    "-nostdin",
                    "-ss", String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), timestamp),
                    "-i", inputURL.path,
                    "-frames:v", "1",
                    "-vf", filter,
                    "-c:v", "bmp",
                    frameURL.path
                ],
                timeoutSeconds: 60
            )

            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                print(trimmed)
            }

            guard let image = NSImage(contentsOf: frameURL) else { continue }
            frames.append(ThumbnailFrame(image: image, timestamp: timestamp))
        }

        guard !frames.isEmpty else {
            throw CLIError.executionFailed(localization.text("error.no_thumbnails"))
        }

        try composeFinalImage(
            thumbnails: frames,
            outputURL: outputURL,
            options: resolved,
            inputURL: inputURL,
            info: info
        )

        print(localization.format("cli.rendered", outputURL.path))
    }

    private static func resolveRenderOptions(
        cli: CLIOptions,
        fallback: GUISettingsFallback,
        video: VideoInfo
    ) -> ResolvedRenderOptions {
        let columns = cli.columns ?? fallback.columns ?? 4
        let rows = cli.rows ?? fallback.rows ?? 4
        let format = (cli.format ?? fallback.exportFormat ?? "jpg").lowercased()
        let spacing = cli.spacing ?? fallback.spacing ?? 16

        let aspect = (video.width > 0 && video.height > 0)
            ? Double(video.width) / Double(video.height)
            : (320.0 / 180.0)

        let explicitWidth = cli.width
        let explicitHeight = cli.height
        let fallbackWidth = positiveInt(fromString: fallback.thumbnailWidthText)
        let fallbackHeight = positiveInt(fromString: fallback.thumbnailHeightText)

        let resolvedSize: (Int, Int)
        if explicitWidth != nil || explicitHeight != nil {
            resolvedSize = resolveSize(width: explicitWidth, height: explicitHeight, aspectRatio: aspect)
        } else {
            resolvedSize = resolveSize(width: fallbackWidth, height: fallbackHeight, aspectRatio: aspect)
        }

        return ResolvedRenderOptions(
            columns: max(1, columns),
            rows: max(1, rows),
            format: (format == "png" ? "png" : "jpg"),
            thumbnailWidth: max(1, resolvedSize.0),
            thumbnailHeight: max(1, resolvedSize.1),
            spacing: max(0, spacing),
            backgroundHex: cli.backgroundHex ?? fallback.backgroundHex ?? "1F2126",
            metadataTextHex: cli.metadataTextHex ?? fallback.metadataTextHex ?? "FFFFFF",
            showFileName: cli.showFileName ?? fallback.showFileName ?? true,
            showDuration: cli.showDuration ?? fallback.showDuration ?? true,
            showFileSize: cli.showFileSize ?? fallback.showFileSize ?? true,
            showResolution: cli.showResolution ?? fallback.showResolution ?? true,
            showTimestamp: cli.showTimestamp ?? fallback.showTimestamp ?? true,
            showBitrate: cli.showBitrate ?? fallback.showBitrate ?? true,
            showVideoCodec: cli.showVideoCodec ?? fallback.showVideoCodec ?? true,
            showAudioCodec: cli.showAudioCodec ?? fallback.showAudioCodec ?? true,
            fileNameFontSize: cli.fileNameFontSize ?? fallback.fileNameFontSize ?? 26,
            durationFontSize: cli.durationFontSize ?? fallback.durationFontSize ?? 14,
            fileSizeFontSize: cli.fileSizeFontSize ?? fallback.fileSizeFontSize ?? 14,
            resolutionFontSize: cli.resolutionFontSize ?? fallback.resolutionFontSize ?? 14,
            timestampFontSize: cli.timestampFontSize ?? fallback.timestampFontSize ?? 12,
            bitrateFontSize: cli.bitrateFontSize ?? fallback.bitrateFontSize ?? 18,
            videoCodecFontSize: cli.videoCodecFontSize ?? fallback.videoCodecFontSize ?? 16,
            audioCodecFontSize: cli.audioCodecFontSize ?? fallback.audioCodecFontSize ?? 16
        )
    }

    private static func resolveSize(width: Int?, height: Int?, aspectRatio: Double) -> (Int, Int) {
        switch (width, height) {
        case let (.some(w), .some(h)):
            return (w, h)
        case let (.some(w), nil):
            return (w, max(1, Int((Double(w) / aspectRatio).rounded())))
        case let (nil, .some(h)):
            return (max(1, Int((Double(h) * aspectRatio).rounded())), h)
        case (nil, nil):
            return (320, 180)
        }
    }

    private static func positiveInt(fromString value: String?) -> Int? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed), parsed > 0 else { return nil }
        return parsed
    }

    private static func loadGUISettingsFallback() -> GUISettingsFallback {
        let domainNames = ["local.thumbnailgridstudio", "local.clipgrid"]
        let defaults = UserDefaults.standard
        var domain: [String: Any] = [:]

        for name in domainNames {
            if let candidate = defaults.persistentDomain(forName: name), !candidate.isEmpty {
                domain = candidate
                break
            }
        }

        if domain.isEmpty {
            domain = defaults.dictionaryRepresentation()
        }

        let spacing: Int? = {
            if let text = stringValue(domain["settings.thumbnailSpacingText"]), let value = Int(text), value >= 0 { return value }
            if let number = numberValue(domain["settings.thumbnailSpacing"]), number >= 0 { return Int(number.rounded()) }
            return nil
        }()

        return GUISettingsFallback(
            columns: intValue(domain["settings.columns"]),
            rows: intValue(domain["settings.rows"]),
            exportFormat: stringValue(domain["settings.exportFormat"])?.lowercased(),
            thumbnailWidthText: stringValue(domain["settings.thumbnailWidthText"]),
            thumbnailHeightText: stringValue(domain["settings.thumbnailHeightText"]),
            spacing: spacing,
            backgroundHex: hexFromRGB(
                red: numberValue(domain["settings.backgroundRed"]),
                green: numberValue(domain["settings.backgroundGreen"]),
                blue: numberValue(domain["settings.backgroundBlue"])
            ),
            metadataTextHex: hexFromRGB(
                red: numberValue(domain["settings.metadataTextRed"]),
                green: numberValue(domain["settings.metadataTextGreen"]),
                blue: numberValue(domain["settings.metadataTextBlue"])
            ),
            showFileName: boolValue(domain["settings.showFileName"]),
            showDuration: boolValue(domain["settings.showDuration"]),
            showFileSize: boolValue(domain["settings.showFileSize"]),
            showResolution: boolValue(domain["settings.showResolution"]),
            showTimestamp: boolValue(domain["settings.showTimestamp"]),
            showBitrate: boolValue(domain["settings.showBitrate"]),
            showVideoCodec: boolValue(domain["settings.showVideoCodec"]),
            showAudioCodec: boolValue(domain["settings.showAudioCodec"]),
            fileNameFontSize: positiveCGFloat(from: domain["settings.fileNameFontSizeText"]),
            durationFontSize: positiveCGFloat(from: domain["settings.durationFontSizeText"]),
            fileSizeFontSize: positiveCGFloat(from: domain["settings.fileSizeFontSizeText"]),
            resolutionFontSize: positiveCGFloat(from: domain["settings.resolutionFontSizeText"]),
            timestampFontSize: positiveCGFloat(from: domain["settings.timestampFontSizeText"]),
            bitrateFontSize: positiveCGFloat(from: domain["settings.bitrateFontSizeText"]),
            videoCodecFontSize: positiveCGFloat(from: domain["settings.videoCodecFontSizeText"]),
            audioCodecFontSize: positiveCGFloat(from: domain["settings.audioCodecFontSizeText"])
        )
    }

    private static func intValue(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let string = value as? String { return Int(string) }
        return nil
    }

    private static func numberValue(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        if let string = value as? String { return Double(string) }
        return nil
    }

    private static func boolValue(_ value: Any?) -> Bool? {
        if let bool = value as? Bool { return bool }
        if let number = value as? NSNumber { return number.boolValue }
        if let string = value as? String {
            switch string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "1", "true", "yes", "on":
                return true
            case "0", "false", "no", "off":
                return false
            default:
                return nil
            }
        }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func positiveCGFloat(from value: Any?) -> CGFloat? {
        guard let number = numberValue(value), number > 0 else { return nil }
        return CGFloat(number)
    }

    private static func hexFromRGB(red: Double?, green: Double?, blue: Double?) -> String? {
        guard let red, let green, let blue else { return nil }
        let r = Int((max(0, min(1, red)) * 255).rounded())
        let g = Int((max(0, min(1, green)) * 255).rounded())
        let b = Int((max(0, min(1, blue)) * 255).rounded())
        return String(format: "%02X%02X%02X", r, g, b)
    }

    private static func readVideoInfo(inputURL: URL, ffprobePath: String) throws -> VideoInfo {
        let values = try inputURL.resourceValues(forKeys: [.fileSizeKey])
        let fileSizeBytes = Int64(values.fileSize ?? 0)

        let (_, stdout, stderr) = try runProcess(
            executable: ffprobePath,
            arguments: [
                "-v", "error",
                "-show_entries", "stream=codec_type,codec_name,width,height,bit_rate:stream_tags=language:format=duration,bit_rate",
                "-of", "json",
                inputURL.path
            ],
            timeoutSeconds: 30
        )

        let errorMessage = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if !errorMessage.isEmpty {
            throw CLIError.executionFailed(localization.format("cli.error.probe", inputURL.lastPathComponent, errorMessage))
        }

        let data = Data(stdout.utf8)
        let parsed = try JSONDecoder().decode(FFprobeResponse.self, from: data)
        let duration = Double(parsed.format?.duration ?? "") ?? 0
        let videoStream = parsed.streams.first(where: { $0.codecType == "video" })
        let audioCodecs = parsed.streams
            .filter { $0.codecType == "audio" }
            .map { formatAudioCodecEntry(codec: $0.codecName, language: $0.tags?.language, bitrateBitsPerSecond: parseBitrateBitsPerSecond($0.bitRate)) }
            .filter { !$0.isEmpty }
        let width = Int(videoStream?.width ?? 0)
        let height = Int(videoStream?.height ?? 0)
        let bitrateBitsPerSecond = max(
            parseBitrateBitsPerSecond(parsed.format?.bitRate),
            parseBitrateBitsPerSecond(videoStream?.bitRate)
        )

        return VideoInfo(
            duration: duration.isFinite && duration > 0 ? duration : 1,
            width: width,
            height: height,
            fileSizeBytes: fileSizeBytes,
            bitrateBitsPerSecond: bitrateBitsPerSecond,
            videoCodec: normalizedCodecName(videoStream?.codecName),
            audioCodecs: audioCodecs
        )
    }

    private static func parseBitrateBitsPerSecond(_ value: String?) -> Int64 {
        guard let value, let parsed = Int64(value), parsed > 0 else { return 0 }
        return parsed
    }

    private static func normalizedCodecName(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private static func normalizedLanguageCode(_ value: String?) -> String {
        guard let value else { return "" }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty, normalized != "und" else { return "" }
        return normalized
    }

    private static func formatCompactBitrate(_ bitrateBitsPerSecond: Int64) -> String {
        guard bitrateBitsPerSecond > 0 else { return "" }
        return localization.bitrate(bitrateBitsPerSecond)
    }

    private static func formatAudioCodecEntry(codec: String?, language: String?, bitrateBitsPerSecond: Int64) -> String {
        let normalizedCodec = normalizedCodecName(codec)
        let normalizedLanguage = normalizedLanguageCode(language)
        let normalizedBitrate = formatCompactBitrate(bitrateBitsPerSecond)
        guard !normalizedCodec.isEmpty else { return "" }
        let details = [normalizedLanguage, normalizedBitrate].filter { !$0.isEmpty }
        guard !details.isEmpty else { return normalizedCodec }
        return "\(normalizedCodec) (\(details.joined(separator: ", ")))"
    }

    private static func composeFinalImage(
        thumbnails: [ThumbnailFrame],
        outputURL: URL,
        options: ResolvedRenderOptions,
        inputURL: URL,
        info: VideoInfo
    ) throws {
        let horizontalPadding: CGFloat = 28
        let verticalPadding: CGFloat = 28

        let thumbnailSize = CGSize(width: CGFloat(options.thumbnailWidth), height: CGFloat(options.thumbnailHeight))
        let spacing = CGFloat(options.spacing)
        let gridWidth = CGFloat(options.columns) * thumbnailSize.width + CGFloat(max(options.columns - 1, 0)) * spacing
        let gridHeight = CGFloat(options.rows) * thumbnailSize.height + CGFloat(max(options.rows - 1, 0)) * spacing
        let audioCodecTexts = formatAudioCodecs(info.audioCodecs)
        let headerHeight = calculatedHeaderHeight(options: options, audioTrackCount: audioCodecTexts.count)

        let canvasSize = CGSize(
            width: horizontalPadding * 2 + gridWidth,
            height: verticalPadding * 2 + headerHeight + gridHeight
        )

        let bounds = CGRect(origin: .zero, size: canvasSize)
        let direction = ContactSheetDirection(isRightToLeft: localization.isRightToLeft)
        let paragraphStyle = direction.textStyle()
        let image = NSImage(size: canvasSize)
        image.lockFocus()
        color(fromHex: options.backgroundHex).setFill()
        NSBezierPath(rect: NSRect(origin: .zero, size: canvasSize)).fill()

        let metadataColor = color(fromHex: options.metadataTextHex)
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.fileNameFontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraphStyle
        ]
        let durationAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.durationFontSize, weight: .medium),
            .foregroundColor: metadataColor.withAlphaComponent(0.9),
            .paragraphStyle: paragraphStyle
        ]
        let fileSizeAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.fileSizeFontSize, weight: .medium),
            .foregroundColor: metadataColor.withAlphaComponent(0.9),
            .paragraphStyle: paragraphStyle
        ]
        let resolutionAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.resolutionFontSize, weight: .medium),
            .foregroundColor: metadataColor.withAlphaComponent(0.9),
            .paragraphStyle: paragraphStyle
        ]
        let bitrateAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.bitrateFontSize, weight: .medium),
            .foregroundColor: metadataColor.withAlphaComponent(0.9),
            .paragraphStyle: paragraphStyle
        ]
        let videoCodecAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.videoCodecFontSize, weight: .medium),
            .foregroundColor: metadataColor.withAlphaComponent(0.9),
            .paragraphStyle: paragraphStyle
        ]
        let audioCodecAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.audioCodecFontSize, weight: .medium),
            .foregroundColor: metadataColor.withAlphaComponent(0.9),
            .paragraphStyle: paragraphStyle
        ]

        let title = inputURL.lastPathComponent
        let durationText = timestampText(for: info.duration)
        let sizeText = localization.fileSize(info.fileSizeBytes)
        let resolutionText = info.width > 0 && info.height > 0
            ? "\(info.width) × \(info.height)"
            : localization.text("metadata.unknown_resolution")
        let bitrateText = localization.bitrate(info.bitrateBitsPerSecond)
        let videoCodecText = formatCodec(info.videoCodec)

        var currentY = canvasSize.height - verticalPadding
        if options.showFileName {
            let titleLineHeight = lineHeight(for: titleAttributes)
            title.draw(
                in: NSRect(x: horizontalPadding, y: currentY - titleLineHeight, width: canvasSize.width - horizontalPadding * 2, height: titleLineHeight),
                withAttributes: titleAttributes
            )
            currentY -= titleLineHeight + 6
        }

        let metadataParts = metadataLine(
            durationText: options.showDuration ? durationText : nil,
            sizeText: options.showFileSize ? sizeText : nil,
            durationAttributes: durationAttributes,
            fileSizeAttributes: fileSizeAttributes
        )
        if let metadataLine = metadataParts.line {
            metadataLine.draw(
                in: NSRect(x: horizontalPadding, y: currentY - metadataParts.lineHeight, width: canvasSize.width - horizontalPadding * 2, height: metadataParts.lineHeight)
            )
            currentY -= metadataParts.lineHeight + 4
        }

        let twoColumnLine = metadataColumns(
            leftText: options.showResolution ? localization.label(localization.text("metadata.label.resolution"), value: resolutionText) : nil,
            rightText: options.showBitrate ? localization.label(localization.text("metadata.label.bitrate"), value: bitrateText) : nil,
            leftAttributes: resolutionAttributes,
            rightAttributes: bitrateAttributes,
            availableWidth: gridWidth
        )
        if let leftLine = twoColumnLine.leftLine {
            direction.fittedText(leftLine, width: twoColumnLine.leftColumnWidth).draw(
                in: direction.position(NSRect(
                    x: horizontalPadding,
                    y: currentY - twoColumnLine.lineHeight,
                    width: twoColumnLine.leftColumnWidth,
                    height: twoColumnLine.lineHeight
                ), in: bounds)
            )
        }
        if let rightLine = twoColumnLine.rightLine {
            let trailingWidth = gridWidth - twoColumnLine.rightColumnXOffset
            direction.fittedText(rightLine, width: trailingWidth).draw(
                in: direction.position(NSRect(
                    x: horizontalPadding + twoColumnLine.rightColumnXOffset,
                    y: currentY - twoColumnLine.lineHeight,
                    width: trailingWidth,
                    height: twoColumnLine.lineHeight
                ), in: bounds)
            )
        }
        if twoColumnLine.hasContent {
            currentY -= twoColumnLine.lineHeight + 4
        }

        if options.showVideoCodec {
            let lineHeight = lineHeight(for: videoCodecAttributes)
            localization.label(localization.text("metadata.label.video"), value: videoCodecText).draw(
                in: NSRect(x: horizontalPadding, y: currentY - lineHeight, width: canvasSize.width - horizontalPadding * 2, height: lineHeight),
                withAttributes: videoCodecAttributes
            )
            currentY -= lineHeight + 4
        }

        if options.showAudioCodec {
            let lineHeight = lineHeight(for: audioCodecAttributes)
            for codec in audioCodecTexts {
                localization.label(localization.text("metadata.label.audio"), value: codec).draw(
                    in: NSRect(x: horizontalPadding, y: currentY - lineHeight, width: canvasSize.width - horizontalPadding * 2, height: lineHeight),
                    withAttributes: audioCodecAttributes
                )
                currentY -= lineHeight + 4
            }
        }

        for row in 0..<options.rows {
            for column in 0..<options.columns {
                let index = row * options.columns + column
                let x = horizontalPadding + CGFloat(column) * (thumbnailSize.width + spacing)
                let y = verticalPadding + CGFloat(options.rows - 1 - row) * (thumbnailSize.height + spacing)
                let frame = direction.position(NSRect(origin: CGPoint(x: x, y: y), size: thumbnailSize), in: bounds)

                let placeholder = NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10)
                NSColor.white.withAlphaComponent(0.08).setFill()
                placeholder.fill()

                guard index < thumbnails.count else { continue }
                drawThumbnail(
                    thumbnails[index],
                    in: frame,
                    timestampFontSize: options.timestampFontSize,
                    showTimestamp: options.showTimestamp,
                    direction: direction
                )
            }
        }

        image.unlockFocus()
        try write(image: image, to: outputURL, format: options.format)
    }

    private static func calculatedHeaderHeight(options: ResolvedRenderOptions, audioTrackCount: Int) -> CGFloat {
        let titleAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.fileNameFontSize, weight: .semibold)
        ]
        let durationAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.durationFontSize, weight: .medium)
        ]
        let fileSizeAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.fileSizeFontSize, weight: .medium)
        ]
        let resolutionAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.resolutionFontSize, weight: .medium)
        ]
        let bitrateAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.bitrateFontSize, weight: .medium)
        ]
        let videoCodecAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.videoCodecFontSize, weight: .medium)
        ]
        let audioCodecAttributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: options.audioCodecFontSize, weight: .medium)
        ]

        var height: CGFloat = 18
        if options.showFileName {
            height += lineHeight(for: titleAttributes) + 10
        }
        if options.showDuration || options.showFileSize {
            height += max(lineHeight(for: durationAttributes), lineHeight(for: fileSizeAttributes)) + 8
        }
        if options.showResolution || options.showBitrate {
            height += max(lineHeight(for: resolutionAttributes), lineHeight(for: bitrateAttributes)) + 6
        }
        if options.showVideoCodec {
            height += lineHeight(for: videoCodecAttributes) + 6
        }
        if options.showAudioCodec {
            height += CGFloat(audioTrackCount) * (lineHeight(for: audioCodecAttributes) + 6)
        }
        return max(height, 18)
    }

    private static func lineHeight(for attributes: [NSAttributedString.Key: Any]) -> CGFloat {
        ceil(("Ag" as NSString).size(withAttributes: attributes).height)
    }

    private static func drawThumbnail(_ thumbnail: ThumbnailFrame, in frame: NSRect, timestampFontSize: CGFloat, showTimestamp: Bool, direction: ContactSheetDirection) {
        let image = thumbnail.image
        let sourceSize = image.size
        guard sourceSize.width > 0, sourceSize.height > 0 else { return }

        let scale = max(frame.width / sourceSize.width, frame.height / sourceSize.height)
        let drawSize = CGSize(width: sourceSize.width * scale, height: sourceSize.height * scale)
        let drawOrigin = CGPoint(x: frame.midX - drawSize.width / 2, y: frame.midY - drawSize.height / 2)
        let drawRect = NSRect(origin: drawOrigin, size: drawSize)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current?.imageInterpolation = .high
        let clipPath = NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10)
        clipPath.addClip()
        image.draw(in: drawRect)
        if showTimestamp {
            drawTimestamp(timestampText(for: thumbnail.timestamp), in: frame, fontSize: timestampFontSize, direction: direction)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func metadataLine(
        durationText: String?,
        sizeText: String?,
        durationAttributes: [NSAttributedString.Key: Any],
        fileSizeAttributes: [NSAttributedString.Key: Any]
    ) -> (line: NSMutableAttributedString?, lineHeight: CGFloat) {
        let lineHeight = max(lineHeight(for: durationAttributes), lineHeight(for: fileSizeAttributes))
        let line = NSMutableAttributedString()

        if let durationText {
            line.append(NSAttributedString(string: durationText, attributes: durationAttributes))
        }
        if let durationText, !durationText.isEmpty, let sizeText, !sizeText.isEmpty {
            line.append(NSAttributedString(string: "  •  ", attributes: durationAttributes))
        }
        if let sizeText {
            line.append(NSAttributedString(string: sizeText, attributes: fileSizeAttributes))
        }

        return (line.length > 0 ? line : nil, lineHeight)
    }

    private static func metadataColumns(
        leftText: String?,
        rightText: String?,
        leftAttributes: [NSAttributedString.Key: Any],
        rightAttributes: [NSAttributedString.Key: Any],
        availableWidth: CGFloat
    ) -> (leftLine: NSAttributedString?, rightLine: NSAttributedString?, leftColumnWidth: CGFloat, rightColumnXOffset: CGFloat, lineHeight: CGFloat, hasContent: Bool) {
        let leftLine = leftText.map { NSAttributedString(string: $0, attributes: leftAttributes) }
        let rightLine = rightText.map { NSAttributedString(string: $0, attributes: rightAttributes) }
        let measuredWidth = leftLine.map { ceil($0.size().width) } ?? 0
        let trailingWidth = rightLine.map { ceil($0.size().width) } ?? 0
        let hasBothColumns = leftLine != nil && rightLine != nil
        let gap = min(150, availableWidth * 0.06)
        let leadingLimit = max(availableWidth * 0.5, availableWidth - trailingWidth - gap)
        let leftWidth = min(measuredWidth, hasBothColumns ? leadingLimit : availableWidth)
        let rightOffset = hasBothColumns ? leftWidth + gap : 0
        let lineHeight = max(lineHeight(for: leftAttributes), lineHeight(for: rightAttributes))
        return (leftLine, rightLine, leftWidth, rightOffset, lineHeight, leftLine != nil || rightLine != nil)
    }

    private static func formatCodec(_ codec: String) -> String {
        let trimmed = codec.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? localization.text("metadata.unknown_value") : trimmed
    }

    private static func formatAudioCodecs(_ codecs: [String]) -> [String] {
        let normalized = codecs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return normalized.isEmpty ? [localization.text("metadata.unknown_value")] : normalized
    }

    private static func drawTimestamp(_ text: String, in frame: NSRect, fontSize: CGFloat, direction: ContactSheetDirection) {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let textSize = text.size(withAttributes: attributes)
        let badgeRect = direction.position(NSRect(
            x: frame.maxX - textSize.width - 18,
            y: frame.minY + 10,
            width: textSize.width + 12,
            height: textSize.height + 6
        ), in: frame)

        NSColor.black.withAlphaComponent(0.6).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 7, yRadius: 7).fill()
        text.draw(
            in: NSRect(x: badgeRect.minX + 6, y: badgeRect.minY + 3, width: textSize.width, height: textSize.height),
            withAttributes: attributes
        )
    }

    private static func frameTimes(duration: Double, count: Int) -> [Double] {
        guard count > 0 else { return [] }
        if count == 1 { return [duration / 2] }
        let start = duration * 0.05
        let end = duration * 0.95
        let step = (end - start) / Double(count - 1)
        return (0..<count).map { start + Double($0) * step }
    }

    private static func timestampText(for seconds: Double) -> String {
        let totalSeconds = Int(seconds.rounded())
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    private static func color(fromHex hex: String) -> NSColor {
        var value: UInt64 = 0
        guard Scanner(string: hex).scanHexInt64(&value) else {
            return NSColor(calibratedRed: 0.12, green: 0.13, blue: 0.15, alpha: 1)
        }
        return NSColor(
            calibratedRed: CGFloat((value & 0xFF0000) >> 16) / 255,
            green: CGFloat((value & 0x00FF00) >> 8) / 255,
            blue: CGFloat(value & 0x0000FF) / 255,
            alpha: 1
        )
    }

    private static func write(image: NSImage, to url: URL, format: String) throws {
        guard let bitmapRep = srgbBitmapRepresentation(from: image) else {
            throw CLIError.executionFailed(localization.text("cli.error.encode"))
        }

        let data: Data?
        if format == "png" {
            data = bitmapRep.representation(
                using: .png,
                properties: [
                    .compressionFactor: 0.5,
                    .interlaced: false
                ]
            )
        } else {
            data = bitmapRep.representation(using: .jpeg, properties: [.compressionFactor: 0.92])
        }

        guard let outputData = data else {
            throw CLIError.executionFailed(localization.format("cli.error.image_format", format.uppercased()))
        }
        try outputData.write(to: url)
    }

    private static func srgbBitmapRepresentation(from image: NSImage) -> NSBitmapImageRep? {
        guard let sourceCGImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            guard let tiff = image.tiffRepresentation else { return nil }
            return NSBitmapImageRep(data: tiff)
        }
        let targetWidth = max(Int(image.size.width.rounded()), 1)
        let targetHeight = max(Int(image.size.height.rounded()), 1)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            guard let tiff = image.tiffRepresentation else { return nil }
            return NSBitmapImageRep(data: tiff)
        }
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            guard let tiff = image.tiffRepresentation else { return nil }
            return NSBitmapImageRep(data: tiff)
        }

        context.interpolationQuality = .high
        context.draw(
            sourceCGImage,
            in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)
        )

        guard let converted = context.makeImage() else {
            guard let tiff = image.tiffRepresentation else { return nil }
            return NSBitmapImageRep(data: tiff)
        }
        return NSBitmapImageRep(cgImage: converted)
    }

    private static func runProcess(
        executable: String,
        arguments: [String],
        timeoutSeconds: TimeInterval = 120
    ) throws -> (Int32, String, String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDirectory) }

        let stdoutURL = tempDirectory.appendingPathComponent("stdout.txt")
        let stderrURL = tempDirectory.appendingPathComponent("stderr.txt")
        FileManager.default.createFile(atPath: stdoutURL.path, contents: nil)
        FileManager.default.createFile(atPath: stderrURL.path, contents: nil)

        let stdoutHandle = try FileHandle(forWritingTo: stdoutURL)
        let stderrHandle = try FileHandle(forWritingTo: stderrURL)
        process.standardOutput = stdoutHandle
        process.standardError = stderrHandle

        try process.run()
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
        }
        if process.isRunning {
            process.terminate()
            throw CLIError.executionTimedOut(localization.format("cli.error.timeout", Int32(timeoutSeconds), URL(fileURLWithPath: executable).lastPathComponent))
        }
        try stdoutHandle.close()
        try stderrHandle.close()

        let stdoutData = (try? Data(contentsOf: stdoutURL)) ?? Data()
        let stderrData = (try? Data(contentsOf: stderrURL)) ?? Data()
        let stdout = String(data: stdoutData, encoding: .utf8) ?? ""
        let stderr = String(data: stderrData, encoding: .utf8) ?? ""

        let exitCode = process.terminationStatus
        if exitCode != 0 {
            let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw CLIError.executionFailed(
                message.isEmpty
                    ? localization.format("cli.error.command_failed", executable, exitCode)
                    : message
            )
        }

        return (exitCode, stdout, stderr)
    }

    private static func resolveToolPath(explicitEnvName: String, toolName: String) throws -> String {
        if let explicit = ProcessInfo.processInfo.environment[explicitEnvName], !explicit.isEmpty,
           FileManager.default.isExecutableFile(atPath: explicit) {
            return explicit
        }

        if let bundledToolPath = bundledToolPath(toolName: toolName),
           FileManager.default.isExecutableFile(atPath: bundledToolPath) {
            return bundledToolPath
        }

        let projectToolPath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".cache/ffmpeg-install", isDirectory: true)
            .appendingPathComponent(currentArchitectureFolderName, isDirectory: true)
            .appendingPathComponent("bin", isDirectory: true)
            .appendingPathComponent(toolName, isDirectory: false)
            .path

        if FileManager.default.isExecutableFile(atPath: projectToolPath) {
            return projectToolPath
        }

        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for component in path.split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(component)).appendingPathComponent(toolName).path
            if FileManager.default.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }

        throw CLIError.toolNotFound(localization.format("cli.error.tool_missing", toolName))
    }

    private static func bundledToolPath(toolName: String) -> String? {
        let executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let macOSDirectory = executableURL.deletingLastPathComponent()
        let contentsDirectory = macOSDirectory.deletingLastPathComponent()
        return contentsDirectory
            .appendingPathComponent("Resources", isDirectory: true)
            .appendingPathComponent("Tools", isDirectory: true)
            .appendingPathComponent(currentArchitectureFolderName, isDirectory: true)
            .appendingPathComponent(toolName, isDirectory: false)
            .path
    }

    private static var currentArchitectureFolderName: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    private static func printHelp() {
        let options: [(String, String)] = [
            ("--h, -h, --help", "cli.help.help"),
            ("--input <file>", "cli.help.input"),
            ("--output-dir <directory>", "cli.help.output"),
            ("--columns <int>", "settings.columns_label"),
            ("--rows <int>", "settings.rows_label"),
            ("--format <jpg|png>", "settings.export_format"),
            ("--width <px>", "settings.thumbnail_width"),
            ("--height <px>", "settings.thumbnail_height"),
            ("--spacing <px>", "settings.spacing_label"),
            ("--background <RRGGBB>", "settings.background"),
            ("--metadata-color <RRGGBB>", "settings.metadata_text_color"),
            ("--show-title <bool>", "settings.show_file_name"),
            ("--show-duration <bool>", "settings.show_duration"),
            ("--show-file-size <bool>", "settings.show_file_size"),
            ("--show-resolution <bool>", "settings.show_resolution"),
            ("--show-timestamp <bool>", "settings.show_timestamp"),
            ("--show-bitrate <bool>", "settings.show_bitrate"),
            ("--show-video-codec <bool>", "settings.show_video_codec"),
            ("--show-audio-codec <bool>", "settings.show_audio_codec")
        ]
        let fontFields: [(String, String)] = [
            ("--file-name-font-size <n>", "settings.file_name_font_size"),
            ("--duration-font-size <n>", "settings.duration_font_size"),
            ("--file-size-font-size <n>", "settings.file_size_font_size"),
            ("--resolution-font-size <n>", "settings.resolution_font_size"),
            ("--timestamp-font-size <n>", "settings.timestamp_font_size"),
            ("--bitrate-font-size <n>", "settings.bitrate_font_size"),
            ("--video-codec-font-size <n>", "settings.video_codec_font_size"),
            ("--audio-codec-font-size <n>", "settings.audio_codec_font_size")
        ]

        print("Thumbnail Grid Studio CLI \(cliVersion)\n")
        print(localization.text("cli.help.usage"))
        print("  thumbnail-grid-studio-cli --input <video> [--input <video> ...] --output-dir <directory>")
        print("  thumbnail-grid-studio-cli <video1> <video2> ... --output-dir <directory>\n")
        print(localization.text("cli.help.options"))
        printHelpOptions(options)
        print("\n" + localization.text("settings.font_sizes"))
        printHelpOptions(fontFields)
        print("\n" + localization.text("cli.help.defaults"))
    }

    private static func printHelpOptions(_ options: [(String, String)]) {
        for (option, key) in options {
            print("  \(option.padding(toLength: 30, withPad: " ", startingAt: 0)) \(localization.text(key))")
        }
    }
}

private struct FFprobeResponse: Decodable {
    struct Stream: Decodable {
        let codecType: String?
        let codecName: String?
        let width: Double?
        let height: Double?
        let bitRate: String?
        let tags: Tags?

        struct Tags: Decodable {
            let language: String?
        }

        enum CodingKeys: String, CodingKey {
            case codecType = "codec_type"
            case codecName = "codec_name"
            case width
            case height
            case bitRate = "bit_rate"
            case tags
        }
    }

    struct Format: Decodable {
        let duration: String?
        let bitRate: String?

        enum CodingKeys: String, CodingKey {
            case duration
            case bitRate = "bit_rate"
        }
    }

    let streams: [Stream]
    let format: Format?
}

do {
    try MainActor.assumeIsolated {
        try CLIRunner.run()
    }
} catch {
    fputs(localization.label(localization.text("error.title"), value: error.localizedDescription) + "\n", stderr)
    fputs(localization.text("cli.help_hint") + "\n", stderr)
    exit(1)
}
