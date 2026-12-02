import Foundation

@main
struct FolderWatcherTests {
    @MainActor
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = root.appendingPathComponent("nested/deep", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var changes = 0
        guard let watcher = FolderWatcher(folder: root, onChange: { changes += 1 }) else {
            fatalError("Failed to start folder watcher")
        }
        defer { watcher.cancel() }
        // Let events from fixture creation settle before changing only a deep file.
        try await Task.sleep(nanoseconds: 1_500_000_000)
        changes = 0
        try Data([1]).write(to: nested.appendingPathComponent("new.jpg"))
        for _ in 0..<60 {
            if changes > 0 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        assert(changes > 0, "Deep folder changes were not observed")
        watcher.cancel()
        try await Task.sleep(nanoseconds: 500_000_000)
        let stoppedCount = changes
        try Data([2]).write(to: nested.appendingPathComponent("new.jpg"))
        try await Task.sleep(nanoseconds: 1_500_000_000)
        assert(changes == stoppedCount, "Cancelled watcher still delivered changes")
        print("PASS: recursive folder change notifications and watcher cancellation")
    }
}
