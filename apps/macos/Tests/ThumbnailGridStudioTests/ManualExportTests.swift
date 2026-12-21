import AppKit
import XCTest
@testable import ThumbnailGridStudio

final class ManualExportTests: XCTestCase {
    @MainActor
    func testMixedBatchAndReset() async throws {
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.rows = 2
        settings.columns = 1
        settings.thumbnailWidthText = "160"
        settings.thumbnailHeightText = "90"
        settings.exportFormat = .png
        settings.exportSeparateThumbnails = true
        let model = AppViewModel(settings: settings)
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: directory) }
        let first = directory.appendingPathComponent("manual.mov")
        let second = directory.appendingPathComponent("automatic.mov")
        _ = try await VideoProcessingService.runTool("ffmpeg", arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=320x180:rate=10:duration=2",
            "-c:v", "prores_ks", first.path
        ])
        try files.copyItem(at: first, to: second)
        await model.addVideos(from: [first, second])
        XCTAssertEqual(model.videos.count, 2)
        let manual = try XCTUnwrap(model.videos.first)
        let automatic = try XCTUnwrap(model.videos.last)
        var grid = ManualGrid(columns: 3, rows: 1)
        grid.capture(at: 0, time: 1.5)
        grid.capture(at: 1, time: 0.125)
        model.setManualGrid(grid, for: manual, previews: [])
        XCTAssertNil(manual.manualGrid)
        grid.capture(at: 2, time: 1.5)
        model.setManualGrid(grid, for: manual, previews: [])
        await model.prepareManualPreview(for: manual)
        let preview = try XCTUnwrap(manual.previewImage)
        XCTAssertEqual(preview.size.width, 56 + 3 * 160 + 2 * 16)
        model.setManualGrid(grid, for: manual, previews: [])
        XCTAssertNotNil(manual.previewImage)
        model.invalidatePreviews()
        XCTAssertNil(manual.previewImage)
        XCTAssertEqual(manual.manualGrid, grid)
        XCTAssertNil(automatic.manualGrid)
        await model.renderAndExportAll(to: directory)
        XCTAssertEqual(manual.previewImage?.size, preview.size)
        XCTAssertEqual(automatic.previewImage?.size.width, 216)
        let names = try files.contentsOfDirectory(atPath: directory.appendingPathComponent("manual").path)
        XCTAssertEqual(names.sorted(), [
            "001_00-00-01_500.png", "002_00-00-00_125.png", "003_00-00-01_500.png"
        ])
        let separate = try files.contentsOfDirectory(atPath: directory.appendingPathComponent("automatic").path)
        XCTAssertEqual(separate.count, 2)
        for (name, width) in [("manual.png", 568), ("automatic.png", 216), ("manual/001_00-00-01_500.png", 320)] {
            let data = try Data(contentsOf: directory.appendingPathComponent(name))
            XCTAssertEqual(NSBitmapImageRep(data: data)?.pixelsWide, width, name)
        }
        model.setManualGrid(nil, for: manual, previews: [])
        XCTAssertNil(manual.manualGrid)
        XCTAssertNil(manual.previewImage)
        XCTAssertNotNil(automatic.previewImage)
        XCTAssertEqual(settings.rows, 2)
        XCTAssertEqual(settings.columns, 1)
    }
}
