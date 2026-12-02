import AppKit

@main
struct MetadataUndoTests {
    static func verifyPhotosCatalogLocation(in root: URL) throws {
        let manager = FileManager.default
        let fixture = root.appendingPathComponent(".photos-location-tests", isDirectory: true)
        let legacy = fixture.appendingPathComponent("old-project/Photos", isDirectory: true)
        let destination = fixture.appendingPathComponent("Support/Gallery/Photos", isDirectory: true)
        try manager.createDirectory(at: legacy.appendingPathComponent(".gallery"), withIntermediateDirectories: true)
        let bytes = Data("synthetic classification data".utf8)
        let pending = Data("synthetic pending recovery".utf8)
        try bytes.write(to: legacy.appendingPathComponent(".gallery/gallery.csv"))
        try pending.write(to: legacy.appendingPathComponent(".gallery/pending-write.json"))
        let resolved = try PhotosCatalogLocation.prepare(destination: destination, legacyDirectories: [legacy])
        assert(resolved == destination)
        assert(!manager.fileExists(atPath: legacy.path))
        let moved = try Data(contentsOf: destination.appendingPathComponent(".gallery/gallery.csv"))
        let movedPending = try Data(contentsOf: destination.appendingPathComponent(".gallery/pending-write.json"))
        assert(moved == bytes && movedPending == pending)

        try manager.createDirectory(at: legacy, withIntermediateDirectories: true)
        let other = Data("another catalog must stay untouched".utf8)
        try other.write(to: legacy.appendingPathComponent("other.data"))
        _ = try PhotosCatalogLocation.prepare(destination: destination, legacyDirectories: [legacy])
        let preserved = try Data(contentsOf: destination.appendingPathComponent(".gallery/gallery.csv"))
        let preservedOther = try Data(contentsOf: legacy.appendingPathComponent("other.data"))
        assert(preserved == bytes && preservedOther == other)

        let fresh = fixture.appendingPathComponent("fresh/Photos", isDirectory: true)
        _ = try PhotosCatalogLocation.prepare(destination: fresh, legacyDirectories: [])
        assert(manager.fileExists(atPath: fresh.path))
        let invalid = fixture.appendingPathComponent("not-a-folder")
        try bytes.write(to: invalid)
        let rejected = fixture.appendingPathComponent("rejected/Photos", isDirectory: true)
        do {
            _ = try PhotosCatalogLocation.prepare(destination: rejected, legacyDirectories: [invalid])
            assertionFailure("Invalid legacy locations must not be consumed")
        } catch { }
        let retained = try Data(contentsOf: invalid)
        assert(retained == bytes && !manager.fileExists(atPath: rejected.path))
        print("PASS: Photos catalogs migrate with recovery files, never overwrite an existing destination, and keep invalid legacy data intact")
    }

    @MainActor
    static func waitForScan(_ store: GalleryStore) async throws {
        let deadline = Date().addingTimeInterval(10)
        while store.scanning && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        assert(!store.scanning && !store.locked, store.error ?? "Scan did not finish")
    }

    @MainActor
    static func main() async throws {
        _ = NSApplication.shared
        guard let index = CommandLine.arguments.firstIndex(of: "--library"), CommandLine.arguments.indices.contains(index + 1) else {
            fatalError("An isolated fixture folder is required")
        }
        let root = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
        try verifyPhotosCatalogLocation(in: root)
        let child = root.appendingPathComponent("child", isDirectory: true)
        let sibling = root.appendingPathComponent("sibling", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        for folder in [child, sibling] { try Data("synthetic image fixture".utf8).write(to: folder.appendingPathComponent("photo.jpg")) }
        let seed = Library()
        var archivedItem = MediaItem(filename: "already-removed.jpg", fileIdentity: "synthetic-removed-file", kind: .photo,
                                     size: 1, modified: Date(), rating: 2, available: false)
        archivedItem.labels[seed.categories[1].id.uuidString] = ["Archived"]
        try LibraryDisk.saveState(LibraryState(library: seed,
            deleted: DeletedArchive(categories: seed.categories, records: [DeletedRecord(item: archivedItem, deletedAt: Date())])), root: child)
        let store = GalleryStore()
        try await waitForScan(store)
        assert(!store.canUndoMetadata && !store.canRedoMetadata)
        let first = store.library.items.first { $0.filename == "child/photo.jpg" }!.id
        let siblingBytes = try Data(contentsOf: LibraryDisk.metadataURL(root: sibling))
        store.selection = [first]
        store.setRating(4)
        assert(store.canUndoMetadata && store.undoMetadataTitle.contains("별점"))
        store.undoMetadata()
        assert(store.library.items.first { $0.id == first }!.rating == 0 && store.canRedoMetadata)
        store.redoMetadata()
        assert(store.library.items.first { $0.id == first }!.rating == 4 && store.canUndoMetadata)
        let unchangedSibling = try Data(contentsOf: LibraryDisk.metadataURL(root: sibling))
        assert(unchangedSibling == siblingBytes)

        let other = store.library.items.first { $0.id != first }!.id
        store.selection = [first, other]
        assert(store.setRating(3, itemID: first))
        assert(store.library.items.first { $0.id == first }!.rating == 3)
        assert(store.library.items.first { $0.id == other }!.rating == 0)
        store.query.unratedOnly = true
        store.selection = []
        assert(!store.visibleOrder.contains(first))
        assert(store.setRating(0, itemID: first))
        assert(store.visibleOrder.contains(first), "The preview can clear a rating even after its item leaves the active filter")
        assert(!store.setRating(5, itemID: UUID()))
        store.undoMetadata()
        assert(store.library.items.first { $0.id == first }!.rating == 3)
        store.undoMetadata()
        assert(store.library.items.first { $0.id == first }!.rating == 4)
        store.query = MediaQuery()
        store.selection = [first]
        print("PASS: preview ratings affect only the displayed item, survive selection/filter changes and support metadata Undo")

        let people = store.inspectorProperties.first { $0.name == "사람" }!
        store.addLabel("Alice", category: people)
        store.addLabel("Bob", category: people)
        store.undoMetadata()
        assert(store.library.items.first { $0.id == first }!.values(for: people) == ["Alice"])
        store.undoMetadata()
        assert(store.library.items.first { $0.id == first }!.values(for: people).isEmpty)
        store.redoMetadata()
        store.renameOption("Alice", to: "Alicia", category: people)
        assert(!store.canRedoMetadata)
        store.undoMetadata()
        assert(store.library.items.first { $0.id == first }!.values(for: people) == ["Alice"])
        store.redoMetadata()
        assert(store.library.items.first { $0.id == first }!.values(for: people) == ["Alicia"])
        store.deleteOption("Alicia", category: people)
        assert(store.library.items.first { $0.id == first }!.values(for: people).isEmpty)
        store.undoMetadata()
        assert(store.library.items.first { $0.id == first }!.values(for: people) == ["Alicia"])
        store.addLabel("Archived", category: people)
        store.renameOption("Archived", to: "Archive renamed", category: people)
        let changedArchive = try LibraryDisk.loadState(root: child).deleted
        assert(changedArchive.records[0].item.values(for: changedArchive.categories.first { $0.name == "사람" }!) == ["Archive renamed"])
        store.undoMetadata()
        let restoredArchive = try LibraryDisk.loadState(root: child).deleted
        assert(restoredArchive.records[0].item.values(for: restoredArchive.categories.first { $0.name == "사람" }!) == ["Archived"])
        assert(restoredArchive.records[0].item.rating == 2)
        print("PASS: rating, people and option edits undo/redo in the owner CSV; a new edit clears redo without touching a sibling CSV")

        store.selectFolderFilter("child")
        assert(store.addCategory("Custom"))
        let custom = store.editableProperties.first { $0.name == "Custom" }!
        store.addLabel("Value", category: custom)
        store.renameCategory(custom, to: "Renamed")
        store.undoMetadata()
        let restored = store.editableProperties.first { $0.name == "Custom" }!
        assert(store.library.items.first { $0.id == first }!.values(for: restored) == ["Value"])
        store.redoMetadata()
        let renamed = store.editableProperties.first { $0.name == "Renamed" }!
        store.removeCategory(renamed)
        assert(!store.editableProperties.contains { $0.name == "Renamed" })
        store.undoMetadata()
        let undeleted = store.editableProperties.first { $0.name == "Renamed" }!
        assert(store.library.items.first { $0.id == first }!.values(for: undeleted) == ["Value"])
        print("PASS: schema rename/removal undo restores the folder-local property and its values through merged display-ID changes")

        // Own writes trigger FSEvents too; history must survive the resulting scan.
        try await Task.sleep(nanoseconds: 2_500_000_000)
        try await waitForScan(store)
        assert(store.canUndoMetadata)
        store.rescan()
        assert(!store.canUndoMetadata && !store.canRedoMetadata)
        try await waitForScan(store)
        store.selection = [first]
        store.setRating(2)
        assert(store.canUndoMetadata)
        // A new unfinished journal causes replay validation to fail, without
        // consuming the command or replacing any CSV. Remove only our fixture.
        let pending = child.appendingPathComponent(".gallery/pending-write.json")
        try Data("synthetic unfinished write".utf8).write(to: pending)
        store.undoMetadata()
        assert(store.canUndoMetadata && !store.canRedoMetadata)
        assert(store.library.items.first { $0.id == first }!.rating == 2)
        try FileManager.default.removeItem(at: pending)
        store.undoMetadata()
        assert(store.library.items.first { $0.id == first }!.rating == 4 && store.canRedoMetadata)
        print("PASS: own-save watcher scans preserve history, manual refresh resets it, and a failed replay retains the Undo command")

        store.redoMetadata()
        let beforeExternal = try LibraryDisk.loadState(root: child)
        var external = beforeExternal
        external.library.items[0].rating = 1
        try LibraryDisk.saveState(external, root: child)
        store.undoMetadata()
        assert(!store.canUndoMetadata && !store.canRedoMetadata)
        try await waitForScan(store)
        assert(store.library.items.first { $0.id == first }!.rating == 1)
        store.selection = [first]
        store.setRating(3)
        try FileManager.default.removeItem(at: child.appendingPathComponent("photo.jpg"))
        store.undoMetadata()
        assert(!store.canUndoMetadata && !store.canRedoMetadata)
        try await waitForScan(store)
        assert(!store.library.items.contains { $0.id == first })
        assert(store.deletedRecordCount == 2)
        print("PASS: external CSV changes and immediate external media deletion invalidate history and never recreate deleted media records")

        let remaining = store.library.items[0].id
        store.selectFolderFilter(nil)
        store.selection = [remaining]
        for value in 0..<25 { store.setRating(value % 6) }
        var undoCount = 0
        while store.canUndoMetadata { store.undoMetadata(); undoCount += 1 }
        assert(undoCount == 20 && store.canRedoMetadata)
        store.openLibrary(sibling, rememberSelection: false, recordRecent: false)
        try await waitForScan(store)
        assert(!store.canUndoMetadata && !store.canRedoMetadata)
        print("PASS: history is bounded to twenty commands and resets when switching libraries")
    }
}
