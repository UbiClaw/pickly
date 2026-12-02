import AppKit
import SwiftUI

// The probe lives inside this grid's content, so other scroll views are never targeted.
final class GridScrollTarget {
    weak var probe: NSView?
    var scrollView: NSScrollView? { probe?.enclosingScrollView }
    var offset: CGFloat {
        guard let scrollView, let document = scrollView.documentView else { return 0 }
        let visible = scrollView.contentView.bounds
        return document.isFlipped ? visible.minY : document.bounds.maxY - visible.maxY
    }
    func advance(by distance: CGFloat) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        var origin = clip.bounds.origin
        let direction: CGFloat = document.isFlipped ? 1 : -1
        origin.y = min(max(document.bounds.minY, origin.y + distance * direction),
                       max(document.bounds.minY, document.bounds.maxY - clip.bounds.height))
        clip.scroll(to: origin)
        scrollView.reflectScrolledClipView(clip)
    }
}

struct GridScrollProbe: NSViewRepresentable {
    let target: GridScrollTarget
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        target.probe = view
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { target.probe = view }
}

struct MediaFramesKey: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]
    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, new in new }) }
}

enum GridKeyboardAction: Equatable {
    case delete, selectAll, move(GridNavigationDirection), rate(Int)

    static func resolve(keyCode: UInt16, characters: String?, modifiers: NSEvent.ModifierFlags,
                        selectionCount: Int, editingText: Bool, menuOpen: Bool) -> GridKeyboardAction? {
        guard !editingText, !menuOpen else { return nil }
        let modifiers = modifiers.intersection([.command, .option, .control, .shift])
        if (keyCode == 51 || keyCode == 117), modifiers.isEmpty { return .delete }
        if modifiers == .command, characters?.lowercased() == "a" { return .selectAll }
        guard modifiers.isEmpty, selectionCount == 1 else { return nil }
        switch keyCode {
        case 123: return .move(.left)
        case 124: return .move(.right)
        case 125: return .move(.down)
        case 126: return .move(.up)
        default:
            if let characters, characters.count == 1, let rating = Int(characters), (0...5).contains(rating) { return .rate(rating) }
            return nil
        }
    }
}

// Observe the grid without replacing its native buttons, context menus or scroll view.
struct GridInteraction: NSViewRepresentable {
    var scrollTarget: GridScrollTarget
    var frames: [UUID: CGRect]
    var order: [UUID]
    var enabled: Bool
    var selection: Set<UUID>
    var select: (Set<UUID>) -> Void
    var click: (UUID, NSEvent.ModifierFlags) -> Void
    var marquee: (CGRect?) -> Void
    var delete: () -> Void
    var selectAll: () -> Void
    var move: (GridNavigationDirection) -> UUID?
    var reveal: (UUID) -> Void
    var rate: (Int) -> Bool

    func makeNSView(context: Context) -> InteractionView {
        let view = InteractionView()
        view.configuration = self
        return view
    }
    func updateNSView(_ view: InteractionView, context: Context) { view.configuration = self }
    static func dismantleNSView(_ view: InteractionView, coordinator: ()) { view.stop() }

    final class InteractionView: NSView {
        var configuration: GridInteraction? {
            didSet { if configuration?.enabled != true { finishDrag() } }
        }
        private var monitor: Any?
        private var scrollTimer: Timer?
        private var lastTick: TimeInterval = 0
        private var start: CGPoint?
        private var startOffset: CGFloat = 0
        private var documentFrames: [UUID: CGRect] = [:]
        private var base: Set<UUID> = []
        private var dragging = false
        private var startedOnBlank = false
        private var startItem: UUID?
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        deinit {
            scrollTimer?.invalidate()
            if let monitor { NSEvent.removeMonitor(monitor) }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]) { [weak self] event in
                guard let self else { return event }
                return self.handle(event)
            }
        }
        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            finishDrag()
        }
        private func finishDrag() {
            let hadDrag = start != nil
            scrollTimer?.invalidate()
            scrollTimer = nil
            start = nil
            dragging = false
            documentFrames.removeAll()
            if hadDrag { configuration?.marquee(nil) }
        }
        private func beginScrolling() {
            guard scrollTimer == nil else { return }
            lastTick = ProcessInfo.processInfo.systemUptime
            let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer, forMode: .common)
            scrollTimer = timer
        }
        private func tick() {
            guard dragging, let configuration, configuration.enabled, let window,
                  window.isKeyWindow, NSApp.isActive, window.attachedSheet == nil,
                  NSApp.modalWindow == nil, NSEvent.pressedMouseButtons & 1 != 0 else {
                finishDrag()
                return
            }
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = min(now - lastTick, 1.0 / 15)
            lastTick = now
            let point = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            let velocity = GridAutoScroll.velocity(at: point, in: bounds)
            if velocity != 0 { configuration.scrollTarget.advance(by: velocity * elapsed) }
            // Preference frames arrive after the scroll; the next tick extends the range even
            // when the pointer remains still. It also picks up ordinary wheel scrolling.
            updateSelection(at: point)
        }
        private func updateSelection(at point: CGPoint) {
            guard let configuration, let start else { return }
            let selection: Set<UUID>
            if let startItem {
                let edgePoint = CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX),
                                        y: min(max(point.y, bounds.minY), bounds.maxY))
                let visible = configuration.order.compactMap { id -> (id: UUID, frame: CGRect)? in
                    guard let frame = configuration.frames[id], frame.intersects(bounds) else { return nil }
                    return (id, frame)
                }
                let end = visible.first { $0.frame.contains(edgePoint) } ?? visible.min {
                    distance(to: $0.frame, from: edgePoint) < distance(to: $1.frame, from: edgePoint)
                }
                guard let end else { return }
                selection = MarqueeSelection.range(from: startItem, to: end.id, order: configuration.order, base: base)
            } else {
                let offset = configuration.scrollTarget.offset
                // Keep frames already visited by a blank-space marquee when lazy rows disappear.
                for (id, frame) in configuration.frames {
                    documentFrames[id] = frame.offsetBy(dx: 0, dy: offset)
                }
                let rectangle = MarqueeSelection.rectangle(from: CGPoint(x: start.x, y: start.y + startOffset),
                                                            to: CGPoint(x: point.x, y: point.y + offset))
                configuration.marquee(rectangle.offsetBy(dx: 0, dy: -offset))
                selection = MarqueeSelection.items(in: rectangle, frames: documentFrames, base: base)
            }
            if selection != configuration.selection { configuration.select(selection) }
        }
        private func handle(_ event: NSEvent) -> NSEvent? {
            guard let configuration, configuration.enabled, let window,
                  event.window === window, window.isKeyWindow, window.attachedSheet == nil,
                  NSApp.modalWindow == nil else { finishDrag(); return event }
            if event.type == .keyDown {
                // Search, category names and notes must keep normal text-editing keys.
                let editingText = window.firstResponder is NSTextView || window.firstResponder is NSTextField
                let menuOpen = window.childWindows?.contains { $0 is NSPanel && $0.isVisible } == true
                guard let action = GridKeyboardAction.resolve(keyCode: event.keyCode, characters: event.charactersIgnoringModifiers,
                    modifiers: event.modifierFlags, selectionCount: configuration.selection.count, editingText: editingText, menuOpen: menuOpen) else { return event }
                switch action {
                case .delete: configuration.delete()
                case .selectAll: configuration.selectAll()
                case .move(let direction):
                    guard let id = configuration.move(direction) else { return event }
                    if let frame = configuration.frames[id], bounds.contains(frame) { break }
                    configuration.reveal(id)
                case .rate(let rating):
                    guard configuration.rate(rating) else { return event }
                }
                return nil
            }
            let point = convert(event.locationInWindow, from: nil)
            switch event.type {
            case .leftMouseDown:
                finishDrag()
                guard bounds.contains(point) else { return event }
                window.endEditing(for: nil)
                window.makeFirstResponder(nil)
                let card = configuration.frames.first { $0.value.contains(point) }
                // SwiftUI waits for a possible double click before a single-tap action.
                // Select immediately with this mouse-down event's modifier snapshot,
                // so releasing Command during that delay cannot replace the selection.
                if let card, event.clickCount == 1 { configuration.click(card.key, event.modifierFlags) }
                // Drag on a thumbnail or empty space; star buttons and text remain clickable.
                if let card, point.y > card.value.minY + card.value.width { return event }
                start = point
                startOffset = configuration.scrollTarget.offset
                documentFrames = configuration.frames.mapValues { $0.offsetBy(dx: 0, dy: startOffset) }
                dragging = false
                startedOnBlank = card == nil
                startItem = card?.key
                base = event.modifierFlags.contains(.command) || event.modifierFlags.contains(.shift) ? configuration.selection : []
            case .leftMouseDragged:
                guard let start else { return event }
                if !dragging, hypot(point.x - start.x, point.y - start.y) < 5 { return event }
                let firstDrag = !dragging
                dragging = true
                beginScrolling()
                if firstDrag {
                    configuration.scrollTarget.advance(by: GridAutoScroll.velocity(at: point, in: bounds) / 30)
                }
                updateSelection(at: point)
                return nil
            case .leftMouseUp:
                guard start != nil else { return event }
                let consumed = dragging
                if !dragging && startedOnBlank { configuration.select(base) }
                finishDrag()
                if consumed { return nil }
            default: break
            }
            return event
        }
        private func distance(to frame: CGRect, from point: CGPoint) -> CGFloat {
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            return dx * dx + dy * dy
        }
    }
}
