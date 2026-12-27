import Foundation
import XCTest
@testable import ThumbnailGridStudio

final class DemoBenchmarkTests: XCTestCase {
    private func demoVideos() throws -> [URL] {
        guard ProcessInfo.processInfo.environment["TGS_RUN_BENCHMARKS"] == "1" else {
            throw XCTSkip("Set TGS_RUN_BENCHMARKS=1 to run demo performance measurements")
        }

        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let demoDirectory = packageRoot
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("demo", isDirectory: true)
        let videos = try FileManager.default.contentsOfDirectory(
            at: demoDirectory,
            includingPropertiesForKeys: nil
        ).filter { ["mp4", "mkv", "mov"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertEqual(videos.count, 3)
        return videos
    }

    @MainActor
    func testManualDemoSelection() async throws {
        for video in try demoVideos() {
            let player = ManualPlayer()
            defer { player.stop() }
            let start = ContinuousClock.now
            player.load(url: video)
            let deadline = start + .seconds(90)
            while player.state == .preparing && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(50))
            }
            guard player.state == .ready else { return XCTFail("Playback failed: \(video.pathExtension)") }
            let ready = ContinuousClock.now
            var times: [TimeInterval] = []
            for fraction in [0.8, 0.1, 0.5] {
                let target = fraction * player.duration
                player.pauseAndSeek(to: target)
                while player.seeking && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(20))
                }
                let captured = await player.capture()
                let time = try XCTUnwrap(captured)
                XCTAssertEqual(time, target, accuracy: 0.15)
                times.append(time)
            }
            let frames = try await VideoProcessingService.generateThumbnails(
                for: video, timestamps: times, maxSize: CGSize(width: 320, height: 320)
            )
            XCTAssertEqual(frames.map(\.timestamp), times)
            print("Manual \(video.pathExtension): load=\(start.duration(to: ready)), select+extract=\(ready.duration(to: .now))")
        }
    }

    @MainActor
    func testFullDemoExport() async throws {
        let videos = try demoVideos()
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.rows = 4
        settings.columns = 4
        settings.exportFormat = .jpg
        settings.exportSeparateThumbnails = false
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(suite)
        defer { try? files.removeItem(at: root) }
        for limit in [1, 2, 3] {
            let directory = root.appendingPathComponent(String(limit))
            try files.createDirectory(at: directory, withIntermediateDirectories: true)
            settings.renderConcurrency = limit
            let model = AppViewModel(settings: settings)
            let start = ContinuousClock.now
            await model.addVideos(from: videos)
            await model.renderAndExportAll(to: directory)
            print("Full export concurrency=\(limit): \(start.duration(to: .now))")
            XCTAssertEqual(try files.contentsOfDirectory(atPath: directory.path).count, videos.count)
            for item in model.videos {
                guard case .exported(let url) = item.status else { return XCTFail(item.status.label) }
                XCTAssertGreaterThan(try Data(contentsOf: url).count, 0)
            }
        }
    }

    func testDemoVideoThroughput() async throws {
        let videos = try demoVideos()

        let sequentialStart = ContinuousClock.now
        var sequentialResults: [DemoBenchmarkResult] = []
        for video in videos {
            sequentialResults.append(await Self.process(video))
        }
        let sequentialDuration = sequentialStart.duration(to: .now)

        let rollingStart = ContinuousClock.now
        let rollingResults = await RollingTaskPool.map(videos, maxConcurrent: 2) {
            await Self.process($0)
        }
        let rollingDuration = rollingStart.duration(to: .now)

        XCTAssertTrue(sequentialResults.allSatisfy(\.succeeded))
        XCTAssertTrue(rollingResults.allSatisfy(\.succeeded))
        print("TGS benchmark sequential=\(sequentialDuration) rolling2=\(rollingDuration)")
    }

    private static func process(_ url: URL) async -> DemoBenchmarkResult {
        do {
            let metadata = try await VideoProcessingService.loadMetadata(for: url)
            let frames = try await VideoProcessingService.generateThumbnails(
                for: url,
                duration: metadata.duration,
                count: 16,
                maxSize: CGSize(width: 320, height: 180)
            )
            return DemoBenchmarkResult(succeeded: !frames.isEmpty)
        } catch {
            return DemoBenchmarkResult(succeeded: false)
        }
    }
}

private struct DemoBenchmarkResult: Sendable {
    let succeeded: Bool
}
