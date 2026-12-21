import AppKit
import XCTest
@testable import ThumbnailGridStudio

final class ManualFrameTests: XCTestCase {
    private let size = CGSize(width: 48, height: 32)

    func testManualSlotsAndOriginals() async throws {
        for ext in ["mov", "avi", "mkv"] {
            let url = try makeMovie(ext)
            defer { try? FileManager.default.removeItem(at: url) }
            let times = [1.125, 0.125, 0.75, 1.125, 1.499, 0]
            let originals = ManualOriginals()
            let frames = try await VideoProcessingService.generateThumbnails(
                for: url, timestamps: times, maxSize: size
            ) { index, frame in
                await originals.record(index, frame)
            }
            let recorded = await originals.entries
            XCTAssertEqual(recorded.map(\.0), Array(times.indices), ext)
            XCTAssertEqual(recorded.map(\.1.timestamp), times, ext)
            XCTAssertTrue(recorded.allSatisfy { $0.1.image.size == CGSize(width: 96, height: 64) }, ext)
            XCTAssertEqual(frames.map(\.timestamp), times, ext)
            XCTAssertTrue(frames.allSatisfy { $0.image.size == size }, ext)

            let previews = try await VideoProcessingService.generateThumbnails(
                for: url, timestamps: times, maxSize: size
            )
            XCTAssertEqual(previews.map(\.timestamp), times, ext)
            for batch in [frames, previews, recorded.map(\.1)] {
                for (frame, expected) in zip(batch, [0.8, 0, 0.6, 0.8, 1.0, 0]) {
                    let bitmap = try NSBitmapImageRep(data: XCTUnwrap(frame.image.tiffRepresentation))
                    let color = try XCTUnwrap(bitmap?.colorAt(x: 2, y: 2)?.usingColorSpace(.deviceRGB))
                    XCTAssertEqual(Double(color.redComponent), expected, accuracy: 0.12, ext)
                }
            }
        }
    }

    func testMissingSlotStopsExport() async throws {
        let url = try makeMovie("avi")
        defer { try? FileManager.default.removeItem(at: url) }
        let originals = ManualOriginals()
        do {
            _ = try await VideoProcessingService.generateThumbnails(
                for: url, timestamps: [0, 10, 0.2], maxSize: size
            ) { index, frame in
                await originals.record(index, frame)
            }
            XCTFail("Missing frame must fail the entire request")
        } catch {
            let recorded = await originals.entries
            XCTAssertEqual(recorded.map(\.0), [0])
        }
    }

    func testHandlerFailureIsNotRetried() async throws {
        enum ExportFailure: Error { case stopped }
        let url = try makeMovie("mov")
        defer { try? FileManager.default.removeItem(at: url) }
        let originals = ManualOriginals()
        do {
            _ = try await VideoProcessingService.generateThumbnails(
                for: url, timestamps: [0, 0.2], maxSize: size
            ) { index, frame in
                await originals.record(index, frame)
                throw ExportFailure.stopped
            }
            XCTFail("Expected handler error")
        } catch ExportFailure.stopped {
            let recorded = await originals.entries
            XCTAssertEqual(recorded.map(\.0), [0])
        }
    }

    private func makeMovie(_ ext: String) throws -> URL {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x86_64"
        #endif
        let ffmpeg = root.appendingPathComponent(".cache/ffmpeg-install/\(architecture)/bin/ffmpeg")
        guard FileManager.default.isExecutableFile(atPath: ffmpeg.path) else {
            throw XCTSkip("Bundled FFmpeg development tools are unavailable")
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
        let process = Process()
        process.executableURL = ffmpeg
        process.arguments = [
            "-nostdin", "-loglevel", "error", "-f", "lavfi", "-i",
            "nullsrc=s=96x64:r=4:d=1.5,geq=lum=16+44*N:cb=128:cr=128",
            "-c:v", ext == "mov" ? "prores_ks" : "mpeg4", url.path
        ]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: url)
            throw CocoaError(.fileWriteUnknown)
        }
        return url
    }
}

private actor ManualOriginals {
    private(set) var entries: [(Int, ThumbnailFrame)] = []

    func record(_ index: Int, _ frame: ThumbnailFrame) {
        entries.append((index, frame))
    }
}
