import AppKit
import SwiftUI
import Photos

@MainActor
final class GalleryStore: ObservableObject {
    @Published private(set) var library = Library() { didSet { invalidateBrowseCache() } }
    @Published private(set) var root: URL
    @Published private(set) var source: LibrarySource = .none { didSet { invalidateBrowseCache() } }
    @Published private(set) var recentFolders = RecentFolderHistory()
    @Published private(set) var connectingPhotos = false
    @Published var showPhotosSetup = false
    @Published private(set) var needsPhotosSetup = false
    @Published var query = MediaQuery() { didSet {
        visibleCache = nil; visibleOrderCache = nil; folderGridCache = nil
        if oldValue.folderPath != query.folderPath { folderScopeCache = nil; editorScopeCache = nil }
    } }
    @Published var selection: Set<UUID> = [] { didSet { selectedCache = nil; editorScopeCache = nil } }
    @Published private(set) var scanning = false
    @Published private(set) var lastSaved: Date?
    @Published var error: String?
    @Published private(set) var locked = false
    @Published var deletionRequest: DeletionRequest?
    @Published private(set) var deleting = false
    @Published private var deletedArchive = DeletedArchive()
    @Published private var metadataHistory = MetadataUndoHistory()
    private var metadataHistoryStamp: String?
    private let scanner = MediaScanner()
    private var scanTask: Task<Void, Never>?
    private var watcher: FolderWatcher?
    private var debounce: Task<Void, Never>?
    private var generation = UUID()
    private var scanAgain = false
    private var anchor: UUID?
    private let usesTemporaryRoot: Bool
    private var photosObserver: PhotosChangeObserver?
    private var maintenanceTask: Task<Void, Never>?
    private var pendingRecentFolder = false
    private var browseCache: LibraryBrowseSnapshot?
    private var visibleCache: MediaQueryResult?
    private var visibleOrderCache: [UUID]?
    private var folderGridCache: (columns: Int, grid: MediaFolderGrid)?
    private var selectedCache: [MediaItem]?
    private var folderScopeCache: (library: Library, snapshot: LibraryBrowseSnapshot)?
    private var editorScopeCache: Library?

    private func invalidateBrowseCache() {
        browseCache = nil; visibleCache = nil; visibleOrderCache = nil; selectedCache = nil
        folderGridCache = nil
        folderScopeCache = nil; editorScopeCache = nil
    }
    private var browseSnapshot: LibraryBrowseSnapshot {
        if let browseCache { return browseCache }
        let snapshot = LibraryBrowseSnapshot(library: library, topLevelOnly: source == .folder && !library.includeSubfolders)
        browseCache = snapshot
        return snapshot
    }

    var mediaFolder: URL { root }
    var hasLibrary: Bool { source != .none }
    private var canReplayMetadata: Bool { hasLibrary && !locked && !scanning && !deleting && deletionRequest == nil }
    var canUndoMetadata: Bool { canReplayMetadata && !metadataHistory.undo.isEmpty }
    var canRedoMetadata: Bool { canReplayMetadata && !metadataHistory.redo.isEmpty }
    var undoMetadataTitle: String { metadataHistory.undo.last.map { "\($0.title) 실행 취소" } ?? "실행 취소" }
    var redoMetadataTitle: String { metadataHistory.redo.last.map { "\($0.title) 다시 실행" } ?? "다시 실행" }
    var scopedItems: [MediaItem] {
        browseSnapshot.items
    }
    private var visibleResult: MediaQueryResult {
        if let visibleCache { return visibleCache }
        var scoped = library
        scoped.items = scopedItems
        let result = query.result(in: scoped)
        visibleCache = result
        return result
    }
    var visibleItems: [MediaItem] { visibleResult.items }
    var visibleFolderSections: [MediaFolderSection] { visibleResult.folderSections }
    func folderGrid(columns: Int) -> MediaFolderGrid {
        if let cache = folderGridCache, cache.columns == columns { return cache.grid }
        let grid = MediaFolderGrid(sections: visibleFolderSections, columns: columns)
        folderGridCache = (columns, grid)
        return grid
    }
    var visibleOrder: [UUID] {
        if let visibleOrderCache { return visibleOrderCache }
        let order = visibleItems.map(\.id)
        visibleOrderCache = order
        return order
    }
    var selectedItems: [MediaItem] {
        if let selectedCache { return selectedCache }
        let snapshot = browseSnapshot
        let result = selection.compactMap { snapshot.itemsByID[$0] }.sorted { snapshot.positions[$0.id, default: 0] < snapshot.positions[$1.id, default: 0] }
        selectedCache = result
        return result
    }
    var activeCount: Int { scopedItems.count }
    var photoCount: Int { browseSnapshot.photoCount }
    var videoCount: Int { browseSnapshot.videoCount }
    func videoCount(for preset: VideoDurationPreset) -> Int { browseSnapshot.videoDurationCounts[preset, default: 0] }
    func selectMediaKind(_ kind: MediaKind?) {
        var next = query
        next.kind = kind; next.videoDuration = nil
        query = next
    }
    func selectVideoDuration(_ range: VideoDurationRange) {
        var next = query
        next.kind = .video; next.videoDuration = range
        query = next
    }
    var unratedCount: Int { browseSnapshot.unratedCount }
    var unclassifiedCount: Int { browseSnapshot.unclassifiedCount }
    var folderPaths: [String] { browseSnapshot.folderPaths }
    var folderTree: [FolderFilterNode] { browseSnapshot.folderTree }
    var deletedRecordCount: Int { deletedArchive.records.count }
    var deletedRecords: [DeletedRecord] { deletedArchive.records }
    var deletedProperties: [Category] { deletedArchive.categories }
    private var folderScope: (library: Library, snapshot: LibraryBrowseSnapshot) {
        if let folderScopeCache { return folderScopeCache }
        let folders = query.folderPath.map { path in Set(library.folderSchemas.keys.filter {
            $0 == path || (!path.isEmpty && $0.hasPrefix(path + "/"))
        }) }
        let scoped = source == .folder ? FolderCatalog.displayLibrary(library, folders: folders) : library
        let value = (scoped, LibraryBrowseSnapshot(library: scoped, topLevelOnly: false))
        folderScopeCache = value
        return value
    }
    var filterProperties: [Category] { folderScope.library.tagProperties }
    private var editorScope: Library {
        if let editorScopeCache { return editorScopeCache }
        let folders = selection.isEmpty ? nil : Set(selectedItems.map(\.folderPath))
        let scoped = source == .folder && folders != nil ? FolderCatalog.displayLibrary(library, folders: folders) : folderScope.library
        editorScopeCache = scoped
        return scoped
    }
    var inspectorProperties: [Category] { editorScope.categories }
    func propertyOptions(for category: Category) -> [String] {
        // Suggestions span the opened root and all descendants, independent of
        // selection and filters. Property types and writes remain folder-local.
        browseSnapshot.labels[category.id]?.map { $0.0 } ?? []
    }
    func propertySelectionKinds(for category: Category) -> Set<PropertyKind> {
        guard source == .folder, !selectedItems.isEmpty else { return [category.kind] }
        return Set(selectedItems.map { FolderCatalog.selectionKind(for: category, folder: $0.folderPath, in: library) })
    }
    func hasMixedSelectionKinds(for category: Category) -> Bool {
        propertySelectionKinds(for: category).count > 1
    }
    private var propertyFolder: String { query.folderPath ?? "" }
    var editableProperties: [Category] {
        source == .folder ? FolderCatalog.displayLibrary(library, folders: [propertyFolder]).categories : library.categories
    }
    func canEditProperty(_ category: Category) -> Bool { editableProperties.contains { $0.id == category.id } }
    private var optionFolders: Set<String>? { source == .folder ? Set(selectedItems.map(\.folderPath)) : nil }

    func selectFolderFilter(_ path: String?) {
        query.folderPath = path
        let properties = folderScope.library.categories
        let ids = Set(properties.map { $0.id.uuidString })
        query.facets = query.facets.filter { key, value in
            guard let property = properties.first(where: { $0.id.uuidString == key }) else { return false }
            return folderScope.library.options(for: property).contains(value)
        }
        query.emptyFacets.formIntersection(ids)
        if let category = query.sortCategory, !ids.contains(category.id.uuidString) { query.sortCategory = nil }
    }
    var selectedRating: Int? {
        let values = Set(selectedItems.map(\.rating))
        return values.count == 1 ? values.first : nil
    }

    init() {
        let args = CommandLine.arguments
        let supplied = args.firstIndex(of: "--library").flatMap { args.indices.contains($0 + 1) ? args[$0 + 1] : nil }
        usesTemporaryRoot = supplied != nil
        let savedSource = UserDefaults.standard.string(forKey: "Gallery.source")
        let savedFolder = UserDefaults.standard.string(forKey: "Gallery.libraryRoot")
        if !usesTemporaryRoot {
            recentFolders = RecentFolderHistory.load(from: .standard, legacyFolder: savedFolder)
        }
        root = FileManager.default.homeDirectoryForCurrentUser
        if let supplied {
            openLibrary(URL(fileURLWithPath: supplied, isDirectory: true))
        } else if savedSource == LibrarySource.photos.rawValue || args.contains("--connect-photos") {
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            if status == .authorized || status == .limited { connectPhotos() }
            else { needsPhotosSetup = true }
        } else if savedSource == LibrarySource.folder.rawValue, let savedFolder, !savedFolder.isEmpty {
            let url = URL(fileURLWithPath: savedFolder, isDirectory: true)
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                openLibrary(url, recordRecent: false)
            } else {
                root = url
            }
        }
    }

    func openLibrary(_ url: URL, rememberSelection: Bool = true, recordRecent: Bool = true) {
        guard !deleting else { return }
        resetMetadataHistory()
        maintenanceTask?.cancel()
        deletionRequest = nil
        scanTask?.cancel()
        debounce?.cancel()
        watcher?.cancel()
        watcher = nil
        generation = UUID()
        scanAgain = false
        scanning = false
        selection = []
        query = MediaQuery()
        root = url
        source = .folder
        needsPhotosSetup = false
        locked = false
        lastSaved = nil
        pendingRecentFolder = false
        do {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: mediaFolder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw CocoaError(.fileNoSuchFile)
            }
            try loadState()
            if !usesTemporaryRoot && recordRecent {
                pendingRecentFolder = true
                if FileManager.default.fileExists(atPath: LibraryDisk.metadataURL(root: root).path) {
                    rememberCurrentFolder()
                }
            }
            if !usesTemporaryRoot && rememberSelection {
                UserDefaults.standard.set(root.path, forKey: "Gallery.libraryRoot")
                UserDefaults.standard.set(source.rawValue, forKey: "Gallery.source")
            }
            watchFolder()
            rescan()
            startMaintenance()
        } catch {
            library = Library()
            locked = true
            self.error = "라이브러리를 열지 못했습니다. 기존 분류 정보는 덮어쓰지 않습니다.\n\n\(error.localizedDescription)\n\n\(LibraryDisk.metadataURL(root: root).path)"
        }
    }

    private func rememberCurrentFolder() {
        guard pendingRecentFolder, source == .folder, !usesTemporaryRoot else { return }
        recentFolders.record(root)
        recentFolders.save(to: .standard)
        pendingRecentFolder = false
    }

    func removeRecentFolder(_ folder: URL) {
        recentFolders.remove(folder)
        recentFolders.save(to: .standard)
        if source == .folder && root.standardizedFileURL == folder.standardizedFileURL {
            pendingRecentFolder = false
        }
    }

    func chooseLibrary() {
        guard !deleting else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "폴더 연결"
        panel.directoryURL = FileManager.default.fileExists(atPath: root.path) ? root : root.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { openLibrary(url) }
    }

    func choosePhotosSource() {
        guard !deleting else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .authorized || status == .limited {
            connectPhotos()
        } else { showPhotosSetup = true }
    }

    func restorePreviouslyConnectedPhotos() {
        guard needsPhotosSetup, !showPhotosSetup, source == .none,
              UserDefaults.standard.string(forKey: "Gallery.source") == LibrarySource.photos.rawValue else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .authorized || status == .limited { connectPhotos() }
    }

    func connectPhotos() {
        guard !connectingPhotos, !deleting else { return }
        deletionRequest = nil
        connectingPhotos = true
        NSLog("Gallery: requesting Photos connection")
        let token = generation
        Task {
            defer { connectingPhotos = false }
            let status: PHAuthorizationStatus
            if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined {
                status = await withCheckedContinuation { continuation in
                    PHPhotoLibrary.requestAuthorization(for: .readWrite) { continuation.resume(returning: $0) }
                }
            } else { status = PHPhotoLibrary.authorizationStatus(for: .readWrite) }
            NSLog("Gallery: Photos authorization status %ld", status.rawValue)
            guard token == generation else { return }
            guard status == .authorized || status == .limited else {
                needsPhotosSetup = true
                showPhotosSetup = true
                return
            }
            resetMetadataHistory()
            scanTask?.cancel(); debounce?.cancel(); watcher?.cancel(); watcher = nil
            maintenanceTask?.cancel()
            generation = UUID(); scanning = false; scanAgain = false
            root = PhotosCatalogLocation.defaultDirectory
            pendingRecentFolder = false
            source = .photos; selection = []; query = MediaQuery()
            needsPhotosSetup = false
            showPhotosSetup = false
            locked = false; lastSaved = nil
            do {
                root = try PhotosCatalogLocation.prepare()
                try loadState()
                if !usesTemporaryRoot { UserDefaults.standard.set(source.rawValue, forKey: "Gallery.source") }
                if photosObserver == nil {
                    let observer = PhotosChangeObserver()
                    observer.onChange = { [weak self] in if self?.source == .photos { self?.rescan() } }
                    PHPhotoLibrary.shared().register(observer)
                    photosObserver = observer
                }
                rescan()
                startMaintenance()
            } catch { locked = true; self.error = "사진 보관함의 분류 CSV를 읽지 못했습니다.\n\(error.localizedDescription)" }
        }
    }

    func rescan() { rescan(resetMetadataHistory: true) }

    private func rescan(resetMetadataHistory shouldResetHistory: Bool) {
        guard hasLibrary, !locked else { return }
        if shouldResetHistory { resetMetadataHistory() }
        if deleting { scanAgain = true; return }
        if scanning { scanAgain = true; return }
        scanning = true
        let token = generation
        let folder = mediaFolder
        let previous = library.items
        let selectedSource = source
        let includeSubfolders = library.includeSubfolders
        scanTask = Task {
            do {
                let files = selectedSource == .photos
                    ? try await scanner.scanPhotos()
                    : try await scanner.scan(folder: folder, previous: previous, includeSubfolders: includeSubfolders)
                guard !Task.isCancelled, token == generation else { return }
                let current = LibraryState(library: library, deleted: deletedArchive)
                if !metadataHistory.undo.isEmpty || !metadataHistory.redo.isEmpty {
                    let stamp = try MetadataUndoValidation.persistenceStamp(root: root, source: selectedSource)
                    if stamp != metadataHistoryStamp || !MetadataUndoValidation.sameMedia(files, current.library.items) {
                        resetMetadataHistory()
                    }
                }
                var next = selectedSource == .folder ? try FolderCatalog.load(root: root, previous: current) : current
                if selectedSource == .folder { next.reconcileFolder(files, at: Date()) }
                else { next.reconcile(files, at: Date()) }
                if Set(next.deleted.records.map { $0.item.id }) != Set(current.deleted.records.map { $0.item.id }) {
                    // A background scan may expire an archive record too. Old
                    // snapshots must not bring it back through metadata Undo.
                    resetMetadataHistory()
                }
                if selectedSource == .folder || next != LibraryState(library: library, deleted: deletedArchive)
                    || !FileManager.default.fileExists(atPath: LibraryDisk.metadataURL(root: root).path)
                    || !FileManager.default.fileExists(atPath: LibraryDisk.deletedURL(root: root).path) {
                    commit(next, actionName: nil)
                }
                selection.formIntersection(Set(visibleItems.map(\.id)))
            } catch is CancellationError { }
            catch {
                if token == generation { self.error = "파일 목록을 읽지 못했습니다.\n\(error.localizedDescription)" }
            }
            guard token == generation else { return }
            scanning = false
            if scanAgain { scanAgain = false; rescan(resetMetadataHistory: false) }
        }
    }

    private func loadState() throws {
        var state = source == .folder ? try FolderCatalog.load(root: root) : try LibraryDisk.loadState(root: root)
        let previous = state
        state.library.enforceFixedRating(preferred: state.deleted.categories.first { $0.kind == .rating })
        // Folder scope is now controlled by the folder filter, including older CSVs.
        if source == .folder { state.library.includeSubfolders = true }
        state.deleted = state.deleted.aligned(to: state.library.categories)
        if source == .folder {
            // A legacy catalog can still refer to a folder removed while the app
            // was closed. Scan first so those records become the seven-day archive.
            let directories = Set(state.library.catalogDirectories)
            if state.library.items.allSatisfy({ directories.contains($0.folderPath) }) {
                try FolderCatalog.save(state, root: root)
            }
        }
        else if state != previous { try LibraryDisk.saveState(state, root: root) }
        library = state.library
        deletedArchive = state.deleted.aligned(to: library.categories)
        if library.ratingProperty == nil && query.sort == .rating { query.sort = .captured }
    }

    private func validateRoot() throws {
        if source == .folder {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw CocoaError(.fileNoSuchFile)
            }
        }
    }

    private func startMaintenance() {
        maintenanceTask?.cancel()
        maintenanceTask = Task { [weak self] in
            while !Task.isCancelled {
                let delay: TimeInterval
                if let self, !self.locked, !self.scanning, !self.deleting {
                    let nextExpiry = self.deletedArchive.records.map { $0.deletedAt.addingTimeInterval(DeletedArchive.retention).timeIntervalSinceNow }.min() ?? 3600
                    delay = max(1, min(3600, nextExpiry))
                } else { delay = 60 }
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                catch { return }
                guard let self else { return }
                self.cleanupArchivedMetadata()
            }
        }
    }

    func cleanupArchivedMetadata() {
        guard hasLibrary, !locked, !deleting, !scanning else { return }
        var next = LibraryState(library: library, deleted: deletedArchive)
        next.deleted.expire(at: Date())
        if next.deleted != deletedArchive {
            if commit(next, actionName: nil) { resetMetadataHistory() }
        }
    }

    private func watchFolder() {
        watcher = FolderWatcher(folder: mediaFolder) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.debounce?.cancel()
                self.debounce = Task {
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    if !Task.isCancelled { self.rescan(resetMetadataHistory: false) }
                }
            }
        }
    }

    @discardableResult
    private func commit(_ next: Library, actionName: String? = "분류 정보 변경") -> Bool {
        commit(LibraryState(library: next, deleted: deletedArchive.aligned(to: next.categories)), actionName: actionName)
    }

    @discardableResult
    private func commit(_ next: LibraryState, query desiredQuery: MediaQuery? = nil, actionName: String? = "분류 정보 변경") -> Bool {
        guard hasLibrary, !locked else { return false }
        do {
            let previous = library
            let previousState = LibraryState(library: library, deleted: deletedArchive)
            try validateRoot()
            if source == .folder { try FolderCatalog.save(next, root: root) }
            else { try LibraryDisk.saveState(next, root: root) }
            let saved = source == .folder && next.library.folderSchemas != library.folderSchemas
                ? try FolderCatalog.load(root: root, previous: next) : next
            if library != saved.library { library = saved.library }
            if deletedArchive != saved.deleted { deletedArchive = saved.deleted }
            query = reconciledQuery(desiredQuery ?? query, from: previous, to: saved.library)
            let visibleIDs = Set(visibleOrder)
            let remainingSelection = selection.intersection(visibleIDs)
            if remainingSelection != selection { selection = remainingSelection }
            if let anchor, !visibleIDs.contains(anchor) {
                self.anchor = visibleOrder.first { selection.contains($0) }
            }
            if let actionName, previousState != saved {
                metadataHistory.record(title: actionName, before: previousState, after: saved)
            }
            if !metadataHistory.undo.isEmpty || !metadataHistory.redo.isEmpty {
                if let stamp = try? MetadataUndoValidation.persistenceStamp(root: root, source: source) {
                    metadataHistoryStamp = stamp
                } else { resetMetadataHistory() }
            }
            lastSaved = Date()
            rememberCurrentFolder()
            return true
        } catch {
            locked = true
            self.error = "분류 정보를 저장하지 못했습니다. 기존 기록은 보존했습니다. 폴더를 다시 열면 중단된 저장을 복구합니다.\n\(error.localizedDescription)"
            return false
        }
    }

    private func resetMetadataHistory() {
        metadataHistory.reset()
        metadataHistoryStamp = nil
    }

    func undoMetadata() {
        guard canUndoMetadata, let entry = metadataHistory.undo.last else { return }
        guard validateMetadataReplay() else { return }
        if commit(entry.before, actionName: nil) { metadataHistory.didUndo() }
    }

    func redoMetadata() {
        guard canRedoMetadata, let entry = metadataHistory.redo.last else { return }
        guard validateMetadataReplay() else { return }
        if commit(entry.after, actionName: nil) { metadataHistory.didRedo() }
    }

    private func validateMetadataReplay() -> Bool {
        do {
            guard let metadataHistoryStamp,
                  try MetadataUndoValidation.persistenceStamp(root: root, source: source) == metadataHistoryStamp,
                  try MetadataUndoValidation.mediaStillCurrent(library, root: root, source: source) else {
                resetMetadataHistory()
                rescan()
                return false
            }
            return true
        } catch {
            // A transient read/save failure must not consume the Undo command.
            self.error = "분류 변경을 되돌리기 전에 파일 상태를 확인하지 못했습니다.\n\(error.localizedDescription)"
            return false
        }
    }

    private func reconciledQuery(_ original: MediaQuery, from previous: Library, to current: Library) -> MediaQuery {
        var result = original
        if source == .folder, let path = result.folderPath, current.folderSchemas[path] == nil {
            result.folderPath = nil
        }
        func folders(in library: Library, at path: String?) -> Set<String> {
            Set(library.folderSchemas.keys.filter { folder in
                guard let path else { return true }
                return folder == path || (!path.isEmpty && folder.hasPrefix(path + "/"))
            })
        }
        let currentFolders = folders(in: current, at: result.folderPath)
        let scoped = source == .folder ? FolderCatalog.displayLibrary(current, folders: currentFolders) : current
        let properties = Dictionary(uniqueKeysWithValues: scoped.categories.map { ($0.id.uuidString, $0) })
        let previousFolders = folders(in: previous, at: original.folderPath)

        func resolve(_ oldID: String) -> String? {
            if properties[oldID] != nil { return oldID }
            // A local property keeps its UUID when renamed, even when its
            // temporary ID in the merged browser changes or joins another name.
            var targets = Set<String>()
            for path in previousFolders {
                guard let oldSchema = previous.folderSchemas[path], let newSchema = current.folderSchemas[path] else { continue }
                for (localID, displayID) in oldSchema.displayIDs where displayID == oldID {
                    if let newID = newSchema.displayIDs[localID], properties[newID] != nil { targets.insert(newID) }
                }
            }
            return targets.count == 1 ? targets.first : nil
        }

        var valuesByProperty: [String: Set<String>] = [:]
        for (oldID, value) in original.facets {
            guard let id = resolve(oldID), let property = properties[id], scoped.options(for: property).contains(value) else { continue }
            valuesByProperty[id, default: []].insert(value)
        }
        result.facets = Dictionary(uniqueKeysWithValues: valuesByProperty.compactMap { id, values in
            values.count == 1 ? values.first.map { (id, $0) } : nil
        })
        result.emptyFacets = Set(original.emptyFacets.compactMap(resolve)).subtracting(result.facets.keys)
        result.sortCategory = original.sortCategory.flatMap { resolve($0.id.uuidString) }.flatMap { properties[$0] }
        return result
    }

    func selectAllVisible() {
        guard hasLibrary, !locked, !deleting, deletionRequest == nil else { return }
        selection = Set(visibleOrder)
        anchor = visibleOrder.first
    }

    func moveSingleSelection(_ direction: GridNavigationDirection, columns: Int) -> UUID? {
        guard hasLibrary, !locked, !deleting, deletionRequest == nil,
              selection.count == 1, let current = selection.first,
              let destination = gridDestination(from: current, direction: direction, columns: columns) else { return nil }
        selection = [destination]
        anchor = destination
        return destination
    }

    func gridDestination(from id: UUID, direction: GridNavigationDirection, columns: Int) -> UUID? {
        GridKeyboardNavigation.destination(from: id, direction: direction, order: visibleOrder, columns: columns,
                                           sectionLengths: visibleFolderSections.map { $0.items.count })
    }

    @discardableResult
    func setSingleSelectionRating(_ rating: Int) -> Bool {
        guard hasLibrary, !locked, !deleting, deletionRequest == nil, library.ratingProperty != nil,
              (0...5).contains(rating), selection.count == 1, let id = selection.first,
              visibleOrder.contains(id) else { return false }
        setRating(rating)
        return true
    }

    func select(_ id: UUID, modifiers: NSEvent.ModifierFlags) {
        guard !deleting, let item = browseSnapshot.itemsByID[id] else { return }
        NSApp.keyWindow?.endEditing(for: nil)
        NSApp.keyWindow?.makeFirstResponder(nil)
        if modifiers.contains(.shift), let anchor,
           let a = visibleItems.firstIndex(where: { $0.id == anchor }),
           let b = visibleItems.firstIndex(where: { $0.id == item.id }) {
            selection.formUnion(visibleItems[min(a, b)...max(a, b)].map(\.id))
        } else if modifiers.contains(.command) {
            if selection.contains(item.id) { selection.remove(item.id) } else { selection.insert(item.id) }
            anchor = item.id
        } else {
            selection = [item.id]
            anchor = item.id
        }
    }

    func requestDeletion(of item: MediaItem? = nil) {
        guard hasLibrary, !locked, !deleting, deletionRequest == nil else { return }
        if let item, !selection.contains(item.id) { selection = [item.id] }
        let items = selectedItems
        guard !items.isEmpty else { return }
        deletionRequest = DeletionRequest(items: items, source: source, root: root, generation: generation)
    }

    func confirmDeletion(_ request: DeletionRequest) {
        deletionRequest = nil
        guard !deleting, !locked, request.generation == generation,
              request.source == source, request.root == root else { return }
        resetMetadataHistory()
        deleting = true
        // A scan started before the deletion must never put deleted items back.
        scanTask?.cancel()
        debounce?.cancel()
        generation = UUID()
        scanning = false
        scanAgain = false
        Task {
            do {
                try validateRoot()
                if source == .folder { _ = try FolderCatalog.load(root: root) }
                else { _ = try LibraryDisk.loadState(root: root) }
            } catch {
                locked = true
                deleting = false
                self.error = "분류 기록을 읽을 수 없어 원본을 삭제하지 않았습니다. 폴더와 CSV를 확인해주세요.\n\(error.localizedDescription)"
                return
            }
            let result = await MediaDeletion.perform(request)
            var next = LibraryState(library: library, deleted: deletedArchive)
            next.remove(result.deleted, at: Date())
            selection.subtract(result.deleted)
            if next != LibraryState(library: library, deleted: deletedArchive) {
                do {
                    if source == .folder { try FolderCatalog.save(next, root: root) }
                    else { try LibraryDisk.saveState(next, root: root) }
                    library = next.library
                    deletedArchive = next.deleted
                    lastSaved = Date()
                } catch {
                    // Original deletion already succeeded; do not present a CSV failure as a rollback.
                    library = next.library
                    deletedArchive = next.deleted
                    locked = true
                    self.error = "원본 삭제는 완료했지만 분류 기록 저장에 실패했습니다. 기존 CSV는 보존했습니다. 폴더를 다시 열어 저장 상태를 확인해주세요.\n\(error.localizedDescription)"
                }
            }
            if let message = result.error {
                self.error = [self.error, message].compactMap { $0 }.joined(separator: "\n\n")
            }
            deleting = false
            scanAgain = false
            rescan()
        }
    }

    func setRating(_ rating: Int) {
        guard library.ratingProperty != nil else { return }
        updateSelected(actionName: "별점 변경") { $0.rating = max(0, min(5, rating)) }
    }

    @discardableResult
    func setRating(_ rating: Int, itemID: UUID) -> Bool {
        guard hasLibrary, !locked, !deleting, deletionRequest == nil, library.ratingProperty != nil,
              (0...5).contains(rating), let index = library.items.firstIndex(where: { $0.id == itemID && $0.available }) else { return false }
        if library.items[index].rating == rating { return true }
        var next = library
        next.items[index].rating = rating
        return commit(next, actionName: "별점 변경")
    }

    func addLabel(_ raw: String, category: Category) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.contains("\n"), !clean.contains("\r") else { error = "옵션 이름은 한 줄로 입력해주세요."; return }
        guard !clean.isEmpty, !selection.isEmpty, category.kind != .rating,
              library.categories.contains(where: { $0.id == category.id }) else { return }
        let label = propertyOptions(for: category).first { $0.localizedCaseInsensitiveCompare(clean) == .orderedSame } ?? clean
        let next = FolderCatalog.applyingLabel(label, to: selection, category: category, in: library)
        if next != library { commit(next) }
    }

    func removeLabel(_ label: String, category: Category) {
        updateSelected(actionName: "\(category.name) 변경") { $0.labels[category.id.uuidString]?.removeAll { $0 == label } }
    }

    func clearLabels(category: Category) {
        updateSelected(actionName: "\(category.name) 변경") { $0.labels.removeValue(forKey: category.id.uuidString) }
    }

    func setNotes(_ notes: String) {
        guard selectedItems.count == 1, selectedItems.first?.notes != notes else { return }
        updateSelected(actionName: "메모 변경") { $0.notes = notes }
    }

    func setNotes(_ notes: String, itemID: UUID) {
        var next = library
        guard let index = next.items.firstIndex(where: { $0.id == itemID }), next.items[index].notes != notes else { return }
        next.items[index].notes = notes
        commit(next, actionName: "메모 변경")
    }

    private func updateSelected(actionName: String = "분류 정보 변경", _ body: (inout MediaItem) -> Void) {
        guard !selection.isEmpty else { return }
        var next = library
        for index in next.items.indices where selection.contains(next.items[index].id) { body(&next.items[index]) }
        if next != library { commit(next, actionName: actionName) }
    }

    @discardableResult
    func addCategory(_ name: String, kind: PropertyKind = .singleSelect) -> Bool {
        guard kind != .rating else { return false }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return false }
        guard !editableProperties.contains(where: { $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }),
              kind != .rating || library.ratingProperty == nil else {
            error = "같은 이름의 속성 또는 별점 속성이 이미 있습니다."
            return false
        }
        var next = library
        var property = library.categories.first { $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }
            ?? Category(name: clean, kind: kind)
        if !next.categories.contains(where: { $0.id == property.id }) { next.categories.append(property) }
        if source == .folder, var schema = next.folderSchemas[propertyFolder] {
            let displayID = property.id.uuidString
            property.id = UUID(); property.kind = kind; property.options = []
            schema.properties.append(property)
            schema.displayIDs[property.id.uuidString] = displayID
            next.folderSchemas[propertyFolder] = schema
        }
        return commit(next, actionName: "속성 추가")
    }

    func renameCategory(_ category: Category, to name: String) {
        guard library.categories.first(where: { $0.id == category.id })?.kind != .rating else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        guard !editableProperties.contains(where: { $0.id != category.id && $0.name.localizedCaseInsensitiveCompare(clean) == .orderedSame }) else {
            error = "같은 이름의 분류가 이미 있습니다."
            return
        }
        var next = library
        if source == .folder, var schema = next.folderSchemas[propertyFolder] {
            guard let index = schema.properties.firstIndex(where: { schema.displayIDs[$0.id.uuidString] == category.id.uuidString }) else { return }
            schema.properties[index].name = clean
            next.folderSchemas[propertyFolder] = schema
            commit(next, actionName: "속성 이름 변경")
            return
        }
        if let index = next.categories.firstIndex(where: { $0.id == category.id }) { next.categories[index].name = clean }
        if commit(next, actionName: "속성 이름 변경"), query.sortCategory?.id == category.id { query.sortCategory = next.categories.first { $0.id == category.id } }
    }

    func labels(for category: Category) -> [(String, Int)] {
        folderScope.snapshot.labels[category.id] ?? []
    }

    func removeCategory(_ category: Category) {
        guard library.categories.first(where: { $0.id == category.id })?.kind != .rating else { return }
        var state = LibraryState(library: library, deleted: deletedArchive)
        if source == .folder, var schema = state.library.folderSchemas[propertyFolder] {
            guard let property = schema.properties.first(where: { schema.displayIDs[$0.id.uuidString] == category.id.uuidString }) else { return }
            schema.properties.removeAll { $0.id == property.id }
            schema.displayIDs.removeValue(forKey: property.id.uuidString)
            state.library.folderSchemas[propertyFolder] = schema
            for index in state.library.items.indices where state.library.items[index].folderPath == propertyFolder {
                state.library.items[index].labels.removeValue(forKey: category.id.uuidString)
            }
            for index in state.deleted.records.indices where state.deleted.records[index].item.folderPath == propertyFolder {
                state.deleted.records[index].item.labels.removeValue(forKey: category.id.uuidString)
            }
            commit(state, actionName: "속성 삭제")
            return
        }
        state.removeProperty(category.id)
        if commit(state, actionName: "속성 삭제") {
            query.facets.removeValue(forKey: category.id.uuidString)
            query.emptyFacets.remove(category.id.uuidString)
            if query.sortCategory?.id == category.id { query.sortCategory = nil }
        }
    }

    func moveCategory(_ category: Category, by offset: Int) {
        if source == .folder, var schema = library.folderSchemas[propertyFolder] {
            guard let index = schema.properties.firstIndex(where: { schema.displayIDs[$0.id.uuidString] == category.id.uuidString }),
                  schema.properties.indices.contains(index + offset), schema.properties[index].kind != .rating,
                  schema.properties[index + offset].kind != .rating else { return }
            var next = library
            schema.properties.swapAt(index, index + offset)
            next.folderSchemas[propertyFolder] = schema
            commit(next, actionName: "속성 순서 변경")
            return
        }
        guard let index = library.categories.firstIndex(where: { $0.id == category.id }),
              library.categories[index].kind != .rating,
              library.categories.indices.contains(index + offset),
              library.categories[index + offset].kind != .rating else { return }
        var next = library
        next.categories.swapAt(index, index + offset)
        commit(next, actionName: "속성 순서 변경")
    }

    func moveOption(_ value: String, before target: String, category: Category) {
        guard value != target, let index = library.categories.firstIndex(where: { $0.id == category.id }) else { return }
        var options = propertyOptions(for: category)
        guard let source = options.firstIndex(of: value) else { return }
        options.remove(at: source)
        guard let destination = options.firstIndex(of: target) else { return }
        options.insert(value, at: destination)
        var next = library
        next.categories[index].options = options
        for path in Array(next.folderSchemas.keys) {
            if let optionFolders, !optionFolders.contains(path) { continue }
            var schema = next.folderSchemas[path]!
            for index in schema.properties.indices where schema.displayIDs[schema.properties[index].id.uuidString] == category.id.uuidString {
                let local = Set(schema.properties[index].options)
                schema.properties[index].options = options.filter { local.contains($0) }
            }
            next.folderSchemas[path] = schema
        }
        commit(next, actionName: "옵션 순서 변경")
    }

    func renameOption(_ value: String, to raw: String, category: Category) {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.contains("\n"), !clean.contains("\r") else { error = "옵션 이름은 한 줄로 입력해주세요."; return }
        guard !clean.isEmpty, clean != value else { return }
        guard !propertyOptions(for: category).contains(where: { $0 != value && $0.localizedCaseInsensitiveCompare(clean) == .orderedSame }) else {
            error = "같은 이름의 옵션이 이미 있습니다."
            return
        }
        var state = LibraryState(library: library, deleted: deletedArchive)
        state.replaceOption(value, with: clean, in: category, folders: optionFolders)
        var nextQuery = query
        if nextQuery.facets[category.id.uuidString] == value { nextQuery.facets[category.id.uuidString] = clean }
        commit(state, query: nextQuery, actionName: "옵션 이름 변경")
    }

    func deleteOption(_ value: String, category: Category) {
        var state = LibraryState(library: library, deleted: deletedArchive)
        state.replaceOption(value, with: nil, in: category, folders: optionFolders)
        if commit(state, actionName: "옵션 삭제"), query.facets[category.id.uuidString] == value { query.facets.removeValue(forKey: category.id.uuidString) }
    }

    func url(for item: MediaItem) -> URL { mediaFolder.appendingPathComponent(item.filename) }
    func reveal(_ item: MediaItem) {
        if item.photoAssetIdentifier != nil { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Photos.app")) }
        else { NSWorkspace.shared.activateFileViewerSelecting([url(for: item)]) }
    }
    func showFiles() { if hasLibrary { NSWorkspace.shared.open(mediaFolder) } }
    func showMetadataFolder() { if hasLibrary { NSWorkspace.shared.open(LibraryDisk.metadataURL(root: root).deletingLastPathComponent()) } }
    func exportCSV() {
        guard hasLibrary else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(AppBrand.name)-분류.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try library.csv().write(to: url, atomically: true, encoding: .utf8) }
        catch { self.error = "CSV 내보내기에 실패했습니다.\n\(error.localizedDescription)" }
    }
}
