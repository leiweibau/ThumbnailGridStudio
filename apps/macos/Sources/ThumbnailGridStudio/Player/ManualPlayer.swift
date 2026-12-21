import AVFoundation
import Combine
import QuartzCore

@MainActor
final class ManualPlayer: ObservableObject {
    enum State { case preparing, ready, failed }

    @Published private(set) var duration: TimeInterval = 0
    @Published private(set) var position: TimeInterval = 0
    @Published private(set) var state: State = .preparing
    @Published private(set) var playing = false
    @Published private(set) var seeking = false

    let engine = AVPlayer()
    private var session: Task<Void, Never>?
    private var movie: ManualPlaybackFile?
    private var output: AVPlayerItemVideoOutput?
    private var videoTrack: AVAssetTrack?
    private var timeObserver: Any?
    private var rateObserver: NSKeyValueObservation?
    private var requestedTime: TimeInterval?
    private var seekID = 0
    private var lastFrame: (lookup: CMTime, timestamp: TimeInterval)?

    init() {
        engine.actionAtItemEnd = .pause
    }

    func load(url: URL) {
        stop()
        session = Task { [weak self] in
            for mode in ManualPlaybackFile.Mode.allCases {
                do {
                    try Task.checkCancellation()
                    let file = try await ManualPlaybackFile.prepare(url, mode: mode)
                    let asset = AVURLAsset(url: file?.url ?? url, options: [
                        AVURLAssetPreferPreciseDurationAndTimingKey: true
                    ])
                    guard try await asset.load(.isPlayable),
                          let track = try await asset.loadTracks(withMediaType: .video).first,
                          try await track.load(.isDecodable) else { continue }
                    let videoEnd = try await track.load(.timeRange).end
                    let length = videoEnd.seconds
                    guard length.isFinite, length > 0 else { continue }
                    try Task.checkCancellation()
                    let item = AVPlayerItem(asset: asset)
                    item.forwardPlaybackEndTime = videoEnd
                    let video = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
                    item.add(video)
                    self?.movie = file
                    self?.output = video
                    self?.videoTrack = track
                    let (statuses, continuation) = AsyncStream.makeStream(of: AVPlayerItem.Status.self)
                    let observation = item.observe(\.status, options: [.initial, .new]) { item, _ in
                        continuation.yield(item.status)
                    }
                    defer { observation.invalidate() }
                    self?.engine.replaceCurrentItem(with: item)
                    for await status in statuses {
                        try Task.checkCancellation()
                        if status == .failed { break }
                        if status == .readyToPlay, let self, self.timeObserver == nil {
                            // The last periodic tick can precede the automatic pause at EOF.
                            self.rateObserver = self.engine.observe(\.rate) { [weak self, weak item] _, _ in
                                Task { @MainActor in
                                    guard let self, let item, self.engine.currentItem === item else { return }
                                    self.update(length: length)
                                }
                            }
                            self.timeObserver = self.engine.addPeriodicTimeObserver(
                                forInterval: CMTime(value: 1, timescale: 30), queue: .main
                            ) { [weak self, weak item] _ in
                                MainActor.assumeIsolated {
                                    guard let self, let item, self.engine.currentItem === item else { return }
                                    self.update(length: length)
                                }
                            }
                            self.update(length: length)
                        }
                    }
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.requestedTime = self.requestedTime ?? self.position
                    self.detach()
                } catch {
                    if Task.isCancelled { return }
                }
            }
            if !Task.isCancelled { self?.state = .failed }
        }
    }

    func stop() {
        session?.cancel()
        session = nil
        requestedTime = nil
        detach()
    }

    private func detach() {
        seekID += 1
        if let timeObserver { engine.removeTimeObserver(timeObserver) }
        timeObserver = nil
        rateObserver = nil
        videoTrack = nil
        engine.pause()
        engine.currentItem?.cancelPendingSeeks()
        engine.replaceCurrentItem(with: nil)
        movie = nil
        output = nil
        lastFrame = nil
        seeking = false
        playing = false
        duration = 0
        position = 0
        state = .preparing
    }

    private func update(length: TimeInterval) {
        if state != .ready {
            duration = length
            state = .ready
            if let requestedTime { pauseAndSeek(to: requestedTime) }
        }
        let running = engine.rate != 0
        if playing != running { playing = running }
        let time = engine.currentTime().seconds
        if !seeking, time.isFinite, position != time {
            position = min(length, max(0, time))
        }
    }

    func pauseAndSeek(to seconds: TimeInterval) {
        guard seconds.isFinite else { return }
        requestedTime = seconds
        guard state == .ready else { return }
        // The duration itself is outside the last sample.
        let clamped = min(max(0, seconds), max(0, duration - 0.001))
        let nanoseconds = Int64((clamped * 1_000_000_000).rounded(.up))
        seek(to: CMTime(value: nanoseconds, timescale: 1_000_000_000))
    }

    private func seek(to target: CMTime) {
        engine.pause()
        playing = false
        seeking = true
        lastFrame = nil
        seekID += 1
        let id = seekID
        position = target.seconds
        engine.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.seekID == id else { return }
                self.seeking = false
                self.requestedTime = nil
                self.update(length: self.duration)
            }
        }
    }

    func togglePlayback() {
        guard state == .ready, !seeking else { return }
        if engine.rate != 0 {
            engine.pause()
        } else {
            lastFrame = nil
            if engine.currentTime().seconds >= duration { pauseAndSeek(to: 0) }
            engine.play()
        }
        playing = engine.rate != 0
        update(length: duration)
    }

    func step(_ count: Int) {
        guard state == .ready, !seeking, let item = engine.currentItem else { return }
        engine.pause()
        playing = false
        lastFrame = nil
        // A seek can land between PTSs. AVPlayerItem.step can round forward
        // before stepping, skipping the immediate successor of the visible frame.
        let time = item.currentTime()
        if time.isNumeric, let cursor = videoTrack?.makeSampleCursor(presentationTimeStamp: time) {
            cursor.stepInPresentationOrder(byCount: Int64(count))
            let target = cursor.presentationTimeStamp
            if target.isNumeric, target >= .zero, target.seconds < duration {
                seek(to: target)
            }
        } else {
            item.step(byCount: count)
            update(length: duration)
        }
    }

    func capture() async -> TimeInterval? {
        guard state == .ready, !seeking, let output, let item = engine.currentItem else { return nil }
        // Snapshot the display clock before pausing, not the last UI timer tick.
        let running = engine.rate != 0
        let time = running ? output.itemTime(forHostTime: CACurrentMediaTime()) : item.currentTime()
        engine.pause()
        playing = false
        let end = CMTime(seconds: max(0, duration - 0.001), preferredTimescale: 1_000_000)
        let lookup = min(max(.zero, time.isNumeric ? time : item.currentTime()), end)
        if !running, let lastFrame, lastFrame.lookup == lookup { return lastFrame.timestamp }

        var display = CMTime.invalid
        if output.copyPixelBuffer(forItemTime: lookup, itemTimeForDisplay: &display) == nil ||
           !display.isNumeric {
            // A paused output may have already handed out this sample.
            let generator = AVAssetImageGenerator(asset: item.asset)
            generator.requestedTimeToleranceBefore = .zero
            generator.requestedTimeToleranceAfter = .zero
            generator.maximumSize = CGSize(width: 64, height: 64)
            let id = seekID
            seeking = true
            let result = try? await generator.image(at: lookup)
            guard id == seekID else { return nil }
            seeking = false
            guard let result, result.actualTime.isNumeric else { return nil }
            display = result.actualTime
        }
        let timestamp = max(0, movie?.captureTime(display.seconds) ?? display.seconds)
        lastFrame = (lookup, timestamp)
        if running { pauseAndSeek(to: timestamp) }
        return timestamp
    }
}
