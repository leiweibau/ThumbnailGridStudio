import AppKit
import MediaSupport
import XCTest
@testable import ThumbnailGridStudio

final class ExportSafetyTests: XCTestCase {
    private func workspace() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        return directory
    }

    private static func makeVideo(_ directory: URL, name: String = "test.avi") async throws -> URL {
        let url = directory.appendingPathComponent(name)
        try await VideoProcessingService.runTool("ffmpeg", arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i",
            "color=black:size=160x90:rate=25:duration=10,negate=enable='gte(t,7)'",
            "-c:v", "mpeg4", url.path
        ])
        return url
    }

    @MainActor
    private func makeModel() throws -> AppViewModel {
        let key = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: key) }
        let settings = AppSettings(defaults: defaults)
        settings.columns = 1
        settings.rows = 1
        settings.renderConcurrency = 2
        settings.exportFormat = .png
        settings.exportSeparateThumbnails = true
        return AppViewModel(settings: settings)
    }

    @MainActor
    func testImportAndParallelExportCollisions() async throws {
        let root = try workspace()
        let input = try await Self.makeVideo(root)
        let other = try workspace().appendingPathComponent(input.lastPathComponent)
        try FileManager.default.copyItem(at: input, to: other)
        let model = try makeModel()
        async let first: Void = model.addVideos(from: [input])
        async let second: Void = model.addVideos(from: [input])
        _ = await (first, second)
        XCTAssertEqual(model.videos.count, 1)
        XCTAssertFalse(model.isImporting)
        await model.addVideos(from: [other])
        XCTAssertEqual(model.videos.count, 2)

        let task = Task { await model.renderAndExportAll(to: root) }
        try await waitForExport(model)
        model.removeSelected()
        model.clearAll()
        await task.value
        XCTAssertEqual(model.videos.count, 2)
        let target = root.appendingPathComponent("test.png")
        XCTAssertEqual(model.videos.first?.status, .exported(target))
        guard case .failed = model.videos.last?.status else { return XCTFail("Missing conflict") }
        let folder = root.appendingPathComponent("test")
        let children = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(children.count, 1)
        let original = try Data(contentsOf: target)
        await model.renderAndExportAll(to: root)
        XCTAssertEqual(try Data(contentsOf: target), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), children)
    }

    @MainActor
    private func waitForExport(_ model: AppViewModel) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !model.isRendering {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            await Task.yield()
        }
    }

    @MainActor
    func testCancelExportAndRetry() async throws {
        let root = try workspace()
        let input = try await Self.makeVideo(root)
        let model = try makeModel()
        await model.addVideos(from: [input])
        model.settings.columns = 10
        model.settings.rows = 10
        let task = Task { await model.renderAndExportAll(to: root) }
        try await waitForExport(model)
        let folder = root.appendingPathComponent("test")
        let deadline = ContinuousClock.now + .seconds(3)
        while !FileManager.default.fileExists(atPath: folder.path), model.isRendering, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        model.cancelExport()
        await task.value
        XCTAssertEqual(model.videos.first?.status, .idle)
        XCTAssertFalse(model.isRendering)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        model.settings.columns = 1
        model.settings.rows = 1
        await model.renderAndExportAll(to: root)
        XCTAssertEqual(model.videos.first?.status, .exported(root.appendingPathComponent("test.png")))
    }

    @MainActor
    func testEvictedPreviewReloadsFromExport() async throws {
        let root = try workspace()
        let input = try await Self.makeVideo(root)
        for index in 1...12 {
            try FileManager.default.copyItem(at: input, to: root.appendingPathComponent("video-\(index).avi"))
        }
        let model = try makeModel()
        model.settings.exportSeparateThumbnails = false
        await model.addVideos(from: [root])
        await model.renderAndExportAll(to: root)
        XCTAssertEqual(model.videos.count, 13)
        XCTAssertEqual(model.videos.compactMap(\.previewImage).count, 12)
        let evicted = try XCTUnwrap(model.videos.first { $0.previewImage == nil })
        model.selectedVideoID = evicted.id
        await model.prepareManualPreview(for: evicted)
        XCTAssertNotNil(evicted.previewImage)
        XCTAssertEqual(model.videos.compactMap(\.previewImage).count, 12)
    }

    @MainActor
    func testPreviewPixelBudgetAndOversizedExport() async throws {
        let root = try workspace()
        let input = try await Self.makeVideo(root)
        let model = try makeModel()
        await model.addVideos(from: [input])
        model.settings.exportSeparateThumbnails = false
        model.settings.rows = 4
        model.settings.columns = 4
        model.settings.thumbnailWidthText = "640"
        model.settings.thumbnailHeightText = "360"
        await model.renderAndExportAll(to: root)
        let preview = try XCTUnwrap(model.videos.first?.previewImage)
        let pixels = try XCTUnwrap(preview.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(pixels.width, 1600)
        XCTAssertLessThanOrEqual(pixels.height, 1600)
        print("Preview bitmap bytes: \(pixels.bytesPerRow * pixels.height)")
        let file = try NSBitmapImageRep(data: Data(contentsOf: root.appendingPathComponent("test.png")))
        XCTAssertEqual(file?.pixelsWide, 2664)

        model.settings.columns = 10
        model.settings.rows = 10
        let start = ContinuousClock.now
        let placeholder = model.previewImage(for: nil)
        print("Placeholder 10x10: \(start.duration(to: .now))")
        XCTAssertLessThanOrEqual(placeholder.size.width, SheetCanvas.previewLimit)
        model.settings.thumbnailWidthText = "10000000"
        let empty = try workspace()
        await model.renderAndExportAll(to: empty)
        guard case .failed = model.videos.first?.status else { return XCTFail("Oversized sheet accepted") }
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: empty.path).isEmpty)
    }

    func testLateRawM4VFramesAndBatch() async throws {
        let input = try await Self.makeVideo(workspace(), name: "raw.m4v")
        let metadata = try await VideoProcessingService.loadMetadata(for: input)
        XCTAssertEqual(metadata.duration, 10, accuracy: 0.01)
        let times = [9.5, 0.2, 7, 9.0, 9.5]
        let size = CGSize(width: 160, height: 90)
        let manual = try await VideoProcessingService.generateThumbnails(for: input, timestamps: times, maxSize: size)
        XCTAssertEqual(manual.map(\.timestamp), times)
        let automatic = try await VideoProcessingService.generateThumbnails(
            for: input, duration: metadata.duration, count: 16, maxSize: size
        )
        XCTAssertEqual(automatic.count, 16)
        for frame in manual + automatic {
            let pixels = try XCTUnwrap(frame.image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: pixels).colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
            XCTAssertEqual(color.redComponent, frame.timestamp >= 7 ? 1 : 0, accuracy: 0.05)
        }
    }

    func testToolTimeoutAndCancellation() async throws {
        let executable = URL(fileURLWithPath: "/bin/sleep")
        do {
            _ = try await MediaProcess(executable: executable, arguments: ["10"], timeout: 0.1).run()
            XCTFail("Expected timeout")
        } catch MediaProcess.Failure.timedOut {}
        let job = Task { try await MediaProcess(executable: executable, arguments: ["10"], timeout: 5).run() }
        try await Task.sleep(for: .milliseconds(100))
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testCLIRejectsExistingFilesAndDuplicateTargets() async throws {
        let root = try workspace()
        let input = try await Self.makeVideo(root)
        let cli = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("thumbnail-grid-studio-cli")
        guard FileManager.default.isExecutableFile(atPath: cli.path) else { throw XCTSkip("Build the CLI first") }
        let args = ["--input", input.path, "--format", "png", "--output-dir", root.path, "--columns", "1", "--rows", "1"]
        let duplicate = try await MediaProcess(executable: cli, arguments: args + ["--input", input.path], timeout: 15).run()
        XCTAssertNotEqual(duplicate.status, 0)
        let target = root.appendingPathComponent("test.png")
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let original = Data("existing".utf8)
        try original.write(to: target)
        let existing = try await MediaProcess(executable: cli, arguments: args, timeout: 15).run()
        XCTAssertNotEqual(existing.status, 0)
        XCTAssertEqual(try Data(contentsOf: target), original)
        let raw = try await Self.makeVideo(root, name: "raw.m4v")
        let late = ["--input", raw.path, "--format", "png", "--output-dir", root.path, "--columns", "2",
                    "--rows", "1", "--width", "160", "--height", "90", "--spacing", "0", "--show-timestamp", "false"]
        let rendered = try await MediaProcess(executable: cli, arguments: late, timeout: 15).run()
        XCTAssertEqual(rendered.status, 0, rendered.diagnostics)
        let png = try Data(contentsOf: root.appendingPathComponent("raw.png"))
        let sheet = try XCTUnwrap(NSBitmapImageRep(data: png))
        let colors = try [108, 268].map { x in
            try XCTUnwrap(sheet.colorAt(x: x, y: sheet.pixelsHigh - 70)?.usingColorSpace(.sRGB)).redComponent
        }
        XCTAssertGreaterThan(abs(colors[0] - colors[1]), 0.9)
        let invalid = args + ["--columns", "9223372036854775807"]
        let overflow = try await MediaProcess(executable: cli, arguments: invalid, timeout: 15).run()
        XCTAssertEqual(overflow.status, 1)
    }
}
