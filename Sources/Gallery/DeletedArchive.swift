import Foundation

struct DeletedRecord: Equatable {
    var item: MediaItem
    var deletedAt: Date
}

struct DeletedArchive: Equatable {
    static let retention: TimeInterval = 7 * 24 * 60 * 60
    var categories: [Category] = []
    var records: [DeletedRecord] = []

    mutating func expire(at now: Date) {
        records.removeAll { now.timeIntervalSince($0.deletedAt) >= Self.retention }
    }

    func aligned(to current: [Category]) -> DeletedArchive {
        var result = self
        result.categories = current
        var mapping: [String: String] = [:]
        for category in categories {
            let target = (category.kind == .rating ? result.categories.first { $0.kind == .rating } : nil)
                ?? result.categories.first { $0.id == category.id || $0.name == category.name } ?? category
            if !result.categories.contains(where: { $0.id == target.id }) { result.categories.append(target) }
            mapping[category.id.uuidString] = target.id.uuidString
        }
        for index in result.records.indices {
            result.records[index].item.labels = Dictionary(uniqueKeysWithValues: result.records[index].item.labels.compactMap { key, values in
                mapping[key].map { ($0, values) }
            })
        }
        return result
    }

    func csv() -> String {
        let catalog = Library(categories: categories, items: records.map(\.item))
        let dates = Dictionary(uniqueKeysWithValues: records.map { ($0.item.id.uuidString, $0.deletedAt) })
        var rows = try! CSVCodec.decode(catalog.catalogCSV())
        rows[0].insert("_삭제시각", at: 12)
        for index in rows.indices.dropFirst() {
            let timestamp = dates[rows[index][9]].map { String($0.timeIntervalSince1970) } ?? ""
            rows[index].insert(timestamp, at: 12)
        }
        return CSVCodec.encode(rows)
    }

    static func fromCSV(_ text: String) throws -> DeletedArchive {
        var rows = try CSVCodec.decode(text)
        guard let header = rows.first, header.count >= 13, header[12] == "_삭제시각" else { throw CatalogError.invalidCSV }
        var dates: [Date] = []
        rows[0].remove(at: 12)
        for index in rows.indices.dropFirst() {
            if rows[index].count == header.count, rows[index][0].isEmpty, rows[index][1] == "_속성", rows[index][12].isEmpty {
                rows[index].remove(at: 12)
                continue
            }
            guard rows[index].count == header.count,
                  let timestamp = Double(rows[index][12]), timestamp.isFinite, timestamp >= 0,
                  rows[index][6] == "false" else { throw CatalogError.invalidCSV }
            dates.append(Date(timeIntervalSince1970: timestamp))
            rows[index].remove(at: 12)
        }
        let catalog = try Library.fromCatalogCSV(CSVCodec.encode(rows))
        return DeletedArchive(categories: catalog.categories, records: zip(catalog.items, dates).map { DeletedRecord(item: $0, deletedAt: $1) })
    }
}

struct LibraryState: Equatable {
    var library: Library
    var deleted: DeletedArchive

    mutating func removeProperty(_ id: UUID) {
        guard library.categories.first(where: { $0.id == id })?.kind != .rating else { return }
        library.categories.removeAll { $0.id == id }
        deleted.categories.removeAll { $0.id == id }
        for index in library.items.indices { library.items[index].labels.removeValue(forKey: id.uuidString) }
        for index in deleted.records.indices { deleted.records[index].item.labels.removeValue(forKey: id.uuidString) }
    }

    mutating func replaceOption(_ old: String, with new: String?, in category: Category, folders: Set<String>? = nil) {
        func replace(_ values: [String]) -> [String] {
            var result: [String] = []
            for value in values {
                if let value = value == old ? new : value, !result.contains(value) { result.append(value) }
            }
            return result
        }
        if let index = library.categories.firstIndex(where: { $0.id == category.id }) {
            library.categories[index].options = replace(library.options(for: category))
        }
        for path in Array(library.folderSchemas.keys) {
            if let folders, !folders.contains(path) { continue }
            var schema = library.folderSchemas[path]!
            for index in schema.properties.indices where schema.displayIDs[schema.properties[index].id.uuidString] == category.id.uuidString {
                schema.properties[index].options = replace(schema.properties[index].options)
            }
            library.folderSchemas[path] = schema
        }
        for index in library.items.indices where folders == nil || folders!.contains(library.items[index].folderPath) {
            library.items[index].labels[category.id.uuidString] = replace(library.items[index].values(for: category))
        }
        for index in deleted.records.indices where folders == nil || folders!.contains(deleted.records[index].item.folderPath) {
            deleted.records[index].item.labels[category.id.uuidString] = replace(deleted.records[index].item.values(for: category))
        }
        if let index = deleted.categories.firstIndex(where: { $0.id == category.id }) {
            deleted.categories[index].options = replace(deleted.categories[index].options)
        }
    }

    mutating func reconcile(_ discovered: [MediaItem], at now: Date) {
        let activeProperties = library.categories
        let independentFolders = !library.folderSchemas.isEmpty
        deleted.expire(at: now)
        deleted = deleted.aligned(to: library.categories)
        library.categories = deleted.categories
        let existing = Set(library.items.map(\.id))
        library.items.append(contentsOf: deleted.records.map(\.item).filter { !existing.contains($0.id) })
        library.merge(discovered)
        let dates = Dictionary(uniqueKeysWithValues: deleted.records.map { ($0.item.id, $0.deletedAt) })
        deleted.records = library.items.filter { !$0.available }.map {
            DeletedRecord(item: $0, deletedAt: dates[$0.id] ?? now)
        }
        library.items.removeAll { !$0.available }
        if independentFolders {
            library.categories = activeProperties
            // Only a restored active file can reintroduce an archive-only property.
            // Missing folders' retained classifications must not appear in menus.
            for var property in deleted.categories where !library.categories.contains(where: { $0.id == property.id }) {
                let values = library.items.flatMap { $0.values(for: property) }
                guard !values.isEmpty else { continue }
                property.options = Array(NSOrderedSet(array: values)) as? [String] ?? values
                library.categories.append(property)
                library.catalogProperties.append(property)
            }
        }
    }

    mutating func reconcileFolder(_ discovered: [MediaItem], at now: Date) {
        // Files outside the scan scope remain classified, rather than becoming deleted records.
        let unscanned = library.includeSubfolders ? [] : library.items.filter { $0.available && !$0.folderPath.isEmpty }
        reconcile(discovered + unscanned, at: now)
    }

    mutating func remove(_ ids: Set<UUID>, at now: Date) {
        deleted.expire(at: now)
        deleted = deleted.aligned(to: library.categories)
        for var item in library.items where ids.contains(item.id) {
            item.available = false
            deleted.records.removeAll { $0.item.id == item.id }
            deleted.records.append(DeletedRecord(item: item, deletedAt: now))
        }
        library.items.removeAll { ids.contains($0.id) }
    }
}

extension LibraryDisk {
    private struct PendingWrite: Codable {
        var catalog: String
        var deleted: String
        func state() throws -> LibraryState {
            LibraryState(library: try Library.fromCatalogCSV(catalog), deleted: try DeletedArchive.fromCSV(deleted))
        }
    }

    static func deletedURL(root: URL) -> URL { root.appendingPathComponent(".gallery/deleted.csv") }
    static func pendingURL(root: URL) -> URL { root.appendingPathComponent(".gallery/pending-write.json") }

    static func loadState(root: URL) throws -> LibraryState {
        try migrateCatalog(root: root)
        try migrateCSV(from: root.appendingPathComponent(".deleted.csv"), to: deletedURL(root: root)) {
            _ = try DeletedArchive.fromCSV($0)
        }
        let pending = pendingURL(root: root)
        if FileManager.default.fileExists(atPath: pending.path) {
            let write = try JSONDecoder().decode(PendingWrite.self, from: Data(contentsOf: pending))
            let state = try write.state()
            try finish(write, root: root)
            return state
        }
        let url = deletedURL(root: root)
        let archive: DeletedArchive
        do {
            archive = FileManager.default.fileExists(atPath: url.path)
                ? try DeletedArchive.fromCSV(String(contentsOf: url, encoding: .utf8)) : DeletedArchive()
        } catch {
            throw NSError(domain: "Gallery", code: 2, userInfo: [NSLocalizedDescriptionKey: "삭제 기록 CSV를 읽지 못했습니다. 기존 파일을 보존했습니다.\n\(url.path)\n\(error.localizedDescription)"])
        }
        let library = try load(root: root)
        return LibraryState(library: library, deleted: archive.aligned(to: library.categories))
    }

    static func saveState(_ state: LibraryState, root: URL) throws {
        // Validate existing CSVs before touching either one. A corrupt archive is never replaced.
        _ = try loadState(root: root)
        let write = PendingWrite(catalog: state.library.catalogCSV(), deleted: state.deleted.csv())
        _ = try write.state()
        let catalogURL = metadataURL(root: root), archiveURL = deletedURL(root: root)
        let catalogChanged = (try? Data(contentsOf: catalogURL)) != Data(write.catalog.utf8)
        let archiveChanged = (try? Data(contentsOf: archiveURL)) != Data(write.deleted.utf8)
        guard catalogChanged || archiveChanged else { return }
        if catalogChanged && archiveChanged {
            // The small journal makes a two-CSV move recoverable after an interrupted write.
            let pending = pendingURL(root: root)
            try FileManager.default.createDirectory(at: pending.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(write).write(to: pending, options: .atomic)
            try finish(write, root: root)
        } else if catalogChanged {
            try save(state.library, root: root, retainingBackupIDs: Set(state.library.items.map(\.id)))
        } else {
            try FileManager.default.createDirectory(at: archiveURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(write.deleted.utf8).write(to: archiveURL, options: .atomic)
        }
    }

    private static func finish(_ write: PendingWrite, root: URL) throws {
        let state = try write.state()
        let archive = deletedURL(root: root)
        try FileManager.default.createDirectory(at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(write.deleted.utf8).write(to: archive, options: .atomic)
        try save(state.library, root: root, retainingBackupIDs: Set(state.library.items.map(\.id)))
        try FileManager.default.removeItem(at: pendingURL(root: root))
    }
}
