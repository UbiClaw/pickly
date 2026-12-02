import AppKit

private final class FlippedDocument: NSView {
    override var isFlipped: Bool { true }
}

@main
struct GridScrollTests {
    static func main() {
        for document in [FlippedDocument(frame: CGRect(x: 0, y: 0, width: 600, height: 2000)),
                         NSView(frame: CGRect(x: 0, y: 0, width: 600, height: 2000))] {
            let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 600, height: 500))
            scroll.documentView = document
            let probe = NSView(frame: .zero)
            document.addSubview(probe)
            let target = GridScrollTarget()
            target.probe = probe
            assert(target.scrollView === scroll, "Probe must bind its enclosing grid scroll view")
            if !document.isFlipped { scroll.contentView.scroll(to: CGPoint(x: 0, y: 1500)) }
            assert(target.offset == 0)
            target.advance(by: 440)
            assert(target.offset == 440, "Downward drag must reveal later rows")
            target.advance(by: -220)
            assert(target.offset == 220, "Upward drag must reveal earlier rows")
            target.advance(by: 10000)
            assert(target.offset == 1500, "Must stop at the bottom")
            target.advance(by: -10000)
            assert(target.offset == 0, "Must stop at the top")
            target.advance(by: 0)
            assert(target.offset == 0)
        }
        func key(_ code: UInt16 = 18, _ characters: String? = "1", modifiers: NSEvent.ModifierFlags = [], count: Int = 1, editing: Bool = false, menu: Bool = false) -> GridKeyboardAction? {
            GridKeyboardAction.resolve(keyCode: code, characters: characters, modifiers: modifiers, selectionCount: count, editingText: editing, menuOpen: menu)
        }
        for rating in 0...5 {
            assert(key(18, String(rating)) == .rate(rating))
            assert(key(18, String(rating), modifiers: .numericPad) == .rate(rating))
            assert(key(18, String(rating), count: 2) == nil)
            assert(key(18, String(rating), editing: true) == nil)
            assert(key(18, String(rating), menu: true) == nil)
            assert(key(18, String(rating), modifiers: .command) == nil)
        }
        for (code, direction) in [(UInt16(123), GridNavigationDirection.left), (124, .right), (125, .down), (126, .up)] {
            assert(key(code, nil) == .move(direction))
            assert(key(code, nil, count: 0) == nil)
            assert(key(code, nil, count: 2) == nil)
            assert(key(code, nil, editing: true) == nil)
            assert(key(code, nil, menu: true) == nil)
            assert(key(code, nil, modifiers: .shift) == nil)
        }
        assert(key(18, "6") == nil)
        assert(key(18, "5", modifiers: .option) == nil)
        assert(key(18, "5", modifiers: .control) == nil)
        assert(key(0, "a", modifiers: .command, count: 3) == .selectAll)
        assert(key(51, nil, count: 3) == .delete)
        print("PASS: native grid scrolling and keyboard routing, single selection, text/menu protection and modifier keys")
    }
}
