import AppKit
import SwiftUI

enum GalleryIcons {
    // A rounded map marker, shared by SwiftUI controls and native menu rows.
    private static let locationPin: NSImage = {
        let image = NSImage(size: NSSize(width: 14, height: 14), flipped: true) { rect in
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let transform = AffineTransform(scaleByX: rect.width / 24, byY: rect.height / 24)
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 12, y: 22))
            path.curve(to: NSPoint(x: 10.7, y: 21.5), controlPoint1: NSPoint(x: 11.6, y: 22), controlPoint2: NSPoint(x: 11, y: 21.9))
            path.curve(to: NSPoint(x: 3.4, y: 10.5), controlPoint1: NSPoint(x: 7.2, y: 18), controlPoint2: NSPoint(x: 3.4, y: 14.4))
            path.curve(to: NSPoint(x: 12, y: 2), controlPoint1: NSPoint(x: 3.4, y: 5.8), controlPoint2: NSPoint(x: 7.2, y: 2))
            path.curve(to: NSPoint(x: 20.6, y: 10.5), controlPoint1: NSPoint(x: 16.8, y: 2), controlPoint2: NSPoint(x: 20.6, y: 5.8))
            path.curve(to: NSPoint(x: 13.3, y: 21.5), controlPoint1: NSPoint(x: 20.6, y: 14.4), controlPoint2: NSPoint(x: 16.8, y: 18))
            path.curve(to: NSPoint(x: 12, y: 22), controlPoint1: NSPoint(x: 13, y: 21.9), controlPoint2: NSPoint(x: 12.4, y: 22))
            path.close()
            path.appendOval(in: NSRect(x: 8.7, y: 7.2, width: 6.6, height: 6.6))
            path.windingRule = .evenOdd
            path.transform(using: transform)
            NSColor.black.setFill()
            path.fill()
            return true
        }
        image.isTemplate = true
        return image
    }()

    static func image(_ name: String) -> NSImage? {
        name == "mappin" ? locationPin : NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }

    static func view(_ name: String) -> Image {
        name == "mappin" ? Image(nsImage: locationPin).renderingMode(.template) : Image(systemName: name)
    }
}

struct FilterMenuOption: Equatable {
    let title: String
    let value: String?
    let symbol: String
    let indentation: Int
    init(_ title: String, value: String? = nil, symbol: String = "tag", indentation: Int = 0) {
        self.title = title; self.value = value; self.symbol = symbol; self.indentation = indentation
    }
}

struct FolderFilterPicker: View {
    let nodes: [FolderFilterNode]
    @Binding var selection: String?

    var body: some View {
        FilterMenuButton(title: selection.map { $0.isEmpty ? "선택한 폴더만" : ($0 as NSString).lastPathComponent } ?? "폴더 필터",
                         symbol: "folder", active: selection != nil,
                         help: selection.map { $0.isEmpty ? "선택한 폴더의 항목만 표시" : "\($0) 및 모든 하위폴더 표시" } ?? "폴더별로 필터링") { controller in
            controller.configure(nodes: nodes, selection: selection) { selection = $0 }
        }
    }
}

struct FlatFilterPicker: View {
    let title: String
    let symbol: String
    let options: [FilterMenuOption]
    let selection: String?
    let onSelect: (String?) -> Void

    var body: some View {
        FilterMenuButton(title: title, symbol: symbol, active: selection != nil, help: "\(title) 선택") { controller in
            controller.configure(options: options, title: title, selection: selection, select: onSelect)
        }
    }
}

/// Every filter uses the same SwiftUI button; AppKit only positions the menus.
private struct FilterMenuButton: View {
    let title: String
    let symbol: String
    let active: Bool
    let help: String
    let configure: (FolderMenuController) -> Void
    @StateObject private var controller = FolderMenuController()
    @State private var hovered = false

    var body: some View {
        Button { controller.toggle() } label: {
            HStack(spacing: 5) {
                Label { Text(title) } icon: { GalleryIcons.view(symbol) }
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(active ? GalleryTheme.onAccent : GalleryTheme.ink)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(active ? GalleryTheme.accent : hovered ? GalleryTheme.accent.opacity(0.12) : GalleryTheme.mount, in: Capsule())
            .overlay(Capsule().strokeBorder(GalleryTheme.accent.opacity(active ? 0 : 0.23)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize().onHover { hovered = $0 }.help(help)
        .background(FilterMenuAnchor(controller: controller, configure: configure).allowsHitTesting(false))
        .accessibilityLabel(title)
    }
}

private struct FilterMenuAnchor: NSViewRepresentable {
    let controller: FolderMenuController
    let configure: (FolderMenuController) -> Void
    func makeCoordinator() -> FolderMenuController { controller }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        controller.attach(view); configure(controller)
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        controller.attach(view); configure(controller)
    }
    static func dismantleNSView(_ view: NSView, coordinator: FolderMenuController) {
        coordinator.close(); coordinator.detach()
    }
}

@MainActor
final class FolderMenuController: NSObject, ObservableObject {
    private struct Entry {
        let title: String
        let path: String?
        let children: [FolderFilterNode]
        let symbol: String
        let indentation: Int
        init(node: FolderFilterNode) {
            title = node.name; path = node.path; children = node.children; symbol = "folder"; indentation = 0
        }
        init(title: String, path: String?, symbol: String, indentation: Int = 0) {
            self.title = title; self.path = path; self.symbol = symbol; self.indentation = indentation; children = []
        }
    }
    private struct Level {
        let panel: NSPanel
        let scroll: NSScrollView
        let rows: [FolderMenuRow]
        let entries: [Entry]
        let parentPath: String?
        let scrollObserver: NSObjectProtocol
    }
    private var nodes: [FolderFilterNode] = []
    private var options: [FilterMenuOption]?
    private var rootEntries: [Entry] = []
    private var rootTitle = "폴더 선택"
    private var rootSeparator = true
    private var selection: String?
    private var select: (String?) -> Void = { _ in }
    private var levels: [Level] = []
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var resignObserver: NSObjectProtocol?
    private var hoverWork: DispatchWorkItem?
    private var focusedDepth = 0
    private var focusedIndex = 0
    private weak var anchor: NSView?

    func attach(_ view: NSView) { anchor = view }
    func detach() { anchor = nil }

    func configure(nodes: [FolderFilterNode], selection: String?, select: @escaping (String?) -> Void) {
        if !levels.isEmpty && (options != nil || self.nodes != nodes || self.selection != selection) { close() }
        self.nodes = nodes; self.selection = selection; self.select = select; options = nil
        rootTitle = "폴더 선택"; rootSeparator = true
        rootEntries = [Entry(title: "모든 폴더", path: nil, symbol: "square.grid.2x2"),
                       Entry(title: "선택한 폴더만", path: "", symbol: "folder")] + nodes.map(Entry.init(node:))
    }

    func configure(options: [FilterMenuOption], title: String, selection: String?, select: @escaping (String?) -> Void) {
        if !levels.isEmpty && (self.options != options || self.selection != selection) { close() }
        self.options = options; self.selection = selection; self.select = select
        rootTitle = title; rootSeparator = false
        rootEntries = options.map { Entry(title: $0.title, path: $0.value, symbol: $0.symbol, indentation: $0.indentation) }
    }

    func toggle() {
        if !levels.isEmpty { close(); return }
        guard let anchor, let window = anchor.window else { return }
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        appendLevel(entries: rootEntries, parentPath: nil, anchorRect: rect, root: true)
        installDismissal()
    }

    func close() {
        hoverWork?.cancel(); hoverWork = nil
        removeLevels(from: 0)
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        localMonitor = nil; globalMonitor = nil; resignObserver = nil
    }

    private func removeLevels(from depth: Int) {
        guard depth < levels.count else { return }
        for level in levels[depth...].reversed() {
            NotificationCenter.default.removeObserver(level.scrollObserver)
            level.panel.parent?.removeChildWindow(level.panel)
            level.panel.orderOut(nil)
        }
        levels.removeSubrange(depth...)
        if focusedDepth >= levels.count {
            focusedDepth = max(0, levels.count - 1)
            focusedIndex = levels.last?.rows.firstIndex(where: { $0.menuHighlighted }) ?? 0
        }
    }

    private func appendLevel(entries: [Entry], parentPath: String?, anchorRect: NSRect, root: Bool) {
        let depth = levels.count
        let screen = anchor?.window?.screen ?? NSScreen.main
        let visible = (screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)).insetBy(dx: 8, dy: 8)
        let longest = entries.map { ($0.title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width + CGFloat($0.indentation) * 16 }.max() ?? 160
        let width = min(300, max(220, ceil(longest + 76)))
        let headerHeight: CGFloat = 34
        let separatorHeight: CGFloat = root && rootSeparator ? 9 : 0
        let listHeight = CGFloat(entries.count) * 30 + 8 + separatorHeight
        let height = min(420, visible.height, headerHeight + listHeight)
        var x = root ? anchorRect.minX : anchorRect.maxX - 1
        if !root && x + width > visible.maxX { x = anchorRect.minX - width + 1 }
        x = min(max(x, visible.minX), visible.maxX - width)
        let top = root ? anchorRect.minY - 5 : anchorRect.maxY + headerHeight + 4
        let y = min(max(top - height, visible.minY), visible.maxY - height)
        let panel = NSPanel(contentRect: NSRect(x: x, y: y, width: width, height: height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.hidesOnDeactivate = true
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient]
        let background = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        background.material = .popover; background.blendingMode = .behindWindow; background.state = .active
        background.wantsLayer = true; background.layer?.cornerRadius = 10; background.layer?.masksToBounds = true
        background.layer?.borderWidth = 1; background.layer?.borderColor = NSColor.separatorColor.cgColor
        panel.contentView = background
        let header = NSTextField(labelWithString: root ? rootTitle : (parentPath as NSString?)?.lastPathComponent ?? "하위폴더")
        header.font = .systemFont(ofSize: 10, weight: .medium); header.textColor = .secondaryLabelColor
        header.lineBreakMode = .byTruncatingMiddle
        header.frame = NSRect(x: 13, y: height - headerHeight + 9, width: width - 26, height: 15)
        background.addSubview(header)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height - headerHeight))
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        let document = FolderMenuDocument(frame: NSRect(x: 0, y: 0, width: width, height: listHeight))
        var rows: [FolderMenuRow] = []
        for (index, entry) in entries.enumerated() {
            let offset: CGFloat = root && rootSeparator && index >= 2 ? separatorHeight : 0
            let row = FolderMenuRow(frame: NSRect(x: 4, y: 4 + CGFloat(index) * 30 + offset, width: width - 8, height: 30))
            row.title = entry.title; row.symbol = entry.symbol; row.hasChildren = !entry.children.isEmpty
            row.indentation = entry.indentation
            row.checked = selection == entry.path
            row.toolTip = rootSeparator ? entry.path.map { $0.isEmpty ? "하위폴더 제외" : "\($0) · 클릭하면 하위폴더까지 표시" } : entry.title
            row.clicked = { [weak self] in self?.choose(depth: depth, index: index) }
            row.entered = { [weak self] in self?.hover(depth: depth, index: index) }
            row.setAccessibilityLabel(entry.title)
            row.setAccessibilityHelp(entry.children.isEmpty ? "클릭하여 선택" : "클릭하여 하위폴더까지 선택. 오른쪽 화살표로 하위폴더 탐색")
            document.addSubview(row); rows.append(row)
        }
        if root && rootSeparator {
            let separator = NSBox(frame: NSRect(x: 12, y: 68, width: width - 24, height: 1))
            separator.boxType = .separator; document.addSubview(separator)
        }
        scroll.documentView = document; background.addSubview(scroll)
        scroll.contentView.postsBoundsChangedNotifications = true
        let observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.hoverWork?.cancel()
                self?.removeLevels(from: depth + 1)
            }
        }
        levels.append(Level(panel: panel, scroll: scroll, rows: rows, entries: entries, parentPath: parentPath, scrollObserver: observer))
        (levels.dropLast().last?.panel ?? anchor?.window)?.addChildWindow(panel, ordered: .above)
        panel.orderFront(nil)
        focusedDepth = depth; focusedIndex = 0
    }

    private func choose(depth: Int, index: Int) {
        guard levels.indices.contains(depth), levels[depth].entries.indices.contains(index) else { return }
        let path = levels[depth].entries[index].path
        let action = select
        close()
        action(path)
    }

    private func hover(depth: Int, index: Int) {
        guard levels.indices.contains(depth) else { return }
        hoverWork?.cancel()
        focusedDepth = depth; focusedIndex = index
        highlight(depth: depth, index: index)
        let work = DispatchWorkItem { [weak self] in self?.expand(depth: depth, index: index) }
        hoverWork = work
        // A short delay allows diagonal movement into an already-open child menu.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    private func highlight(depth: Int, index: Int) {
        guard levels.indices.contains(depth) else { return }
        for (i, row) in levels[depth].rows.enumerated() { row.menuHighlighted = i == index }
    }

    private func expand(depth: Int, index: Int) {
        guard levels.indices.contains(depth), levels[depth].entries.indices.contains(index) else { return }
        let entry = levels[depth].entries[index]
        if levels.indices.contains(depth + 1), levels[depth + 1].parentPath == entry.path { return }
        removeLevels(from: depth + 1)
        guard !entry.children.isEmpty else { return }
        let row = levels[depth].rows[index]
        let rect = levels[depth].panel.convertToScreen(row.convert(row.bounds, to: nil))
        let parentFrame = levels[depth].panel.frame
        appendLevel(entries: entry.children.map(Entry.init(node:)), parentPath: entry.path,
                    anchorRect: NSRect(x: parentFrame.minX, y: rect.minY, width: parentFrame.width, height: rect.height), root: false)
        // Hovering still targets the parent; entering the submenu transfers focus.
        focusedDepth = depth; focusedIndex = index
    }

    private func installDismissal() {
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown { return self.handleKey(event) ? nil : event }
            let inside = self.levels.contains { $0.panel == event.window }
            if event.type == .scrollWheel {
                if !inside { self.close() }
            } else if !inside {
                if let anchor = self.anchor, event.window == anchor.window,
                   anchor.bounds.contains(anchor.convert(event.locationInWindow, from: nil)) { return event }
                self.close()
            }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in self?.close() }
        resignObserver = NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        guard !levels.isEmpty else { return false }
        hoverWork?.cancel()
        switch event.keyCode {
        case 53: close() // Escape
        case 36, 76, 49: choose(depth: focusedDepth, index: focusedIndex) // Return / Space
        case 125, 126: // Down / Up
            let count = levels[focusedDepth].rows.count
            guard count > 0 else { return true }
            focusedIndex = (focusedIndex + (event.keyCode == 125 ? 1 : count - 1)) % count
            removeLevels(from: focusedDepth + 1)
            highlight(depth: focusedDepth, index: focusedIndex)
            levels[focusedDepth].rows[focusedIndex].scrollToVisible(levels[focusedDepth].rows[focusedIndex].bounds)
        case 124: // Right
            let depth = focusedDepth, index = focusedIndex
            expand(depth: depth, index: index)
            if levels.indices.contains(depth + 1) {
                focusedDepth = depth + 1; focusedIndex = 0
                highlight(depth: focusedDepth, index: 0)
            }
        case 123: // Left
            if focusedDepth > 0 {
                let parentDepth = focusedDepth - 1
                removeLevels(from: focusedDepth)
                focusedDepth = parentDepth
                focusedIndex = levels[parentDepth].rows.firstIndex(where: { $0.menuHighlighted }) ?? 0
            }
        case 48: close(); return false // Tab resumes normal focus traversal.
        default: return false
        }
        return true
    }
}

private final class FolderMenuDocument: NSView {
    override var isFlipped: Bool { true }
}

final class FolderMenuRow: NSButton {
    static let accent = NSColor(GalleryTheme.accent)
    var symbol = "folder"
    var indentation = 0
    var hasChildren = false
    var checked = false
    var menuHighlighted = false { didSet { needsDisplay = true } }
    var clicked: () -> Void = {}
    var entered: () -> Void = {}
    private var tracking: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        isBordered = false; target = self; action = #selector(activate)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func activate() { clicked() }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) { entered() }
    override func draw(_ dirtyRect: NSRect) {
        if menuHighlighted {
            Self.accent.withAlphaComponent(0.14).setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 5, yRadius: 5).fill()
        }
        func icon(_ name: String, x: CGFloat, color: NSColor) {
            guard let image = GalleryIcons.image(name) else { return }
            let configured = image.withSymbolConfiguration(.init(pointSize: 11, weight: .regular)) ?? image
            let tinted = NSImage(size: configured.size, flipped: false) { rect in
                configured.draw(in: rect)
                color.setFill(); rect.fill(using: .sourceAtop); return true
            }
            tinted.draw(in: NSRect(x: x, y: 9, width: 13, height: 13))
        }
        let inset = CGFloat(indentation) * 16
        icon(symbol, x: 10 + inset, color: Self.accent)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingMiddle
        (title as NSString).draw(in: NSRect(x: 31 + inset, y: 7, width: bounds.width - 77 - inset, height: 17), withAttributes: [
            .font: NSFont.systemFont(ofSize: indentation == 0 ? 12 : 11), .foregroundColor: indentation == 0 || checked ? NSColor.labelColor : NSColor.secondaryLabelColor, .paragraphStyle: paragraph
        ])
        if checked { icon("checkmark", x: bounds.width - 40, color: Self.accent) }
        if hasChildren { icon("chevron.right", x: bounds.width - 21, color: .secondaryLabelColor) }
    }
}
