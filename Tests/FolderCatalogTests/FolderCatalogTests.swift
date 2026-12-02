import Foundation

@main
struct FolderCatalogTests {
    static let scanner = MediaScanner()
    static let now = Date()

    static func reconciled(_ root: URL, previous: LibraryState? = nil) async throws -> LibraryState {
        var state = try FolderCatalog.load(root: root, previous: previous)
        let files = try await scanner.scan(folder: root, previous: state.library.items, includeSubfolders: true)
        state.reconcileFolder(files, at: now)
        return state
    }
    static func create(_ root: URL, _ filename: String) throws {
        let file = root.appendingPathComponent(filename)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("fixture-\(filename)".utf8).write(to: file)
    }
    static func rating(_ state: LibraryState, _ name: String) -> Int? { state.library.items.first { $0.filename == name }?.rating }
    static func expectError(_ body: () throws -> Void) {
        do { try body(); assertionFailure("Expected safe refusal") } catch { }
    }

    static func main() async throws {
        let fixture = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-folder-tests-\(UUID())", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: fixture) }
        // A fresh import must save even when a basename begins with a variation
        // selector (which joins the CSV opening quote into a Swift Character).
        let unicodeRoot = fixture.appendingPathComponent("unicode", isDirectory: true)
        let unicodeNames = ["\u{FE0F}photo.jpg", "nested/\u{FE0F}clip.mp4", "nested/\u{0301}image.jpg"]
        for name in unicodeNames { try create(unicodeRoot, name) }
        try FolderCatalog.save(FolderCatalog.load(root: unicodeRoot), root: unicodeRoot)
        var unicodeState = try await reconciled(unicodeRoot)
        assert(unicodeState.library.items.count == 3)
        for index in unicodeState.library.items.indices { unicodeState.library.items[index].rating = 5 }
        try FolderCatalog.save(unicodeState, root: unicodeRoot)
        let unicodeReloaded = try FolderCatalog.load(root: unicodeRoot)
        assert(Set(unicodeReloaded.library.items.map(\.filename)) == Set(unicodeNames))
        assert(unicodeReloaded.library.items.allSatisfy { $0.rating == 5 })
        unicodeState.remove(Set(unicodeState.library.items.map(\.id)), at: now)
        try FolderCatalog.save(unicodeState, root: unicodeRoot)
        let unicodeDeleted = try FolderCatalog.load(root: unicodeRoot)
        assert(unicodeDeleted.library.items.isEmpty && unicodeDeleted.deleted.records.count == 3)
        print("PASS: fresh import, per-folder persistence and archive preserve filenames with leading Unicode marks")

        let root = fixture.appendingPathComponent("root", isDirectory: true)
        for name in ["root.jpg", "a/one.jpg", "a/deep/two.jpg", "b/other.jpg"] { try create(root, name) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
        var legacy = Library()
        legacy.includeSubfolders = true
        legacy.items = try await scanner.scan(folder: root, previous: [], includeSubfolders: true)
        let people = legacy.categories[1]
        for index in legacy.items.indices {
            legacy.items[index].rating = legacy.items[index].filename == "a/deep/two.jpg" ? 3 : 4
            legacy.items[index].labels[people.id.uuidString] = ["Alice", "Bob"]
            legacy.items[index].notes = "Keep this note"
        }
        try LibraryDisk.saveState(LibraryState(library: legacy, deleted: DeletedArchive()), root: root)
        var state = try FolderCatalog.load(root: root)
        try FolderCatalog.save(state, root: root)
        assert(tryLoad(root).library.items.map(\.filename) == ["root.jpg"])
        let a = root.appendingPathComponent("a", isDirectory: true)
        let deep = a.appendingPathComponent("deep", isDirectory: true)
        assert(tryLoad(a).library.items.map(\.filename) == ["one.jpg"])
        assert(tryLoad(deep).library.items.map(\.filename) == ["two.jpg"])
        assert(FileManager.default.fileExists(atPath: root.appendingPathComponent("empty/.gallery/gallery.csv").path))
        assert(FileManager.default.fileExists(atPath: root.appendingPathComponent(".gallery/tree-migration-original/gallery.csv").path))
        let reloaded = try FolderCatalog.load(root: root)
        assert(reloaded.library.items.count == 4)
        print("PASS: legacy aggregate migrates to direct-file CSVs, including empty folders and an original backup")

        var child = try FolderCatalog.load(root: a)
        let childIndex = child.library.items.firstIndex { $0.filename == "one.jpg" }!
        child.library.items[childIndex].rating = 2
        try FolderCatalog.save(child, root: a)
        state = try FolderCatalog.load(root: root)
        assert(rating(state, "a/one.jpg") == 2)
        let parentIndex = state.library.items.firstIndex { $0.filename == "a/one.jpg" }!
        state.library.items[parentIndex].rating = 5
        try FolderCatalog.save(state, root: root)
        assert(rating(tryLoad(a), "one.jpg") == 5)
        print("PASS: child CSV is authoritative, and parent edits write back to the owning folder")

        let moved = fixture.appendingPathComponent("moved", isDirectory: true)
        try FileManager.default.moveItem(at: a, to: moved)
        var parentAfterMove = try await reconciled(root, previous: state)
        assert(parentAfterMove.library.items.count == 2 && parentAfterMove.deleted.records.count == 2)
        try FolderCatalog.save(parentAfterMove, root: root)
        assert(!FileManager.default.fileExists(atPath: a.path))
        let movedState = try await reconciled(moved)
        assert(rating(movedState, "one.jpg") == 5 && rating(movedState, "deep/two.jpg") == 3)
        let movedPeople = movedState.library.categories.first { $0.name == people.name }!
        assert(movedState.library.items.allSatisfy { $0.values(for: movedPeople) == ["Alice", "Bob"] && $0.notes == "Keep this note" })
        let attached = root.appendingPathComponent("b/attached", isDirectory: true)
        try FileManager.default.moveItem(at: moved, to: attached)
        parentAfterMove = try await reconciled(root, previous: parentAfterMove)
        assert(parentAfterMove.library.items.count == 4 && parentAfterMove.deleted.records.isEmpty)
        assert(rating(parentAfterMove, "b/attached/one.jpg") == 5)
        try FolderCatalog.save(parentAfterMove, root: root)
        print("PASS: moved folder carries its classifications, rejoins another subtree and does not recreate its old path")

        try FileManager.default.removeItem(at: attached.appendingPathComponent("one.jpg"))
        var deleted = try await reconciled(root, previous: parentAfterMove)
        try FolderCatalog.save(deleted, root: root)
        let localDeleted = tryLoad(attached)
        assert(localDeleted.deleted.records.count == 1 && localDeleted.deleted.records[0].item.filename == "one.jpg")
        assert(localDeleted.deleted.records[0].item.rating == 5)
        // Unix timestamp serialization may round Date's sub-microsecond precision.
        assert(abs(localDeleted.deleted.records[0].deletedAt.timeIntervalSince(now)) < 0.000001)
        assert(tryLoad(root).deleted.records.isEmpty)
        deleted.deleted.expire(at: now.addingTimeInterval(DeletedArchive.retention))
        try FolderCatalog.save(deleted, root: root)
        assert(tryLoad(attached).deleted.records.isEmpty)
        print("PASS: external deletion goes to its own folder archive with the original seven-day deadline")

        let copied = fixture.appendingPathComponent("copied", isDirectory: true)
        try FileManager.default.copyItem(at: attached.appendingPathComponent("deep"), to: copied)
        let copiedState = try await reconciled(copied)
        assert(rating(copiedState, "two.jpg") == 3)
        try FolderCatalog.save(copiedState, root: copied)
        let replacement = fixture.appendingPathComponent("replacement.jpg")
        let original = copied.appendingPathComponent("two.jpg")
        try FileManager.default.copyItem(at: original, to: replacement)
        try FileManager.default.removeItem(at: original)
        try FileManager.default.moveItem(at: replacement, to: original)
        let replaced = try await reconciled(copied)
        assert(rating(replaced, "two.jpg") == 0)
        assert(replaced.deleted.records.first?.item.rating == 3)
        print("PASS: copied folder can rebind matching files; same-path file replacement does not inherit a rating")

        let foreign = fixture.appendingPathComponent("foreign", isDirectory: true)
        try create(foreign, "import.jpg")
        var foreignState = try await reconciled(foreign)
        foreignState.library.categories[2].kind = .multiSelect
        let foreignCategory = foreignState.library.categories[2]
        foreignState.library.items[0].labels[foreignCategory.id.uuidString] = ["one", "two"]
        foreignState.library.items[0].rating = 2
        try FolderCatalog.save(foreignState, root: foreign)
        let imported = root.appendingPathComponent("imported", isDirectory: true)
        try FileManager.default.moveItem(at: foreign, to: imported)
        let importBefore = try Data(contentsOf: LibraryDisk.metadataURL(root: imported))
        try FolderCatalog.save(deleted, root: root) // An edit from a snapshot taken before the import.
        let importAfter = try Data(contentsOf: LibraryDisk.metadataURL(root: imported))
        assert(importAfter == importBefore)
        let joined = try await reconciled(root)
        let importedItem = joined.library.items.first { $0.filename == "imported/import.jpg" }!
        assert(importedItem.rating == 2)
        assert(joined.library.categories.filter { $0.name == "위치" }.count == 1)
        assert(joined.library.categories.contains { $0.name == "위치" && $0.kind == .multiSelect && importedItem.values(for: $0) == ["one", "two"] })
        let rootProperties = tryLoad(root).library.categories
        let importedProperties = tryLoad(imported).library.categories
        try FolderCatalog.save(joined, root: root)
        assert(tryLoad(root).library.categories == rootProperties)
        assert(tryLoad(imported).library.categories == importedProperties)
        print("PASS: newly imported folder keeps its CSV; same-name mixed types merge only for display")

        let schemaRoot = fixture.appendingPathComponent("schemas", isDirectory: true)
        let schemaChild = schemaRoot.appendingPathComponent("child", isDirectory: true)
        try create(schemaRoot, "parent.jpg")
        try create(schemaChild, "child.jpg")
        let parentShared = Category(name: "Shared", kind: .singleSelect, options: ["parent-unused"])
        let childShared = Category(name: "Shared", kind: .multiSelect, options: ["child-unused"])
        let parentOnly = Category(name: "Parent only", kind: .singleSelect)
        var childOnly = Category(name: "Child only", kind: .multiSelect)
        childOnly.id = parentOnly.id // Names, not copied UUIDs, determine the displayed union.
        var parentLibrary = Library(categories: [Category(name: "별점", kind: .rating), parentShared, parentOnly])
        var childLibrary = Library(categories: [Category(name: "별점", kind: .rating), childOnly, childShared])
        parentLibrary.includeSubfolders = true; childLibrary.includeSubfolders = true
        parentLibrary.items = try await scanner.scan(folder: schemaRoot, previous: [], includeSubfolders: false)
        childLibrary.items = try await scanner.scan(folder: schemaChild, previous: [], includeSubfolders: false)
        parentLibrary.items[0].labels[parentShared.id.uuidString] = ["parent-value"]
        parentLibrary.items[0].labels[parentOnly.id.uuidString] = ["P"]
        childLibrary.items[0].labels[childShared.id.uuidString] = ["child-one", "child-two"]
        childLibrary.items[0].labels[childOnly.id.uuidString] = ["C"]
        try LibraryDisk.saveState(LibraryState(library: parentLibrary, deleted: DeletedArchive()), root: schemaRoot)
        try LibraryDisk.saveState(LibraryState(library: childLibrary, deleted: DeletedArchive()), root: schemaChild)
        let parentSchemaBefore = tryLoad(schemaRoot).library.categories
        let childSchemaBefore = tryLoad(schemaChild).library.categories
        var schemaState = try await reconciled(schemaRoot)
        assert(Set(schemaState.library.categories.map(\.name)) == ["별점", "Shared", "Parent only", "Child only"])
        let shared = schemaState.library.categories.first { $0.name == "Shared" }!
        assert(shared.kind == .multiSelect)
        assert(schemaState.library.items.first { $0.filename == "child/child.jpg" }!.values(for: shared) == ["child-one", "child-two"])
        try FolderCatalog.save(schemaState, root: schemaRoot)
        assert(tryLoad(schemaRoot).library.categories == parentSchemaBefore)
        assert(tryLoad(schemaChild).library.categories == childSchemaBefore)
        let parentBytes = try Data(contentsOf: LibraryDisk.metadataURL(root: schemaRoot))
        let childBytes = try Data(contentsOf: LibraryDisk.metadataURL(root: schemaChild))
        schemaState = try await reconciled(schemaRoot, previous: schemaState)
        try FolderCatalog.save(schemaState, root: schemaRoot)
        let repeatedParentBytes = try Data(contentsOf: LibraryDisk.metadataURL(root: schemaRoot))
        let repeatedChildBytes = try Data(contentsOf: LibraryDisk.metadataURL(root: schemaChild))
        assert(repeatedParentBytes == parentBytes)
        assert(repeatedChildBytes == childBytes)

        schemaState.library.items[schemaState.library.items.firstIndex { $0.filename == "parent.jpg" }!].rating = 5
        try FolderCatalog.save(schemaState, root: schemaRoot)
        let untouchedChildBytes = try Data(contentsOf: LibraryDisk.metadataURL(root: schemaChild))
        assert(untouchedChildBytes == childBytes)
        let created = Category(name: "Created at root", kind: .singleSelect)
        schemaState.library.categories.append(created)
        try FolderCatalog.save(schemaState, root: schemaRoot)
        assert(tryLoad(schemaRoot).library.categories.contains { $0.name == created.name })
        assert(!tryLoad(schemaChild).library.categories.contains { $0.name == created.name })
        schemaState = try await reconciled(schemaRoot)
        let displayParentOnly = schemaState.library.categories.first { $0.name == parentOnly.name }!
        let childItemIndex = schemaState.library.items.firstIndex { $0.filename == "child/child.jpg" }!
        schemaState.library.items[childItemIndex].labels[displayParentOnly.id.uuidString] = ["child-specific-value"]
        schemaState.library.items[childItemIndex].labels[shared.id.uuidString]!.append("child-new-value")
        schemaState.replaceOption("child-unused", with: "renamed-unused", in: shared)
        try FolderCatalog.save(schemaState, root: schemaRoot)
        let parentResult = tryLoad(schemaRoot).library
        let childResult = tryLoad(schemaChild).library
        assert(parentResult.categories.first { $0.name == "Shared" }!.kind == .singleSelect)
        assert(parentResult.categories.first { $0.name == "Shared" }!.options == parentSchemaBefore.first { $0.name == "Shared" }!.options)
        assert(childResult.categories.first { $0.name == "Shared" }!.options.contains("renamed-unused"))
        assert(!childResult.categories.first { $0.name == "Shared" }!.options.contains("parent-unused"))
        assert(!parentResult.categories.first { $0.name == parentOnly.name }!.options.contains("child-specific-value"))
        assert(childResult.categories.contains { $0.name == parentOnly.name })
        assert(!childResult.categories.contains { $0.name == created.name })
        print("PASS: the display union preserves each folder's IDs, schema, order, options and types; edits stay with their owning files")
        schemaState = try await reconciled(schemaRoot)
        let rootDisplay = FolderCatalog.displayLibrary(schemaState.library, folders: [""])
        let childDisplay = FolderCatalog.displayLibrary(schemaState.library, folders: ["child"])
        let rootShared = rootDisplay.categories.first { $0.name == "Shared" }!
        let childSharedDisplay = childDisplay.categories.first { $0.name == "Shared" }!
        assert(rootShared.kind == .singleSelect && childSharedDisplay.kind == .multiSelect)
        assert(!rootDisplay.options(for: rootShared).contains("child-one"))
        assert(!childDisplay.options(for: childSharedDisplay).contains("parent-value"))
        assert(!rootDisplay.categories.contains { $0.name == "Child only" })
        let detachedChild = fixture.appendingPathComponent("detached-child", isDirectory: true)
        try FileManager.default.moveItem(at: schemaChild, to: detachedChild)
        let afterDetach = try await reconciled(schemaRoot, previous: schemaState)
        assert(!afterDetach.library.categories.contains { $0.name == "Child only" })
        assert(!afterDetach.library.categories.first { $0.name == "Shared" }!.options.contains("child-one"))
        assert(afterDetach.deleted.records.count == 1)
        try FolderCatalog.save(afterDetach, root: schemaRoot)
        let reopenedAfterDetach = try await reconciled(schemaRoot)
        assert(!reopenedAfterDetach.library.categories.contains { $0.name == "Child only" })
        assert(!tryLoad(schemaRoot).library.categories.contains { $0.name == "Child only" })
        let detachedState = try await reconciled(detachedChild)
        assert(detachedState.library.categories.contains { $0.name == "Child only" })
        assert(detachedState.library.items[0].values(for: detachedState.library.categories.first { $0.name == "Shared" }!).contains("child-new-value"))
        print("PASS: folder-scoped options exclude siblings; moving a folder removes its people/properties while its seven-day archive stays separate")

        try await mixedPropertyEditing(in: fixture)

        let rootBefore = try Data(contentsOf: LibraryDisk.metadataURL(root: root))
        let childCSV = LibraryDisk.metadataURL(root: attached)
        let childBefore = try Data(contentsOf: childCSV)
        try Data("corrupt CSV".utf8).write(to: childCSV)
        expectError { _ = try FolderCatalog.load(root: root) }
        expectError { try FolderCatalog.save(deleted, root: root) }
        let rootAfter = try Data(contentsOf: LibraryDisk.metadataURL(root: root))
        assert(rootAfter == rootBefore)
        let corruptAfter = try Data(contentsOf: childCSV)
        assert(corruptAfter == Data("corrupt CSV".utf8))
        try childBefore.write(to: childCSV)
        print("PASS: corrupt child CSV prevents a tree write without changing either catalog")

        let replayRoot = fixture.appendingPathComponent("replay", isDirectory: true)
        try create(replayRoot, "nested/item.jpg")
        let replayState = try await reconciled(replayRoot)
        try FolderCatalog.save(replayState, root: replayRoot)
        let nested = replayRoot.appendingPathComponent("nested", isDirectory: true)
        var nestedState = tryLoad(nested)
        nestedState.library.items[0].rating = 4
        let rootState = tryLoad(replayRoot)
        let writes: [[String: String]] = try [("nested", nested, nestedState), ("", replayRoot, rootState)].map { path, url, state in
            let values = try url.resourceValues(forKeys: [.creationDateKey])
            return ["directory": path, "identity": try FileDeletionValidation.identity(at: url, creationDate: values.creationDate),
                    "catalog": state.library.catalogCSV(), "archive": state.deleted.csv()]
        }
        let pending = replayRoot.appendingPathComponent(".gallery/folders-pending.json")
        try JSONSerialization.data(withJSONObject: writes).write(to: pending)
        try LibraryDisk.saveState(nestedState, root: nested) // Simulated interruption after one folder.
        let replayed = try FolderCatalog.load(root: replayRoot)
        assert(rating(replayed, "nested/item.jpg") == 4)
        assert(!FileManager.default.fileExists(atPath: pending.path))
        try JSONSerialization.data(withJSONObject: writes).write(to: pending)
        let escaped = fixture.appendingPathComponent("escaped", isDirectory: true)
        try FileManager.default.moveItem(at: nested, to: escaped)
        try FileManager.default.createSymbolicLink(at: nested, withDestinationURL: escaped)
        let replayRootBefore = try Data(contentsOf: LibraryDisk.metadataURL(root: replayRoot))
        expectError { _ = try FolderCatalog.load(root: replayRoot) }
        let replayRootAfter = try Data(contentsOf: LibraryDisk.metadataURL(root: replayRoot))
        assert(replayRootAfter == replayRootBefore)
        assert(FileManager.default.fileExists(atPath: pending.path))
        print("PASS: interrupted tree writes replay safely; moved/symlinked targets preserve the journal and existing CSVs")
    }

    static func mixedPropertyEditing(in fixture: URL) async throws {
        let root = fixture.appendingPathComponent("mixed-editing", isDirectory: true)
        let multiFolder = root.appendingPathComponent("multi", isDirectory: true)
        let missingMultiFolder = root.appendingPathComponent("missing-multi", isDirectory: true)
        let missingSingleFolder = root.appendingPathComponent("missing-single", isDirectory: true)
        for folder in [root, multiFolder, missingMultiFolder, missingSingleFolder] { try create(folder, "photo.jpg") }
        let single = Category(name: "Shared", kind: .singleSelect, options: ["single-old", "single-unused"])
        let multi = Category(name: "Shared", kind: .multiSelect, options: ["multi-old", "multi-unused"])
        for folder in [root, multiFolder, missingMultiFolder, missingSingleFolder] {
            var library = Library(categories: [Category(name: "별점", kind: .rating)])
            library.items = try await scanner.scan(folder: folder, previous: [], includeSubfolders: false)
            if folder == root {
                library.categories.append(single)
                library.items[0].labels[single.id.uuidString] = ["single-old"]
            } else if folder == multiFolder {
                library.categories.append(multi)
                library.items[0].labels[multi.id.uuidString] = ["multi-old", "keep"]
            }
            try LibraryDisk.saveState(LibraryState(library: library, deleted: DeletedArchive()), root: folder)
        }
        var state = try await reconciled(root)
        let shared = state.library.categories.first { $0.name == "Shared" }!
        assert(shared.kind == .multiSelect)
        assert(FolderCatalog.selectionKind(for: shared, folder: "", in: state.library) == .singleSelect)
        assert(FolderCatalog.selectionKind(for: shared, folder: "multi", in: state.library) == .multiSelect)
        assert(FolderCatalog.selectionKind(for: shared, folder: "missing-multi", in: state.library) == .multiSelect)
        let selected = Set(state.library.items.filter { $0.folderPath != "missing-single" }.map(\.id))
        state.library = FolderCatalog.applyingLabel("chosen", to: selected, category: shared, in: state.library)
        assert(state.library.items.first { $0.folderPath.isEmpty }!.values(for: shared) == ["chosen"])
        assert(state.library.items.first { $0.folderPath == "multi" }!.values(for: shared) == ["multi-old", "keep", "chosen"])
        try FolderCatalog.save(state, root: root)
        state = try FolderCatalog.load(root: root, previous: state)
        state.library = FolderCatalog.applyingLabel("second", to: selected, category: shared, in: state.library)
        try FolderCatalog.save(state, root: root)
        let singleResult = tryLoad(root).library
        let multiResult = tryLoad(multiFolder).library
        let missingMultiResult = tryLoad(missingMultiFolder).library
        let localSingle = singleResult.categories.first { $0.name == "Shared" }!
        let localMulti = multiResult.categories.first { $0.name == "Shared" }!
        let createdMulti = missingMultiResult.categories.first { $0.name == "Shared" }!
        assert(localSingle.kind == .singleSelect && localSingle.id == single.id)
        assert(singleResult.items[0].values(for: localSingle) == ["second"])
        assert(localMulti.kind == .multiSelect && localMulti.id == multi.id)
        assert(multiResult.items[0].values(for: localMulti) == ["multi-old", "keep", "chosen", "second"])
        assert(createdMulti.kind == .multiSelect)
        assert(missingMultiResult.items[0].values(for: createdMulti) == ["chosen", "second"])
        assert(!localSingle.options.contains("multi-unused"))
        assert(!localMulti.options.contains("single-unused"))
        assert(!createdMulti.options.contains("single-unused") && !createdMulti.options.contains("multi-unused"))
        state = try FolderCatalog.load(root: root, previous: state)
        let options = state.library.options(for: state.library.categories.first { $0.name == "Shared" }!)
        assert(["single-unused", "multi-unused", "chosen", "second"].allSatisfy(options.contains))
        print("PASS: mixed-owner edits replace each local single value and append each local multi value without changing either schema or copying unused suggestions")

        // The editor can show single-select when the selected owners are single
        // and missing, even though an unselected sibling makes the global union multi.
        let selectedScope = FolderCatalog.displayLibrary(state.library, folders: ["", "missing-single"])
        let singleDisplay = selectedScope.categories.first { $0.name == "Shared" }!
        assert(singleDisplay.kind == .singleSelect)
        let singleSelection = Set(state.library.items.filter { $0.folderPath.isEmpty || $0.folderPath == "missing-single" }.map(\.id))
        state.library = FolderCatalog.applyingLabel("new-single", to: singleSelection, category: singleDisplay, in: state.library)
        try FolderCatalog.save(state, root: root)
        state = try FolderCatalog.load(root: root, previous: state)
        state.library = FolderCatalog.applyingLabel("replacement", to: singleSelection, category: singleDisplay, in: state.library)
        try FolderCatalog.save(state, root: root)
        let missingSingleResult = tryLoad(missingSingleFolder).library
        let createdSingle = missingSingleResult.categories.first { $0.name == "Shared" }!
        assert(createdSingle.kind == .singleSelect)
        assert(missingSingleResult.items[0].values(for: createdSingle) == ["replacement"])
        assert(tryLoad(multiFolder).library.items[0].values(for: localMulti) == ["multi-old", "keep", "chosen", "second"])
        print("PASS: a missing owner column adopts the selected editor's type, independently of unrelated siblings")
    }

    static func tryLoad(_ root: URL) -> LibraryState { try! LibraryDisk.loadState(root: root) }
}
