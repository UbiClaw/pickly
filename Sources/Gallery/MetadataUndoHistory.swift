import Foundation
import CryptoKit
import Photos
import UniformTypeIdentifiers

struct MetadataUndoHistory {
    struct Entry {
        let title: String
        let before: LibraryState
        let after: LibraryState
    }
    private(set) var undo: [Entry] = []
    private(set) var redo: [Entry] = []
    private let maximumEntries = 20
    private let maximumRetainedItems = 200_000

    mutating func reset() { undo.removeAll(); redo.removeAll() }

    mutating func record(title: String, before: LibraryState, after: LibraryState) {
        guard before != after else { return }
        redo.removeAll()
        undo.append(Entry(title: title, before: before, after: after))
        func size(_ entry: Entry) -> Int {
            entry.before.library.items.count + entry.after.library.items.count
                + entry.before.deleted.records.count + entry.after.deleted.records.count
        }
        var retained = undo.reduce(0) { $0 + size($1) }
        while undo.count > 1 && (undo.count > maximumEntries || retained > maximumRetainedItems) {
            retained -= size(undo.removeFirst())
        }
    }

    mutating func didUndo() { if let entry = undo.popLast() { redo.append(entry) } }
    mutating func didRedo() { if let entry = redo.popLast() { undo.append(entry) } }
}

enum MetadataUndoValidation {
    private static func sameDate(_ a: Date, _ b: Date) -> Bool { abs(a.timeIntervalSince(b)) < 0.00001 }

    static func sameMedia(_ discovered: [MediaItem], _ previous: [MediaItem]) -> Bool {
        guard discovered.count == previous.count else { return false }
        let expected = Dictionary(grouping: previous, by: { $0.filename + "\0" + $0.fileIdentity })
        return discovered.allSatisfy { item in
            guard let old = expected[item.filename + "\0" + item.fileIdentity], old.count == 1, let old = old.first else { return false }
            return old.kind == item.kind && old.size == item.size && sameDate(old.modified, item.modified)
                && old.duration == item.duration
        }
    }

    /// Hash only owned metadata and directory identities. A watcher event from
    /// our own CSV save must not erase the just-created Undo command.
    static func persistenceStamp(root: URL, source: LibrarySource) throws -> String {
        let directories = source == .folder ? try FolderCatalog.directories(root: root) : ["": root]
        var digest = SHA256()
        func add(_ data: Data) {
            digest.update(data: Data(String(data.count).utf8))
            digest.update(data: Data([0]))
            digest.update(data: data)
        }
        for path in directories.keys.sorted() {
            let folder = directories[path]!
            add(Data(path.utf8))
            let values = try folder.resourceValues(forKeys: [.creationDateKey])
            add(Data(try FileDeletionValidation.identity(at: folder, creationDate: values.creationDate).utf8))
            let metadata = folder.appendingPathComponent(".gallery", isDirectory: true)
            if let attributes = try? FileManager.default.attributesOfItem(atPath: metadata.path),
               attributes[.type] as? FileAttributeType != .typeDirectory { throw CocoaError(.fileReadInvalidFileName) }
            for name in ["pending-write.json", "folders-pending.json"] {
                if FileManager.default.fileExists(atPath: metadata.appendingPathComponent(name).path) { throw CocoaError(.fileReadUnknown) }
            }
            for name in ["gallery.csv", "deleted.csv"] {
                let file = metadata.appendingPathComponent(name)
                add(Data(name.utf8))
                if FileManager.default.fileExists(atPath: file.path) {
                    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                    guard attributes[.type] as? FileAttributeType == .typeRegular else { throw CocoaError(.fileReadInvalidFileName) }
                    add(try Data(contentsOf: file))
                } else { add(Data()) }
            }
        }
        return digest.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// Check files immediately before replay, including changes which have not
    /// reached the debounced watcher yet. Never recreate a deleted media record.
    static func mediaStillCurrent(_ library: Library, root: URL, source: LibrarySource) throws -> Bool {
        if source == .photos {
            let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard status == .authorized || status == .limited else { return false }
            let expected = Dictionary(grouping: library.items, by: \.fileIdentity)
            let assets = PHAsset.fetchAssets(with: nil)
            var count = 0
            for index in 0..<assets.count {
                let asset = assets.object(at: index)
                guard asset.mediaType == .image || asset.mediaType == .video else { continue }
                count += 1
                guard let matches = expected["photos:" + asset.localIdentifier], matches.count == 1, let old = matches.first,
                      old.kind == (asset.mediaType == .image ? .photo : .video),
                      sameDate(old.modified, asset.modificationDate ?? asset.creationDate ?? .distantPast) else { return false }
                if old.kind == .video && old.duration != asset.duration { return false }
            }
            return count == library.items.count
        }
        guard source == .folder else { return false }
        let folders = try FolderCatalog.directories(root: root)
        guard Set(folders.keys) == Set(library.catalogDirectories) else { return false }
        let expected = Dictionary(grouping: library.items, by: \.filename)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
        var count = 0
        for (path, folder) in folders {
            for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) {
                let values = try file.resourceValues(forKeys: keys)
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                let type = values.contentType ?? UTType(filenameExtension: file.pathExtension)
                let kind: MediaKind
                if type?.conforms(to: .image) == true { kind = .photo }
                else if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true { kind = .video }
                else { continue }
                count += 1
                let name = path.isEmpty ? file.lastPathComponent : path + "/" + file.lastPathComponent
                guard let matches = expected[name], matches.count == 1, let old = matches.first,
                      old.kind == kind, old.size == Int64(values.fileSize ?? 0),
                      let modified = values.contentModificationDate, sameDate(old.modified, modified),
                      old.fileIdentity == (try FileDeletionValidation.identity(at: file, creationDate: values.creationDate)) else { return false }
            }
        }
        return count == library.items.count
    }
}
