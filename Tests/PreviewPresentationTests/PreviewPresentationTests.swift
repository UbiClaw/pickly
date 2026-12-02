import AppKit

@main
struct PreviewPresentationTests {
    static func main() {
        let large = CGSize(width: 2000, height: 1600)
        let ordinary = CGSize(width: 1000, height: 800)
        assert(PreviewSizing.fit(PreviewSizing.defaultSize, available: ordinary) == CGSize(width: 850, height: 620))
        assert(PreviewSizing.fit(CGSize(width: 1800, height: 1400), available: ordinary) == CGSize(width: 960, height: 760))
        assert(PreviewSizing.fit(CGSize(width: CGFloat.nan, height: -1), available: large) == PreviewSizing.defaultSize)
        assert(PreviewSizing.fit(CGSize(width: 1, height: 1), available: ordinary) == CGSize(width: 480, height: 340))
        let tiny = PreviewSizing.fit(PreviewSizing.defaultSize, available: CGSize(width: 300, height: 250))
        assert(tiny == CGSize(width: 260, height: 210))
        let start = CGSize(width: 800, height: 600)
        assert(PreviewSizing.resized(from: start, translation: CGSize(width: 50, height: 30), edge: .bottomRight, available: large) == CGSize(width: 900, height: 660))
        assert(PreviewSizing.resized(from: start, translation: CGSize(width: -50, height: -30), edge: .topLeft, available: large) == CGSize(width: 900, height: 660))
        assert(PreviewSizing.resized(from: start, translation: CGSize(width: 50, height: 99), edge: .right, available: large) == CGSize(width: 900, height: 600))
        assert(PreviewSizing.resized(from: start, translation: CGSize(width: 99, height: -50), edge: .top, available: large) == CGSize(width: 800, height: 700))
        assert(PreviewSizing.resized(from: start, translation: CGSize(width: -1000, height: -1000), edge: .bottomRight, available: large) == CGSize(width: 480, height: 340))
        print("PASS: centered corner/edge resizing, minimum size, invalid saved values and available-window bounds")

        let suite = "Gallery.preview-tests.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(1200.0, forKey: PreviewSizing.widthKey)
        defaults.set(900.0, forKey: PreviewSizing.heightKey)
        let reopened = UserDefaults(suiteName: suite)!
        let saved = CGSize(width: reopened.double(forKey: PreviewSizing.widthKey), height: reopened.double(forKey: PreviewSizing.heightKey))
        assert(PreviewSizing.fit(saved, available: ordinary) == CGSize(width: 960, height: 760))
        assert(PreviewSizing.fit(saved, available: large) == CGSize(width: 1200, height: 900))
        assert(reopened.double(forKey: PreviewSizing.widthKey) == 1200)
        print("PASS: persistent preview dimensions survive reopening and temporary smaller windows without overwriting the remembered size")

        let order = (0..<8).map { _ in UUID() }
        for rating in 0...5 {
            assert(PreviewKeyboardAction.rating(characters: String(rating), modifiers: []) == rating)
            assert(PreviewKeyboardAction.rating(characters: String(rating), modifiers: .numericPad) == rating)
            assert(PreviewKeyboardAction.rating(characters: String(rating), modifiers: [], editingText: true) == nil)
            assert(PreviewKeyboardAction.rating(characters: String(rating), modifiers: [], menuOpen: true) == nil)
            for flags: NSEvent.ModifierFlags in [.command, .shift, .option, .control] {
                assert(PreviewKeyboardAction.rating(characters: String(rating), modifiers: flags) == nil)
            }
        }
        for text in [nil, "", "6", "9", "10", ".", "a"] as [String?] {
            assert(PreviewKeyboardAction.rating(characters: text, modifiers: []) == nil)
        }
        print("PASS: preview ratings accept 0–5 and keypad input, protecting text editing, menus and modified keys")
        for (key, direction) in [(UInt16(123), GridNavigationDirection.left), (124, .right), (125, .down), (126, .up)] {
            assert(PreviewKeyboardAction.direction(keyCode: key, modifiers: .command) == direction)
            assert(PreviewKeyboardAction.direction(keyCode: key, modifiers: [.command, .numericPad]) == direction)
            for flags: NSEvent.ModifierFlags in [[], .shift, .option, .control, [.command, .shift], [.command, .option], [.command, .control]] {
                assert(PreviewKeyboardAction.direction(keyCode: key, modifiers: flags) == nil)
            }
            assert(PreviewKeyboardAction.direction(keyCode: key, modifiers: .command, editingText: true) == nil)
            assert(PreviewKeyboardAction.direction(keyCode: key, modifiers: .command, menuOpen: true) == nil)
        }
        for (punctuation, direction) in [(UInt16(43), GridNavigationDirection.left), (47, .right)] {
            assert(PreviewKeyboardAction.direction(keyCode: punctuation, modifiers: []) == direction)
            assert(PreviewKeyboardAction.direction(keyCode: punctuation, modifiers: .numericPad) == direction)
            assert(PreviewKeyboardAction.direction(keyCode: punctuation, modifiers: [], editingText: true) == nil)
            assert(PreviewKeyboardAction.direction(keyCode: punctuation, modifiers: [], menuOpen: true) == nil)
            for flags: NSEvent.ModifierFlags in [.command, .shift, .option, .control] {
                assert(PreviewKeyboardAction.direction(keyCode: punctuation, modifiers: flags) == nil)
            }
        }
        assert(GridKeyboardNavigation.destination(from: order[4], direction: .left, order: order, columns: 3) == order[3])
        assert(GridKeyboardNavigation.destination(from: order[4], direction: .right, order: order, columns: 3) == order[5])
        assert(GridKeyboardNavigation.destination(from: order[4], direction: .up, order: order, columns: 3) == order[1])
        assert(GridKeyboardNavigation.destination(from: order[4], direction: .down, order: order, columns: 3) == order[7])
        assert(GridKeyboardNavigation.destination(from: order[0], direction: .left, order: order, columns: 3) == order[0])
        assert(GridKeyboardNavigation.destination(from: order[7], direction: .right, order: order, columns: 3) == order[7])
        let filtered = [order[1], order[5], order[7]]
        assert(GridKeyboardNavigation.destination(from: order[5], direction: .right, order: filtered, columns: 2) == order[7])
        assert(GridKeyboardNavigation.destination(from: order[0], direction: .right, order: filtered, columns: 2) == nil)
        print("PASS: Command-arrows navigate the grid and plain comma/period navigate left/right; normal arrows, text editing, menus and other modifier combinations stay protected")
    }
}
