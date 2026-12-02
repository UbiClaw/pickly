import AppKit
import SwiftUI

struct GridColumnsKey: PreferenceKey {
    static let defaultValue = 1
    static func reduce(value: inout Int, nextValue: () -> Int) { value = max(value, nextValue()) }
}

enum PreviewResizeEdge: CaseIterable, Hashable {
    case top, bottom, left, right, topLeft, topRight, bottomLeft, bottomRight
    var horizontal: CGFloat {
        switch self { case .left, .topLeft, .bottomLeft: return -1; case .right, .topRight, .bottomRight: return 1; default: return 0 }
    }
    var vertical: CGFloat {
        switch self { case .top, .topLeft, .topRight: return -1; case .bottom, .bottomLeft, .bottomRight: return 1; default: return 0 }
    }
    var alignment: Alignment {
        switch self {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .leading
        case .right: return .trailing
        case .topLeft: return .topLeading
        case .topRight: return .topTrailing
        case .bottomLeft: return .bottomLeading
        case .bottomRight: return .bottomTrailing
        }
    }
    var cursorPosition: NSCursor.FrameResizePosition {
        switch self {
        case .top: return .top
        case .bottom: return .bottom
        case .left: return .left
        case .right: return .right
        case .topLeft: return .topLeft
        case .topRight: return .topRight
        case .bottomLeft: return .bottomLeft
        case .bottomRight: return .bottomRight
        }
    }
    func handleSize(in size: CGSize) -> CGSize {
        switch self {
        case .top, .bottom: return CGSize(width: max(1, size.width - 36), height: 8)
        case .left, .right: return CGSize(width: 8, height: max(1, size.height - 36))
        default: return CGSize(width: 18, height: 18)
        }
    }
}

enum PreviewSizing {
    static let widthKey = "Gallery.settings.previewWidth"
    static let heightKey = "Gallery.settings.previewHeight"
    static let defaultSize = CGSize(width: 850, height: 620)

    static func fit(_ desired: CGSize, available: CGSize) -> CGSize {
        func dimension(_ value: CGFloat, fallback: CGFloat, minimum: CGFloat, available: CGFloat) -> CGFloat {
            let maximum = max(1, available - 40)
            return min(maximum, max(min(minimum, maximum), value.isFinite && value > 0 ? value : fallback))
        }
        return CGSize(width: dimension(desired.width, fallback: defaultSize.width, minimum: 480, available: available.width),
                      height: dimension(desired.height, fallback: defaultSize.height, minimum: 340, available: available.height))
    }
    static func resized(from start: CGSize, translation: CGSize, edge: PreviewResizeEdge, available: CGSize) -> CGSize {
        // The panel stays centered, so its two opposite edges each move half the size change.
        fit(CGSize(width: max(1, start.width + translation.width * edge.horizontal * 2),
                   height: max(1, start.height + translation.height * edge.vertical * 2)), available: available)
    }
}

enum PreviewKeyboardAction {
    static func rating(characters: String?, modifiers: NSEvent.ModifierFlags, editingText: Bool = false, menuOpen: Bool = false) -> Int? {
        guard !editingText, !menuOpen, modifiers.intersection([.command, .option, .control, .shift]).isEmpty,
              let characters, characters.count == 1, let rating = Int(characters), (0...5).contains(rating) else { return nil }
        return rating
    }

    static func direction(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, editingText: Bool = false, menuOpen: Bool = false) -> GridNavigationDirection? {
        guard !editingText, !menuOpen else { return nil }
        let modifiers = modifiers.intersection([.command, .option, .control, .shift])
        if modifiers.isEmpty {
            switch keyCode {
            case 43: return .left
            case 47: return .right
            default: return nil
            }
        }
        guard modifiers == .command else { return nil }
        switch keyCode {
        case 123: return .left
        case 124: return .right
        case 125: return .down
        case 126: return .up
        default: return nil
        }
    }
}

struct ResizableMediaPreview<Content: View>: View {
    let onMove: (GridNavigationDirection) -> Void
    let onRate: (Int) -> Bool
    @ViewBuilder let content: () -> Content
    @AppStorage(PreviewSizing.widthKey) private var width = Double(PreviewSizing.defaultSize.width)
    @AppStorage(PreviewSizing.heightKey) private var height = Double(PreviewSizing.defaultSize.height)
    @State private var dragStart: CGSize?
    @State private var dragSize: CGSize?

    var body: some View {
        GeometryReader { geometry in
            let size = PreviewSizing.fit(dragSize ?? CGSize(width: width, height: height), available: geometry.size)
            content()
                .frame(width: size.width, height: size.height)
                .background(GalleryTheme.canvas.contentShape(Rectangle()).onTapGesture { })
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    ForEach(PreviewResizeEdge.allCases, id: \.self) { edge in
                        let handle = edge.handleSize(in: size)
                        Color.clear.frame(width: handle.width, height: handle.height).contentShape(Rectangle())
                            .help("드래그하여 미리보기 크기 조절 · 크기는 자동으로 기억합니다")
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("previewResize"))
                                .onChanged { event in
                                    if dragStart == nil { dragStart = size }
                                    dragSize = PreviewSizing.resized(from: dragStart ?? size, translation: event.translation, edge: edge, available: geometry.size)
                                }
                                .onEnded { event in
                                    let final = PreviewSizing.resized(from: dragStart ?? size, translation: event.translation, edge: edge, available: geometry.size)
                                    width = final.width; height = final.height
                                    dragStart = nil; dragSize = nil
                                })
                            .onHover { inside in
                                if inside { NSCursor.frameResize(position: edge.cursorPosition, directions: .all).set() }
                                else { NSCursor.arrow.set() }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge.alignment)
                    }
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .padding(4).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .allowsHitTesting(false)
                }
                .background(PreviewKeyboardMonitor(onMove: onMove, onRate: onRate))
                .shadow(color: .black.opacity(0.4), radius: 24, y: 8)
                .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .coordinateSpace(name: "previewResize")
        .onDisappear { NSCursor.arrow.set() }
    }
}

private struct PreviewKeyboardMonitor: NSViewRepresentable {
    let onMove: (GridNavigationDirection) -> Void
    let onRate: (Int) -> Bool
    func makeNSView(context: Context) -> PreviewKeyboardView {
        let view = PreviewKeyboardView()
        view.onMove = onMove
        view.onRate = onRate
        return view
    }
    func updateNSView(_ view: PreviewKeyboardView, context: Context) {
        view.onMove = onMove
        view.onRate = onRate
    }
    static func dismantleNSView(_ view: PreviewKeyboardView, coordinator: ()) { view.stopMonitoring() }
}

private final class PreviewKeyboardView: NSView {
    var onMove: (GridNavigationDirection) -> Void = { _ in }
    var onRate: (Int) -> Bool = { _ in false }
    private var monitor: Any?
    private var keyWindowObserver: NSObjectProtocol?
    private var needsInitialFocus = false
    override var acceptsFirstResponder: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard let window else { return }
        needsInitialFocus = true
        // An overlay does not remove keyboard focus from the covered search field.
        // Give the preview its own responder after SwiftUI finishes inserting it;
        // making the responder nil lets SwiftUI restore the underlying field.
        claimKeyboardFocus()
        keyWindowObserver = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                                   object: window, queue: .main) { [weak self] _ in
            self?.claimKeyboardFocus()
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                  window.attachedSheet == nil, NSApp.modalWindow == nil else { return event }
            let editingText = window.firstResponder is NSTextView || window.firstResponder is NSTextField
            let menuOpen = RunLoop.current.currentMode == .eventTracking
            if let rating = PreviewKeyboardAction.rating(characters: event.charactersIgnoringModifiers, modifiers: event.modifierFlags,
                                                         editingText: editingText, menuOpen: menuOpen) {
                return self.onRate(rating) ? nil : event
            }
            guard let direction = PreviewKeyboardAction.direction(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                                                   editingText: editingText, menuOpen: menuOpen) else { return event }
            self.onMove(direction)
            // Selecting the next item ends the grid's editing focus. Keep the
            // persistent preview responder through consecutive navigation keys.
            window.makeFirstResponder(self)
            return nil
        }
    }
    private func claimKeyboardFocus() {
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window, self.needsInitialFocus, self.window === window,
                  window.attachedSheet == nil, NSApp.modalWindow == nil else { return }
            window.endEditing(for: nil)
            if window.makeFirstResponder(self) { self.needsInitialFocus = false }
        }
    }
    func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let keyWindowObserver { NotificationCenter.default.removeObserver(keyWindowObserver) }
        keyWindowObserver = nil
        needsInitialFocus = false
    }
}
