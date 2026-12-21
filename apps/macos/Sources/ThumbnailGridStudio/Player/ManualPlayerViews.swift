import AVKit
import SwiftUI

struct ManualPlayerView: View {
    @ObservedObject var player: ManualPlayer

    var body: some View {
        Color.black.overlay {
            VideoSurface(engine: player.engine)
                .allowsHitTesting(false)
            switch player.state {
            case .preparing:
                ProgressView(AppStrings.manualPreparingVideo)
                    .environment(\.colorScheme, .dark)
            case .failed:
                Label(AppStrings.manualPlaybackFailed, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.white)
                    .padding()
            case .ready:
                EmptyView()
            }
        }
        .clipped()
    }
}

private struct VideoSurface: NSViewRepresentable {
    let engine: AVPlayer

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.allowsPictureInPicturePlayback = false
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== engine { view.player = engine }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player = nil
    }
}

struct ManualPlayerControls: View {
    @ObservedObject var player: ManualPlayer
    let canCapture: Bool
    let onCapture: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button { player.step(-1) } label: {
                Label(AppStrings.manualPreviousFrame, systemImage: "backward.frame.fill")
            }
            .help(AppStrings.manualPreviousFrame)
            Button { player.togglePlayback() } label: {
                Label(player.playing ? AppStrings.manualPause : AppStrings.manualPlay,
                      systemImage: player.playing ? "pause.fill" : "play.fill")
                    .frame(width: 18)
            }
            .help(player.playing ? AppStrings.manualPause : AppStrings.manualPlay)
            Button { player.step(1) } label: {
                Label(AppStrings.manualNextFrame, systemImage: "forward.frame.fill")
            }
            .help(AppStrings.manualNextFrame)
            Spacer(minLength: 4)
            Button(action: onCapture) {
                Label(AppStrings.manualCapture, systemImage: "camera.fill")
                    .labelStyle(.titleAndIcon)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canCapture)
        }
        .labelStyle(.iconOnly)
        .disabled(player.state != .ready || player.seeking)
        .background(FrameKeys(player: player))
    }
}

private struct FrameKeys: NSViewRepresentable {
    let player: ManualPlayer

    func makeNSView(context: Context) -> KeyView { KeyView() }
    func updateNSView(_ view: KeyView, context: Context) { view.player = player }

    final class KeyView: NSView {
        weak var player: ManualPlayer?
        private var monitor: Any?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            super.viewWillMove(toWindow: newWindow)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard newWindow != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let window = self?.window, window.isKeyWindow, event.window === window,
                      let player = self?.player, player.state == .ready,
                      event.keyCode == 123 || event.keyCode == 124,
                      event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                      !(window.firstResponder is NSText),
                      !(window.firstResponder is NSControl),
                      !(window.firstResponder is NSTableView),
                      !(window.firstResponder is NSCollectionView) else { return event }
                player.step(event.keyCode == 123 ? -1 : 1)
                return nil
            }
        }
    }
}

struct ManualSeekBar: View {
    @ObservedObject var player: ManualPlayer

    var body: some View {
        HStack(spacing: 12) {
            Text(timestamp(player.position))
            TimelineSlider(player: player)
                .frame(maxWidth: .infinity)
                .layoutPriority(-1)
            Text(timestamp(player.duration))
        }
        .monospacedDigit()
        .environment(\.layoutDirection, .leftToRight)
    }

    private func timestamp(_ seconds: TimeInterval) -> String {
        let ms = Int((seconds * 1000).rounded())
        return String(format: "%02d:%02d:%02d.%03d",
                      ms / 3600000, ms / 60000 % 60, ms / 1000 % 60, ms % 1000)
    }
}

// A native slider remains identifiable as the first responder during keyboard scrubbing.
private struct TimelineSlider: NSViewRepresentable {
    @ObservedObject var player: ManualPlayer

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(value: 0, minValue: 0, maxValue: 1,
                              target: context.coordinator, action: #selector(Coordinator.seek(_:)))
        slider.isContinuous = true
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.player = player
        slider.setAccessibilityLabel(AppStrings.manualSeek)
        slider.toolTip = AppStrings.manualSeek
        slider.isEnabled = player.state == .ready
        slider.maxValue = max(player.duration, 0.001)
        slider.doubleValue = player.position
    }

    @MainActor
    final class Coordinator: NSObject {
        weak var player: ManualPlayer?

        @objc func seek(_ sender: NSSlider) {
            player?.pauseAndSeek(to: sender.doubleValue)
        }
    }
}
