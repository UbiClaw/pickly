import Foundation
import UniformTypeIdentifiers
import AVFoundation
import ImageIO

struct RecentFolderHistory: Equatable {
    static let defaultsKey = "Gallery.recentFolders"
    private(set) var paths: [String] = []
    var folders: [URL] { paths.map { URL(fileURLWithPath: $0, isDirectory: true) } }

    static func load(from defaults: UserDefaults, legacyFolder: String? = nil) -> Self {
        var history = Self()
        if let saved = defaults.stringArray(forKey: defaultsKey) {
            for path in saved.reversed() where path.hasPrefix("/") {
                history.record(URL(fileURLWithPath: path, isDirectory: true))
            }
        } else if defaults.object(forKey: defaultsKey) == nil,
                  let path = legacyFolder, path.hasPrefix("/") {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            if FileManager.default.fileExists(atPath: LibraryDisk.metadataURL(root: folder).path) {
                history.record(folder)
            }
        }
        history.save(to: defaults)
        return history
    }

    mutating func record(_ folder: URL) {
        let path = folder.standardizedFileURL.path
        paths.removeAll { $0 == path }
        paths.insert(path, at: 0)
    }

    mutating func remove(_ folder: URL) {
        paths.removeAll { $0 == folder.standardizedFileURL.path }
    }

    func save(to defaults: UserDefaults) { defaults.set(paths, forKey: Self.defaultsKey) }
}

enum MediaKind: String, Codable, CaseIterable { case photo, video }

enum PropertyKind: String, Codable { case singleSelect, multiSelect, rating }

enum PropertyOptions {
    static func filtered(_ options: [String], search: String) -> [String] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty ? options : options.filter { $0.localizedCaseInsensitiveContains(term) }
    }
    static func exact(_ options: [String], search: String) -> String? {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return options.first { $0.localizedCaseInsensitiveCompare(term) == .orderedSame }
    }
    static func applying(_ option: String, to current: [String], kind: PropertyKind) -> [String] {
        if kind == .singleSelect { return [option] }
        return current.contains(option) ? current : current + [option]
    }
}

struct Category: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var name: String
    var kind: PropertyKind = .multiSelect
    var options: [String] = []
    var iconName: String?
    var symbol: String {
        if kind == .rating { return "star" }
        if let iconName { return iconName }
        // Older schemas did not store an icon. Keep the built-in icons on upgrade.
        switch name {
        case "사람": return "person.2"
        case "위치": return "mappin"
        case "태그": return "tag"
        default: return "list.bullet"
        }
    }

    private enum CodingKeys: String, CodingKey { case id, name, kind, options, iconName }
    init(id: UUID = UUID(), name: String, kind: PropertyKind = .multiSelect, options: [String] = [], iconName: String? = "list.bullet") {
        self.id = id; self.name = name; self.kind = kind; self.options = options; self.iconName = iconName
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        kind = try values.decodeIfPresent(PropertyKind.self, forKey: .kind) ?? .multiSelect
        options = try values.decodeIfPresent([String].self, forKey: .options) ?? []
        iconName = try values.decodeIfPresent(String.self, forKey: .iconName)
        if iconName == nil { iconName = symbol }
    }
}

struct MediaItem: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var filename: String
    var fileIdentity: String
    var kind: MediaKind
    var size: Int64
    var modified: Date
    var added: Date = Date()
    var duration: Double?
    var capturedAt: Date?
    var rating: Int = 0
    var labels: [String: [String]] = [:]
    var notes: String = ""
    var available: Bool = true
    var folderPath: String { (filename as NSString).deletingLastPathComponent }

    var photoAssetIdentifier: String? {
        fileIdentity.hasPrefix("photos:") ? String(fileIdentity.dropFirst(7)) : nil
    }

    func values(for category: Category) -> [String] { labels[category.id.uuidString] ?? [] }
    var durationText: String {
        guard let duration, duration.isFinite else { return kind == .video ? "—" : "사진" }
        let seconds = Int(duration.rounded(.down))
        return seconds >= 3600
            ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
            : String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct FolderPropertySchema: Equatable {
    var properties: [Category]
    // Local property UUID -> combined, display-only property UUID.
    var displayIDs: [String: String]
}

struct Library: Codable, Equatable {
    var version: Int = 1
    var categories: [Category] = [
        Category(name: "별점", kind: .rating),
        Category(name: "사람", kind: .multiSelect, iconName: "person.2"),
        Category(name: "위치", kind: .singleSelect, iconName: "mappin"),
        Category(name: "태그", kind: .multiSelect, iconName: "tag")
    ]
    var items: [MediaItem] = []
    var includeSubfolders = false
    var directoryIdentity: String?
    // Runtime snapshot of directories read by the tree loader; never stored in CSV/JSON.
    var catalogDirectories: [String] = []
    var folderSchemas: [String: FolderPropertySchema] = [:]
    var catalogProperties: [Category] = []
    private enum CodingKeys: String, CodingKey { case version, categories, items, includeSubfolders, directoryIdentity }
    private struct Schema: Codable {
        var properties: [Category]
        var includeSubfolders: Bool
        var directoryIdentity: String? = nil
    }
    var ratingProperty: Category? { categories.first { $0.kind == .rating } }
    var tagProperties: [Category] { categories.filter { $0.kind != .rating } }

    mutating func enforceFixedRating(preferred: Category? = nil) {
        var rating = ratingProperty ?? preferred.flatMap { $0.kind == .rating ? $0 : nil } ?? Category(name: "별점", kind: .rating)
        var others = tagProperties
        if others.contains(where: { $0.id == rating.id }) { rating.id = UUID() }
        rating.name = "별점"
        rating.options = []
        // Preserve a user-defined select property that happened to use the reserved name.
        for index in others.indices where others[index].name.localizedCaseInsensitiveCompare("별점") == .orderedSame {
            var name = "별점 (분류)"
            var suffix = 2
            while others.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                name = "별점 (분류 \(suffix))"; suffix += 1
            }
            others[index].name = name
        }
        categories = [rating] + others
    }

    func options(for category: Category) -> [String] {
        let used = Set(items.flatMap { $0.values(for: category) })
        return category.options + used.subtracting(category.options).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    mutating func merge(_ discovered: [MediaItem]) {
        // Claim exact names first, then use the filesystem identity to follow renames.
        var remaining = Set(items.indices)
        let exact = Dictionary(grouping: items.indices, by: { items[$0].filename + "\0" + items[$0].fileIdentity })
        let identities = Dictionary(grouping: items.indices, by: { items[$0].fileIdentity })
        var assignments: [Int: Int] = [:]
        for (index, file) in discovered.enumerated() {
            if let old = exact[file.filename + "\0" + file.fileIdentity]?.first(where: { remaining.contains($0) }) {
                assignments[index] = old
                remaining.remove(old)
            }
        }
        for (index, file) in discovered.enumerated() where assignments[index] == nil {
            if let old = identities[file.fileIdentity]?.first(where: { remaining.contains($0) }) {
                assignments[index] = old
                remaining.remove(old)
            }
        }
        var result: [MediaItem] = []
        for (index, file) in discovered.enumerated() {
            if let old = assignments[index] {
                var item = items[old]
                item.filename = file.filename
                item.fileIdentity = file.fileIdentity
                item.kind = file.kind
                item.size = file.size
                item.modified = file.modified
                item.duration = file.duration
                item.capturedAt = file.capturedAt
                item.available = true
                result.append(item)
            } else { result.append(file) }
        }
        for old in remaining {
            var item = items[old]
            item.available = false
            result.append(item)
        }
        items = result
    }

    func csv() -> String {
        func escape(_ value: String) -> String { "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
        let header = ["파일명", "종류", "길이(초)", "크기(bytes)", "메모", "파일 존재"] + categories.map(\.name)
        let rows = items.sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }.map { item in
            [item.filename, item.kind == .photo ? "사진" : "영상", item.duration.map { String(format: "%.3f", $0) } ?? "", String(item.size), item.notes, item.available ? "예" : "아니오"] + categories.map { $0.kind == .rating ? String(item.rating) : item.values(for: $0).joined(separator: "; ") }
        }
        return "\u{FEFF}" + ([header] + rows).map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    func catalogCSV() -> String {
        var header = ["파일명", "종류", "별점", "길이(초)", "크기(bytes)", "메모", "파일 존재", "수정일", "추가일", "ID", "파일 식별자", "_버전"]
        for category in categories {
            let prefix: String
            switch category.kind {
            case .rating: prefix = "별점속성:"
            case .singleSelect: prefix = "단일선택:"
            case .multiSelect: prefix = "분류:"
            }
            header.append(prefix + category.name)
        }
        header.append("_촬영일")
        let sortedItems = items.sorted { $0.filename.localizedStandardCompare($1.filename) == .orderedAscending }
        let rows: [[String]] = sortedItems.map { item in
            let duration = item.duration.map { String($0) } ?? ""
            let capturedAt = item.capturedAt.map { String($0.timeIntervalSince1970) } ?? ""
            var row: [String] = [
                item.filename, item.kind.rawValue, String(item.rating), duration,
                String(item.size), item.notes, item.available ? "true" : "false",
                String(item.modified.timeIntervalSince1970), String(item.added.timeIntervalSince1970),
                item.id.uuidString, item.fileIdentity, "1"
            ]
            for category in categories {
                let value = category.kind == .rating ? String(item.rating) : item.values(for: category).joined(separator: "\n")
                row.append(value)
            }
            row.append(capturedAt)
            return row
        }
        // A schema row also preserves property IDs, order and unused options in empty folders.
        var schema = Array(repeating: "", count: header.count)
        let properties = categories.map { category -> Category in
            var property = category
            if property.kind != .rating { property.options = options(for: category) }
            return property
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        schema[1] = "_속성"; schema[5] = String(data: try! encoder.encode(Schema(properties: properties, includeSubfolders: includeSubfolders, directoryIdentity: directoryIdentity)), encoding: .utf8)!
        return CSVCodec.encode([header, schema] + rows)
    }

    static func fromCatalogCSV(_ text: String) throws -> Library {
        let rows = try CSVCodec.decode(text)
        let hasCaptureDate = rows.first?.last == "_촬영일"
        let propertyHeaders = rows.first.map { Array($0.dropFirst(12).dropLast(hasCaptureDate ? 1 : 0)) } ?? []
        guard let header = rows.first, header.count >= 12,
              Array(header.prefix(12)) == ["파일명", "종류", "별점", "길이(초)", "크기(bytes)", "메모", "파일 존재", "수정일", "추가일", "ID", "파일 식별자", "_버전"],
              propertyHeaders.allSatisfy({ ($0.hasPrefix("분류:") && $0.count > 3) || (($0.hasPrefix("별점속성:") || $0.hasPrefix("단일선택:")) && $0.count > 5) }),
              Set(header).count == header.count else { throw CatalogError.invalidCSV }
        var library = Library()
        library.categories = propertyHeaders.map { $0.hasPrefix("별점속성:") ? Category(name: String($0.dropFirst(5)), kind: .rating) : $0.hasPrefix("단일선택:") ? Category(name: String($0.dropFirst(5)), kind: .singleSelect) : Category(name: String($0.dropFirst(3))) }
        guard library.categories.filter({ $0.kind == .rating }).count <= 1,
              Set(library.categories.map { $0.name.lowercased() }).count == library.categories.count else { throw CatalogError.invalidCSV }
        var hasSchema = false
        var identifiers = Set<UUID>()
        for row in rows.dropFirst() {
            if row.count == header.count, row[0].isEmpty, row[1] == "_속성" {
                guard !hasSchema, library.items.isEmpty,
                      row.enumerated().allSatisfy({ $0.offset == 1 || $0.offset == 5 || $0.element.isEmpty }),
                      let data = row[5].data(using: .utf8) else { throw CatalogError.invalidCSV }
                let decoder = JSONDecoder()
                let schema: Schema
                if let current = try? decoder.decode(Schema.self, from: data) { schema = current }
                else if let legacy = try? decoder.decode([Category].self, from: data) {
                    schema = Schema(properties: legacy, includeSubfolders: false)
                } else { throw CatalogError.invalidCSV }
                let properties = schema.properties
                guard
                      properties.map(\.name) == library.categories.map(\.name),
                      properties.map(\.kind) == library.categories.map(\.kind),
                      Set(properties.map(\.id)).count == properties.count,
                      Set(properties.map { $0.name.lowercased() }).count == properties.count,
                      properties.filter({ $0.kind == .rating }).count <= 1,
                      properties.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Set($0.options).count == $0.options.count && $0.options.allSatisfy { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }) else { throw CatalogError.invalidCSV }
                library.categories = properties
                library.includeSubfolders = schema.includeSubfolders
                library.directoryIdentity = schema.directoryIdentity
                hasSchema = true
                continue
            }
            guard row.count == header.count, !row[0].isEmpty,
                  let kind = MediaKind(rawValue: row[1]), let rating = Int(row[2]), (0...5).contains(rating),
                  let size = Int64(row[4]), size >= 0,
                  ["true", "false"].contains(row[6]),
                  let modified = Double(row[7]), modified.isFinite,
                  let added = Double(row[8]), added.isFinite,
                  let id = UUID(uuidString: row[9]), !row[10].isEmpty, row[11] == "1",
                  identifiers.insert(id).inserted else { throw CatalogError.invalidCSV }
            let duration = row[3].isEmpty ? nil : Double(row[3])
            if !row[3].isEmpty && (duration == nil || !duration!.isFinite || duration! < 0) { throw CatalogError.invalidCSV }
            var item = MediaItem(id: id, filename: row[0], fileIdentity: row[10], kind: kind, size: size, modified: Date(timeIntervalSince1970: modified), added: Date(timeIntervalSince1970: added), duration: duration, rating: rating, notes: row[5], available: row[6] == "true")
            if hasCaptureDate, let value = row.last, !value.isEmpty {
                guard let timestamp = Double(value), timestamp.isFinite else { throw CatalogError.invalidCSV }
                item.capturedAt = Date(timeIntervalSince1970: timestamp)
            }
            for (index, category) in library.categories.enumerated() {
                if category.kind == .rating {
                    guard row[index + 12] == String(rating) else { throw CatalogError.invalidCSV }
                    continue
                }
                let values = row[index + 12].split(separator: "\n").map(String.init)
                if category.kind == .singleSelect && values.count > 1 { throw CatalogError.invalidCSV }
                if !values.isEmpty { item.labels[category.id.uuidString] = Array(NSOrderedSet(array: values)) as? [String] ?? values }
            }
            library.items.append(item)
        }
        if !hasSchema && library.ratingProperty == nil {
            // Older libraries stored ratings outside the user-editable category columns.
            library.categories.insert(Category(name: library.categories.contains(where: { $0.name == "별점" }) ? "내 별점" : "별점", kind: .rating), at: min(1, library.categories.count))
        }
        return library
    }
}

extension Library {
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        version = try values.decode(Int.self, forKey: .version)
        categories = try values.decode([Category].self, forKey: .categories)
        items = try values.decode([MediaItem].self, forKey: .items)
        includeSubfolders = try values.decodeIfPresent(Bool.self, forKey: .includeSubfolders) ?? false
        directoryIdentity = try values.decodeIfPresent(String.self, forKey: .directoryIdentity)
    }
}

enum CatalogError: LocalizedError {
    case invalidCSV
    var errorDescription: String? { "CSV 형식 또는 값이 올바르지 않습니다. 기존 파일을 보존했습니다. CSV의 헤더, 별점(0~5), ID와 날짜 열을 확인해주세요." }
}

enum CSVCodec {
    static func encode(_ rows: [[String]]) -> String {
        "\u{FEFF}" + rows.map { $0.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"", options: .literal) + "\"" }.joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
    static func decode(_ text: String) throws -> [[String]] {
        // CSV punctuation is a Unicode scalar, not a grapheme cluster. A leading
        // variation selector/combining mark in a filename can join the opening
        // quote into one Swift Character, so Character iteration misses it.
        let scalars = Array(text.unicodeScalars.drop(while: { $0 == "\u{FEFF}" }))
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false, closed = false, index = 0
        while index < scalars.count {
            let char = scalars[index]
            if quoted {
                if char == "\"" {
                    if index + 1 < scalars.count && scalars[index + 1] == "\"" { field.append("\""); index += 1 }
                    else { quoted = false; closed = true }
                } else { field.unicodeScalars.append(char) }
            } else if char == "," { row.append(field); field = ""; closed = false }
            else if char == "\n" || char == "\r" {
                row.append(field); rows.append(row); row = []; field = ""; closed = false
                if char == "\r", index + 1 < scalars.count, scalars[index + 1] == "\n" { index += 1 }
            }
            else if char == "\"" && field.isEmpty && !closed { quoted = true }
            else {
                guard !closed, char != "\"" else { throw CatalogError.invalidCSV }
                field.unicodeScalars.append(char)
            }
            index += 1
        }
        guard !quoted else { throw CatalogError.invalidCSV }
        if !field.isEmpty || !row.isEmpty || closed { row.append(field); rows.append(row) }
        return rows
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case captured = "촬영한 날짜", name = "이름", rating = "별점", duration = "영상 길이", added = "추가한 날짜", modified = "수정한 날짜", size = "파일 크기"
    var id: String { rawValue }
}

struct FolderFilterNode: Identifiable, Equatable {
    let path: String
    let children: [FolderFilterNode]
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }

    static func tree(paths: [String]) -> [FolderFilterNode] {
        var folders = Set<String>()
        for original in paths {
            var path = original
            while !path.isEmpty {
                folders.insert(path)
                path = (path as NSString).deletingLastPathComponent
            }
        }
        var children: [String: [String]] = [:]
        for path in folders {
            children[(path as NSString).deletingLastPathComponent, default: []].append(path)
        }
        func nodes(_ parent: String) -> [FolderFilterNode] {
            (children[parent] ?? []).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { FolderFilterNode(path: $0, children: nodes($0)) }
        }
        return nodes("")
    }
}

enum VideoDurationPreset: String, CaseIterable, Identifiable {
    case underOne, oneToThree, threeToTen, tenToTwenty, twentyPlus
    var id: String { rawValue }
    var title: String {
        switch self {
        case .underOne: return "~1분"
        case .oneToThree: return "1~3분"
        case .threeToTen: return "3~10분"
        case .tenToTwenty: return "10~20분"
        case .twentyPlus: return "20분 이상"
        }
    }
    var range: VideoDurationRange {
        switch self {
        case .underOne: return VideoDurationRange(minimum: 0, maximum: 60)
        case .oneToThree: return VideoDurationRange(minimum: 60, maximum: 180)
        case .threeToTen: return VideoDurationRange(minimum: 180, maximum: 600)
        case .tenToTwenty: return VideoDurationRange(minimum: 600, maximum: 1200)
        case .twentyPlus: return VideoDurationRange(minimum: 1200, maximum: nil)
        }
    }
}

struct VideoDurationRange: Equatable {
    let minimum: Double // Seconds; inclusive.
    let maximum: Double?
    var includesMaximum = false // Presets are adjacent half-open ranges.
    var preset: VideoDurationPreset? { VideoDurationPreset.allCases.first { $0.range == self } }
    var title: String {
        if let preset { return preset.title }
        let lower = Self.timeText(minimum)
        guard let maximum else { return "\(lower) 이상" }
        let upper = Self.timeText(maximum)
        return minimum == 0 ? "~\(upper)" : "\(lower)~\(upper)"
    }
    func contains(_ seconds: Double?) -> Bool {
        guard let seconds, seconds.isFinite, seconds >= minimum else { return false }
        guard let maximum else { return true }
        return includesMaximum ? seconds <= maximum : seconds < maximum
    }
    static func timeComponents(_ seconds: Double) -> (minutes: String, seconds: String) {
        let whole = seconds.rounded()
        return (String(format: "%.0f", floor(whole / 60)), String(format: "%.0f", whole.truncatingRemainder(dividingBy: 60)))
    }
    private static func timeText(_ seconds: Double) -> String {
        let parts = timeComponents(seconds)
        if parts.minutes == "0" { return "\(parts.seconds)초" }
        if parts.seconds == "0" { return "\(parts.minutes)분" }
        return "\(parts.minutes)분 \(parts.seconds)초"
    }
    static func custom(minimumMinutes: String, minimumSeconds: String = "", maximumMinutes: String, maximumSeconds: String = "") throws -> Self {
        func bound(minutes: String, seconds: String) throws -> Double? {
            let minutes = minutes.trimmingCharacters(in: .whitespacesAndNewlines)
            let seconds = seconds.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !minutes.isEmpty || !seconds.isEmpty else { return nil }
            func integer(_ value: String) throws -> Int {
                if value.isEmpty { return 0 }
                guard value.utf8.allSatisfy({ (48...57).contains($0) }), let number = Int(value) else { throw VideoDurationInputError.invalidNumber }
                return number
            }
            let minuteCount = try integer(minutes), secondCount = try integer(seconds)
            guard secondCount < 60 else { throw VideoDurationInputError.invalidSeconds }
            let (wholeMinutes, minuteOverflow) = minuteCount.multipliedReportingOverflow(by: 60)
            let (total, totalOverflow) = wholeMinutes.addingReportingOverflow(secondCount)
            guard !minuteOverflow, !totalOverflow else { throw VideoDurationInputError.invalidNumber }
            return Double(total)
        }
        let lower = try bound(minutes: minimumMinutes, seconds: minimumSeconds)
        let maximum = try bound(minutes: maximumMinutes, seconds: maximumSeconds)
        guard lower != nil || maximum != nil else { throw VideoDurationInputError.missingBounds }
        let minimum = lower ?? 0
        guard maximum == nil || maximum! >= minimum else { throw VideoDurationInputError.invalidOrder }
        return Self(minimum: minimum, maximum: maximum, includesMaximum: true)
    }
}

enum VideoDurationInputError: LocalizedError {
    case missingBounds, invalidNumber, invalidSeconds, invalidOrder
    var errorDescription: String? {
        switch self {
        case .missingBounds: return "최소 또는 최대 시간을 입력해주세요."
        case .invalidNumber: return "분과 초는 0 이상의 정수로 입력해주세요."
        case .invalidSeconds: return "초는 0~59 사이로 입력해주세요."
        case .invalidOrder: return "최대 시간은 최소 시간보다 크거나 같아야 합니다."
        }
    }
}

struct LibraryBrowseSnapshot {
    let items: [MediaItem]
    let itemsByID: [UUID: MediaItem]
    let positions: [UUID: Int]
    let photoCount: Int
    let videoCount: Int
    let videoDurationCounts: [VideoDurationPreset: Int]
    let unratedCount: Int
    let unclassifiedCount: Int
    let folderPaths: [String]
    let folderTree: [FolderFilterNode]
    let labels: [UUID: [(String, Int)]]

    init(library: Library, topLevelOnly: Bool) {
        items = library.items.filter { $0.available && (!topLevelOnly || $0.folderPath.isEmpty) }
        itemsByID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        positions = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.element.id, $0.offset) })
        photoCount = items.filter { $0.kind == .photo }.count
        videoCount = items.count - photoCount
        var durationCounts: [VideoDurationPreset: Int] = [:]
        for item in items where item.kind == .video {
            if let preset = VideoDurationPreset.allCases.first(where: { $0.range.contains(item.duration) }) {
                durationCounts[preset, default: 0] += 1
            }
        }
        videoDurationCounts = durationCounts
        unratedCount = items.filter { $0.rating == 0 }.count
        unclassifiedCount = items.filter { $0.labels.values.allSatisfy(\.isEmpty) }.count
        var folders = Set<String>()
        var counts: [String: [String: Int]] = [:]
        for item in items {
            var path = item.folderPath
            folders.insert(path)
            while !path.isEmpty {
                path = (path as NSString).deletingLastPathComponent
                if !path.isEmpty { folders.insert(path) }
            }
            for (key, values) in item.labels {
                for value in values { counts[key, default: [:]][value, default: 0] += 1 }
            }
        }
        folderPaths = folders.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        folderTree = FolderFilterNode.tree(paths: folderPaths)
        labels = Dictionary(uniqueKeysWithValues: library.tagProperties.map { category in
            (category.id, library.options(for: category).map { ($0, counts[category.id.uuidString]?[$0] ?? 0) })
        })
    }
}

struct MediaFolderSection: Identifiable {
    let path: String
    let items: [MediaItem]
    var id: String { path }
}

struct MediaQueryResult {
    let items: [MediaItem]
    var folderSections: [MediaFolderSection] = []
}

struct MediaFolderGrid {
    enum Row: Identifiable {
        enum ID: Hashable { case folder(String), items(UUID) }

        case folder(String)
        case items(ArraySlice<MediaItem>)

        var id: ID {
            switch self {
            case .folder(let path): return .folder(path)
            case .items(let items): return .items(items[items.startIndex].id)
            }
        }
    }

    let rows: [Row]
    private let itemRows: [UUID: Row.ID]

    init(sections: [MediaFolderSection], columns: Int) {
        let columns = max(1, columns)
        var rows: [Row] = []
        var itemRows: [UUID: Row.ID] = [:]
        for section in sections where !section.items.isEmpty {
            rows.append(.folder(section.path))
            for start in stride(from: 0, to: section.items.count, by: columns) {
                let items = section.items[start..<min(start + columns, section.items.count)]
                let row = Row.items(items)
                rows.append(row)
                let rowID = row.id
                for item in items { itemRows[item.id] = rowID }
            }
        }
        self.rows = rows
        self.itemRows = itemRows
    }

    func rowID(containing item: UUID) -> Row.ID? { itemRows[item] }
}

struct MediaQuery {
    var search = ""
    var kind: MediaKind? { didSet { if kind != .video { videoDuration = nil } } }
    var videoDuration: VideoDurationRange?
    var folderPath: String?
    var minimumRating = 0
    var unratedOnly = false
    var unclassifiedOnly = false
    var facets: [String: String] = [:]
    var emptyFacets: Set<String> = []
    var sort: SortOrder = .captured
    var sortCategory: Category?
    var ascending = false
    var groupsByFolder = false

    var hasFilters: Bool {
        kind != nil || folderPath != nil || minimumRating > 0 || unratedOnly || unclassifiedOnly
            || !facets.isEmpty || !emptyFacets.isEmpty
    }

    var searchTerm: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isNarrowed: Bool { hasFilters || !searchTerm.isEmpty }

    func apply(to library: Library) -> [MediaItem] {
        result(in: library).items
    }

    func result(in library: Library) -> MediaQueryResult {
        let term = searchTerm
        let filtered = library.items.filter { item in
            if let folderPath, item.folderPath != folderPath,
               folderPath.isEmpty || !item.folderPath.hasPrefix(folderPath + "/") { return false }
            guard item.available, kind == nil || item.kind == kind,
                  item.rating >= minimumRating,
                  !unratedOnly || item.rating == 0,
                  !unclassifiedOnly || item.labels.values.allSatisfy(\.isEmpty),
                  emptyFacets.allSatisfy({ item.labels[$0]?.isEmpty != false }),
                  facets.allSatisfy({ item.labels[$0.key]?.contains($0.value) == true }) else { return false }
            if let videoDuration, (item.kind != .video || !videoDuration.contains(item.duration)) { return false }
            return term.isEmpty || ([item.filename, item.notes] + item.labels.values.flatMap { $0 }).contains { $0.localizedCaseInsensitiveContains(term) }
        }
        let precedes: (MediaItem, MediaItem) -> Bool = { a, b in
            var comparison: ComparisonResult = .orderedSame
            if let category = sortCategory {
                comparison = a.values(for: category).joined(separator: ",").localizedStandardCompare(b.values(for: category).joined(separator: ","))
            } else {
                switch sort {
                case .captured:
                    if (a.capturedAt == nil) != (b.capturedAt == nil) { return a.capturedAt != nil }
                    comparison = compare(a.capturedAt ?? .distantPast, b.capturedAt ?? .distantPast)
                case .name: comparison = a.filename.localizedStandardCompare(b.filename)
                case .rating: comparison = compare(a.rating, b.rating)
                case .duration:
                    // Photos and unknown durations always follow videos with a known duration.
                    if (a.duration == nil) != (b.duration == nil) { return a.duration != nil }
                    comparison = compare(a.duration ?? 0, b.duration ?? 0)
                case .added: comparison = compare(a.added, b.added)
                case .modified: comparison = compare(a.modified, b.modified)
                case .size: comparison = compare(a.size, b.size)
                }
            }
            if comparison == .orderedSame { return a.filename.localizedStandardCompare(b.filename) == .orderedAscending }
            return ascending ? comparison == .orderedAscending : comparison == .orderedDescending
        }
        guard groupsByFolder else { return MediaQueryResult(items: filtered.sorted(by: precedes)) }

        let byFolder = Dictionary(grouping: filtered, by: \.folderPath)
        let sections = byFolder.sorted { left, right in
            let comparison = left.key.localizedStandardCompare(right.key)
            return comparison == .orderedSame ? left.key < right.key : comparison == .orderedAscending
        }.map { path, items in
            MediaFolderSection(path: path, items: items.sorted(by: precedes))
        }
        return MediaQueryResult(items: sections.flatMap(\.items), folderSections: sections)
    }

    private func compare<T: Comparable>(_ a: T, _ b: T) -> ComparisonResult { a == b ? .orderedSame : (a < b ? .orderedAscending : .orderedDescending) }
}

enum LibraryDisk {
    static func metadataURL(root: URL) -> URL { root.appendingPathComponent(".gallery/gallery.csv") }
    static func migrateCatalog(root: URL) throws {
        for name in [".gallery.csv", "gallery.csv"] {
            try migrateCSV(from: root.appendingPathComponent(name), to: metadataURL(root: root)) {
                _ = try Library.fromCatalogCSV($0)
            }
        }
    }
    static func migrateCSV(from old: URL, to new: URL, validate: (String) throws -> Void) throws {
        guard old.standardizedFileURL != new.standardizedFileURL else { return }
        guard FileManager.default.fileExists(atPath: old.path) else { return }
        let data = try Data(contentsOf: old)
        guard let text = String(data: data, encoding: .utf8) else { throw CatalogError.invalidCSV }
        try validate(text)
        if FileManager.default.fileExists(atPath: new.path) {
            guard try Data(contentsOf: new) == data else {
                throw NSError(domain: "Gallery", code: 3, userInfo: [NSLocalizedDescriptionKey: "이전 CSV와 새 CSV의 내용이 달라 자동 이전하지 않았습니다. 두 파일을 보존했습니다.\n\(old.path)\n\(new.path)"])
            }
            try FileManager.default.removeItem(at: old)
        } else {
            try FileManager.default.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: old, to: new)
        }
    }
    static func legacyURL(root: URL) -> URL {
        (root.lastPathComponent == "files" ? root.deletingLastPathComponent() : root).appendingPathComponent(".gallery/library.json")
    }
    static func load(root: URL) throws -> Library {
        try migrateCatalog(root: root)
        let url = metadataURL(root: root)
        if FileManager.default.fileExists(atPath: url.path) {
            return try Library.fromCatalogCSV(String(contentsOf: url, encoding: .utf8))
        }
        let legacy = legacyURL(root: root)
        guard FileManager.default.fileExists(atPath: legacy.path) else { return Library() }
        var library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: legacy))
        guard library.version == 1 else { throw CocoaError(.coderReadCorrupt) }
        if library.ratingProperty == nil { library.categories.insert(Category(name: "별점", kind: .rating), at: min(1, library.categories.count)) }
        return library
    }
    static func save(_ library: Library, root: URL, retainingBackupIDs: Set<UUID>? = nil) throws {
        try migrateCatalog(root: root)
        let url = metadataURL(root: root)
        let data = Data(library.catalogCSV().utf8)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: url.path) {
            // Refuse to overwrite an unreadable catalog, and retain the previous valid save.
            var previous = try load(root: root)
            let backup = root.appendingPathComponent(".gallery/gallery.backup.csv")
            try FileManager.default.createDirectory(at: backup.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let retainingBackupIDs {
                previous.items.removeAll { !$0.available || !retainingBackupIDs.contains($0.id) }
                try Data(previous.catalogCSV().utf8).write(to: backup, options: .atomic)
            } else { try Data(contentsOf: url).write(to: backup, options: .atomic) }
        }
        try data.write(to: url, options: .atomic)
    }
}

enum GridNavigationDirection: Equatable { case left, right, up, down }

enum GridKeyboardNavigation {
    static func destination(from id: UUID, direction: GridNavigationDirection, order: [UUID], columns: Int,
                            sectionLengths: [Int] = []) -> UUID? {
        guard let index = order.firstIndex(of: id) else { return nil }
        let columns = max(1, columns)
        if !sectionLengths.isEmpty, direction == .up || direction == .down {
            var start = 0
            var rows: [Range<Int>] = []
            for length in sectionLengths {
                let end = start + length
                rows.append(contentsOf: stride(from: start, to: end, by: columns).map {
                    $0..<min($0 + columns, end)
                })
                start = end
            }
            guard let row = rows.firstIndex(where: { $0.contains(index) }) else { return id }
            let nextRow = row + (direction == .up ? -1 : 1)
            guard rows.indices.contains(nextRow) else { return id }
            let offset = index - rows[row].lowerBound
            let bounds = rows[nextRow]
            return order[min(bounds.lowerBound + offset, bounds.upperBound - 1)]
        }
        let target: Int
        switch direction {
        case .left: target = max(0, index - 1)
        case .right: target = min(order.count - 1, index + 1)
        case .up: target = index >= columns ? index - columns : index
        case .down:
            target = (index / columns + 1) * columns < order.count ? min(order.count - 1, index + columns) : index
        }
        return order[target]
    }
}

enum GridAutoScroll {
    // Points per second in viewport coordinates. Outside the vertical edge stays capped.
    static func velocity(at point: CGPoint, in viewport: CGRect) -> CGFloat {
        guard viewport.width > 0, viewport.height > 0,
              point.x >= viewport.minX, point.x <= viewport.maxX else { return 0 }
        let band = min(56, viewport.height / 3)
        let top = (viewport.minY + band - point.y) / band
        let bottom = (point.y - viewport.maxY + band) / band
        let depth = max(top, bottom)
        guard depth > 0 else { return 0 }
        let speed = 30 + 410 * min(depth, 1)
        return top > bottom ? -speed : speed
    }
}

enum MarqueeSelection {
    static func range(from start: UUID, to end: UUID, order: [UUID], base: Set<UUID>) -> Set<UUID> {
        guard let a = order.firstIndex(of: start), let b = order.firstIndex(of: end) else { return base }
        return base.union(order[min(a, b)...max(a, b)])
    }
    static func rectangle(from start: CGPoint, to end: CGPoint) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(start.x - end.x), height: abs(start.y - end.y))
    }
    static func items(in rectangle: CGRect, frames: [UUID: CGRect], base: Set<UUID>) -> Set<UUID> {
        base.union(frames.compactMap { rectangle.intersects($0.value) ? $0.key : nil })
    }
}

enum FileDeletionValidation {
    static func identity(at url: URL, creationDate: Date?) throws -> String {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        return "\(attributes[.systemNumber] ?? ""):\(attributes[.systemFileNumber] ?? ""):\(creationDate?.timeIntervalSince1970 ?? 0)"
    }

    static func url(for item: MediaItem, root: URL) throws -> URL {
        let components = item.filename.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.isEmpty, components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }),
              item.photoAssetIdentifier == nil else { throw CocoaError(.fileReadInvalidFileName) }
        var url = root.standardizedFileURL
        for component in components.dropLast() {
            url.appendPathComponent(String(component), isDirectory: true)
            let directory = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard directory.isDirectory == true, directory.isSymbolicLink != true else { throw CocoaError(.fileReadInvalidFileName) }
        }
        url.appendPathComponent(String(components.last!))
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .creationDateKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              try identity(at: url, creationDate: values.creationDate) == item.fileIdentity else {
            throw NSError(domain: "Gallery", code: 1, userInfo: [NSLocalizedDescriptionKey: "‘\(item.filename)’ 파일이 변경되었거나 이동되었습니다."])
        }
        return url
    }
}

enum CaptureDateReader {
    private static let exifUTC: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.isLenient = false
        return formatter
    }()
    private static let exifLocal: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        formatter.isLenient = false
        return formatter
    }()
    private static let iso: ISO8601DateFormatter = ISO8601DateFormatter()
    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func exifDate(_ text: String?, offset: String? = nil, fraction: String? = nil) -> Date? {
        guard let text, !text.hasPrefix("0000"), let utc = exifUTC.date(from: text) else { return nil }
        var date: Date
        if let offset, offset.range(of: "^[+-][0-9]{2}:[0-9]{2}$", options: .regularExpression) != nil,
           let hours = Int(offset.dropFirst().prefix(2)), let minutes = Int(offset.suffix(2)), hours <= 23, minutes < 60 {
            let seconds = (hours * 60 + minutes) * 60 * (offset.first == "-" ? -1 : 1)
            date = utc.addingTimeInterval(-Double(seconds))
        } else {
            guard let local = exifLocal.date(from: text) else { return nil }
            date = local
        }
        if let fraction, !fraction.isEmpty, fraction.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Double("0." + fraction) {
            date = date.addingTimeInterval(value)
        }
        return date
    }

    static func imageDate(at url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any] else { return nil }
        if let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] {
            if let date = exifDate(exif[kCGImagePropertyExifDateTimeOriginal as String] as? String,
                                   offset: exif[kCGImagePropertyExifOffsetTimeOriginal as String] as? String,
                                   fraction: exif[kCGImagePropertyExifSubsecTimeOriginal as String] as? String) { return date }
            if let date = exifDate(exif[kCGImagePropertyExifDateTimeDigitized as String] as? String,
                                   offset: exif[kCGImagePropertyExifOffsetTimeDigitized as String] as? String) { return date }
        }
        if let png = properties[kCGImagePropertyPNGDictionary as String] as? [String: Any] {
            let value = png[kCGImagePropertyPNGCreationTime as String]
            if let date = value as? Date { return date }
            if let text = value as? String { return isoFractional.date(from: text) ?? iso.date(from: text) }
        }
        return nil
    }

    static func videoDate(in asset: AVAsset) async -> Date? {
        let metadata = (try? await asset.load(.metadata)) ?? []
        let common = (try? await asset.load(.commonMetadata)) ?? []
        let candidates = metadata.filter { $0.identifier == .quickTimeMetadataCreationDate }
            + (metadata + common).filter { $0.commonKey == .commonKeyCreationDate }
        for item in candidates {
            if let date = try? await item.load(.dateValue) { return date }
            if let text = try? await item.load(.stringValue),
               let date = isoFractional.date(from: text) ?? iso.date(from: text) { return date }
        }
        return nil
    }
}

actor MediaScanner {
    func scan(folder: URL, previous: [MediaItem], includeSubfolders: Bool = false) async throws -> [MediaItem] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isRegularFileKey, .isSymbolicLinkKey, .contentTypeKey, .fileSizeKey, .contentModificationDateKey, .creationDateKey]
        let prior = Dictionary(grouping: previous, by: \.fileIdentity)
        var discovered: [MediaItem] = []
        var directories: [(url: URL, path: String)] = [(folder, "")]
        var index = 0
        while index < directories.count {
            try Task.checkCancellation()
            let directory = directories[index]
            let urls = try FileManager.default.contentsOfDirectory(at: directory.url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            index += 1
            for url in urls {
                try Task.checkCancellation()
                let values = try url.resourceValues(forKeys: keys)
                guard values.isSymbolicLink != true else { continue }
                let path = directory.path.isEmpty ? url.lastPathComponent : directory.path + "/" + url.lastPathComponent
                if values.isDirectory == true {
                    if includeSubfolders && values.isPackage != true { directories.append((url, path)) }
                    continue
                }
                guard values.isRegularFile == true else { continue }
                let type = values.contentType ?? UTType(filenameExtension: url.pathExtension)
                let kind: MediaKind
                if type?.conforms(to: .image) == true { kind = .photo }
                else if type?.conforms(to: .movie) == true || type?.conforms(to: .video) == true { kind = .video }
                else { continue }
                let identity = try FileDeletionValidation.identity(at: url, creationDate: values.creationDate)
                var item = MediaItem(filename: path, fileIdentity: identity, kind: kind, size: Int64(values.fileSize ?? 0), modified: values.contentModificationDate ?? Date())
                let cached = prior[identity]?.first { $0.modified == item.modified && $0.size == item.size }
                item.capturedAt = cached?.capturedAt
                if kind == .video {
                    let asset = AVURLAsset(url: url)
                    item.duration = cached?.duration
                    if item.duration == nil {
                        let duration = try? await asset.load(.duration)
                        if let seconds = duration?.seconds, seconds.isFinite, seconds >= 0 { item.duration = seconds }
                    }
                    if item.capturedAt == nil { item.capturedAt = await CaptureDateReader.videoDate(in: asset) ?? values.creationDate }
                } else if item.capturedAt == nil {
                    item.capturedAt = CaptureDateReader.imageDate(at: url) ?? values.creationDate
                }
                discovered.append(item)
            }
            await Task.yield()
        }
        return discovered
    }
}
