import AppKit
import SwiftUI

@MainActor
final class ManualWindowController: NSWindowController, NSWindowDelegate {
    private var hasChanges = false
    private let onClose: () -> Void

    init(
        item: VideoItem,
        settings: AppSettings,
        onChange: @escaping (ManualGrid?, [ThumbnailFrame]) -> Void,
        onClose: @escaping () -> Void
    ) {
        self.onClose = onClose
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        super.init(window: window)
        window.title = "\(AppStrings.manualTitle): \(item.fileName)"
        window.tabbingMode = .disallowed
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = NSHostingView(rootView: ManualEditorView(
            item: item,
            settings: settings,
            onApply: { [weak self] grid, frames in
                guard grid.isComplete else { return }
                onChange(grid, frames)
                self?.close()
            },
            onReset: { [weak self] in
                onChange(nil, [])
                self?.close()
            },
            onCancel: { [weak self] in self?.window?.performClose(nil) },
            onDirtyChange: { [weak self] dirty in self?.hasChanges = dirty }
        ))
        window.contentMinSize = NSSize(width: 1000, height: 650)
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard hasChanges else { return true }
        guard sender.attachedSheet == nil else { return false }
        let alert = NSAlert()
        alert.messageText = AppStrings.manualDiscardTitle
        alert.informativeText = AppStrings.manualDiscardMessage
        alert.addButton(withTitle: AppStrings.manualContinue).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: AppStrings.manualDiscard).hasDestructiveAction = true
        alert.beginSheetModal(for: sender) { [weak self] response in
            if response == .alertSecondButtonReturn { self?.close() }
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        onClose()
    }
}
