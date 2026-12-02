import Foundation

/// Each directory owns its direct files; the combined catalog only exists in memory.
enum FolderCatalog {
    private struct Write: Codable {
        var directory: String
        var identity: String
        var catalog: String
        var archive: String
        func state() throws -> LibraryState {
            LibraryState(library: try Library.fromCatalogCSV(catalog), deleted: try DeletedArchive.fromCSV(archive))
        }
    }
    private static func pendingURL(_ root: URL) -> URL { root.appendingPathComponent(".gallery/folders-pending.json") }

    static func directories(root: URL) throws -> [String: URL] {
        try validateDirectory(root)
        var result = ["": root]
        var queue: [(String, URL)] = [("", root)]
        var index = 0
        while index < queue.count {
            let (path, directory) = queue[index]; index += 1
            for url in try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey], options: [.skipsHiddenFiles]) {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey])
                guard values.isDirectory == true, values.isSymbolicLink != true, values.isPackage != true else { continue }
                let relative = path.isEmpty ? url.lastPathComponent : path + "/" + url.lastPathComponent
                result[relative] = url; queue.append((relative, url))
            }
        }
        return result
    }

    static func load(root: URL, previous: LibraryState? = nil) throws -> LibraryState {
        try recover(root: root)
        let folders = try directories(root: root)
        // Read and validate every existing catalog before any migration writes.
        var states: [String: LibraryState] = [:]
        for path in folders.keys.sorted() {
            let url = folders[path]!
            try validateMetadata(url)
            var state = try LibraryDisk.loadState(root: url)
            try rebindRelocatedDirectory(&state, at: url)
            states[path] = state
        }
        var base = states[""]!
        normalize(&base)
        var categories: [Category] = []
        var schemas: [String: FolderPropertySchema] = [:]
        var active: [String: MediaItem] = [:]
        var deleted: [String: DeletedRecord] = [:]
        for path in states.keys.sorted(by: { a, b in
            let ad = a.split(separator: "/").count, bd = b.split(separator: "/").count
            return ad == bd ? a.localizedStandardCompare(b) == .orderedAscending : ad < bd
        }) {
            var state = states[path]!
            normalize(&state)
            let mapping = mergeCategories(state.library, into: &categories, preferred: previous?.library.categories ?? [])
            schemas[path] = FolderPropertySchema(properties: state.library.categories, displayIDs: mapping)
            for item in state.library.items {
                let item = try prefixed(item, folder: path, mapping: mapping)
                if item.available { active[key(item)] = item }
                else { deleted[key(item)] = DeletedRecord(item: item, deletedAt: Date()) }
            }
        }
        var archiveCategories = categories
        for path in states.keys.sorted() {
            var state = states[path]!
            normalize(&state)
            let archiveLibrary = Library(categories: state.deleted.categories, items: state.deleted.records.map(\.item))
            let mapping = mergeCategories(archiveLibrary, into: &archiveCategories, preferred: previous?.deleted.categories ?? [])
            for record in state.deleted.records {
                var record = record
                record.item = try prefixed(record.item, folder: path, mapping: mapping)
                deleted[key(record.item)] = record
            }
        }
        var ids = Set<UUID>()
        var items: [MediaItem] = []
        for key in active.keys.sorted() {
            var item = active[key]!
            if !ids.insert(item.id).inserted { item.id = UUID(); ids.insert(item.id) }
            items.append(item)
        }
        let activeIdentities = Dictionary(grouping: active.values, by: \.id).mapValues { Set($0.map(\.fileIdentity)) }
        var records: [DeletedRecord] = []
        for key in deleted.keys.sorted() where active[key] == nil {
            if let record = deleted[key], activeIdentities[record.item.id]?.contains(record.item.fileIdentity) == true { continue }
            var record = deleted[key]!
            if !ids.insert(record.item.id).inserted { record.item.id = UUID(); ids.insert(record.item.id) }
            records.append(record)
        }
        base.library.categories = categories; base.library.items = items; base.library.includeSubfolders = true
        base.library.directoryIdentity = try identity(root)
        base.library.catalogDirectories = folders.keys.sorted()
        base.library.folderSchemas = schemas
        base.deleted = DeletedArchive(categories: archiveCategories, records: records)
        if let previous {
            var knownIDs = Set(base.library.items.map(\.id) + base.deleted.records.map { $0.item.id })
            var knownKeys = Set(base.library.items.map(key) + base.deleted.records.map { key($0.item) })
            let missingItems = previous.library.items.filter { !knownIDs.contains($0.id) && !knownKeys.contains(key($0)) }
                + previous.deleted.records.map(\.item).filter { !knownIDs.contains($0.id) && !knownKeys.contains(key($0)) }
            let usedProperties = Set(missingItems.flatMap { $0.labels.filter { !$0.value.isEmpty }.map(\.key) })
            let previousProperties = previous.deleted.aligned(to: previous.library.categories).categories
            let missingLibrary = Library(categories: previousProperties.filter { usedProperties.contains($0.id.uuidString) }, items: missingItems)
            let mapping = mergeCategories(missingLibrary, into: &base.deleted.categories, preferred: previous.library.categories)
            for original in previous.library.items where !knownIDs.contains(original.id) && !knownKeys.contains(key(original)) {
                let item = try prefixed(original, folder: "", mapping: mapping)
                base.library.items.append(item); knownIDs.insert(item.id); knownKeys.insert(key(item))
            }
            for original in previous.deleted.records where !knownIDs.contains(original.item.id) && !knownKeys.contains(key(original.item)) {
                var record = original
                record.item = try prefixed(original.item, folder: "", mapping: mapping)
                base.deleted.records.append(record); knownIDs.insert(record.item.id); knownKeys.insert(key(record.item))
            }
        }
        base.library.catalogProperties = base.library.categories
        return base
    }

    static func save(_ state: LibraryState, root: URL) throws {
        try recover(root: root)
        let folders = try directories(root: root)
        var items: [String: [MediaItem]] = [:]
        var records: [String: [DeletedRecord]] = [:]
        for var item in state.library.items {
            try validatePath(item.filename)
            let folder = item.folderPath
            guard folders[folder] != nil else { throw failure("파일 폴더가 이동되었습니다. 새로고침 후 다시 시도하세요.") }
            item.filename = (item.filename as NSString).lastPathComponent
            items[folder, default: []].append(item)
        }
        for var record in state.deleted.records {
            try validatePath(record.item.filename)
            let folder = record.item.folderPath
            if folders[folder] != nil {
                record.item.filename = (record.item.filename as NSString).lastPathComponent
                records[folder, default: []].append(record)
            } else {
                // A removed whole folder cannot receive a CSV; keep its records at the root.
                records["", default: []].append(record)
            }
        }
        var writes: [Write] = []
        let knownFolders = Set(state.library.catalogDirectories)
        for path in folders.keys.sorted(by: {
            let a = $0.split(separator: "/").count, b = $1.split(separator: "/").count
            return a == b ? $0 < $1 : a > b // Children first; the legacy parent remains intact until last.
        }) {
            // A folder imported after this snapshot must keep its accompanying CSV
            // until the next scan reads it; an unrelated edit must not empty it.
            if !knownFolders.isEmpty && !knownFolders.contains(path) { continue }
            let url = folders[path]!
            try validateMetadata(url)
            let existing = try LibraryDisk.loadState(root: url)
            let local = localState(state, path: path, existing: existing, items: items[path] ?? [], records: records[path] ?? [])
            var library = local.library
            library.includeSubfolders = true
            library.directoryIdentity = try identity(url)
            let localState = LibraryState(library: library, deleted: local.deleted)
            let write = Write(directory: path, identity: try identity(url), catalog: localState.library.catalogCSV(), archive: localState.deleted.csv())
            if (try? Data(contentsOf: LibraryDisk.metadataURL(root: url))) == Data(write.catalog.utf8),
               (try? Data(contentsOf: LibraryDisk.deletedURL(root: url))) == Data(write.archive.utf8) { continue }
            _ = try write.state()
            writes.append(write)
        }
        guard !writes.isEmpty else { return }
        let pending = pendingURL(root)
        try FileManager.default.createDirectory(at: pending.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(writes).write(to: pending, options: .atomic)
        try finish(writes, root: root)
    }

    private static func recover(root: URL) throws {
        try validateDirectory(root); try validateMetadata(root)
        let pending = pendingURL(root)
        guard FileManager.default.fileExists(atPath: pending.path) else { return }
        let writes = try JSONDecoder().decode([Write].self, from: Data(contentsOf: pending))
        try finish(writes, root: root)
    }

    private static func finish(_ writes: [Write], root: URL) throws {
        // Validate the entire replay before touching any CSV; never recreate a moved directory.
        for write in writes {
            if !write.directory.isEmpty { try validatePath(write.directory) }
            let url = write.directory.isEmpty ? root : root.appendingPathComponent(write.directory, isDirectory: true)
            try validateAncestors(url, root: root)
            guard try identity(url) == write.identity else { throw failure("CSV 저장 중 폴더가 이동되거나 교체되었습니다. 분류 기록과 저장 복구 파일은 보존했습니다.") }
            try validateMetadata(url)
            _ = try write.state()
            _ = try LibraryDisk.loadState(root: url)
        }
        for write in writes {
            let url = write.directory.isEmpty ? root : root.appendingPathComponent(write.directory, isDirectory: true)
            let previous = try LibraryDisk.loadState(root: url)
            if previous.library.items.contains(where: { !$0.folderPath.isEmpty }) || previous.deleted.records.contains(where: { !$0.item.folderPath.isEmpty }) {
                let backup = url.appendingPathComponent(".gallery/tree-migration-original", isDirectory: true)
                try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
                for file in [LibraryDisk.metadataURL(root: url), LibraryDisk.deletedURL(root: url)] where FileManager.default.fileExists(atPath: file.path) {
                    let target = backup.appendingPathComponent(file.lastPathComponent)
                    if !FileManager.default.fileExists(atPath: target.path) { try FileManager.default.copyItem(at: file, to: target) }
                }
            }
            try LibraryDisk.saveState(write.state(), root: url)
        }
        try FileManager.default.removeItem(at: pendingURL(root))
    }

    private static func rebindRelocatedDirectory(_ state: inout LibraryState, at directory: URL) throws {
        guard let saved = state.library.directoryIdentity, saved != (try identity(directory)) else { return }
        // A copied directory can have new filesystem IDs. Only rebind its direct files
        // when names, byte counts and modification times still match the accompanying CSV.
        // Replacing a file inside the same directory never uses this fallback.
        for index in state.library.items.indices {
            let item = state.library.items[index]
            try validatePath(item.filename)
            guard item.folderPath.isEmpty else { continue }
            let url = directory.appendingPathComponent(item.filename)
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true, Int64(values.fileSize ?? -1) == item.size,
                  let modified = values.contentModificationDate, abs(modified.timeIntervalSince(item.modified)) < 1 else { continue }
            state.library.items[index].fileIdentity = try FileDeletionValidation.identity(at: url, creationDate: values.creationDate)
        }
    }

    private static func normalize(_ state: inout LibraryState) {
        state.library.enforceFixedRating(preferred: state.deleted.categories.first { $0.kind == .rating })
        state.deleted = state.deleted.aligned(to: state.library.categories)
    }

    private static func localState(_ state: LibraryState, path: String, existing: LibraryState,
                                   items: [MediaItem], records: [DeletedRecord]) -> LibraryState {
        let current = state.library.categories
        let baseline = state.library.catalogProperties
        let schema = state.library.folderSchemas[path]
        let originals = schema?.properties ?? existing.library.categories
        var properties: [Category] = []
        var localIDs: [String: String] = [:]

        // Keep each folder's UUIDs, order, options and selection types. A union in
        // the browser is not a schema edit. Explicit edits affect existing owners.
        for original in originals {
            let displayID = schema?.displayIDs[original.id.uuidString]
                ?? (schema == nil ? current.first { sameName($0.name, original.name) }?.id.uuidString : nil)
            guard let display = current.first(where: { $0.id.uuidString == displayID }) else { continue }
            let before = baseline.first { $0.id == display.id }
            var local = original
            if before == nil || before?.name != display.name { local.name = display.name }
            if before == nil || before?.kind != display.kind { local.kind = display.kind }
            properties.append(local)
            localIDs[display.id.uuidString] = local.id.uuidString
        }

        let allItems = items
        for display in current where localIDs[display.id.uuidString] == nil {
            let usedHere = allItems.contains { !$0.values(for: display).isEmpty }
            let assigned = state.library.folderSchemas.values.contains { $0.displayIDs.values.contains(display.id.uuidString) }
            let createdHere = path.isEmpty && !assigned && !baseline.contains { $0.id == display.id }
            guard usedHere || createdHere else { continue }
            var local = existing.library.categories.first { candidate in
                sameName(candidate.name, display.name) && !properties.contains(where: { $0.id == candidate.id })
            } ?? display
            // Used values add a missing column only to their own folder. They do
            // not copy other folders' unused choices into that column.
            if !createdHere && !existing.library.categories.contains(where: { $0.id == local.id }) { local.options = [] }
            local.name = display.name
            local.kind = display.kind
            if properties.contains(where: { $0.id == local.id }) { local.id = UUID() }
            properties.append(local)
            localIDs[display.id.uuidString] = local.id.uuidString
        }

        let sharedIDs = Set(baseline.map(\.id)).intersection(current.map(\.id))
        if baseline.filter({ sharedIDs.contains($0.id) }).map(\.id) != current.filter({ sharedIDs.contains($0.id) }).map(\.id) {
            let positions = Dictionary(uniqueKeysWithValues: current.enumerated().compactMap { index, property in
                localIDs[property.id.uuidString].map { ($0, index) }
            })
            properties.sort { positions[$0.id.uuidString, default: Int.max] < positions[$1.id.uuidString, default: Int.max] }
        }
        for index in properties.indices where properties[index].kind != .rating {
            let displayID = localIDs.first { $0.value == properties[index].id.uuidString }!.key
            let values = allItems.flatMap { $0.labels[displayID] ?? [] }
            if properties[index].kind == .singleSelect && allItems.contains(where: { ($0.labels[displayID] ?? []).count > 1 }) {
                properties[index].kind = .multiSelect
            }
            for value in values where !properties[index].options.contains(value) { properties[index].options.append(value) }
        }
        func localized(_ original: MediaItem) -> MediaItem {
            var item = original
            item.labels = Dictionary(uniqueKeysWithValues: original.labels.compactMap { key, values in
                localIDs[key].map { ($0, values) }
            })
            return item
        }
        var archiveProperties = properties
        var archiveIDs = localIDs
        for display in state.deleted.categories where archiveIDs[display.id.uuidString] == nil {
            guard records.contains(where: { !$0.item.values(for: display).isEmpty }) else { continue }
            var local = existing.deleted.categories.first { candidate in
                sameName(candidate.name, display.name) && !archiveProperties.contains { $0.id == candidate.id }
            } ?? display
            if archiveProperties.contains(where: { $0.id == local.id }) { local.id = UUID() }
            archiveProperties.append(local)
            archiveIDs[display.id.uuidString] = local.id.uuidString
        }
        for index in archiveProperties.indices where archiveProperties[index].kind != .rating {
            guard let displayID = archiveIDs.first(where: { $0.value == archiveProperties[index].id.uuidString })?.key else { continue }
            let values = records.flatMap { $0.item.labels[displayID] ?? [] }
            if records.contains(where: { ($0.item.labels[displayID] ?? []).count > 1 }) { archiveProperties[index].kind = .multiSelect }
            for value in values where !archiveProperties[index].options.contains(value) { archiveProperties[index].options.append(value) }
        }
        let localRecords = records.map { record -> DeletedRecord in
            var record = record
            record.item.labels = Dictionary(uniqueKeysWithValues: record.item.labels.compactMap { key, values in
                archiveIDs[key].map { ($0, values) }
            })
            return record
        }
        return LibraryState(library: Library(categories: properties, items: items.map(localized)),
                            deleted: DeletedArchive(categories: archiveProperties, records: localRecords))
    }

    private static func sameName(_ a: String, _ b: String) -> Bool { a.localizedCaseInsensitiveCompare(b) == .orderedSame }

    static func selectionKind(for category: Category, folder: String, in library: Library) -> PropertyKind {
        guard let schema = library.folderSchemas[folder],
              let local = schema.properties.first(where: { schema.displayIDs[$0.id.uuidString] == category.id.uuidString }) else {
            return category.kind
        }
        return local.kind
    }

    static func applyingLabel(_ label: String, to selection: Set<UUID>, category: Category, in library: Library) -> Library {
        guard category.kind != .rating, !label.isEmpty,
              let propertyIndex = library.categories.firstIndex(where: { $0.id == category.id }),
              library.items.contains(where: { selection.contains($0.id) }) else { return library }
        var next = library
        if !next.categories[propertyIndex].options.contains(label) { next.categories[propertyIndex].options.append(label) }
        let folders = Set(next.items.filter { selection.contains($0.id) }.map(\.folderPath))
        for folder in folders {
            guard var schema = next.folderSchemas[folder],
                  !schema.properties.contains(where: { schema.displayIDs[$0.id.uuidString] == category.id.uuidString }) else { continue }
            // A missing local column adopts the editor's displayed type, even if
            // an unrelated folder makes the full-tree display union multi-select.
            var local = category
            local.id = UUID(); local.options = []
            schema.properties.append(local)
            schema.displayIDs[local.id.uuidString] = category.id.uuidString
            next.folderSchemas[folder] = schema
        }
        for index in next.items.indices where selection.contains(next.items[index].id) {
            let kind = selectionKind(for: category, folder: next.items[index].folderPath, in: next)
            next.items[index].labels[category.id.uuidString] = PropertyOptions.applying(label, to: next.items[index].values(for: category), kind: kind)
        }
        return next
    }

    static func displayLibrary(_ library: Library, folders: Set<String>? = nil) -> Library {
        guard !library.folderSchemas.isEmpty else { return library }
        let paths = folders ?? Set(library.folderSchemas.keys)
        let items = library.items.filter { $0.available && paths.contains($0.folderPath) }
        var ids = Set(items.flatMap { $0.labels.filter { !$0.value.isEmpty }.map(\.key) })
        var options: [String: [String]] = [:]
        var kinds: [String: PropertyKind] = [:]
        for path in paths.sorted() {
            guard let schema = library.folderSchemas[path] else { continue }
            for local in schema.properties {
                guard let id = schema.displayIDs[local.id.uuidString] else { continue }
                ids.insert(id)
                if kinds[id] != .multiSelect { kinds[id] = local.kind }
                for option in local.options where !(options[id] ?? []).contains(option) { options[id, default: []].append(option) }
            }
        }
        for property in library.categories where !library.catalogProperties.contains(where: { $0.id == property.id }) {
            let assigned = library.folderSchemas.values.contains { $0.displayIDs.values.contains(property.id.uuidString) }
            if paths.contains("") && !assigned { ids.insert(property.id.uuidString); options[property.id.uuidString] = property.options }
        }
        var properties = library.categories.filter { ids.contains($0.id.uuidString) }.map { property -> Category in
            var property = property
            property.options = options[property.id.uuidString] ?? []
            if let kind = kinds[property.id.uuidString] { property.kind = kind }
            if property.kind == .singleSelect && items.contains(where: { $0.values(for: property).count > 1 }) { property.kind = .multiSelect }
            return property
        }
        if paths.count == 1, let path = paths.first, let schema = library.folderSchemas[path] {
            let positions = Dictionary(uniqueKeysWithValues: schema.properties.enumerated().compactMap { index, property in
                schema.displayIDs[property.id.uuidString].map { ($0, index) }
            })
            properties.sort { positions[$0.id.uuidString, default: Int.max] < positions[$1.id.uuidString, default: Int.max] }
        }
        return Library(categories: properties, items: items)
    }

    private static func mergeCategories(_ library: Library, into categories: inout [Category], preferred: [Category] = []) -> [String: String] {
        var mapping: [String: String] = [:]
        var used = Set<UUID>()
        for property in library.categories {
            let existing = property.kind == .rating ? categories.firstIndex(where: { $0.kind == .rating })
                : categories.firstIndex(where: { sameName($0.name, property.name) && $0.kind != .rating && !used.contains($0.id) })
            let index: Int
            if let existing {
                index = existing
                if property.kind == .multiSelect { categories[index].kind = .multiSelect }
            }
            else {
                var property = property
                if let previous = preferred.first(where: { sameName($0.name, property.name) }), !categories.contains(where: { $0.id == previous.id }) {
                    property.id = previous.id
                }
                if categories.contains(where: { $0.id == property.id }) { property.id = UUID() }
                categories.append(property); index = categories.count - 1
            }
            used.insert(categories[index].id)
            mapping[property.id.uuidString] = categories[index].id.uuidString
            for option in library.options(for: property) where !categories[index].options.contains(option) {
                categories[index].options.append(option)
            }
        }
        return mapping
    }

    private static func prefixed(_ original: MediaItem, folder: String, mapping: [String: String]) throws -> MediaItem {
        try validatePath(original.filename)
        var item = original
        if !folder.isEmpty { item.filename = folder + "/" + item.filename }
        item.labels = Dictionary(uniqueKeysWithValues: original.labels.compactMap { key, values in mapping[key].map { ($0, values) } })
        return item
    }
    private static func key(_ item: MediaItem) -> String { item.filename + "\0" + item.fileIdentity }
    private static func validatePath(_ path: String) throws {
        let pieces = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !pieces.isEmpty, pieces.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else { throw CatalogError.invalidCSV }
    }
    private static func validateDirectory(_ url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw failure("폴더가 없거나 심볼릭 링크입니다. 기존 CSV는 보존했습니다.") }
    }
    private static func validateAncestors(_ url: URL, root: URL) throws {
        var directory = url
        while directory.standardizedFileURL != root.standardizedFileURL {
            try validateDirectory(directory)
            let parent = directory.deletingLastPathComponent()
            guard parent != directory else { throw CatalogError.invalidCSV }
            directory = parent
        }
        try validateDirectory(root)
    }
    private static func validateMetadata(_ directory: URL) throws {
        for name in [".gallery", ".gallery.csv", ".deleted.csv", "gallery.csv", ".gallery/gallery.csv", ".gallery/deleted.csv", ".gallery/library.json",
                     ".gallery/pending-write.json", ".gallery/folders-pending.json", ".gallery/gallery.backup.csv",
                     ".gallery/tree-migration-original", ".gallery/tree-migration-original/.gallery.csv", ".gallery/tree-migration-original/.deleted.csv",
                     ".gallery/tree-migration-original/gallery.csv", ".gallery/tree-migration-original/deleted.csv"] {
            let url = directory.appendingPathComponent(name)
            if let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) {
                guard attributes[.type] as? FileAttributeType != .typeSymbolicLink else { throw failure("분류 파일이 심볼릭 링크여서 쓰지 않았습니다. 기존 파일은 보존했습니다.") }
            }
        }
    }
    private static func identity(_ url: URL) throws -> String {
        let values = try url.resourceValues(forKeys: [.creationDateKey])
        return try FileDeletionValidation.identity(at: url, creationDate: values.creationDate)
    }
    private static func failure(_ message: String) -> NSError { NSError(domain: "Gallery.FolderCatalog", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
}
