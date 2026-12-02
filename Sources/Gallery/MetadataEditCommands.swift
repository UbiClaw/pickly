import AppKit
import SwiftUI

struct MetadataEditingActions {
    let canUndo: Bool
    let canRedo: Bool
    let undoTitle: String
    let redoTitle: String
    let undo: @MainActor () -> Void
    let redo: @MainActor () -> Void
}

private struct GalleryMetadataEditingKey: FocusedValueKey {
    typealias Value = MetadataEditingActions
}

extension FocusedValues {
    var galleryMetadataEditing: MetadataEditingActions? {
        get { self[GalleryMetadataEditingKey.self] }
        set { self[GalleryMetadataEditingKey.self] = newValue }
    }
}

/// Text undo belongs to the active field editor, even when its history is empty.
/// The gallery's separate metadata history is available only in its focused scene.
@MainActor
struct GalleryEditCommands: Commands {
    @FocusedValue(\.galleryMetadataEditing) private var metadata
    @StateObject private var native = NativeEditingState()

    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button(undoTitle) { perform(redo: false) }
                .keyboardShortcut("z", modifiers: .command)
                .disabled(!canUndo)
            Button(redoTitle) { perform(redo: true) }
                .keyboardShortcut("z", modifiers: [.command, .shift])
                .disabled(!canRedo)
        }
    }

    private var undoTitle: String {
        if native.snapshot.editingText { return native.snapshot.undoTitle }
        return metadata?.undoTitle ?? "실행 취소"
    }
    private var redoTitle: String {
        if native.snapshot.editingText { return native.snapshot.redoTitle }
        return metadata?.redoTitle ?? "다시 실행"
    }
    private var canUndo: Bool {
        if native.snapshot.editingText { return native.snapshot.canUndo }
        return native.snapshot.permitsMetadata && metadata?.canUndo == true
    }
    private var canRedo: Bool {
        if native.snapshot.editingText { return native.snapshot.canRedo }
        return native.snapshot.permitsMetadata && metadata?.canRedo == true
    }

    private func perform(redo: Bool) {
        // Focus can change between menu validation and invocation. Re-resolve it
        // here so an old enabled menu never edits another field or the catalog.
        let context = NativeEditingContext.current()
        if context.editingText {
            if let manager = context.undoManager {
                if redo, manager.canRedo { manager.redo() }
                else if !redo, manager.canUndo { manager.undo() }
            }
        } else if context.permitsMetadata, let metadata {
            if redo, metadata.canRedo { metadata.redo() }
            else if !redo, metadata.canUndo { metadata.undo() }
        }
        native.refresh()
    }
}

@MainActor
struct GalleryMediaCommands: Commands {
    @ObservedObject var store: GalleryStore
    @FocusedValue(\.galleryMetadataEditing) private var metadata
    @StateObject private var native = NativeEditingState()

    var body: some Commands {
        CommandMenu("미디어") {
            Button("재생 / 미리보기") {
                performInGallery {
                    guard !store.selectedItems.isEmpty else { return }
                    NotificationCenter.default.post(name: .galleryPreview, object: nil)
                }
            }.keyboardShortcut(.space, modifiers: [])
                .disabled(!galleryEnabled || store.selectedItems.isEmpty)
            Button(native.snapshot.editingText ? "텍스트 전체 선택" : "현재 목록 전체 선택", action: selectAll)
                .keyboardShortcut("a", modifiers: .command)
                .disabled(native.snapshot.editingText ? !native.snapshot.canSelectAll : !galleryEnabled || store.visibleItems.isEmpty)
            Button("선택한 항목 삭제…") {
                performInGallery {
                    guard !store.selectedItems.isEmpty else { return }
                    store.requestDeletion()
                }
            }.disabled(!galleryEnabled || store.selectedItems.isEmpty)
            Divider()
            ForEach(0...5, id: \.self) { rating in
                Button(rating == 0 ? "별점 지우기" : "\(rating)점") {
                    performInGallery {
                        guard !store.selection.isEmpty, store.library.ratingProperty != nil else { return }
                        store.setRating(rating)
                    }
                }.keyboardShortcut(KeyEquivalent(Character(String(rating))), modifiers: .command)
                    .disabled(!galleryEnabled || store.selection.isEmpty || store.library.ratingProperty == nil)
            }
        }
    }

    private var galleryEnabled: Bool {
        metadata != nil && native.snapshot.permitsMetadata && !native.snapshot.editingText
            && store.hasLibrary && !store.locked && !store.deleting && store.deletionRequest == nil
    }

    private func performInGallery(_ action: () -> Void) {
        let context = NativeEditingContext.current()
        guard metadata != nil, context.permitsMetadata, !context.editingText,
              store.hasLibrary, !store.locked, !store.deleting, store.deletionRequest == nil else { return }
        action()
    }

    private func selectAll() {
        let context = NativeEditingContext.current()
        if context.editingText {
            // A field without selectable text must never fall back to selecting
            // hidden gallery items underneath a sheet or another window.
            context.selectAllText()
            native.refresh()
            return
        }
        performInGallery { store.selectAllVisible() }
    }
}

@MainActor
private struct NativeEditingContext {
    let editingText: Bool
    let undoManager: UndoManager?
    let permitsMetadata: Bool
    let textEditor: NSTextView?
    let textField: NSTextField?

    var canSelectAll: Bool {
        textEditor?.isSelectable == true || (textField?.isEnabled == true && textField?.isSelectable == true)
    }
    func selectAllText() {
        if let textEditor, textEditor.isSelectable { textEditor.selectAll(nil) }
        else if let textField, textField.isEnabled, textField.isSelectable { textField.selectText(nil) }
    }

    static func current() -> Self {
        guard let window = NSApp.keyWindow else {
            return Self(editingText: false, undoManager: nil, permitsMetadata: false, textEditor: nil, textField: nil)
        }
        let editor: NSTextView?
        let editingText: Bool
        if let text = window.firstResponder as? NSTextView {
            editingText = true
            editor = text
        } else if let field = window.firstResponder as? NSTextField {
            editingText = true
            editor = field.currentEditor() as? NSTextView
        } else {
            editingText = false
            editor = nil
        }
        let childPanel = window.childWindows?.contains { $0 is NSPanel && $0.isVisible } == true
        return Self(editingText: editingText, undoManager: editor?.undoManager,
                    permitsMetadata: window.attachedSheet == nil && NSApp.modalWindow == nil && !childPanel,
                    textEditor: editor, textField: window.firstResponder as? NSTextField)
    }
}

@MainActor
private final class NativeEditingState: ObservableObject {
    struct Snapshot: Equatable {
        var editingText = false
        var canUndo = false
        var canRedo = false
        var canSelectAll = false
        var undoTitle = "실행 취소"
        var redoTitle = "다시 실행"
        var permitsMetadata = false
    }

    @Published private(set) var snapshot = Snapshot()
    private var observers: [NSObjectProtocol] = []
    private var refreshing = false

    init() {
        let notifications: [Notification.Name] = [
            NSWindow.didUpdateNotification, NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification, NSWindow.willCloseNotification,
            NSText.didBeginEditingNotification, NSText.didEndEditingNotification,
            NSText.didChangeNotification, NSControl.textDidBeginEditingNotification,
            NSControl.textDidEndEditingNotification, NSControl.textDidChangeNotification,
            .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange,
            .NSUndoManagerDidCloseUndoGroup
        ]
        observers = notifications.map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func refresh() {
        guard !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        let context = NativeEditingContext.current()
        var next = Snapshot()
        next.editingText = context.editingText
        next.canSelectAll = context.canSelectAll
        next.permitsMetadata = context.permitsMetadata
        if context.editingText, let manager = context.undoManager {
            next.canUndo = manager.canUndo
            next.canRedo = manager.canRedo
            next.undoTitle = manager.undoMenuItemTitle
            next.redoTitle = manager.redoMenuItemTitle
        }
        // Window updates also occur for drawing and playback. Only focus/history
        // changes should invalidate the command menu; no timer or polling is used.
        if snapshot != next { snapshot = next }
    }
}
