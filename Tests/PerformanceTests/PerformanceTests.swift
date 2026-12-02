import AppKit
import ImageIO
import Photos

@main
struct PerformanceTests {
    static func verifyPreviewQualityAndSettings() {
        let local = PhotosThumbnailRequest.options(fit: false, allowListDownloads: false)
        assert(!local.isNetworkAccessAllowed && local.deliveryMode == .opportunistic && local.resizeMode == .exact)
        assert(PhotosThumbnailRequest.options(fit: false, allowListDownloads: true).isNetworkAccessAllowed)
        assert(PhotosThumbnailRequest.options(fit: true, allowListDownloads: false).isNetworkAccessAllowed)
        func key(_ size: Int, _ fit: Bool, _ network: Bool) -> String {
            PhotosThumbnailRequest.key(identifier: "fixture", revision: 1, size: size, fit: fit, allowListDownloads: network)
        }
        assert(key(480, false, false) != key(720, false, false))
        assert(key(480, false, false) != key(480, false, true))
        assert(key(600, true, false) == key(600, true, true))
        let low = NSImage(size: NSSize(width: 144, height: 144))
        let sharp = NSImage(size: NSSize(width: 480, height: 480))
        var state = PhotosThumbnailResult()
        assert(!state.receive(low, info: [PHImageResultIsDegradedKey: true]))
        assert(state.image === low && !state.settled)
        assert(state.receive(sharp, info: [PHImageResultIsDegradedKey: false]))
        assert(state.image === sharp && state.settled && !state.failed)
        assert(!state.receive(low, info: [PHImageResultIsDegradedKey: true]))
        assert(state.image === sharp)
        var localOnly = PhotosThumbnailResult()
        assert(!localOnly.receive(low, info: [PHImageResultIsDegradedKey: true]))
        assert(!localOnly.receive(nil, info: [PHImageResultIsInCloudKey: true]))
        assert(localOnly.image === low && !localOnly.failed)
        var absent = PhotosThumbnailResult()
        assert(!absent.receive(nil, info: [PHImageCancelledKey: true]))
        assert(!absent.failed && !absent.settled)
        assert(!absent.receive(nil, info: [PHImageResultIsInCloudKey: true]))
        assert(absent.failed)
        let suite = "Gallery.preview-settings-test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(720, forKey: GalleryPreferences.photosPixels)
        defaults.set(360, forKey: GalleryPreferences.folderPixels)
        defaults.set(false, forKey: GalleryPreferences.photosNetwork)
        let reopened = UserDefaults(suiteName: suite)!
        assert(reopened.integer(forKey: GalleryPreferences.photosPixels) == 720)
        assert(reopened.integer(forKey: GalleryPreferences.folderPixels) == 360)
        assert(!reopened.bool(forKey: GalleryPreferences.photosNetwork))
        assert(GalleryPreferences.pixels(1080) == 1080 && GalleryPreferences.pixels(-1) == 360)
        print("PASS: temporary iCloud previews upgrade to sharp images without caching degraded results; local-only fallback, size/network cache separation and independent persistent settings")
    }

    @MainActor
    static func verifyQueryPersistence(store: GalleryStore, root: URL) async throws {
        let fixture = root.appendingPathComponent("query-fixture", isDirectory: true)
        let child = fixture.appendingPathComponent("child", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        for name in ["one.jpg", "two.jpg"] { try Data("fixture".utf8).write(to: child.appendingPathComponent(name)) }
        store.openLibrary(fixture, rememberSelection: false, recordRecent: false)
        let deadline = Date().addingTimeInterval(10)
        while store.scanning && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        assert(!store.scanning && !store.locked && store.error == nil)
        store.selectFolderFilter("child")
        let first = store.library.items.first { $0.filename == "child/one.jpg" }!.id
        let second = store.library.items.first { $0.filename == "child/two.jpg" }!.id
        assert(store.addCategory("Local filter"))
        let original = store.editableProperties.first { $0.name == "Local filter" }!
        store.selection = [first]
        store.addLabel("X", category: original)
        store.query.facets = [original.id.uuidString: "X"]
        store.query.sortCategory = original
        store.renameCategory(original, to: "Renamed filter")
        let renamed = store.editableProperties.first { $0.name == "Renamed filter" }!
        assert(renamed.id != original.id) // The stable local ID differs from the former display ID.
        assert(store.query.facets == [renamed.id.uuidString: "X"])
        assert(store.query.sortCategory?.id == renamed.id && store.query.sortCategory?.name == renamed.name)
        assert(store.visibleOrder == [first] && store.selection == [first])
        store.renameOption("X", to: "Y", category: renamed)
        assert(store.query.facets == [renamed.id.uuidString: "Y"])
        assert(store.visibleOrder == [first] && store.selection == [first])

        assert(store.addCategory("Empty filter"))
        let empty = store.editableProperties.first { $0.name == "Empty filter" }!
        store.query.facets = [:]
        store.query.emptyFacets = [empty.id.uuidString]
        store.query.sortCategory = empty
        store.renameCategory(empty, to: "Renamed empty filter")
        let renamedEmpty = store.editableProperties.first { $0.name == "Renamed empty filter" }!
        assert(renamedEmpty.id != empty.id)
        assert(store.query.emptyFacets == [renamedEmpty.id.uuidString])
        assert(store.query.sortCategory?.id == renamedEmpty.id && store.visibleOrder.count == 2)
        store.removeCategory(renamedEmpty)
        assert(store.query.emptyFacets.isEmpty && store.query.sortCategory == nil && store.visibleOrder.count == 2)
        print("PASS: local property renames preserve value/empty filters and sort through display-ID changes; option renames preserve the active filter; removed properties clear obsolete query references")

        store.query.unratedOnly = true
        store.selection = [first]
        store.setRating(5)
        assert(store.visibleOrder == [second] && store.selection.isEmpty)
        store.requestDeletion()
        assert(store.deletionRequest == nil)
        store.query.unratedOnly = false
        store.query.facets = [renamed.id.uuidString: "Y"]
        store.selection = [first]
        store.clearLabels(category: renamed)
        assert(store.visibleOrder.isEmpty && store.selection.isEmpty)
        store.requestDeletion()
        assert(store.deletionRequest == nil)
        print("PASS: rating/label edits remove newly hidden items from selection, preventing a subsequent delete from targeting invisible media")

        store.query.facets = [:]
        store.selection = [first]
        store.addLabel("Y", category: renamed)
        store.query.facets = [renamed.id.uuidString: "Y"]
        store.query.sortCategory = renamed
        let beforeLibrary = store.library
        let beforeSelection = store.selection
        let catalog = LibraryDisk.metadataURL(root: child)
        let goodBytes = try Data(contentsOf: catalog)
        let corruptBytes = Data("intentionally invalid fixture CSV".utf8)
        try corruptBytes.write(to: catalog)
        store.renameOption("Y", to: "Unsaved", category: renamed)
        assert(store.locked && store.error != nil)
        assert(store.library == beforeLibrary && store.selection == beforeSelection)
        assert(store.query.facets == [renamed.id.uuidString: "Y"] && store.query.sortCategory?.id == renamed.id)
        let remainingBytes = try Data(contentsOf: catalog)
        assert(remainingBytes == corruptBytes)
        try goodBytes.write(to: catalog)
        print("PASS: failed CSV writes preserve the previous library, selection and filter instead of applying an unsaved option rename")
    }

    @MainActor
    static func main() async throws {
        _ = NSApplication.shared // Selection ends text editing even in this windowless fixture.
        verifyPreviewQualityAndSettings()
        guard let index = CommandLine.arguments.firstIndex(of: "--library"), CommandLine.arguments.indices.contains(index + 1) else { fatalError("Temporary fixture folder required") }
        let root = URL(fileURLWithPath: CommandLine.arguments[index + 1], isDirectory: true)
        var library = Library()
        library.includeSubfolders = false // An older catalog that excluded nested folders.
        let people = library.categories[1]
        library.items = (0..<10_000).map { index in
            let name = (index.isMultiple(of: 20) ? "nested/" : "") + String(format: "photo-%05d.jpg", 10_000 - index)
            var item = MediaItem(filename: name, fileIdentity: "fixture:\(index)", kind: index.isMultiple(of: 4) ? .video : .photo,
                                 size: 100, modified: Date(timeIntervalSince1970: 100), added: Date(timeIntervalSince1970: 50), rating: index % 6)
            item.labels[people.id.uuidString] = ["person-\(index % 50)"]
            if item.kind == .video { item.duration = [30.0, 120, 300, 900, 1800][(index / 4) % 5] }
            return item
        }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try LibraryDisk.saveState(LibraryState(library: library, deleted: DeletedArchive()), root: root)
        let store = GalleryStore() // --library isolates preferences and filesystem writes to this fixture.
        assert(store.library.includeSubfolders)
        let migrated = try FolderCatalog.load(root: root).library
        assert(migrated.includeSubfolders && Set(migrated.items.map(\.id)) == Set(library.items.map(\.id)))
        assert(store.visibleOrder == store.query.apply(to: library).map(\.id))
        assert(store.photoCount == 7500 && store.videoCount == 2500)
        assert(store.labels(for: people).reduce(0) { $0 + $1.1 } == 10_000)
        let clickOrder = store.visibleOrder
        store.select(clickOrder[0], modifiers: [])
        store.select(clickOrder[1], modifiers: .command)
        assert(store.selection == Set(clickOrder.prefix(2)))
        store.select(clickOrder[2], modifiers: .command)
        assert(store.selection == Set(clickOrder.prefix(3)))
        store.select(clickOrder[1], modifiers: .command)
        assert(store.selection == Set([clickOrder[0], clickOrder[2]]))
        store.select(clickOrder[3], modifiers: [])
        assert(store.selection == [clickOrder[3]])
        store.selection = []
        print("PASS: captured Command-click modifiers add and toggle selection; a plain click replaces it")
        var checksum = 0
        let baselineStart = Date()
        for _ in 0..<8 { checksum += store.query.apply(to: library).count }
        let baseline = Date().timeIntervalSince(baselineStart) / 8
        let cachedStart = Date()
        for _ in 0..<500 { checksum += store.visibleItems.count + store.visibleOrder.count + store.activeCount }
        let cached = Date().timeIntervalSince(cachedStart) / 500
        assert(checksum == 15_080_000)
        print(String(format: "10,000-item repeated list read: uncached %.3f ms/read, cached %.3f ms/read (list computation only)", baseline * 1000, cached * 1000))
        for preset in VideoDurationPreset.allCases { assert(store.videoCount(for: preset) == 500) }
        store.selectVideoDuration(VideoDurationPreset.oneToThree.range)
        assert(store.query.kind == .video && store.visibleItems.count == 500)
        assert(store.visibleItems.allSatisfy { $0.duration == 120 })
        store.selectMediaKind(.photo)
        assert(store.query.videoDuration == nil && store.visibleItems.count == 7500)
        store.selectVideoDuration(try VideoDurationRange.custom(minimumMinutes: "5", maximumMinutes: "15"))
        assert(store.visibleItems.count == 1000)
        store.selectMediaKind(.video)
        assert(store.query.videoDuration == nil && store.visibleItems.count == 2500)
        store.query = MediaQuery()
        assert(store.visibleItems.count == 10_000)
        print("PASS: cached duration counts, preset/custom video filtering, kind changes and reset refresh the visible list")
        store.query.minimumRating = 5
        assert(store.visibleItems.allSatisfy { $0.rating == 5 })
        assert(store.visibleOrder == store.visibleItems.map(\.id))
        store.query.kind = .video
        store.query.minimumRating = 4
        store.query.folderPath = "nested"
        store.query.facets[people.id.uuidString] = "person-20"
        store.query.search = "photo-0"
        store.selection = Set(library.items.map(\.id))
        store.selectAllVisible()
        assert(!store.selection.isEmpty && store.selection.count < library.items.count)
        assert(store.selection == Set(store.visibleOrder))
        assert(store.selectedItems.allSatisfy {
            $0.kind == .video && $0.rating >= 4 && $0.folderPath == "nested"
                && $0.values(for: people).contains("person-20") && $0.filename.contains("photo-0")
        })
        let filteredOrder = store.visibleOrder
        assert(filteredOrder.count > 3)
        assert(store.moveSingleSelection(.right, columns: 3) == nil) // Multiple selection stays unchanged.
        assert(!store.setSingleSelectionRating(2))
        store.selection = [filteredOrder[0]]
        assert(store.moveSingleSelection(.down, columns: 3) == filteredOrder[3])
        assert(store.selection == [filteredOrder[3]])
        assert(store.moveSingleSelection(.left, columns: 3) == filteredOrder[2])
        let keyboardItem = filteredOrder[2]
        assert(store.setSingleSelectionRating(5))
        let rated = try FolderCatalog.load(root: root).library
        assert(rated.items.first(where: { $0.id == keyboardItem })?.rating == 5)
        assert(store.setSingleSelectionRating(0))
        let cleared = try FolderCatalog.load(root: root).library
        assert(cleared.items.first(where: { $0.id == keyboardItem })?.rating == 0)
        assert(!store.visibleOrder.contains(keyboardItem))
        assert(store.moveSingleSelection(.right, columns: 3) == nil) // A filtered-out selection cannot jump into unrelated items.
        assert(!store.setSingleSelectionRating(4))
        assert(!store.setSingleSelectionRating(6))
        print("PASS: keyboard navigation follows filtered order and single-item ratings persist to CSV, including zero")
        store.query.search = "no-matching-media"
        store.selectAllVisible()
        assert(store.selection.isEmpty)
        print("PASS: select all replaces previous selection with the full combined-filter result, including empty results")
        store.query = MediaQuery()
        let chosen = Array(store.visibleItems.prefix(2))
        store.selection = Set(chosen.map(\.id))
        assert(store.selectedItems.count == 2)
        store.setRating(1)
        assert(store.selectedItems.allSatisfy { $0.rating == 1 })
        assert(store.visibleItems.filter { store.selection.contains($0.id) }.allSatisfy { $0.rating == 1 })
        store.query.folderPath = ""
        assert(store.activeCount == 10_000 && store.visibleItems.count == 9500 && store.visibleItems.allSatisfy { $0.folderPath.isEmpty })
        assert(store.library.includeSubfolders)
        print("PASS: older folder catalogs always include subfolders; root-only filtering keeps all classifications")
        print("PASS: browse cache invalidation after filter, rating, selection and folder-filter changes")

        let imageURL = root.appendingPathComponent("thumbnail-fixture.png")
        let context = CGContext(data: nil, width: 2048, height: 1536, bitsPerComponent: 8, bytesPerRow: 2048 * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.4, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 2048, height: 1536))
        let image = context.makeImage()!
        let destination = CGImageDestinationCreateWithURL(imageURL as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        assert(CGImageDestinationFinalize(destination))
        var item = MediaItem(filename: imageURL.lastPathComponent, fileIdentity: "thumbnail-fixture", kind: .photo, size: 1, modified: .distantPast)
        let cache = ThumbnailCache.shared
        let before = cache.decodeCount
        let requests = (0..<20).map { _ in Task { await cache.image(url: imageURL, item: item, size: 360)?.size } }
        for request in requests {
            let result = await request.value
            assert(result == NSSize(width: 360, height: 270))
        }
        assert(cache.decodeCount == before + 1, "Duplicate requests decoded the same file more than once")
        let cachedImage = await cache.image(url: imageURL, item: item, size: 360)
        assert(cachedImage != nil && cache.decodeCount == before + 1)
        let large = await cache.image(url: imageURL, item: item, size: 1800)
        assert(large?.size == NSSize(width: 1800, height: 1350))
        item.fileIdentity = "replacement"
        assert(cache.cachedImage(url: imageURL, item: item, size: 360) == nil)
        let replacement = await cache.image(url: imageURL, item: item, size: 360)
        assert(replacement != nil)
        let canceled = Task { await cache.image(url: imageURL, item: item, size: 600) != nil }
        canceled.cancel()
        let canceledResult = await canceled.value
        assert(!canceledResult)
        let bursts = (0..<15).map { index in
            Task {
                var distinct = item
                distinct.fileIdentity = "burst-\(index)"
                return await cache.image(url: imageURL, item: distinct, size: 360) != nil
            }
        }
        for request in bursts {
            let result = await request.value
            assert(result)
        }
        assert(cache.peakConcurrentLoads <= 3)
        print("PASS: real image downsampling, shared requests, warm cache, full preview, replacement invalidation, cancellation and bounded decoding")

        let missingRoot = root.appendingPathComponent("missing-folder-fixture", isDirectory: true)
        var missingLibrary = Library()
        let missingItem = MediaItem(filename: "removed/one.jpg", fileIdentity: "missing-fixture", kind: .photo,
                                    size: 100, modified: .distantPast, rating: 4)
        missingLibrary.items = [missingItem]
        try LibraryDisk.saveState(LibraryState(library: missingLibrary, deleted: DeletedArchive()), root: missingRoot)
        store.openLibrary(missingRoot, rememberSelection: false, recordRecent: false)
        assert(!store.locked && store.scanning)
        let deadline = Date().addingTimeInterval(10)
        while store.scanning && Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        assert(!store.scanning && store.error == nil)
        let missingState = try FolderCatalog.load(root: missingRoot)
        assert(missingState.library.items.isEmpty && missingState.deleted.records.count == 1)
        assert(missingState.deleted.records[0].item.rating == 4)
        assert(!FileManager.default.fileExists(atPath: missingRoot.appendingPathComponent("removed").path))
        print("PASS: reopening a legacy catalog with a removed folder archives its records without locking or recreating the folder")

        let scopeRoot = root.appendingPathComponent("scope-fixture", isDirectory: true)
        for (path, person) in [("", "Root"), ("a", "Alice"), ("a/deep", "Nested"), ("b", "Bob")] {
            let folder = path.isEmpty ? scopeRoot : scopeRoot.appendingPathComponent(path, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: folder.appendingPathComponent("photo.jpg"))
            var local = Library()
            local.includeSubfolders = true
            local.categories[1].options = [person, "unused-\(person)"]
            local.categories[2].options = ["city-\(person)"]
            local.items = try await MediaScanner().scan(folder: folder, previous: [], includeSubfolders: false)
            local.items[0].labels[local.categories[1].id.uuidString] = [person]
            local.items[0].labels[local.categories[2].id.uuidString] = ["city-\(person)"]
            try LibraryDisk.saveState(LibraryState(library: local, deleted: DeletedArchive()), root: folder)
        }
        store.openLibrary(scopeRoot, rememberSelection: false, recordRecent: false)
        let scopeDeadline = Date().addingTimeInterval(10)
        while store.scanning && Date() < scopeDeadline { try await Task.sleep(nanoseconds: 20_000_000) }
        assert(!store.locked && !store.scanning && store.error == nil)
        let aFolder = scopeRoot.appendingPathComponent("a", isDirectory: true)
        let bFolder = scopeRoot.appendingPathComponent("b", isDirectory: true)
        let bOriginal = try Data(contentsOf: LibraryDisk.metadataURL(root: bFolder))
        let rootOriginal = try Data(contentsOf: LibraryDisk.metadataURL(root: scopeRoot))
        store.selectFolderFilter("a")
        let aPeople = store.filterProperties.first { $0.name == "사람" }!
        assert(Set(store.labels(for: aPeople).map { $0.0 }) == ["Alice", "unused-Alice", "Nested", "unused-Nested"])
        store.selection = [store.library.items.first { $0.filename == "a/photo.jpg" }!.id]
        assert(Set(store.propertyOptions(for: aPeople)) == ["Root", "unused-Root", "Alice", "unused-Alice", "Nested", "unused-Nested", "Bob", "unused-Bob"])
        // Reusing a sibling's option changes only the selected file's owner CSV.
        store.addLabel("Bob", category: aPeople)
        var selectedA = try LibraryDisk.loadState(root: aFolder).library
        let savedAPeople = selectedA.categories.first { $0.name == "사람" }!
        assert(selectedA.items[0].values(for: savedAPeople) == ["Alice", "Bob"])
        let aLocation = store.inspectorProperties.first { $0.name == "위치" }!
        assert(aLocation.kind == .singleSelect)
        assert(Set(store.propertyOptions(for: aLocation)) == ["city-Root", "city-Alice", "city-Nested", "city-Bob"])
        store.addLabel("city-Bob", category: aLocation)
        selectedA = try LibraryDisk.loadState(root: aFolder).library
        let savedALocation = selectedA.categories.first { $0.name == "위치" }!
        assert(savedALocation.kind == .singleSelect && selectedA.items[0].values(for: savedALocation) == ["city-Bob"])
        store.renameOption("Alice", to: "Alicia", category: aPeople)
        assert(store.propertyOptions(for: store.inspectorProperties.first { $0.name == "사람" }!).contains("Alicia"))
        assert(store.addCategory("Private A"))
        let privateA = store.editableProperties.first { $0.name == "Private A" }!
        store.renameCategory(privateA, to: "Renamed A")
        assert(store.editableProperties.contains { $0.name == "Renamed A" })
        let ownPeople = store.editableProperties.first { $0.name == "사람" }!
        store.renameCategory(ownPeople, to: "Actors")
        assert(store.editableProperties.contains { $0.name == "Actors" })
        assert(store.library.categories.contains { $0.name == "사람" }) // Other folders keep their own property.
        store.removeCategory(store.editableProperties.first { $0.name == "Actors" }!)
        assert(!store.editableProperties.contains { $0.name == "Actors" || $0.name == "사람" })
        let bUnchanged = try Data(contentsOf: LibraryDisk.metadataURL(root: bFolder))
        let rootUnchanged = try Data(contentsOf: LibraryDisk.metadataURL(root: scopeRoot))
        assert(bUnchanged == bOriginal && rootUnchanged == rootOriginal)
        let localA = try LibraryDisk.loadState(root: aFolder).library
        assert(localA.categories.contains { $0.name == "Renamed A" })
        assert(!localA.categories.contains { $0.name == "사람" })
        store.selectFolderFilter("b")
        store.selection = [store.visibleOrder[0]]
        let bPeople = store.inspectorProperties.first { $0.name == "사람" }!
        assert(Set(store.propertyOptions(for: bPeople)) == ["Root", "unused-Root", "Nested", "unused-Nested", "Bob", "unused-Bob"])
        assert(!store.filterProperties.contains { $0.name == "Renamed A" })
        store.selection = [store.library.items.first { $0.filename == "a/deep/photo.jpg" }!.id]
        store.query.search = "no matching media"
        assert(store.visibleItems.isEmpty)
        let nestedPeople = store.inspectorProperties.first { $0.name == "사람" }!
        assert(Set(store.propertyOptions(for: nestedPeople)) == ["Root", "unused-Root", "Nested", "unused-Nested", "Bob", "unused-Bob"])

        // Opening a child establishes a new root; former siblings are excluded.
        store.openLibrary(bFolder, rememberSelection: false, recordRecent: false)
        let childDeadline = Date().addingTimeInterval(10)
        while store.scanning && Date() < childDeadline { try await Task.sleep(nanoseconds: 20_000_000) }
        assert(!store.scanning && !store.locked && store.error == nil)
        store.selection = [store.visibleOrder[0]]
        assert(Set(store.propertyOptions(for: store.inspectorProperties.first { $0.name == "사람" }!)) == ["Bob", "unused-Bob"])
        print("PASS: recursive property suggestions include the opened root, siblings and deep descendants regardless of filters; edits stay in the owner CSV and reopening a child resets the suggestion scope")
        try await verifyQueryPersistence(store: store, root: root)
    }
}
