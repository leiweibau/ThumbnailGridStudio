import SwiftUI
import ThumbnailGridStudioLocalization

@MainActor
final class ManualEditorPreviews: ObservableObject {
    enum Preview {
        case ready(ThumbnailFrame)
        case failed
    }

    @Published private(set) var images: [TimeInterval: Preview] = [:]

    func retain(_ times: [TimeInterval?]) {
        let active = Set(times.compactMap { $0 })
        images = images.filter { active.contains($0.key) }
    }

    func loadMissing(url: URL, times: [TimeInterval?]) async {
        retain(times)
        var seen = Set<TimeInterval>()
        let missing = times.compactMap { $0 }.filter { images[$0] == nil && seen.insert($0).inserted }
        await withTaskGroup(of: Void.self) { group in
            for (index, time) in missing.enumerated() {
                if index >= 2 { await group.next() }
                guard !Task.isCancelled else { break }
                group.addTask { await self.load(url: url, time: time) }
            }
        }
    }

    private func load(url: URL, time: TimeInterval) async {
        do {
            let result = try await VideoProcessingService.generateThumbnails(
                for: url, timestamps: [time], maxSize: CGSize(width: 320, height: 320)
            )
            try Task.checkCancellation()
            images[time] = result.first.map(Preview.ready) ?? .failed
        } catch {
            guard !Task.isCancelled else { return }
            images[time] = .failed
        }
    }

    func orderedFrames(for draft: ManualGrid) -> [ThumbnailFrame] {
        var frames: [ThumbnailFrame] = []
        for time in draft.timestamps {
            guard let time, case let .ready(frame)? = images[time] else { return [] }
            frames.append(frame)
        }
        return frames
    }
}

func manualEditorTime(_ time: TimeInterval, precise: Bool = false) -> String {
    let ticks = time.isFinite ? Int((max(0, time) * (precise ? 1000 : 1)).rounded()) : 0
    let seconds = precise ? ticks / 1000 : ticks
    let hours = seconds / 3600
    let prefix = hours > 0 ? "\(hours):" : ""
    let clock = String(format: "%02d:%02d", seconds / 60 % 60, seconds % 60)
    return prefix + clock + (precise ? String(format: ".%03d", ticks % 1000) : "")
}

struct ManualEditorSheet: View {
    let item: VideoItem
    let settings: AppSettings
    let draft: ManualGrid
    let selection: Int?
    @ObservedObject var previews: ManualEditorPreviews
    let select: (Int) -> Void
    let clear: (Int) -> Void

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 24)
            let size = settings.resolvedThumbnailSize(for: item.resolution)
            let spacing = settings.resolvedThumbnailSpacing
            let scale = width / (CGFloat(draft.columns) * (size.width + spacing) - spacing)
            let gap = min(16, max(2, spacing * scale))
            let cellWidth = max(1, (width - CGFloat(draft.columns - 1) * gap) / CGFloat(draft.columns))
            let height = max(24, min(geometry.size.height, cellWidth * size.height / size.width))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        metadata(scale: scale)
                        LazyVGrid(
                            columns: Array(repeating: GridItem(.fixed(cellWidth), spacing: gap), count: draft.columns),
                            spacing: gap
                        ) {
                            ForEach(draft.timestamps.indices, id: \.self) { index in
                                cell(index, width: cellWidth, height: height, scale: scale)
                                    .id(index)
                            }
                        }
                    }
                    .padding(12)
                }
                .onChange(of: selection) { index in
                    if let index { proxy.scrollTo(index) }
                }
            }
        }
        .background(settings.backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: draft.timestamps) {
            await previews.loadMissing(url: item.url, times: draft.timestamps)
        }
    }

    private func cell(_ index: Int, width: CGFloat, height: CGFloat, scale: CGFloat) -> some View {
        let time = draft.timestamps[index]
        let stamp = time.map { manualEditorTime($0, precise: true) } ?? AppStrings.manualEmpty
        let label = "\(AppStrings.manualPosition) \(index + 1), \(stamp)"
        let shape = RoundedRectangle(cornerRadius: 4)
        return Button {
            select(index)
        } label: {
            ZStack {
                Color.black.opacity(0.82)
                if let time {
                    switch previews.images[time] {
                    case .ready(let frame):
                        Image(nsImage: frame.image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: width, height: height)
                    case .failed:
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(.yellow)
                            .help(AppStrings.manualPreviewFailed)
                    case nil:
                        ProgressView().controlSize(.small)
                    }
                } else {
                    Text("\(index + 1)").font(.caption).foregroundStyle(.white.opacity(0.8))
                }
            }
            .frame(width: width, height: height)
            .overlay(alignment: .bottomTrailing) {
                if settings.showTimestamp, let time {
                    Text(manualEditorTime(time))
                        .font(.system(size: min(18, max(8, settings.resolvedTimestampFontSize * scale)), weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 3))
                        .padding(2)
                }
            }
            .clipShape(shape)
            .overlay {
                if selection == index {
                    shape.strokeBorder(.white, lineWidth: 4)
                    shape.strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
        .contextMenu {
            if time != nil { Button(AppStrings.manualDelete) { clear(index) } }
        }
    }

    private var titleColor: Color {
        let brightness = settings.backgroundRed * 0.299 + settings.backgroundGreen * 0.587
            + settings.backgroundBlue * 0.114
        return brightness > 0.62 ? .black : .white
    }

    private var resolution: String {
        let width = Int(item.resolution.width.rounded())
        let height = Int(item.resolution.height.rounded())
        return width > 0 && height > 0 ? "\(width) \u{00D7} \(height)" : AppStrings.unknownResolution
    }

    private func metadata(scale: CGFloat) -> some View {
        let audio = item.audioCodecs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let video = item.videoCodec.trimmingCharacters(in: .whitespacesAndNewlines)

        func line(_ label: String, _ value: String, _ size: CGFloat) -> some View {
            Text(Localization.app.label(label, value: value))
                .font(.system(size: min(24, max(9, size * scale)), weight: .medium))
                .frame(maxWidth: .infinity, alignment: .leading)
        }

        return VStack(alignment: .leading, spacing: 2) {
            if settings.showFileName {
                Text(item.fileName)
                    .font(.system(size: min(28, max(11, settings.resolvedFileNameFontSize * scale)), weight: .semibold))
                    .foregroundStyle(titleColor)
                    .truncationMode(.middle)
            }
            HStack {
                if settings.showDuration {
                    line(AppStrings.metadataLabelDuration, manualEditorTime(item.duration), settings.resolvedDurationFontSize)
                }
                if settings.showFileSize {
                    line(AppStrings.metadataLabelSize, ByteCountFormatter.string(fromByteCount: item.fileSize, countStyle: .file), settings.resolvedFileSizeFontSize)
                }
            }
            HStack {
                if settings.showResolution {
                    line(AppStrings.metadataLabelResolution, resolution, settings.resolvedResolutionFontSize)
                }
                if settings.showBitrate {
                    line(AppStrings.metadataLabelBitrate, AppStrings.bitrate(item.bitrateBitsPerSecond), settings.resolvedBitrateFontSize)
                }
            }
            if settings.showVideoCodec {
                line(AppStrings.metadataLabelVideo, video.isEmpty ? AppStrings.metadataUnknownValue : video, settings.resolvedVideoCodecFontSize)
            }
            if settings.showAudioCodec {
                let codecs = audio.isEmpty ? [AppStrings.metadataUnknownValue] : audio
                ForEach(codecs.indices, id: \.self) { index in
                    line(AppStrings.metadataLabelAudio, codecs[index], settings.resolvedAudioCodecFontSize)
                }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .foregroundStyle(settings.metadataTextColor.opacity(0.82))
        .padding(.bottom, 8)
    }
}
