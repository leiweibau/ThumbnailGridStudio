import AppKit
import ImageIO
import MediaSupport
import ThumbnailGridStudioLocalization
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WebKit

@MainActor
final class AppViewModel: ObservableObject {
    private static let maxConcurrentImports = 4
    private static let supportedVideoExtensions = [
        "mp4", "mov", "m4v", "avi", "mkv", "webm"
    ]

    @Published var videos: [VideoItem] = []
    @Published var selectedVideoID: UUID?
    @Published var isExporting = false
    @Published var isRendering = false
    @Published var isImporting = false
    private var activeImports = 0
    private var importingURLs = Set<URL>()
    @Published var importCompletedCount = 0
    @Published var importTotalCount = 0
    @Published var isShowingSettings = false
    @Published var isCheckingForUpdates = false
    @Published var lastError: String?

    let settings: AppSettings

    init(settings: AppSettings = AppSettings()) {
        self.settings = settings
    }

    private var cachedPlaceholderPreviewKey: String?
    private var cachedPlaceholderPreviewImage: NSImage?
    private var previewOrder: [UUID] = []
    private var exportTask: Task<Void, Never>?
    private var updateWindowController: UpdateWindowController?
    @Published private var manualEditor: ManualWindowController?

    var isEditing: Bool { manualEditor != nil }

    func editThumbnails(for item: VideoItem) {
        guard !isRendering, !isEditing else { return }
        selectedVideoID = item.id
        let editor = ManualWindowController(
            item: item,
            settings: settings,
            onChange: { [weak self] grid, frames in
                self?.setManualGrid(grid, for: item, previews: frames)
            },
            onClose: { [weak self] in self?.manualEditor = nil }
        )
        manualEditor = editor
        editor.showWindow(nil)
    }

    func setManualGrid(_ grid: ManualGrid?, for item: VideoItem, previews: [ThumbnailFrame]) {
        guard !isRendering, grid?.isComplete != false else { return }
        selectedVideoID = item.id
        if item.manualGrid == grid, item.previewImage != nil { return }
        item.manualGrid = grid
        item.pendingPreviews = previews
        item.invalidatePreview()
    }

    private let fileSizeFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    let supportedDropTypeIdentifiers: [String] = {
        var identifiers = [
            UTType.fileURL.identifier,
            UTType.movie.identifier,
            UTType.mpeg4Movie.identifier,
            UTType.quickTimeMovie.identifier
        ]

        identifiers.append(
            contentsOf: supportedVideoExtensions.compactMap { UTType(filenameExtension: $0)?.identifier }
        )

        return Array(Set(identifiers))
    }()

    var selectedVideo: VideoItem? {
        videos.first(where: { $0.id == selectedVideoID }) ?? videos.first
    }

    var importProgress: Double {
        guard importTotalCount > 0 else { return 0 }
        return Double(importCompletedCount) / Double(importTotalCount)
    }

    func chooseVideos() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.canChooseFiles = true

        guard panel.runModal() == .OK else { return }
        Task {
            await addVideos(from: panel.urls)
        }
    }

    func removeSelected() {
        guard !isEditing, !isRendering, let selectedVideoID,
              let selectedIndex = videos.firstIndex(where: { $0.id == selectedVideoID }) else { return }

        previewOrder.removeAll { $0 == selectedVideoID }
        videos.remove(at: selectedIndex)

        if videos.indices.contains(selectedIndex) {
            self.selectedVideoID = videos[selectedIndex].id
        } else {
            self.selectedVideoID = videos.last?.id
        }
    }

    func clearAll() {
        guard !isEditing, !isRendering, !isImporting else { return }
        videos.removeAll()
        previewOrder.removeAll()
        selectedVideoID = nil
    }

    func addVideos(from urls: [URL]) async {
        guard !isRendering else { return }
        activeImports += 1
        isImporting = true
        defer {
            activeImports -= 1
            if activeImports == 0 {
                isImporting = false
                importCompletedCount = 0
                importTotalCount = 0
            }
        }

        let candidateURLs = await Self.resolvedCandidateInputURLs(from: urls)
        let existingURLs = Set(videos.map(\.url))
        let newURLs = candidateURLs.filter { !existingURLs.contains($0) && importingURLs.insert($0).inserted }
        guard !newURLs.isEmpty else { return }
        defer { importingURLs.subtract(newURLs) }
        importTotalCount += newURLs.count

        let importJobs = newURLs.enumerated().map {
            ImportJobInput(index: $0.offset, url: $0.element)
        }
        let loadedItems = await RollingTaskPool.map(
            importJobs,
            maxConcurrent: Self.maxConcurrentImports,
            onComplete: { _ in
                await MainActor.run {
                    self.importCompletedCount += 1
                }
            },
            operation: { job in
                do {
                    return ImportJobResult(
                        index: job.index,
                        result: .success(try await VideoProcessingService.loadMetadata(for: job.url))
                    )
                } catch {
                    return ImportJobResult(index: job.index, result: .failure(error.localizedDescription))
                }
            }
        )

        var failedURLs: [URL] = []
        var imported: [VideoItem] = []

        for loadedItem in loadedItems {
            let index = loadedItem.index
            let result = loadedItem.result
            switch result {
            case .success(let metadata):
                let item = VideoItem(
                    url: newURLs[index],
                    duration: metadata.duration,
                    fileSize: metadata.fileSize,
                    resolution: metadata.resolution,
                    bitrateBitsPerSecond: metadata.bitrateBitsPerSecond,
                    videoCodec: metadata.videoCodec,
                    audioCodecs: metadata.audioCodecs
                )
                imported.append(item)
            case .failure:
                failedURLs.append(newURLs[index])
            }
        }

        videos.append(contentsOf: imported)
        if selectedVideoID == nil { selectedVideoID = imported.first?.id }
        if !failedURLs.isEmpty {
            lastError = unsupportedImportMessage(for: failedURLs)
        }
    }

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !isRendering else { return false }
        let matchingProviders = providers.filter { provider in
            supportedDropTypeIdentifiers.contains { provider.hasItemConformingToTypeIdentifier($0) }
        }

        guard !matchingProviders.isEmpty else {
            return false
        }

        Task {
            let droppedURLs = await loadDroppedURLs(from: matchingProviders)
            guard !droppedURLs.isEmpty else { return }
            await addVideos(from: droppedURLs)
        }

        return true
    }

    func startRendering() async {
        guard !videos.isEmpty, !isEditing, !isRendering, !isImporting else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = AppStrings.startPrompt

        guard panel.runModal() == .OK, let directory = panel.url else { return }
        await renderAndExportAll(to: directory)
    }

    func cancelExport() {
        exportTask?.cancel()
    }

    func checkForUpdates() async {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        defer { isCheckingForUpdates = false }

        do {
            let release = try await UpdateService.fetchLatestRelease()
            let localVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"

            if UpdateService.isRemoteVersionNewer(remoteTag: release.tagName, localVersion: localVersion) {
                showUpdateAvailableDialog(release: release, localVersion: localVersion)
            } else {
                showUpToDateDialog(localVersion: localVersion)
            }
        } catch {
            showUpdateErrorDialog(error: error)
        }
    }

    func invalidatePreviews() {
        previewOrder.removeAll()
        cachedPlaceholderPreviewKey = nil
        cachedPlaceholderPreviewImage = nil

        for item in videos {
            item.invalidatePreview()
        }
    }

    func formattedDuration(for item: VideoItem) -> String {
        Self.formatDuration(item.duration)
    }

    func formattedSize(for item: VideoItem) -> String {
        fileSizeFormatter.string(fromByteCount: item.fileSize)
    }

    func formattedResolution(for item: VideoItem) -> String {
        let width = Int(item.resolution.width.rounded())
        let height = Int(item.resolution.height.rounded())
        guard width > 0, height > 0 else { return AppStrings.unknownResolution }
        return "\(width) × \(height)"
    }

    func formattedBitrate(for item: VideoItem) -> String {
        Self.formatBitrate(item.bitrateBitsPerSecond)
    }

    func formattedVideoCodec(for item: VideoItem) -> String {
        Self.formatCodec(item.videoCodec)
    }

    func formattedAudioCodecs(for item: VideoItem) -> [String] {
        Self.formatAudioCodecs(item.audioCodecs)
    }

    func backgroundColorBinding() -> Binding<Color> {
        Binding(
            get: { self.settings.backgroundColor },
            set: { newValue in
                self.settings.updateBackgroundColor(NSColor(newValue))
            }
        )
    }

    func metadataTextColorBinding() -> Binding<Color> {
        Binding(
            get: { self.settings.metadataTextColor },
            set: { newValue in
                self.settings.updateMetadataTextColor(NSColor(newValue))
            }
        )
    }

    func previewImage(for item: VideoItem?) -> NSImage {
        if let item, let image = item.previewImage {
            return image
        }

        let cacheKey = placeholderPreviewCacheKey(for: item)
        if cacheKey == cachedPlaceholderPreviewKey, let cachedPlaceholderPreviewImage {
            return cachedPlaceholderPreviewImage
        }

        let image = ContactSheetRenderer.renderPlaceholder(
            title: AppStrings.previewTitle,
            durationText: "00:00",
            resolutionText: "0 x 0",
            fileSizeText: "0 B",
            bitrateText: AppStrings.metadataUnknownValue,
            videoCodecText: AppStrings.metadataUnknownValue,
            audioCodecTexts: [AppStrings.metadataUnknownValue],
            options: renderOptions(for: item)
        )
        cachedPlaceholderPreviewKey = cacheKey
        cachedPlaceholderPreviewImage = image
        return image
    }

    // At most twelve 1600px images. Evicted exports can be reloaded without decoding the movie.
    private func cachePreview(_ image: NSImage, for item: VideoItem) {
        item.previewImage = image
        previewOrder.removeAll { $0 == item.id }
        previewOrder.append(item.id)
        if previewOrder.count > 12,
           let index = previewOrder.firstIndex(where: { $0 != selectedVideoID }) {
            let expired = previewOrder.remove(at: index)
            videos.first { $0.id == expired }?.previewImage = nil
        }
    }

    nonisolated private static func readPreview(_ url: URL) async -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(SheetCanvas.previewLimit)
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    func prepareManualPreview(for item: VideoItem) async {
        guard item.previewImage == nil, !isRendering else { return }
        let revision = item.previewRevision
        if case .exported(let url) = item.status, let image = await Self.readPreview(url) {
            guard !Task.isCancelled, !isRendering, item.previewRevision == revision else { return }
            cachePreview(image, for: item)
            return
        }
        guard let grid = item.manualGrid else { return }
        let configuration = RenderConfiguration(settings: settings)
        let input = RenderJobInput(item)
        let cached = item.pendingPreviews
        item.pendingPreviews = []
        do {
            let image = try await Self.manualPreview(
                input: input, configuration: configuration, grid: grid, cached: cached
            )
            guard !Task.isCancelled, !isRendering, item.previewRevision == revision else { return }
            cachePreview(image, for: item)
        } catch {
            guard !Task.isCancelled, !isRendering, item.previewRevision == revision else { return }
            item.status = .failed(AppStrings.manualPreviewFailed)
        }
    }

    nonisolated private static func manualPreview(
        input: RenderJobInput, configuration: RenderConfiguration, grid: ManualGrid, cached: [ThumbnailFrame]
    ) async throws -> NSImage {
        let times = grid.timestamps.compactMap { $0 }
        let frames: [ThumbnailFrame]
        if cached.map(\.timestamp) == times {
            frames = cached
        } else {
            frames = try await VideoProcessingService.generateThumbnails(
                for: input.url, timestamps: times, maxSize: CGSize(width: 320, height: 320)
            )
        }
        try Task.checkCancellation()
        return try ContactSheetRenderer.render(
            title: input.fileName,
            durationText: formatDuration(input.duration),
            resolutionText: formatResolution(input.resolution),
            fileSizeText: formatFileSize(input.fileSize),
            bitrateText: formatBitrate(input.bitrateBitsPerSecond),
            videoCodecText: formatCodec(input.videoCodec),
            audioCodecTexts: formatAudioCodecs(input.audioCodecs),
            thumbnails: frames,
            options: configuration.renderOptions(for: input.resolution, grid: grid),
            previewLimit: SheetCanvas.previewLimit
        )
    }

    func renderAndExportAll(to directory: URL) async {
        guard !isEditing, !isRendering, !isImporting else { return }
        isRendering = true
        isExporting = true
        defer {
            isRendering = false
            isExporting = false
            for item in videos where item.status == .generating { item.status = .idle }
        }

        let configuration = RenderConfiguration(settings: settings)
        var targets = ExportTargets()
        var inputs: [RenderJobInput] = []
        let revisions = Dictionary(uniqueKeysWithValues: videos.map { ($0.id, $0.previewRevision) })

        for item in videos {
            let sheet = Self.outputFileName(fileName: item.fileName, exportFormat: configuration.exportFormat)
            let folder = configuration.exportSeparateThumbnails ? item.url.deletingPathExtension().lastPathComponent : nil
            guard targets.reserve(sheet: sheet, folder: folder) else {
                item.status = .failed(AppStrings.exportAlreadyExists(sheet))
                continue
            }
            inputs.append(RenderJobInput(item))
            item.pendingPreviews = []
            item.status = .generating
        }

        let task = Task { await runExports(inputs, directory: directory, configuration: configuration, revisions: revisions) }
        exportTask = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        exportTask = nil
    }

    private func runExports(
        _ inputs: [RenderJobInput], directory: URL, configuration: RenderConfiguration, revisions: [UUID: Int]
    ) async {
        let items = Dictionary(uniqueKeysWithValues: videos.map { ($0.id, $0) })
        let largestArea = inputs.map { input -> CGFloat in
            let size = configuration.resolvedThumbnailSize(for: input.resolution)
            let count = input.manualGrid?.timestamps.count ?? configuration.columns * configuration.rows
            return size.width * size.height * CGFloat(count)
        }.max() ?? 0
        // Avoid multiple large canvases, frame arrays and encoders competing for memory.
        let limit = largestArea > 12_000_000 ? 1 : (largestArea > 4_000_000 ? 2 : 8)
        await RollingTaskPool.forEach(
            inputs,
            maxConcurrent: min(limit, settings.renderConcurrency),
            onComplete: { result in
                await MainActor.run {
                    guard let item = items[result.id] else { return }

                    switch result.outcome {
                    case .success(let image, let metadata, let targetURL):
                        item.duration = metadata.duration
                        item.resolution = metadata.resolution
                        item.bitrateBitsPerSecond = metadata.bitrateBitsPerSecond
                        item.videoCodec = metadata.videoCodec
                        item.audioCodecs = metadata.audioCodecs
                        if revisions[item.id] == item.previewRevision {
                            self.cachePreview(image, for: item)
                        }
                        item.status = .exported(targetURL)
                    case .failure(let message):
                        item.status = .failed(message)
                    case .cancelled:
                        item.status = .idle
                    }
                }
            },
            operation: { input in
                await Self.processRenderJob(input: input, directory: directory, configuration: configuration)
            }
        )
    }

    private func placeholderPreviewCacheKey(for item: VideoItem?) -> String {
        let size = settings.resolvedThumbnailSize(for: item?.resolution ?? .zero)
        return "\(size.width)x\(size.height)#\(settings.renderKey)#\(appearanceCacheKey)"
    }

    private var appearanceCacheKey: String {
        guard let bestMatch = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) else {
            return "light"
        }
        return bestMatch == .darkAqua ? "dark" : "light"
    }

    private func showUpdateAvailableDialog(release: ReleaseInfo, localVersion: String) {
        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let notesText = notes.isEmpty ? AppStrings.updateNoReleaseNotes : notes
        let messageText = AppStrings.updateAvailableMessage(
            localVersion,
            release.tagName
        )
        presentUpdateAvailableWindow(message: messageText, notes: notesText, releaseURL: release.url)
    }

    private func makeReleaseNotesWebView(text: String) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.setValue(false, forKey: "drawsBackground")
        webView.loadHTMLString(releaseNotesHTML(markdown: text), baseURL: nil)
        return webView
    }

    private func presentUpdateAvailableWindow(message: String, notes: String, releaseURL: URL) {
        updateWindowController?.close()

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = AppStrings.updateAvailableTitle
        window.isReleasedWhenClosed = false
        window.center()

        let contentView = NSView()
        contentView.translatesAutoresizingMaskIntoConstraints = false
        window.contentView = contentView

        let iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown

        let titleLabel = NSTextField(labelWithString: AppStrings.updateAvailableTitle)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 17, weight: .semibold)
        titleLabel.alignment = .center

        let messageLabel = NSTextField(wrappingLabelWithString: message)
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.lineBreakMode = .byWordWrapping
        messageLabel.alignment = .center

        let notesWebView = makeReleaseNotesWebView(text: notes)

        let openButton = NSButton(title: AppStrings.updateOpenReleasePage, target: nil, action: nil)
        openButton.translatesAutoresizingMaskIntoConstraints = false
        openButton.bezelStyle = .rounded
        openButton.keyEquivalent = "\r"

        let laterButton = NSButton(title: AppStrings.updateLater, target: nil, action: nil)
        laterButton.translatesAutoresizingMaskIntoConstraints = false
        laterButton.bezelStyle = .rounded
        laterButton.keyEquivalent = "\u{1b}"

        contentView.addSubview(iconView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(messageLabel)
        contentView.addSubview(notesWebView)
        contentView.addSubview(openButton)
        contentView.addSubview(laterButton)

        let controller = UpdateWindowController(window: window, releaseURL: releaseURL)
        controller.onClose = { [weak self] in
            self?.updateWindowController = nil
        }
        updateWindowController = controller

        openButton.target = controller
        openButton.action = #selector(UpdateWindowController.openRelease)
        laterButton.target = controller
        laterButton.action = #selector(UpdateWindowController.later)
        window.standardWindowButton(.closeButton)?.target = controller
        window.standardWindowButton(.closeButton)?.action = #selector(UpdateWindowController.later)

        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            iconView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 16),
            iconView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 56),
            iconView.heightAnchor.constraint(equalToConstant: 56),

            messageLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 10),
            messageLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            messageLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            messageLabel.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 16),
            messageLabel.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -16),

            notesWebView.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 28),
            notesWebView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            notesWebView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            notesWebView.heightAnchor.constraint(equalToConstant: 220),

            laterButton.topAnchor.constraint(equalTo: notesWebView.bottomAnchor, constant: 12),
            laterButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            laterButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -16),

            openButton.centerYAnchor.constraint(equalTo: laterButton.centerYAnchor),
            openButton.trailingAnchor.constraint(equalTo: laterButton.leadingAnchor, constant: -8)
        ])

        window.initialFirstResponder = notesWebView
        window.delegate = controller
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func releaseNotesHTML(markdown: String) -> String {
        let body = markdownToHTML(markdown)
        return """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1">
          <style>
            :root { color-scheme: light dark; }
            body {
              margin: 0;
              padding: 12px;
              font: 13px -apple-system, BlinkMacSystemFont, "Segoe UI", Helvetica, Arial, sans-serif;
              line-height: 1.5;
              color: #24292f;
              background: transparent;
            }
            @media (prefers-color-scheme: dark) {
              body { color: #c9d1d9; }
              code, pre { background: #161b22; border-color: #30363d; }
              a { color: #58a6ff; }
              blockquote { color: #8b949e; border-left-color: #30363d; }
            }
            h1, h2, h3, h4, h5, h6 { margin: 0.8em 0 0.4em; line-height: 1.25; }
            p, ul, ol, pre, blockquote { margin: 0.5em 0; }
            ul, ol { padding-left: 1.5em; }
            code {
              padding: 0.1em 0.3em;
              border-radius: 6px;
              background: rgba(175,184,193,0.2);
              border: 1px solid rgba(175,184,193,0.3);
              font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
              font-size: 0.9em;
            }
            pre {
              padding: 10px;
              border-radius: 8px;
              overflow-x: auto;
              background: rgba(175,184,193,0.2);
              border: 1px solid rgba(175,184,193,0.3);
            }
            pre code { border: none; background: transparent; padding: 0; }
            blockquote {
              margin-left: 0;
              padding-left: 12px;
              border-left: 3px solid rgba(175,184,193,0.5);
              color: #57606a;
            }
            a { color: #0969da; text-decoration: none; }
            a:hover { text-decoration: underline; }
          </style>
        </head>
        <body>\(body)</body>
        </html>
        """
    }

    private func markdownToHTML(_ markdown: String) -> String {
        var html: [String] = []
        var inUL = false
        var inOL = false
        var inCode = false

        func closeLists() {
            if inUL { html.append("</ul>"); inUL = false }
            if inOL { html.append("</ol>"); inOL = false }
        }

        for raw in markdown.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.hasPrefix("```") {
                closeLists()
                if inCode {
                    html.append("</code></pre>")
                    inCode = false
                } else {
                    html.append("<pre><code>")
                    inCode = true
                }
                continue
            }

            if inCode {
                html.append(escapeHTML(line) + "\n")
                continue
            }

            if trimmed.isEmpty {
                closeLists()
                continue
            }

            if let h = headingHTML(for: trimmed) {
                closeLists()
                html.append(h)
                continue
            }

            if let li = listItemHTML(for: trimmed, marker: "- ") ?? listItemHTML(for: trimmed, marker: "* ") {
                if inOL { html.append("</ol>"); inOL = false }
                if !inUL { html.append("<ul>"); inUL = true }
                html.append("<li>\(li)</li>")
                continue
            }

            if let li = orderedListItemHTML(for: trimmed) {
                if inUL { html.append("</ul>"); inUL = false }
                if !inOL { html.append("<ol>"); inOL = true }
                html.append("<li>\(li)</li>")
                continue
            }

            if trimmed.hasPrefix("> ") {
                closeLists()
                let content = String(trimmed.dropFirst(2))
                html.append("<blockquote>\(inlineMarkdownToHTML(content))</blockquote>")
                continue
            }

            closeLists()
            html.append("<p>\(inlineMarkdownToHTML(trimmed))</p>")
        }

        closeLists()
        if inCode { html.append("</code></pre>") }
        return html.joined()
    }

    private func headingHTML(for trimmedLine: String) -> String? {
        let levels = [6, 5, 4, 3, 2, 1]
        for level in levels {
            let prefix = String(repeating: "#", count: level) + " "
            if trimmedLine.hasPrefix(prefix) {
                let content = String(trimmedLine.dropFirst(prefix.count))
                return "<h\(level)>\(inlineMarkdownToHTML(content))</h\(level)>"
            }
        }
        return nil
    }

    private func listItemHTML(for trimmedLine: String, marker: String) -> String? {
        guard trimmedLine.hasPrefix(marker) else { return nil }
        return inlineMarkdownToHTML(String(trimmedLine.dropFirst(marker.count)))
    }

    private func orderedListItemHTML(for trimmedLine: String) -> String? {
        let regex = try? NSRegularExpression(pattern: #"^\d+\.\s+(.+)$"#)
        let range = NSRange(trimmedLine.startIndex..<trimmedLine.endIndex, in: trimmedLine)
        guard let match = regex?.firstMatch(in: trimmedLine, range: range),
              let contentRange = Range(match.range(at: 1), in: trimmedLine) else {
            return nil
        }
        return inlineMarkdownToHTML(String(trimmedLine[contentRange]))
    }

    private func inlineMarkdownToHTML(_ text: String) -> String {
        var result = escapeHTML(text)
        result = replacing(result, pattern: #"\[([^\]]+)\]\((https?://[^)\s]+)\)"#, template: "$1 ($2)")
        result = replacing(result, pattern: #"`([^`]+)`"#, template: "<code>$1</code>")
        result = replacing(result, pattern: #"\*\*([^*]+)\*\*"#, template: "<strong>$1</strong>")
        result = replacing(result, pattern: #"\*([^*]+)\*"#, template: "<em>$1</em>")
        return result
    }

    private func replacing(_ text: String, pattern: String, template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    private func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private func showUpToDateDialog(localVersion: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = AppStrings.updateUpToDateTitle
        alert.informativeText = AppStrings.updateUpToDateMessage(localVersion)
        alert.addButton(withTitle: AppStrings.ok)
        alert.runModal()
    }

    private func showUpdateErrorDialog(error: Error) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = AppStrings.updateErrorTitle
        alert.informativeText = AppStrings.updateErrorMessage(error.localizedDescription)
        alert.addButton(withTitle: AppStrings.ok)
        alert.runModal()
    }

    private func renderOptions(for item: VideoItem?) -> ContactSheetRenderOptions {
        ContactSheetRenderOptions(
            columns: settings.columns,
            rows: settings.rows,
            spacing: settings.resolvedThumbnailSpacing,
            thumbnailSize: settings.resolvedThumbnailSize(for: item?.resolution ?? .zero),
            backgroundColor: settings.backgroundNSColor,
            metadataTextColor: settings.metadataTextNSColor,
            fileNameFontSize: settings.resolvedFileNameFontSize,
            durationFontSize: settings.resolvedDurationFontSize,
            fileSizeFontSize: settings.resolvedFileSizeFontSize,
            resolutionFontSize: settings.resolvedResolutionFontSize,
            timestampFontSize: settings.resolvedTimestampFontSize,
            bitrateFontSize: settings.resolvedBitrateFontSize,
            videoCodecFontSize: settings.resolvedVideoCodecFontSize,
            audioCodecFontSize: settings.resolvedAudioCodecFontSize,
            metadataVisibility: ContactSheetMetadataVisibility(
                showFileName: settings.showFileName,
                showDuration: settings.showDuration,
                showFileSize: settings.showFileSize,
                showResolution: settings.showResolution,
                showTimestamp: settings.showTimestamp,
                showBitrate: settings.showBitrate,
                showVideoCodec: settings.showVideoCodec,
                showAudioCodec: settings.showAudioCodec
            )
        )
    }

    private func outputFileName(for item: VideoItem) -> String {
        let stem = URL(fileURLWithPath: item.fileName).deletingPathExtension().lastPathComponent
        return "\(stem).\(settings.exportFormat.fileExtension)"
    }

    private func write(image: NSImage, to url: URL, format: ExportFormat) throws {
        switch format {
        case .jpg:
            guard let data = image.jpegData(compressionFactor: 0.92) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url, options: .withoutOverwriting)
        case .png:
            guard let data = image.pngData() else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url, options: .withoutOverwriting)
        }
    }

    private func loadDroppedURLs(from providers: [NSItemProvider]) async -> [URL] {
        var urls: [URL] = []
        for provider in providers {
            if let url = try? await provider.loadVideoFileURL() {
                urls.append(url)
            }
        }
        return urls
    }

    nonisolated private static func resolvedCandidateInputURLs(from urls: [URL]) async -> [URL] {
        let fileManager = FileManager.default
        var resolved: [URL] = []
        var seen = Set<URL>()

        for input in urls {
            let url = input.standardizedFileURL
            if isDirectory(url) {
                let directChildren = (try? fileManager.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                )) ?? []
                for child in directChildren where isRegularFile(child) {
                    if seen.insert(child).inserted {
                        resolved.append(child)
                    }
                }
            } else if isRegularFile(url) {
                if seen.insert(url).inserted {
                    resolved.append(url)
                }
            }
        }

        return resolved
    }

    nonisolated private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }

    nonisolated private static func isRegularFile(_ url: URL) -> Bool {
        return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
    }

    private func unsupportedImportMessage(for urls: [URL]) -> String {
        var countsByExtension: [String: Int] = [:]

        for url in urls {
            let ext = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let key = ext.isEmpty ? AppStrings.noExtension : ext
            countsByExtension[key, default: 0] += 1
        }

        let details = countsByExtension
            .sorted { lhs, rhs in
                if lhs.value != rhs.value {
                    return lhs.value > rhs.value
                }
                return lhs.key < rhs.key
            }
            .map { "\($0.value)x \($0.key)" }
            .joined(separator: ", ")

        return AppStrings.unsupportedImportSummary(details)
    }

    nonisolated private static func processRenderJob(
        input: RenderJobInput,
        directory: URL,
        configuration: RenderConfiguration
    ) async -> RenderJobResult {
        var createdSeparateThumbnailFolder: URL?
        do {
            try Task.checkCancellation()
            var duration = input.duration
            var resolution = input.resolution
            var bitrateBitsPerSecond = input.bitrateBitsPerSecond
            var videoCodec = input.videoCodec
            var audioCodecs = input.audioCodecs

            if resolution == .zero || duration == 0 || videoCodec.isEmpty {
                let renderMetadata = try await VideoProcessingService.loadRenderMetadata(for: input.url)
                duration = renderMetadata.duration
                resolution = renderMetadata.resolution
                bitrateBitsPerSecond = renderMetadata.bitrateBitsPerSecond
                videoCodec = renderMetadata.videoCodec
                audioCodecs = renderMetadata.audioCodecs
            }

            let options = configuration.renderOptions(for: resolution, grid: input.manualGrid)
            let canvasSize = ContactSheetRenderer.canvasSize(for: options, audioCount: audioCodecs.count)
            guard SheetCanvas.accepts(canvasSize) else {
                return RenderJobResult(id: input.id, outcome: .failure(Localization.app.text("error.sheet_too_large")))
            }
            let targetURL = directory.appendingPathComponent(
                outputFileName(fileName: input.fileName, exportFormat: configuration.exportFormat)
            )
            try ensurePathDoesNotExist(targetURL)

            let separateThumbnailFolder: URL?
            if configuration.exportSeparateThumbnails {
                let folder = separateThumbnailFolderURL(for: input.fileName, in: directory)
                try ensurePathDoesNotExist(folder)
                // Exclusive creation: cleanup must never delete another job's directory.
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                createdSeparateThumbnailFolder = folder
                separateThumbnailFolder = folder
            } else {
                separateThumbnailFolder = nil
            }

            let fullResolutionFrameHandler: (@Sendable (Int, ThumbnailFrame) async throws -> Void)?
            if let separateThumbnailFolder {
                let exportFormat = configuration.exportFormat
                fullResolutionFrameHandler = { index, thumbnail in
                    try writeSeparateThumbnail(
                        thumbnail,
                        index: index,
                        to: separateThumbnailFolder,
                        format: exportFormat
                    )
                }
            } else {
                fullResolutionFrameHandler = nil
            }

            let thumbnailSize = options.thumbnailSize
            let thumbnails: [ThumbnailFrame]
            if let grid = input.manualGrid {
                guard grid.isComplete else { throw VideoProcessingError.noFramesGenerated }
                thumbnails = try await VideoProcessingService.generateThumbnails(
                    for: input.url,
                    timestamps: grid.timestamps.compactMap { $0 },
                    maxSize: thumbnailSize,
                    fullResolutionFrameHandler: fullResolutionFrameHandler
                )
            } else {
                thumbnails = try await VideoProcessingService.generateThumbnails(
                    for: input.url,
                    duration: duration,
                    count: configuration.columns * configuration.rows,
                    maxSize: thumbnailSize,
                    fullResolutionFrameHandler: fullResolutionFrameHandler
                )
            }

            try Task.checkCancellation()
            let image = try ContactSheetRenderer.render(
                title: input.fileName,
                durationText: formatDuration(duration),
                resolutionText: formatResolution(resolution),
                fileSizeText: formatFileSize(input.fileSize),
                bitrateText: formatBitrate(bitrateBitsPerSecond),
                videoCodecText: formatCodec(videoCodec),
                audioCodecTexts: formatAudioCodecs(audioCodecs),
                thumbnails: thumbnails,
                options: options
            )

            let preview = try SheetCanvas.preview(image)
            try Task.checkCancellation()
            try writeImage(image, to: targetURL, format: configuration.exportFormat)

            let result = RenderJobResult(
                id: input.id,
                outcome: .success(
                    image: preview,
                    metadata: VideoRenderMetadata(
                        duration: duration,
                        resolution: resolution,
                        bitrateBitsPerSecond: bitrateBitsPerSecond,
                        videoCodec: videoCodec,
                        audioCodecs: audioCodecs
                    ),
                    targetURL: targetURL
                )
            )
            createdSeparateThumbnailFolder = nil
            return result
        } catch {
            if let createdSeparateThumbnailFolder {
                try? FileManager.default.removeItem(at: createdSeparateThumbnailFolder)
            }
            if Task.isCancelled || error is CancellationError {
                return RenderJobResult(id: input.id, outcome: .cancelled)
            }
            return RenderJobResult(id: input.id, outcome: .failure(error.localizedDescription))
        }
    }

    nonisolated private static func outputFileName(fileName: String, exportFormat: ExportFormat) -> String {
        let stem = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        return "\(stem).\(exportFormat.fileExtension)"
    }

    nonisolated private static func separateThumbnailFolderURL(for fileName: String, in directory: URL) -> URL {
        let stem = URL(fileURLWithPath: fileName).deletingPathExtension().lastPathComponent
        return directory.appendingPathComponent(stem, isDirectory: true)
    }

    nonisolated private static func writeSeparateThumbnail(
        _ thumbnail: ThumbnailFrame,
        index: Int,
        to directory: URL,
        format: ExportFormat
    ) throws {
        let timePart = timestampForFileName(thumbnail.timestamp)
        let itemName = String(format: "%03d_%@.%@", index + 1, timePart, format.fileExtension)
        let targetURL = directory.appendingPathComponent(itemName)
        try writeImage(thumbnail.image, to: targetURL, format: format)
    }

    nonisolated private static func timestampForFileName(_ seconds: TimeInterval) -> String {
        let totalMilliseconds = max(Int((seconds * 1000).rounded()), 0)
        let hours = totalMilliseconds / 3_600_000
        let minutes = (totalMilliseconds % 3_600_000) / 60_000
        let secs = (totalMilliseconds % 60_000) / 1000
        let millis = totalMilliseconds % 1000
        return String(format: "%02d-%02d-%02d_%03d", hours, minutes, secs, millis)
    }

    nonisolated private static func writeImage(_ image: NSImage, to url: URL, format: ExportFormat) throws {
        switch format {
        case .jpg:
            guard let data = image.jpegData(compressionFactor: 0.92) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url, options: .withoutOverwriting)
        case .png:
            guard let data = image.pngData() else {
                throw CocoaError(.fileWriteUnknown)
            }
            try data.write(to: url, options: .withoutOverwriting)
        }
    }

    nonisolated private static func ensurePathDoesNotExist(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            throw NSError(
                domain: "ThumbnailGridStudio.Export",
                code: CocoaError.fileWriteFileExists.rawValue,
                userInfo: [NSLocalizedDescriptionKey: AppStrings.exportAlreadyExists(url.lastPathComponent)]
            )
        }
    }

    nonisolated private static func formatDuration(_ duration: TimeInterval) -> String {
        let totalSeconds = max(Int(duration.rounded()), 0)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    nonisolated private static func formatFileSize(_ fileSize: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }

    nonisolated private static func formatResolution(_ resolution: CGSize) -> String {
        let width = Int(resolution.width.rounded())
        let height = Int(resolution.height.rounded())
        guard width > 0, height > 0 else { return AppStrings.unknownResolution }
        return "\(width) × \(height)"
    }

    nonisolated private static func formatBitrate(_ bitrateBitsPerSecond: Int64) -> String {
        return AppStrings.bitrate(bitrateBitsPerSecond)
    }

    nonisolated private static func formatCodec(_ codec: String) -> String {
        let trimmed = codec.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? AppStrings.metadataUnknownValue : trimmed
    }

    nonisolated private static func formatAudioCodecs(_ codecs: [String]) -> [String] {
        let normalized = codecs
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return normalized.isEmpty ? [AppStrings.metadataUnknownValue] : normalized
    }
}

@MainActor
private final class UpdateWindowController: NSWindowController, NSWindowDelegate {
    private let releaseURL: URL
    var onClose: (() -> Void)?

    init(window: NSWindow, releaseURL: URL) {
        self.releaseURL = releaseURL
        super.init(window: window)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    @objc func openRelease() {
        NSWorkspace.shared.open(releaseURL)
        closeWindow()
    }

    @objc func later() {
        closeWindow()
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }

    private func closeWindow() {
        window?.close()
    }
}

private struct RenderJobInput: Sendable {
    let manualGrid: ManualGrid?
    let id: UUID
    let url: URL
    let fileName: String
    let duration: TimeInterval
    let fileSize: Int64
    let resolution: CGSize
    let bitrateBitsPerSecond: Int64
    let videoCodec: String
    let audioCodecs: [String]

    @MainActor
    init(_ item: VideoItem) {
        manualGrid = item.manualGrid
        id = item.id
        url = item.url
        fileName = item.fileName
        duration = item.duration
        fileSize = item.fileSize
        resolution = item.resolution
        bitrateBitsPerSecond = item.bitrateBitsPerSecond
        videoCodec = item.videoCodec
        audioCodecs = item.audioCodecs
    }
}

private struct ImportJobInput: Sendable {
    let index: Int
    let url: URL
}

private struct ImportJobResult: Sendable {
    enum Outcome: Sendable {
        case success(VideoMetadata)
        case failure(String)
    }

    let index: Int
    let result: Outcome
}

private struct RenderJobResult: @unchecked Sendable {
    enum Outcome: @unchecked Sendable {
        case success(image: NSImage, metadata: VideoRenderMetadata, targetURL: URL)
        case cancelled
        case failure(String)
    }

    let id: UUID
    let outcome: Outcome
}

private struct RenderConfiguration: Sendable {
    private static let defaultThumbnailWidth: CGFloat = 320
    private static let defaultThumbnailHeight: CGFloat = 180

    let columns: Int
    let rows: Int
    let spacing: CGFloat
    let thumbnailWidthText: String
    let thumbnailHeightText: String
    let backgroundColorComponents: (Double, Double, Double)
    let metadataTextColorComponents: (Double, Double, Double)
    let fileNameFontSize: CGFloat
    let durationFontSize: CGFloat
    let fileSizeFontSize: CGFloat
    let resolutionFontSize: CGFloat
    let timestampFontSize: CGFloat
    let bitrateFontSize: CGFloat
    let videoCodecFontSize: CGFloat
    let audioCodecFontSize: CGFloat
    let exportFormat: ExportFormat
    let exportSeparateThumbnails: Bool
    let metadataVisibility: ContactSheetMetadataVisibility

    @MainActor
    init(settings: AppSettings) {
        columns = settings.columns
        rows = settings.rows
        spacing = settings.resolvedThumbnailSpacing
        thumbnailWidthText = settings.thumbnailWidthText
        thumbnailHeightText = settings.thumbnailHeightText
        backgroundColorComponents = (settings.backgroundRed, settings.backgroundGreen, settings.backgroundBlue)
        metadataTextColorComponents = (settings.metadataTextRed, settings.metadataTextGreen, settings.metadataTextBlue)
        fileNameFontSize = settings.resolvedFileNameFontSize
        durationFontSize = settings.resolvedDurationFontSize
        fileSizeFontSize = settings.resolvedFileSizeFontSize
        resolutionFontSize = settings.resolvedResolutionFontSize
        timestampFontSize = settings.resolvedTimestampFontSize
        bitrateFontSize = settings.resolvedBitrateFontSize
        videoCodecFontSize = settings.resolvedVideoCodecFontSize
        audioCodecFontSize = settings.resolvedAudioCodecFontSize
        exportFormat = settings.exportFormat
        exportSeparateThumbnails = settings.exportSeparateThumbnails
        metadataVisibility = ContactSheetMetadataVisibility(
            showFileName: settings.showFileName,
            showDuration: settings.showDuration,
            showFileSize: settings.showFileSize,
            showResolution: settings.showResolution,
            showTimestamp: settings.showTimestamp,
            showBitrate: settings.showBitrate,
            showVideoCodec: settings.showVideoCodec,
            showAudioCodec: settings.showAudioCodec
        )
    }

    func renderOptions(for resolution: CGSize, grid: ManualGrid?) -> ContactSheetRenderOptions {
        ContactSheetRenderOptions(
            columns: grid?.columns ?? columns,
            rows: grid?.rows ?? rows,
            spacing: spacing,
            thumbnailSize: resolvedThumbnailSize(for: resolution),
            backgroundColor: NSColor(
                calibratedRed: backgroundColorComponents.0,
                green: backgroundColorComponents.1,
                blue: backgroundColorComponents.2,
                alpha: 1
            ),
            metadataTextColor: NSColor(
                calibratedRed: metadataTextColorComponents.0,
                green: metadataTextColorComponents.1,
                blue: metadataTextColorComponents.2,
                alpha: 1
            ),
            fileNameFontSize: fileNameFontSize,
            durationFontSize: durationFontSize,
            fileSizeFontSize: fileSizeFontSize,
            resolutionFontSize: resolutionFontSize,
            timestampFontSize: timestampFontSize,
            bitrateFontSize: bitrateFontSize,
            videoCodecFontSize: videoCodecFontSize,
            audioCodecFontSize: audioCodecFontSize,
            metadataVisibility: metadataVisibility
        )
    }

    func resolvedThumbnailSize(for resolution: CGSize) -> CGSize {
        let width = parsedPositiveCGFloat(from: thumbnailWidthText)
        let height = parsedPositiveCGFloat(from: thumbnailHeightText)
        let aspectRatio = resolvedAspectRatio(for: resolution)

        switch (width, height) {
        case let (.some(width), .some(height)):
            return CGSize(width: width, height: height)
        case let (.some(width), nil):
            return CGSize(width: width, height: width / aspectRatio)
        case let (nil, .some(height)):
            return CGSize(width: height * aspectRatio, height: height)
        case (nil, nil):
            return CGSize(width: Self.defaultThumbnailWidth, height: Self.defaultThumbnailHeight)
        }
    }

    private func parsedPositiveCGFloat(from text: String) -> CGFloat? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let value = Double(trimmed), value.isFinite, value >= 1 else { return nil }
        return min(65536, CGFloat(value))
    }

    private func resolvedAspectRatio(for resolution: CGSize) -> CGFloat {
        guard resolution.width > 0, resolution.height > 0 else {
            return Self.defaultThumbnailWidth / Self.defaultThumbnailHeight
        }
        return resolution.width / resolution.height
    }
}

private extension NSImage {
    func bitmapRepresentation() -> NSBitmapImageRep? {
        guard let tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiffRepresentation)
    }

    func srgbBitmapRepresentation() -> NSBitmapImageRep? {
        guard let sourceCGImage = cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return bitmapRepresentation()
        }
        let targetWidth = max(Int(size.width.rounded()), 1)
        let targetHeight = max(Int(size.height.rounded()), 1)
        if sourceCGImage.width == targetWidth, sourceCGImage.height == targetHeight,
           sourceCGImage.colorSpace?.name == CGColorSpace.sRGB {
            return NSBitmapImageRep(cgImage: sourceCGImage)
        }
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            return bitmapRepresentation()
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
            return bitmapRepresentation()
        }

        context.interpolationQuality = .high
        context.draw(
            sourceCGImage,
            in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight)
        )

        guard let converted = context.makeImage() else {
            return bitmapRepresentation()
        }
        return NSBitmapImageRep(cgImage: converted)
    }

    func pngData() -> Data? {
        srgbBitmapRepresentation()?.representation(
            using: .png,
            properties: [
                .compressionFactor: 0.5,
                .interlaced: false
            ]
        )
    }

    func jpegData(compressionFactor: CGFloat) -> Data? {
        srgbBitmapRepresentation()?.representation(
            using: .jpeg,
            properties: [.compressionFactor: compressionFactor]
        )
    }
}

private extension NSItemProvider {
    @MainActor
    func loadVideoFileURL() async throws -> URL? {
        if canLoadObject(ofClass: NSURL.self) {
            return try await loadURLObject()
        }

        if hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            return try await loadSimpleFileURL()
        }

        for typeIdentifier in preferredVideoTypeIdentifiers {
            if let url = try await loadInPlaceVideoURL(forTypeIdentifier: typeIdentifier) {
                return url
            }
        }

        return nil
    }

    private var preferredVideoTypeIdentifiers: [String] {
        let knownTypes = [
            UTType.movie.identifier,
            UTType.mpeg4Movie.identifier,
            UTType.quickTimeMovie.identifier,
            UTType.video.identifier
        ]
        return knownTypes.filter { hasItemConformingToTypeIdentifier($0) }
    }

    @MainActor
    func loadSimpleFileURL() async throws -> URL? {
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL?, Error>) in
            loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                switch item {
                case let url as URL:
                    continuation.resume(returning: url)
                case let data as Data:
                    continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil))
                case let string as String:
                    continuation.resume(returning: URL(string: string))
                case let string as NSString:
                    continuation.resume(returning: URL(string: string as String))
                default:
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    @MainActor
    func loadURLObject() async throws -> URL? {
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL?, Error>) in
            loadObject(ofClass: NSURL.self) { object, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                continuation.resume(returning: object as? URL)
            }
        }
    }

    @MainActor
    func loadInPlaceVideoURL(forTypeIdentifier typeIdentifier: String) async throws -> URL? {
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL?, Error>) in
            loadInPlaceFileRepresentation(forTypeIdentifier: typeIdentifier) { url, _, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                continuation.resume(returning: url)
            }
        }
    }
}
