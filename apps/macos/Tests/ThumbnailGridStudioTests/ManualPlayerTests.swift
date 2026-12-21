import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import ThumbnailGridStudio

final class ManualPlayerTests: XCTestCase {
    @MainActor
    func testSeekBarFollowsThumbnailSelection() async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await VideoProcessingService.runTool("ffmpeg", arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x90:rate=10:duration=5",
            "-c:v", "prores_ks", url.path
        ])
        let player = ManualPlayer()
        defer { player.stop() }
        let host = NSHostingView(rootView: ManualSeekBar(player: player))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 50),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        func findSlider(in view: NSView) -> NSSlider? {
            if let slider = view as? NSSlider { return slider }
            for child in view.subviews {
                if let slider = findSlider(in: child) { return slider }
            }
            return nil
        }
        host.layoutSubtreeIfNeeded()
        let slider = try XCTUnwrap(findSlider(in: host))
        player.load(url: url)
        try await waitUntil { player.state != .preparing }
        XCTAssertEqual(player.state, .ready)
        for target in [4.0, 0.5] {
            player.pauseAndSeek(to: target)
            try await waitUntil { !player.seeking }
            host.layoutSubtreeIfNeeded()
            XCTAssertTrue(slider.isEnabled)
            XCTAssertEqual(slider.maxValue, player.duration, accuracy: 0.001)
            XCTAssertEqual(slider.doubleValue, target, accuracy: 0.001)
        }
    }

    @MainActor
    func testFractionalAVICaptureAndReselection() async throws {
        try await checkAVI(rate: "24000/1001", interval: 1001.0 / 24000, tolerance: 0.0000011)
        // The source denominator exceeds MPEG-4 Part 2's 16-bit limit.
        try await checkAVI(rate: "100000/4171", interval: 4171.0 / 100000, tolerance: 0.00001)
    }

    @MainActor
    private func checkAVI(rate: String, interval: Double, tolerance: Double) async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".avi")
        defer { try? FileManager.default.removeItem(at: source) }
        _ = try await VideoProcessingService.runTool("ffmpeg", arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i",
            "color=black:size=160x90:rate=\(rate):duration=1,negate=enable='mod(n,2)'",
            "-c:v", "ffv1", source.path
        ])
        let player = ManualPlayer()
        defer { player.stop() }
        player.load(url: source)
        try await waitUntil { player.state != .preparing }
        XCTAssertEqual(player.state, .ready)
        let asset = try XCTUnwrap(player.engine.currentItem?.asset as? AVURLAsset)
        XCTAssertEqual(asset.url.pathExtension, "mp4")
        for index in 1...6 {
            let pts = Double(index) * interval
            player.pauseAndSeek(to: pts + 0.01)
            try await waitUntil { !player.seeking }
            let captured = await player.capture()
            let timestamp = try XCTUnwrap(captured)
            XCTAssertGreaterThanOrEqual(timestamp, pts)
            XCTAssertEqual(timestamp, pts, accuracy: tolerance)
            player.pauseAndSeek(to: timestamp)
            try await waitUntil { !player.seeking }
            let reselected = await player.capture()
            XCTAssertEqual(reselected, timestamp)
            let frames = try await VideoProcessingService.generateThumbnails(
                for: source, timestamps: [timestamp], maxSize: .zero
            )
            let image = try XCTUnwrap(frames.first?.image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: 10, y: 10)?.usingColorSpace(.sRGB))
            XCTAssertEqual(color.redComponent, CGFloat(index % 2), accuracy: 0.05)
        }
    }

    @MainActor
    func testLongerAudioDoesNotExtendPlayback() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
        defer { try? FileManager.default.removeItem(at: source) }
        _ = try await VideoProcessingService.runTool("ffmpeg", arguments: [
            "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc2=size=160x90:rate=10:duration=1",
            "-f", "lavfi", "-i", "sine=duration=3", "-c:v", "mpeg4", "-c:a", "aac", source.path
        ])
        let player = ManualPlayer()
        defer { player.stop() }
        player.load(url: source)
        try await waitUntil { player.state != .preparing }
        XCTAssertEqual(player.state, .ready)
        XCTAssertEqual(player.duration, 1, accuracy: 0.001)
        player.pauseAndSeek(to: 2)
        try await waitUntil { !player.seeking }
        let last = await player.capture()
        XCTAssertEqual(try XCTUnwrap(last), 0.9, accuracy: 0.001)
        player.pauseAndSeek(to: 0.7)
        try await waitUntil { !player.seeking }
        player.togglePlayback()
        try await waitUntil { !player.playing && player.position >= 0.99 }
        XCTAssertEqual(player.engine.currentTime().seconds, 1, accuracy: 0.01)
    }

    @MainActor
    func testRemuxAndPreviewPlayback() async throws {
        for codec in ["mpeg4", "ffv1"] {
            let source = FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString + ".mkv")
            defer { try? FileManager.default.removeItem(at: source) }
            _ = try await VideoProcessingService.runTool("ffmpeg", arguments: [
                "-nostdin", "-v", "error", "-f", "lavfi",
                "-i", "testsrc2=size=1024x256:rate=10:duration=3", "-c:v", codec, source.path
            ])
            let player = ManualPlayer()
            defer { player.stop() }
            player.load(url: source)
            player.pauseAndSeek(to: 0.45)
            try await waitUntil { player.state != .preparing && !player.seeking }
            XCTAssertEqual(player.state, .ready)
            let asset = try XCTUnwrap(player.engine.currentItem?.asset as? AVURLAsset)
            XCTAssertEqual(asset.url.pathExtension, "mp4")
            let tracks = try await asset.loadTracks(withMediaType: .video)
            let track = try XCTUnwrap(tracks.first)
            let size = try await track.load(.naturalSize)
            XCTAssertEqual(size.width, codec == "mpeg4" ? 1024 : 960)
            XCTAssertEqual(player.duration, 3, accuracy: 0.11)
            let first = await player.capture()
            XCTAssertEqual(try XCTUnwrap(first), 0.4, accuracy: 0.001)
            let repeated = await player.capture()
            XCTAssertEqual(first, repeated)

            player.step(1)
            try await waitUntil { !player.seeking && player.position >= 0.49 }
            let next = await player.capture()
            XCTAssertEqual(try XCTUnwrap(next), 0.5, accuracy: 0.001)
            player.step(-1)
            try await waitUntil { !player.seeking }
            let previous = await player.capture()
            XCTAssertEqual(try XCTUnwrap(previous), 0.4, accuracy: 0.001)

            for (direction, expected) in [(-1, 0.3), (1, 0.5)] {
                player.pauseAndSeek(to: 0.45)
                try await waitUntil { !player.seeking }
                player.step(direction)
                try await waitUntil { !player.seeking }
                let stepped = await player.capture()
                XCTAssertEqual(try XCTUnwrap(stepped), expected, accuracy: 0.001)
            }
            player.togglePlayback()
            try await waitUntil { player.position >= 0.85 }
            player.togglePlayback()
            let paused = await player.capture()
            let again = await player.capture()
            XCTAssertGreaterThan(try XCTUnwrap(paused), 0.7)
            XCTAssertEqual(paused, again)

            player.pauseAndSeek(to: 2.7)
            try await waitUntil { !player.seeking }
            player.togglePlayback()
            try await waitUntil { !player.playing && player.position >= 2.99 }

            player.stop()
            try await waitUntil { !FileManager.default.fileExists(atPath: asset.url.path) }
        }
    }

    @MainActor
    private func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(12)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw URLError(.timedOut) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}
