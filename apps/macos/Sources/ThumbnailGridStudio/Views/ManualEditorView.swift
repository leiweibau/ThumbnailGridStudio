import SwiftUI
import ThumbnailGridStudioLocalization

struct ManualEditorView: View {
    @ObservedObject private var item: VideoItem
    @ObservedObject private var settings: AppSettings
    @StateObject private var player = ManualPlayer()
    @StateObject private var previews = ManualEditorPreviews()
    @State private var draft: ManualGrid
    @State private var selection: Int?
    @State private var replacing = false
    @State private var editRevision = 0
    private let original: ManualGrid
    private let onApply: (ManualGrid, [ThumbnailFrame]) -> Void
    private let onReset: () -> Void
    private let onCancel: () -> Void
    private let onDirtyChange: (Bool) -> Void

    init(
        item: VideoItem,
        settings: AppSettings,
        onApply: @escaping (ManualGrid, [ThumbnailFrame]) -> Void,
        onReset: @escaping () -> Void,
        onCancel: @escaping () -> Void,
        onDirtyChange: @escaping (Bool) -> Void
    ) {
        self.item = item
        self.settings = settings
        let grid = item.manualGrid ?? ManualGrid(columns: settings.columns, rows: settings.rows)
        original = grid
        _draft = State(initialValue: grid)
        _selection = State(initialValue: grid.nextFree(after: -1))
        self.onApply = onApply
        self.onReset = onReset
        self.onCancel = onCancel
        self.onDirtyChange = onDirtyChange
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Spacer()
                Button(AppStrings.manualCancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 20) {
                ManualEditorSheet(
                    item: item, settings: settings, draft: draft, selection: selection,
                    previews: previews, select: select, clear: clear
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                VStack(spacing: 10) {
                    ManualPlayerView(player: player)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(.black)
                        .clipped()
                    ManualPlayerControls(player: player, canCapture: canCapture, onCapture: capture)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ManualSeekBar(player: player)
            Divider()
            HStack(spacing: 24) {
                configuration.frame(width: 350)
                positions
            }
            .frame(height: 174)
        }
        .padding(20)
        .frame(minWidth: 1000, minHeight: 650)
        .environment(\.layoutDirection, Localization.app.isRightToLeft ? .rightToLeft : .leftToRight)
        .onAppear { player.load(url: item.url) }
        .onDisappear { player.stop() }
    }

    private var canCapture: Bool {
        guard let selection else { return false }
        return replacing || draft.timestamps[selection] == nil
    }

    private var noTimeLeft: Bool {
        guard player.duration > 0, !draft.isComplete, let last = draft.timestamps.compactMap({ $0 }).max() else {
            return false
        }
        return last.nextUp >= player.duration
    }

    private var configuration: some View {
        VStack(alignment: .leading, spacing: 8) {
            dimension(columns: true)
            dimension(columns: false)
            HStack {
                Button(AppStrings.manualAutofill) {
                    update { $0.autofill(duration: player.duration) }
                    replacing = false
                }
                .disabled(draft.isComplete || noTimeLeft || player.duration <= 0)
                Spacer()
                if item.manualGrid != nil {
                    Button(action: onReset) {
                        Label(AppStrings.manualReset, systemImage: "arrow.counterclockwise")
                    }
                    .labelStyle(.iconOnly)
                    .help(AppStrings.manualReset)
                }
            }
            if noTimeLeft {
                Text(AppStrings.manualNoTimeLeft).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                onApply(draft, previews.orderedFrames(for: draft))
            } label: {
                Text(AppStrings.manualApply).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!draft.isComplete)
        }
    }

    private func dimension(columns: Bool) -> some View {
        let value = columns ? draft.columns : draft.rows
        let valid = (1...10).filter {
            draft.canResize(columns: columns ? $0 : draft.columns, rows: columns ? draft.rows : $0)
        }
        let binding = Binding<Int>(get: { value }, set: { newValue in
            let width = columns ? newValue : draft.columns
            let height = columns ? draft.rows : newValue
            let wasComplete = draft.isComplete
            update { $0.resize(columns: width, rows: height) }
            if wasComplete || selection.map({ draft.timestamps.indices.contains($0) }) != true {
                selection = draft.nextFree(after: -1)
                replacing = false
            }
        })
        return Stepper(
            columns ? AppStrings.columns(value) : AppStrings.rows(value),
            value: binding, in: (valid.first ?? value)...(valid.last ?? value)
        )
    }

    private var positions: some View {
        VStack(spacing: 4) {
            HStack {
                Text(AppStrings.manualPosition)
                Spacer()
                Text(AppStrings.manualTimestamp)
                Button(action: clearSelection) {
                    Image(systemName: "trash")
                }
                .help(AppStrings.manualDelete)
                .accessibilityLabel(AppStrings.manualDelete)
                .keyboardShortcut(.delete, modifiers: [])
                .background {
                    Button(AppStrings.manualDelete, action: clearSelection)
                        .keyboardShortcut(.deleteForward, modifiers: [])
                        .frame(width: 0, height: 0)
                        .clipped()
                        .opacity(0)
                        .accessibilityHidden(true)
                }
                .disabled(selection.flatMap { draft.timestamps[$0] } == nil)
            }
            .font(.headline)
            .padding(.horizontal, 10)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 1) {
                        ForEach(draft.timestamps.indices, id: \.self) { index in
                            position(index).id(index)
                        }
                    }
                }
                .onChange(of: selection) { index in
                    if let index { proxy.scrollTo(index) }
                }
            }
        }
        .padding(.vertical, 6)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    }

    private func position(_ index: Int) -> some View {
        let time = draft.timestamps[index]
        return Button {
            select(index)
        } label: {
            HStack {
                Text("\(index + 1)")
                Spacer()
                Text(time.map { manualEditorTime($0, precise: true) } ?? AppStrings.manualEmpty)
                    .foregroundStyle(time == nil ? .secondary : .primary)
            }
            .monospacedDigit()
            .padding(.horizontal, 12)
            .frame(height: 24)
            .background(selection == index ? Color.accentColor.opacity(0.24) : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if time != nil { Button(AppStrings.manualDelete) { clear(index) } }
        }
    }

    private func update(_ edit: (inout ManualGrid) -> Void) {
        var next = draft
        edit(&next)
        guard next != draft else { return }
        editRevision += 1
        draft = next
        onDirtyChange(next != original)
    }

    private func select(_ index: Int) {
        editRevision += 1
        selection = index
        replacing = draft.timestamps[index] != nil
        if let time = draft.timestamps[index] { player.pauseAndSeek(to: time) }
    }

    private func capture() {
        guard canCapture, let index = selection else { return }
        let revision = editRevision
        Task { @MainActor in
            guard revision == editRevision, let time = await player.capture(),
                  revision == editRevision, selection == index, canCapture else { return }
            update { $0.capture(at: index, time: time) }
            // Keep the last cell selected for Delete, but require a click to replace it.
            selection = draft.nextFree(after: index) ?? index
            replacing = false
        }
    }

    private func clearSelection() {
        if let selection { clear(selection) }
    }

    private func clear(_ index: Int) {
        update { $0.clear(at: index) }
        selection = index
        replacing = false
    }
}
