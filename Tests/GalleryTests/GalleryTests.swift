import Foundation
import ImageIO
import CoreGraphics
import AVFoundation
#if canImport(XCTest)
import XCTest
@testable import Gallery
#else
// Command Line Tools omit XCTest; this runner exercises the same tests.
class XCTestCase {}
func XCTAssertTrue(_ value: @autoclosure () -> Bool, file: StaticString = #file, line: UInt = #line) { assert(value(), "Expected true", file: file, line: line) }
func XCTAssertFalse(_ value: @autoclosure () -> Bool, file: StaticString = #file, line: UInt = #line) { assert(!value(), "Expected false", file: file, line: line) }
func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T, _ b: @autoclosure () throws -> T, file: StaticString = #file, line: UInt = #line) {
    do {
        let left = try a(), right = try b()
        assert(left == right, "Values differ: \(left), \(right)", file: file, line: line)
    } catch { fatalError("Unexpected error: \(error)", file: file, line: line) }
}
func XCTAssertThrowsError<T>(_ value: @autoclosure () throws -> T, file: StaticString = #file, line: UInt = #line) {
    do { _ = try value() } catch { return }
    assertionFailure("Expected error", file: file, line: line)
}
@main
struct TestRunner {
    static func main() async throws {
        let tests = GalleryTests()
        tests.testRecentFoldersPersistOrderAndRemoval()
        try tests.testRecentFoldersMigrateOnceWithoutTouchingCSV()
        tests.testRenameAndMissingFilesPreserveClassification()
        tests.testReplacementAtSamePathDoesNotInheritRating()
        tests.testHardlinkedNamesAreMatchedBeforeRenames()
        tests.testCombinedFiltersAndSearch()
        tests.testDurationSortKeepsPhotosLastInBothDirections()
        tests.testVideoDurationPresetsAndCombinedFilters()
        try tests.testCustomVideoDurationValidationAndBoundaries()
        tests.testRatingAndCategorySort()
        tests.testCaptureDateSortAndTimezone()
        try tests.testCaptureDatePersistenceAndLegacyCSV()
        try await tests.testCaptureMetadataScannerAndCache()
        tests.testCSVPreservesQuotesCommasAndMultilineNotes()
        try tests.testCSVPreservesUnicodeAtDelimiterBoundaries()
        try tests.testCatalogCSVRoundTripAndMalformedInput()
        try tests.testAtomicPersistenceBackupAndCorruptFileProtection()
        try await tests.testScannerIgnoresNestedDirectoriesAndNonMedia()
        try await tests.testRecursiveScannerUsesRelativePathsAndSkipsLinks()
        try tests.testSubfolderSettingsAndLegacySchemas()
        try tests.testExcludedSubfoldersKeepClassificationBeyondSevenDays()
        try tests.testNestedFileDeletionValidation()
        tests.testFolderFilterTreeBuildsAncestorsAndSeparatesBranches()
        tests.testFolderFilterMatchesDescendantsWithoutPrefixCollisions()
        tests.testFolderGroupingKeepsFiltersAndItemSort()
        try tests.testDeletionRejectsReplacedFilesLinksAndEscapingPaths()
        tests.testMarqueeWorksInBothDirectionsAndKeepsAdditionalSelection()
        tests.testGridKeyboardNavigationFollowsFilteredOrderAndRows()
        tests.testDragSelectsContinuousGridOrder()
        tests.testDragEdgeScrollIsDirectionalAndCapped()
        try tests.testFolderPropertySchemaPreservesEmptyOptionsAndOrder()
        tests.testSelectPropertyTypesAndOptionSearch()
        try tests.testLegacyColumnsKeepMultipleValues()
        try tests.testPropertyDeletionAndOptionRenameIncludeArchive()
        try tests.testFixedRatingMigrationPreservesClassification()
        tests.testMissingFixedRatingAndNameCollisionPreserveCustomProperty()
        tests.testEmptyPropertyFiltersCombineWithValuesAndRating()
        try tests.testDeletedArchiveRoundTripAndCategoryRename()
        tests.testDeletedArchiveRestorationAndExactSevenDayExpiry()
        tests.testMissingRecordsKeepOriginalDeadlineAndDoNotMatchReplacements()
        try tests.testLegacyMissingMigrationAndActiveOnlyBackup()
        try tests.testInterruptedTwoCSVRestoreRecoversFromJournal()
        try tests.testCorruptArchiveDoesNotOverwriteEitherCSV()
        try tests.testHiddenCSVMigrationPreservesMetadataAndDeadline()
        try tests.testHiddenCSVMigrationPreservesConflictingAndCorruptFiles()
        print("PASS: 45 tests — video-duration presets/custom ranges/boundaries, Unicode CSV boundaries, capture-date metadata/cache/timezones/legacy CSV, fixed rating migration/protection, all-property filters, recursive folders/settings/scope retention, folder grouping and sorting, recent folder history, catalog/filters/CSV, selection/edge scrolling, deletion safety, 7-day archive/restore, hidden-file migration, interrupted-write recovery and corrupt-file protection")
    }
}
#endif

final class GalleryTests: XCTestCase {
    func testVideoDurationPresetsAndCombinedFilters() {
        var library = Library()
        let people = library.categories[1]
        let seconds = [0.0, 59.999, 60, 179.999, 180, 599.999, 600, 1199.999, 1200, 2400]
        library.items = seconds.enumerated().map { index, duration in
            var value = item("\(index == 4 ? "a/deep" : "b")/clip-\(index).mp4", rating: 5, duration: duration)
            value.labels[people.id.uuidString] = ["Jane"]
            value.notes = "find me"
            return value
        }
        var unknown = item("unknown.mp4"); unknown.kind = .video
        var hidden = item("missing.mp4", duration: 90); hidden.available = false
        var photo = item("photo.jpg", duration: 90); photo.kind = .photo
        library.items += [unknown, hidden, photo, item("negative.mp4", duration: -1), item("nan.mp4", duration: .nan), item("infinite.mp4", duration: .infinity)]
        let snapshot = LibraryBrowseSnapshot(library: library, topLevelOnly: false)
        var query = MediaQuery()
        XCTAssertTrue(query.videoDuration == nil)
        query.kind = .video
        for (index, preset) in VideoDurationPreset.allCases.enumerated() {
            query.videoDuration = preset.range
            XCTAssertEqual(Set(query.apply(to: library).map(\.id)), Set(library.items[(index * 2)..<(index * 2 + 2)].map(\.id)))
            XCTAssertEqual(snapshot.videoDurationCounts[preset], 2)
            XCTAssertFalse(preset.range.contains(nil))
        }
        query.videoDuration = VideoDurationPreset.threeToTen.range
        query.folderPath = "a"; query.search = "find me"; query.minimumRating = 5
        query.facets[people.id.uuidString] = "Jane"
        XCTAssertEqual(query.apply(to: library).map(\.id), [library.items[4].id])
        query.kind = .photo
        XCTAssertTrue(query.videoDuration == nil)
        query.kind = .video; query.videoDuration = VideoDurationPreset.underOne.range
        query.kind = nil
        XCTAssertTrue(query.videoDuration == nil)
    }

    func testCustomVideoDurationValidationAndBoundaries() throws {
        let range = try VideoDurationRange.custom(minimumMinutes: " 1 ", minimumSeconds: " 30 ", maximumMinutes: "2", maximumSeconds: "30")
        XCTAssertTrue(range.contains(90) && range.contains(150))
        XCTAssertFalse(range.contains(89.999) || range.contains(150.001))
        XCTAssertTrue(range.preset == nil)
        XCTAssertEqual(range.title, "1분 30초~2분 30초")
        let components = VideoDurationRange.timeComponents(range.minimum)
        XCTAssertEqual(components.minutes, "1")
        XCTAssertEqual(components.seconds, "30")
        let lowerOnly = try VideoDurationRange.custom(minimumMinutes: "20", maximumMinutes: "")
        XCTAssertTrue(lowerOnly.contains(1200) && lowerOnly.contains(999999))
        XCTAssertFalse(lowerOnly.contains(1199.999))
        XCTAssertEqual(lowerOnly.title, "20분 이상")
        let upperOnly = try VideoDurationRange.custom(minimumMinutes: "", maximumMinutes: "1")
        XCTAssertTrue(upperOnly.contains(0) && upperOnly.contains(60))
        let secondsOnly = try VideoDurationRange.custom(minimumMinutes: "", minimumSeconds: "15", maximumMinutes: "", maximumSeconds: "45")
        XCTAssertEqual(secondsOnly.title, "15초~45초")
        XCTAssertTrue(secondsOnly.contains(15) && secondsOnly.contains(45))
        XCTAssertFalse(secondsOnly.contains(14.999) || secondsOnly.contains(45.001))
        let upperSecondsOnly = try VideoDurationRange.custom(minimumMinutes: "", maximumMinutes: "", maximumSeconds: "45")
        XCTAssertTrue(upperSecondsOnly.contains(0) && upperSecondsOnly.contains(45))
        XCTAssertEqual(upperSecondsOnly.title, "~45초")
        let exact = try VideoDurationRange.custom(minimumMinutes: "3", maximumMinutes: "3")
        XCTAssertTrue(exact.contains(180))
        XCTAssertFalse(exact.contains(179.999) || exact.contains(180.001))
        for (lower, upper) in [("", ""), ("3", "1"), ("-1", "3"), ("1", "-3"), ("nan", "3"), ("1", "inf"), ("1e308", ""), ("abc", "3"), ("1.5", "3"), (String(Int.max), "")] {
            XCTAssertThrowsError(try VideoDurationRange.custom(minimumMinutes: lower, maximumMinutes: upper))
        }
        for seconds in ["60", "-1", "1.5", "abc", String(Int.max)] {
            XCTAssertThrowsError(try VideoDurationRange.custom(minimumMinutes: "1", minimumSeconds: seconds, maximumMinutes: "3"))
            XCTAssertThrowsError(try VideoDurationRange.custom(minimumMinutes: "1", maximumMinutes: "3", maximumSeconds: seconds))
        }
        XCTAssertThrowsError(try VideoDurationRange.custom(minimumMinutes: "1", minimumSeconds: "45", maximumMinutes: "1", maximumSeconds: "30"))
    }

    func testCSVPreservesUnicodeAtDelimiterBoundaries() throws {
        let values = ["\u{FE0F}clip.mp4", "\u{0301}photo.jpg", "\"\u{FE0F}quoted\"\u{0301}", "한글.jpg".decomposedStringWithCanonicalMapping,
                      "👨‍👩‍👧‍👦.jpg", "\u{FEFF}inside", "line\r\nbreak\nend\r", "", ",\u{0301}"]
        let rows = [values, Array(values.reversed())]
        let decoded = try CSVCodec.decode(CSVCodec.encode(rows))
        XCTAssertEqual(decoded, rows)
        XCTAssertEqual(decoded.flatMap { $0.map { Array($0.utf8) } }, rows.flatMap { $0.map { Array($0.utf8) } })
        XCTAssertEqual(try CSVCodec.decode("a,b\r\nc,d\ne,f\r"), [["a", "b"], ["c", "d"], ["e", "f"]])

        var library = Library()
        library.items = values.prefix(5).enumerated().map { index, name in
            var value = item(name, identity: "unicode-\(index)", rating: 4)
            value.notes = "\u{FE0F}note\r\n\"\u{0301}quote"
            return value
        }
        let restored = try Library.fromCatalogCSV(library.catalogCSV())
        XCTAssertEqual(restored.catalogCSV(), library.catalogCSV())
        var state = LibraryState(library: library, deleted: DeletedArchive())
        state.remove(Set(library.items.map(\.id)), at: Date(timeIntervalSince1970: 500000))
        let restoredArchive = try DeletedArchive.fromCSV(state.deleted.csv())
        XCTAssertEqual(restoredArchive.categories, state.deleted.categories)
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: restoredArchive.records.map { ($0.item.id, $0) }),
                       Dictionary(uniqueKeysWithValues: state.deleted.records.map { ($0.item.id, $0) }))
    }

    func testFixedRatingMigrationPreservesClassification() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var library = Library()
        let rating = library.ratingProperty!
        library.categories[0].name = "내 평가"
        library.categories.swapAt(0, 3)
        let a = item("a.jpg", rating: 5), b = item("b.jpg", rating: 4)
        library.items = [a, b]
        var state = LibraryState(library: library, deleted: DeletedArchive())
        state.remove([b.id], at: Date())
        try LibraryDisk.saveState(state, root: root)
        var loaded = try LibraryDisk.loadState(root: root)
        loaded.library.enforceFixedRating(preferred: loaded.deleted.categories.first { $0.kind == .rating })
        loaded.deleted = loaded.deleted.aligned(to: loaded.library.categories)
        XCTAssertEqual(loaded.library.categories.first?.id, rating.id)
        XCTAssertEqual(loaded.library.categories.first?.name, "별점")
        XCTAssertEqual(loaded.library.items.first?.rating, 5)
        XCTAssertEqual(loaded.deleted.records.first?.item.rating, 4)
        let before = loaded
        loaded.removeProperty(rating.id)
        XCTAssertEqual(loaded, before)
        try LibraryDisk.saveState(loaded, root: root)
        let reopened = try LibraryDisk.loadState(root: root)
        XCTAssertEqual(reopened.library.categories.first?.name, "별점")
        XCTAssertEqual(reopened.deleted.categories.first?.name, "별점")
        XCTAssertEqual(reopened.library.items.first?.rating, 5)
    }

    func testMissingFixedRatingAndNameCollisionPreserveCustomProperty() {
        var library = Library()
        let formerRating = library.ratingProperty!
        var custom = Category(name: "별점", kind: .multiSelect, options: ["좋음"])
        custom.id = UUID()
        library.categories = [custom, Category(name: "별점 (분류)")]
        var a = item("a.jpg", rating: 3)
        a.labels[custom.id.uuidString] = ["좋음"]
        library.items = [a]
        library.enforceFixedRating(preferred: formerRating)
        XCTAssertEqual(library.categories.first?.id, formerRating.id)
        XCTAssertEqual(library.categories.first?.name, "별점")
        XCTAssertEqual(library.categories.first?.kind, .rating)
        XCTAssertEqual(library.categories.filter { $0.kind == .rating }.count, 1)
        XCTAssertEqual(Set(library.categories.map(\.name)).count, 3)
        XCTAssertEqual(library.items.first?.values(for: custom), ["좋음"])
        XCTAssertEqual(library.items.first?.rating, 3)
        let canonical = library
        library.enforceFixedRating()
        XCTAssertEqual(library, canonical)
    }

    func testEmptyPropertyFiltersCombineWithValuesAndRating() {
        var library = Library()
        let people = library.categories[1], place = library.categories[2]
        var a = item("a.jpg", rating: 5)
        a.labels[people.id.uuidString] = ["민수", "지수"]
        var b = item("b.jpg", rating: 5)
        b.labels[people.id.uuidString] = ["민수"]
        b.labels[place.id.uuidString] = ["서울"]
        let c = item("c.jpg", rating: 1)
        library.items = [a, b, c]
        var query = MediaQuery()
        query.facets[people.id.uuidString] = "민수"
        query.emptyFacets = [place.id.uuidString]
        query.minimumRating = 4
        XCTAssertEqual(query.apply(to: library).map(\.id), [a.id])
        query.facets = [:]; query.minimumRating = 0
        query.emptyFacets = [people.id.uuidString, place.id.uuidString]
        XCTAssertEqual(query.apply(to: library).map(\.id), [c.id])
    }

    func testRecursiveScannerUsesRelativePathsAndSkipsLinks() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["a/deep", "b", ".hidden", "bundle.app", ".gallery"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        for path in ["same.jpg", "a/same.jpg", "a/deep/same.jpg", "b/same.jpg", ".hidden/ignored.jpg", "bundle.app/ignored.jpg", ".gallery/ignored.jpg", "a/.ignored.jpg", "a/notes.txt"] {
            try Data().write(to: root.appendingPathComponent(path))
        }
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked-folder"), withDestinationURL: root.appendingPathComponent("a"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("linked.jpg"), withDestinationURL: root.appendingPathComponent("same.jpg"))
        let scanner = MediaScanner()
        let flat = try await scanner.scan(folder: root, previous: [])
        XCTAssertEqual(flat.map(\.filename), ["same.jpg"])
        let all = try await scanner.scan(folder: root, previous: [], includeSubfolders: true)
        XCTAssertEqual(Set(all.map(\.filename)), ["same.jpg", "a/same.jpg", "a/deep/same.jpg", "b/same.jpg"])
        XCTAssertEqual(Set(all.map(\.fileIdentity)).count, 4)
        let renamed = root.deletingLastPathComponent().appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.moveItem(at: root, to: renamed)
        defer { try? FileManager.default.removeItem(at: renamed) }
        let moved = try await scanner.scan(folder: renamed, previous: all, includeSubfolders: true)
        XCTAssertEqual(Set(moved.map(\.filename)), Set(all.map(\.filename)))
        XCTAssertEqual(Set(moved.map(\.fileIdentity)), Set(all.map(\.fileIdentity)))
    }

    func testSubfolderSettingsAndLegacySchemas() throws {
        var library = Library()
        library.includeSubfolders = true
        library.items = [item("여행/서울/사진.jpg", rating: 5)]
        let restored = try Library.fromCatalogCSV(library.catalogCSV())
        XCTAssertEqual(restored, library)
        var rows = try CSVCodec.decode(library.catalogCSV())
        let encoder = JSONEncoder()
        rows[1][5] = String(data: try encoder.encode(library.categories), encoding: .utf8)!
        let legacy = try Library.fromCatalogCSV(CSVCodec.encode(rows))
        XCTAssertFalse(legacy.includeSubfolders)
        XCTAssertEqual(legacy.items, library.items)
        let oldJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(library)) as! [String: Any]
        let withoutSetting = oldJSON.filter { $0.key != "includeSubfolders" }
        let oldLibrary = try JSONDecoder().decode(Library.self, from: JSONSerialization.data(withJSONObject: withoutSetting))
        XCTAssertFalse(oldLibrary.includeSubfolders)
        XCTAssertEqual(oldLibrary.items, library.items)
    }

    func testExcludedSubfoldersKeepClassificationBeyondSevenDays() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var library = Library()
        let top = item("top.jpg", rating: 2)
        var nested = item("여행/photo.jpg", rating: 5)
        nested.labels[library.categories[1].id.uuidString] = ["민수"]
        library.items = [top, nested]
        library.includeSubfolders = false
        var state = LibraryState(library: library, deleted: DeletedArchive())
        state.reconcileFolder([top], at: Date(timeIntervalSince1970: 100))
        state.reconcileFolder([top], at: Date(timeIntervalSince1970: 100 + 30 * 86400))
        XCTAssertTrue(state.deleted.records.isEmpty)
        XCTAssertEqual(state.library.items.first { $0.id == nested.id }, nested)
        try LibraryDisk.saveState(state, root: root)
        state = try LibraryDisk.loadState(root: root)
        XCTAssertFalse(state.library.includeSubfolders)
        state.library.includeSubfolders = true
        var renamed = nested
        renamed.filename = "다른 여행/photo.jpg"
        state.reconcileFolder([top, renamed], at: Date())
        XCTAssertEqual(state.library.items.first { $0.id == nested.id }, renamed)
        try LibraryDisk.saveState(state, root: root)
        let reopened = try LibraryDisk.loadState(root: root)
        XCTAssertTrue(reopened.library.includeSubfolders)
        state.reconcileFolder([top], at: Date())
        XCTAssertEqual(state.deleted.records.map { $0.item.id }, [nested.id])
    }

    func testNestedFileDeletionValidation() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("a/deep"), withIntermediateDirectories: true)
        let url = root.appendingPathComponent("a/deep/photo.jpg")
        try Data().write(to: url)
        let values = try url.resourceValues(forKeys: [.creationDateKey])
        var original = item("a/deep/photo.jpg", identity: try FileDeletionValidation.identity(at: url, creationDate: values.creationDate))
        XCTAssertEqual(try FileDeletionValidation.url(for: original, root: root), url)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("alias"), withDestinationURL: root.appendingPathComponent("a"))
        for unsafe in ["alias/deep/photo.jpg", "/a/deep/photo.jpg", "a/../a/deep/photo.jpg", "a//deep/photo.jpg", "a/./deep/photo.jpg", "../photo.jpg"] {
            original.filename = unsafe
            XCTAssertThrowsError(try FileDeletionValidation.url(for: original, root: root))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func testGridKeyboardNavigationFollowsFilteredOrderAndRows() {
        let order = (0..<8).map { _ in UUID() }
        func target(_ index: Int, _ direction: GridNavigationDirection, columns: Int = 3) -> UUID? {
            GridKeyboardNavigation.destination(from: order[index], direction: direction, order: order, columns: columns)
        }
        XCTAssertEqual(target(2, .right), order[3])
        XCTAssertEqual(target(3, .left), order[2])
        XCTAssertEqual(target(1, .down), order[4])
        XCTAssertEqual(target(4, .up), order[1])
        XCTAssertEqual(target(5, .down), order[7]) // Nearest item in an incomplete last row.
        XCTAssertEqual(target(6, .down), order[6])
        XCTAssertEqual(target(2, .up), order[2])
        XCTAssertEqual(target(0, .left), order[0])
        XCTAssertEqual(target(7, .right), order[7])
        XCTAssertEqual(target(2, .down, columns: 1), order[3])
        XCTAssertEqual(target(2, .down, columns: 4), order[6])
        let filtered = [order[7], order[2], order[5]]
        XCTAssertEqual(GridKeyboardNavigation.destination(from: order[7], direction: .right, order: filtered, columns: 2), order[2])
        XCTAssertEqual(GridKeyboardNavigation.destination(from: order[2], direction: .down, order: filtered, columns: 2), order[5])
        XCTAssertEqual(GridKeyboardNavigation.destination(from: UUID(), direction: .left, order: filtered, columns: 2), nil)
        XCTAssertEqual(GridKeyboardNavigation.destination(from: order[0], direction: .left, order: [], columns: 2), nil)
        let sections = [2, 4, 2]
        func grouped(_ index: Int, _ direction: GridNavigationDirection) -> UUID? {
            GridKeyboardNavigation.destination(from: order[index], direction: direction, order: Array(order.prefix(8)),
                                               columns: 3, sectionLengths: sections)
        }
        XCTAssertEqual(grouped(1, .down), order[3])
        XCTAssertEqual(grouped(4, .up), order[1])
        XCTAssertEqual(grouped(4, .down), order[5])
        XCTAssertEqual(grouped(5, .down), order[6])
        XCTAssertEqual(grouped(1, .right), order[2])
    }

    func testFolderFilterTreeBuildsAncestorsAndSeparatesBranches() {
        let tree = FolderFilterNode.tree(paths: ["", "1/2/3", "1/2/3", "1/10", "4/2"])
        XCTAssertEqual(tree.map(\.path), ["1", "4"])
        XCTAssertEqual(tree[0].children.map(\.path), ["1/2", "1/10"])
        XCTAssertEqual(tree[0].children[0].children.map(\.path), ["1/2/3"])
        XCTAssertEqual(tree[1].children.map(\.path), ["4/2"])
        XCTAssertEqual(tree[0].children[0].name, "2")
        XCTAssertTrue(FolderFilterNode.tree(paths: [""]).isEmpty)
        var library = Library()
        library.items = [item("1/2/3/photo.jpg"), item("4/2/video.mov")]
        XCTAssertEqual(LibraryBrowseSnapshot(library: library, topLevelOnly: false).folderTree,
                       FolderFilterNode.tree(paths: ["1/2/3", "4/2"]))
        XCTAssertTrue(LibraryBrowseSnapshot(library: library, topLevelOnly: true).folderTree.isEmpty)
    }

    func testFolderFilterMatchesDescendantsWithoutPrefixCollisions() {
        var library = Library()
        library.items = [item("root.jpg"), item("여행/a.jpg"), item("여행/서울/a.jpg"), item("여행2/a.jpg")]
        var query = MediaQuery()
        query.folderPath = "여행"
        XCTAssertEqual(Set(query.apply(to: library).map(\.filename)), ["여행/a.jpg", "여행/서울/a.jpg"])
        query.folderPath = ""
        XCTAssertEqual(query.apply(to: library).map(\.filename), ["root.jpg"])
    }

    func testFolderGroupingKeepsFiltersAndItemSort() {
        var library = Library()
        library.items = [
            item("나/portrait.jpg", rating: 4), item("가/portrait.jpg", rating: 1),
            item("가/landscape.jpg", rating: 5), item("가/서울/portrait.jpg", rating: 2),
            item("root.jpg", rating: 3),
        ]
        var query = MediaQuery(sort: .rating, groupsByFolder: true)
        var result = query.result(in: library)
        XCTAssertEqual(result.folderSections.map(\.path), ["", "가", "가/서울", "나"])
        XCTAssertEqual(result.items.map(\.rating), [3, 5, 1, 2, 4])
        let oneColumn = MediaFolderGrid(sections: result.folderSections, columns: 1)
        let wideGrid = MediaFolderGrid(sections: result.folderSections, columns: 3)
        let ids = result.items.map(\.id)
        XCTAssertEqual(oneColumn.rows.count, 9)
        XCTAssertEqual(wideGrid.rows.map(\.id), [
            .folder(""), .items(ids[0]), .folder("가"), .items(ids[1]),
            .folder("가/서울"), .items(ids[3]), .folder("나"), .items(ids[4]),
        ])
        XCTAssertEqual(oneColumn.rowID(containing: ids[2]), .items(ids[2]))
        XCTAssertEqual(wideGrid.rowID(containing: ids[2]), .items(ids[1]))
        XCTAssertEqual(wideGrid.rowID(containing: ids[4]), wideGrid.rows.last?.id)
        query.ascending = true
        XCTAssertEqual(query.apply(to: library).map(\.rating), [3, 1, 5, 2, 4])
        query.folderPath = "가"
        query.search = "portrait"
        result = query.result(in: library)
        XCTAssertEqual(result.folderSections.map(\.path), ["가", "가/서울"])
        XCTAssertEqual(result.items.map(\.rating), [1, 2])
        query.groupsByFolder = false
        XCTAssertTrue(query.result(in: library).folderSections.isEmpty)
    }

    func testRecentFoldersPersistOrderAndRemoval() {
        let suite = "GalleryTests.recentFolders.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = URL(fileURLWithPath: "/test/first/photos", isDirectory: true)
        let b = URL(fileURLWithPath: "/test/second/photos", isDirectory: true)
        defaults.set([b.path, a.path, "/test/first/./photos", "invalid-relative-path"], forKey: RecentFolderHistory.defaultsKey)
        var history = RecentFolderHistory.load(from: defaults)
        XCTAssertEqual(history.paths, [b.path, a.path])
        history.record(URL(fileURLWithPath: "/test/first/../first/photos", isDirectory: true))
        history.save(to: defaults)
        XCTAssertEqual(RecentFolderHistory.load(from: defaults).paths, [a.path, b.path])
        history.remove(a)
        history.save(to: defaults)
        XCTAssertEqual(RecentFolderHistory.load(from: defaults).paths, [b.path])
    }

    func testRecentFoldersMigrateOnceWithoutTouchingCSV() throws {
        let suite = "GalleryTests.recentFolders.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let csv = Library().catalogCSV()
        let metadata = LibraryDisk.metadataURL(root: root)
        try FileManager.default.createDirectory(at: metadata.deletingLastPathComponent(), withIntermediateDirectories: true)
        try csv.write(to: metadata, atomically: true, encoding: .utf8)
        let originalData = try Data(contentsOf: metadata)
        var history = RecentFolderHistory.load(from: defaults, legacyFolder: root.path)
        XCTAssertEqual(history.paths, [root.path])
        history.remove(root)
        history.save(to: defaults)
        XCTAssertTrue(RecentFolderHistory.load(from: defaults, legacyFolder: root.path).paths.isEmpty)
        XCTAssertEqual(try Data(contentsOf: metadata), originalData)
        history.record(root)
        history.save(to: defaults)
        XCTAssertEqual(RecentFolderHistory.load(from: defaults).paths, [root.path])
    }

    func testFolderPropertySchemaPreservesEmptyOptionsAndOrder() throws {
        var library = Library()
        XCTAssertEqual(library.categories.map(\.name), ["별점", "사람", "위치", "태그"])
        XCTAssertEqual(library.categories.map(\.kind), [.rating, .multiSelect, .singleSelect, .multiSelect])
        library.categories[1].options = ["지수", "민수, 친구"]
        library.categories.swapAt(0, 3)
        library.categories[1].name = "내 평가"
        let csv = library.catalogCSV()
        let restored = try Library.fromCatalogCSV(csv)
        XCTAssertTrue(restored.items.isEmpty)
        XCTAssertEqual(restored.categories, library.categories)
        XCTAssertEqual(restored.catalogCSV(), csv)
        var otherFolder = Library()
        otherFolder.categories.removeLast()
        XCTAssertEqual(library.categories.count, 4)
        XCTAssertEqual(otherFolder.categories.count, 3)
    }

    func testSelectPropertyTypesAndOptionSearch() {
        XCTAssertEqual(PropertyOptions.applying("새 값", to: ["이전 값"], kind: .singleSelect), ["새 값"])
        XCTAssertEqual(PropertyOptions.applying("민수", to: ["지수"], kind: .multiSelect), ["지수", "민수"])
        XCTAssertEqual(PropertyOptions.applying("민수", to: ["지수", "민수"], kind: .multiSelect), ["지수", "민수"])
        XCTAssertEqual(PropertyOptions.filtered(["서울", "부산", "서울숲"], search: " 서울 "), ["서울", "서울숲"])
        XCTAssertEqual(PropertyOptions.exact(["Alice"], search: "alice"), "Alice")
        XCTAssertEqual(PropertyOptions.exact(["서울숲"], search: "서울"), nil)
    }

    func testLegacyColumnsKeepMultipleValues() throws {
        var library = Library()
        library.categories = [Category(name: "사람"), Category(name: "카테고리")]
        var a = item("a.jpg", rating: 4)
        a.labels[library.categories[0].id.uuidString] = ["민수", "지수"]
        library.items = [a]
        var rows = try CSVCodec.decode(library.catalogCSV())
        rows.remove(at: 1) // Earlier catalogs have no schema row.
        let restored = try Library.fromCatalogCSV(CSVCodec.encode(rows))
        XCTAssertEqual(restored.categories.first?.kind, .multiSelect)
        XCTAssertEqual(restored.items.first?.values(for: restored.categories[0]), ["민수", "지수"])
        XCTAssertEqual(restored.items.first?.rating, 4)
        XCTAssertEqual(restored.ratingProperty?.name, "별점")
    }

    func testPropertyDeletionAndOptionRenameIncludeArchive() throws {
        var library = Library()
        let people = library.categories[1]
        var a = item("a.jpg"), b = item("b.jpg")
        a.labels[people.id.uuidString] = ["민수"]
        b.labels[people.id.uuidString] = ["민수", "지수"]
        library.items = [a, b]
        var state = LibraryState(library: library, deleted: DeletedArchive())
        state.remove([b.id], at: Date())
        state.replaceOption("민수", with: "민수, 친구", in: people)
        XCTAssertEqual(state.library.items.first?.values(for: people), ["민수, 친구"])
        XCTAssertEqual(state.deleted.records.first?.item.values(for: people), ["민수, 친구", "지수"])
        XCTAssertEqual(try DeletedArchive.fromCSV(state.deleted.csv()).records.count, 1)
        state.removeProperty(people.id)
        XCTAssertFalse(state.deleted.categories.contains { $0.id == people.id })
        state.reconcile([a, b], at: Date())
        XCTAssertFalse(state.library.categories.contains { $0.id == people.id })
        XCTAssertTrue(state.library.items.allSatisfy { $0.values(for: people).isEmpty })
        XCTAssertEqual(try Library.fromCatalogCSV(state.library.catalogCSV()).categories, state.library.categories)
    }

    func testDragEdgeScrollIsDirectionalAndCapped() {
        let viewport = CGRect(x: 0, y: 0, width: 600, height: 500)
        XCTAssertEqual(GridAutoScroll.velocity(at: CGPoint(x: 300, y: 250), in: viewport), 0)
        XCTAssertTrue(GridAutoScroll.velocity(at: CGPoint(x: 300, y: 20), in: viewport) < 0)
        XCTAssertTrue(GridAutoScroll.velocity(at: CGPoint(x: 300, y: 480), in: viewport) > 0)
        XCTAssertEqual(GridAutoScroll.velocity(at: CGPoint(x: 300, y: -1000), in: viewport), -440)
        XCTAssertEqual(GridAutoScroll.velocity(at: CGPoint(x: 300, y: 1500), in: viewport), 440)
        XCTAssertEqual(GridAutoScroll.velocity(at: CGPoint(x: -1, y: 500), in: viewport), 0)
        XCTAssertEqual(GridAutoScroll.velocity(at: CGPoint(x: 601, y: 0), in: viewport), 0)
        XCTAssertEqual(GridAutoScroll.velocity(at: .zero, in: .zero), 0)
    }
    func testHiddenCSVMigrationPreservesMetadataAndDeadline() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var library = Library()
        var present = item("present.jpg", rating: 4)
        present.labels[library.categories[1].id.uuidString] = ["민수"]
        library.items = [present]
        var removed = item("removed.jpg", rating: 5)
        removed.available = false
        removed.notes = "복원할 메모"
        removed.labels[library.categories[1].id.uuidString] = ["지수"]
        let date = Date(timeIntervalSince1970: 2_000_000)
        let archive = DeletedArchive(categories: library.categories, records: [DeletedRecord(item: removed, deletedAt: date)])
        let oldCatalog = root.appendingPathComponent(".gallery.csv"), oldArchive = root.appendingPathComponent(".deleted.csv")
        try library.catalogCSV().write(to: oldCatalog, atomically: true, encoding: .utf8)
        try archive.csv().write(to: oldArchive, atomically: true, encoding: .utf8)
        var state = try LibraryDisk.loadState(root: root)
        XCTAssertEqual(state.library.catalogCSV(), library.catalogCSV())
        XCTAssertEqual(state.deleted.records, archive.records)
        XCTAssertEqual(try Data(contentsOf: LibraryDisk.deletedURL(root: root)), Data(archive.csv().utf8))
        XCTAssertEqual(state.deleted.records.first?.deletedAt, date)
        XCTAssertEqual(LibraryDisk.metadataURL(root: root), root.appendingPathComponent(".gallery/gallery.csv"))
        XCTAssertEqual(LibraryDisk.deletedURL(root: root), root.appendingPathComponent(".gallery/deleted.csv"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldCatalog.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: oldArchive.path))
        let reloaded = try LibraryDisk.loadState(root: root)
        XCTAssertEqual(reloaded.library.catalogCSV(), library.catalogCSV())
        XCTAssertEqual(reloaded.deleted.records, archive.records)
        state.reconcile([present, item("returned.jpg", identity: removed.fileIdentity)], at: date.addingTimeInterval(86400))
        let restored = state.library.items.first { $0.id == removed.id }
        XCTAssertEqual(restored?.rating, 5)
        XCTAssertEqual(restored?.notes, "복원할 메모")
        XCTAssertEqual(restored?.values(for: state.library.categories[1]), ["지수"])
    }

    func testHiddenCSVMigrationPreservesConflictingAndCorruptFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".gallery"), withIntermediateDirectories: true)
        var a = Library()
        a.items = [item("a.jpg", rating: 5)]
        var b = a
        b.items[0].rating = 1
        let old = root.appendingPathComponent("gallery.csv"), new = LibraryDisk.metadataURL(root: root)
        try a.catalogCSV().write(to: old, atomically: true, encoding: .utf8)
        try b.catalogCSV().write(to: new, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try LibraryDisk.loadState(root: root))
        XCTAssertEqual(try Data(contentsOf: old), Data(a.catalogCSV().utf8))
        XCTAssertEqual(try Data(contentsOf: new), Data(b.catalogCSV().utf8))
        try FileManager.default.removeItem(at: new)
        try "invalid old csv".write(to: old, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try LibraryDisk.loadState(root: root))
        XCTAssertEqual(try String(contentsOf: old, encoding: .utf8), "invalid old csv")
        XCTAssertFalse(FileManager.default.fileExists(atPath: new.path))
    }

    func testDeletedArchiveRoundTripAndCategoryRename() throws {
        var library = Library()
        var a = item("a,\"quote\".jpg", identity: "photos:asset/L0/001", rating: 5)
        a.notes = "메모, \"따옴표\"\r\n다음 줄"
        a.labels[library.categories[1].id.uuidString] = ["민수", "지수"]
        library.items = [a]
        var state = LibraryState(library: library, deleted: DeletedArchive())
        let date = Date(timeIntervalSince1970: 2_000_000)
        state.remove([a.id], at: date)
        var renamed = library.categories
        renamed[1].name = "등장인물"
        state.deleted = state.deleted.aligned(to: renamed)
        let reloaded = try DeletedArchive.fromCSV(state.deleted.csv())
        XCTAssertEqual(reloaded.csv(), state.deleted.csv())
        XCTAssertEqual(reloaded.records.first?.deletedAt, date)
        XCTAssertEqual(reloaded.records.first?.item.notes, a.notes)
        XCTAssertEqual(reloaded.records.first?.item.values(for: reloaded.categories[1]), ["민수", "지수"])
        XCTAssertEqual(reloaded.categories[1].name, "등장인물")
        XCTAssertThrowsError(try DeletedArchive.fromCSV(state.deleted.csv().replacingOccurrences(of: "_삭제시각", with: "bad")))
    }

    func testDeletedArchiveRestorationAndExactSevenDayExpiry() {
        var library = Library()
        var a = item("a.jpg", identity: "photos:asset", rating: 5)
        a.labels[library.categories[1].id.uuidString] = ["복원"]
        library.items = [a]
        let date = Date(timeIntervalSince1970: 2_000_000)
        var deleted = LibraryState(library: library, deleted: DeletedArchive())
        deleted.remove([a.id], at: date)
        XCTAssertTrue(deleted.library.items.isEmpty)
        var before = deleted
        before.reconcile([item("renamed.jpg", identity: a.fileIdentity)], at: date.addingTimeInterval(DeletedArchive.retention - 1))
        XCTAssertEqual(before.library.items.first?.id, a.id)
        XCTAssertEqual(before.library.items.first?.rating, 5)
        XCTAssertEqual(before.library.items.first?.values(for: before.library.categories[1]), ["복원"])
        XCTAssertTrue(before.deleted.records.isEmpty)
        var after = deleted
        after.reconcile([item("a.jpg", identity: a.fileIdentity)], at: date.addingTimeInterval(DeletedArchive.retention))
        XCTAssertEqual(after.library.items.first?.rating, 0)
        XCTAssertFalse(after.library.items.first?.id == a.id)
        XCTAssertTrue(after.deleted.records.isEmpty)
    }

    func testMissingRecordsKeepOriginalDeadlineAndDoNotMatchReplacements() {
        var library = Library()
        let a = item("same.jpg", identity: "original", rating: 4)
        library.items = [a]
        let date = Date(timeIntervalSince1970: 2_000_000)
        var state = LibraryState(library: library, deleted: DeletedArchive())
        state.reconcile([], at: date)
        state.reconcile([], at: date.addingTimeInterval(6 * 86400))
        XCTAssertEqual(state.deleted.records.first?.deletedAt, date)
        state.reconcile([item("same.jpg", identity: "replacement")], at: date.addingTimeInterval(6 * 86400))
        XCTAssertEqual(state.library.items.first?.rating, 0)
        XCTAssertEqual(state.deleted.records.first?.item.rating, 4)
        state.reconcile(state.library.items, at: date.addingTimeInterval(7 * 86400))
        XCTAssertTrue(state.deleted.records.isEmpty)
        XCTAssertEqual(state.library.items.count, 1)
    }

    func testLegacyMissingMigrationAndActiveOnlyBackup() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var library = Library()
        var missing = item("gone.jpg", rating: 3)
        missing.available = false
        let present = item("present.jpg", rating: 5)
        library.items = [missing, present]
        try LibraryDisk.save(library, root: root)
        var state = try LibraryDisk.loadState(root: root)
        let date = Date(timeIntervalSince1970: 2_000_000)
        state.reconcile([item("present.jpg", identity: present.fileIdentity)], at: date)
        try LibraryDisk.saveState(state, root: root)
        state = try LibraryDisk.loadState(root: root)
        XCTAssertEqual(state.library.items.map(\.id), [present.id])
        XCTAssertEqual(state.deleted.records.first?.deletedAt, date)
        let backup = try Library.fromCatalogCSV(String(contentsOf: root.appendingPathComponent(".gallery/gallery.backup.csv"), encoding: .utf8))
        XCTAssertEqual(backup.items.map(\.id), [present.id])
        state.deleted.expire(at: date.addingTimeInterval(DeletedArchive.retention))
        try LibraryDisk.saveState(state, root: root)
        let expired = try LibraryDisk.loadState(root: root)
        XCTAssertTrue(expired.deleted.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: LibraryDisk.pendingURL(root: root).path))
    }

    func testInterruptedTwoCSVRestoreRecoversFromJournal() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var library = Library()
        let a = item("restored.jpg", identity: "same", rating: 5)
        library.items = [a]
        var state = LibraryState(library: library, deleted: DeletedArchive())
        let date = Date(timeIntervalSince1970: 2_000_000)
        state.remove([a.id], at: date)
        try LibraryDisk.saveState(state, root: root)
        let oldCatalog = root.appendingPathComponent("gallery.csv"), oldArchive = root.appendingPathComponent(".gallery/deleted.csv")
        try FileManager.default.moveItem(at: LibraryDisk.metadataURL(root: root), to: oldCatalog)
        state.reconcile([item("restored.jpg", identity: "same")], at: date.addingTimeInterval(10))
        let journal = ["catalog": state.library.catalogCSV(), "deleted": state.deleted.csv()]
        try JSONEncoder().encode(journal).write(to: LibraryDisk.pendingURL(root: root), options: .atomic)
        // Simulate a crash after the archive was written, before the active catalog.
        try state.deleted.csv().write(to: oldArchive, atomically: true, encoding: .utf8)
        let recovered = try LibraryDisk.loadState(root: root)
        XCTAssertEqual(recovered.library.items.first?.rating, 5)
        XCTAssertEqual(recovered.library.items.first?.id, a.id)
        XCTAssertTrue(recovered.deleted.records.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: LibraryDisk.pendingURL(root: root).path))
    }

    func testCorruptArchiveDoesNotOverwriteEitherCSV() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var library = Library()
        library.items = [item("safe.jpg", rating: 5)]
        let state = LibraryState(library: library, deleted: DeletedArchive(categories: library.categories))
        try LibraryDisk.saveState(state, root: root)
        let original = try Data(contentsOf: LibraryDisk.metadataURL(root: root))
        let invalid = Data("invalid archive".utf8)
        try invalid.write(to: LibraryDisk.deletedURL(root: root))
        XCTAssertThrowsError(try LibraryDisk.loadState(root: root))
        XCTAssertThrowsError(try LibraryDisk.saveState(state, root: root))
        XCTAssertEqual(try Data(contentsOf: LibraryDisk.metadataURL(root: root)), original)
        XCTAssertEqual(try Data(contentsOf: LibraryDisk.deletedURL(root: root)), invalid)
    }

    func testDragSelectsContinuousGridOrder() {
        let order = (1...6).map { _ in UUID() }
        XCTAssertEqual(MarqueeSelection.range(from: order[0], to: order[4], order: order, base: []), Set(order[0...4]))
        XCTAssertEqual(MarqueeSelection.range(from: order[0], to: order[3], order: order, base: []), Set(order[0...3]))
        XCTAssertEqual(MarqueeSelection.range(from: order[1], to: order[4], order: order, base: []), Set(order[1...4]))
        XCTAssertEqual(MarqueeSelection.range(from: order[4], to: order[1], order: order, base: []), Set(order[1...4]))
        XCTAssertEqual(MarqueeSelection.range(from: order[1], to: order[3], order: order, base: [order[5]]), Set([order[1], order[2], order[3], order[5]]))
    }

    func testDeletionRejectsReplacedFilesLinksAndEscapingPaths() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("a.png")
        try Data([1, 2, 3]).write(to: file)
        let values = try file.resourceValues(forKeys: [.creationDateKey])
        var original = item("a.png", identity: try FileDeletionValidation.identity(at: file, creationDate: values.creationDate))
        XCTAssertEqual(try FileDeletionValidation.url(for: original, root: root), file)
        let moved = root.appendingPathComponent("old.png")
        try FileManager.default.moveItem(at: file, to: moved)
        try Data([4, 5, 6]).write(to: file)
        XCTAssertThrowsError(try FileDeletionValidation.url(for: original, root: root))
        try FileManager.default.removeItem(at: file)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: moved)
        XCTAssertThrowsError(try FileDeletionValidation.url(for: original, root: root))
        original.filename = "../old.png"
        XCTAssertThrowsError(try FileDeletionValidation.url(for: original, root: root))
        original.filename = ""
        XCTAssertThrowsError(try FileDeletionValidation.url(for: original, root: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.path))
    }

    func testMarqueeWorksInBothDirectionsAndKeepsAdditionalSelection() {
        let a = UUID(), b = UUID(), previous = UUID()
        let frames = [a: CGRect(x: 10, y: 10, width: 100, height: 100), b: CGRect(x: 130, y: 10, width: 100, height: 100)]
        let forward = MarqueeSelection.rectangle(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 150, y: 50))
        let reverse = MarqueeSelection.rectangle(from: CGPoint(x: 150, y: 50), to: CGPoint(x: 5, y: 5))
        XCTAssertEqual(forward, reverse)
        XCTAssertEqual(MarqueeSelection.items(in: forward, frames: frames, base: []), [a, b])
        let onlyA = CGRect(x: 5, y: 5, width: 20, height: 20)
        XCTAssertEqual(MarqueeSelection.items(in: onlyA, frames: frames, base: [previous]), [a, previous])
        XCTAssertEqual(MarqueeSelection.items(in: onlyA, frames: frames, base: []), [a])
        XCTAssertEqual(MarqueeSelection.items(in: CGRect(x: 500, y: 500, width: 20, height: 20), frames: frames, base: []), [])
    }

    func item(_ name: String, identity: String = UUID().uuidString, rating: Int = 0, duration: Double? = nil) -> MediaItem {
        var item = MediaItem(filename: name, fileIdentity: identity, kind: duration == nil ? .photo : .video, size: 120, modified: Date(timeIntervalSince1970: 10))
        item.added = Date(timeIntervalSince1970: 20)
        item.rating = rating
        item.duration = duration
        return item
    }

    func testRenameAndMissingFilesPreserveClassification() {
        var library = Library()
        var old = item("old.jpg", identity: "same", rating: 5)
        old.notes = "소중한 사진"
        old.labels[library.categories[1].id.uuidString] = ["민수"]
        library.items = [old]
        library.merge([item("new.jpg", identity: "same")])
        XCTAssertEqual(library.items[0].id, old.id)
        XCTAssertEqual(library.items[0].rating, 5)
        XCTAssertEqual(library.items[0].notes, "소중한 사진")
        XCTAssertEqual(library.items[0].values(for: library.categories[1]), ["민수"])
        library.merge([])
        XCTAssertFalse(library.items[0].available)
        library.merge([item("returned.jpg", identity: "same")])
        XCTAssertTrue(library.items[0].available)
        XCTAssertEqual(library.items[0].id, old.id)
    }

    func testReplacementAtSamePathDoesNotInheritRating() {
        var library = Library()
        library.items = [item("same.jpg", identity: "old", rating: 5)]
        library.merge([item("same.jpg", identity: "new")])
        XCTAssertEqual(library.items.filter(\.available).first?.rating, 0)
        XCTAssertEqual(library.items.filter { !$0.available }.first?.rating, 5)
    }

    func testHardlinkedNamesAreMatchedBeforeRenames() {
        var library = Library()
        library.items = [item("a.jpg", identity: "shared", rating: 1), item("b.jpg", identity: "shared", rating: 5)]
        library.merge([item("c.jpg", identity: "shared"), item("b.jpg", identity: "shared")])
        XCTAssertEqual(library.items.first { $0.filename == "c.jpg" }?.rating, 1)
        XCTAssertEqual(library.items.first { $0.filename == "b.jpg" }?.rating, 5)
    }

    func testCombinedFiltersAndSearch() {
        var library = Library()
        let people = library.categories[1]
        let category = library.categories[2]
        var a = item("a.mp4", rating: 5, duration: 90)
        a.labels = [people.id.uuidString: ["지수"], category.id.uuidString: ["여행"]]
        a.notes = "서울 산책"
        var b = item("b.mp4", rating: 2, duration: 5)
        b.labels = [people.id.uuidString: ["지수"], category.id.uuidString: ["일상"]]
        var missing = a
        missing.id = UUID(); missing.available = false
        library.items = [a, b, missing]
        var query = MediaQuery()
        query.facets = [people.id.uuidString: "지수", category.id.uuidString: "여행"]
        query.kind = .video
        query.minimumRating = 4
        query.search = "서울"
        XCTAssertEqual(query.apply(to: library).map(\.id), [a.id])
        query.search = "없는 단어"
        XCTAssertTrue(query.apply(to: library).isEmpty)
    }

    func testDurationSortKeepsPhotosLastInBothDirections() {
        var library = Library()
        library.items = [item("photo.jpg"), item("long.mp4", duration: 150), item("short.mp4", duration: 5)]
        var query = MediaQuery(); query.sort = .duration; query.ascending = false
        XCTAssertEqual(query.apply(to: library).map(\.filename), ["long.mp4", "short.mp4", "photo.jpg"])
        query.ascending = true
        XCTAssertEqual(query.apply(to: library).map(\.filename), ["short.mp4", "long.mp4", "photo.jpg"])
    }

    func testRatingAndCategorySort() {
        var library = Library()
        var a = item("a.jpg", rating: 1)
        var b = item("b.jpg", rating: 5)
        let category = library.categories[1]
        a.labels[category.id.uuidString] = ["Alice"]
        b.labels[category.id.uuidString] = ["Zoe"]
        library.items = [a, b]
        var query = MediaQuery()
        XCTAssertEqual(query.sort, .captured)
        XCTAssertFalse(query.ascending)
        XCTAssertEqual(query.apply(to: library).map(\.filename), ["a.jpg", "b.jpg"])
        query.sort = .rating; query.ascending = false
        XCTAssertEqual(query.apply(to: library).map(\.filename), ["b.jpg", "a.jpg"])
        query.sortCategory = category; query.ascending = true
        XCTAssertEqual(query.apply(to: library).map(\.filename), ["a.jpg", "b.jpg"])
    }

    func testCaptureDateSortAndTimezone() {
        var library = Library()
        var earlier = item("z.jpg"), later = item("a.jpg"), same = item("b.jpg")
        earlier.capturedAt = Date(timeIntervalSince1970: 10)
        later.capturedAt = Date(timeIntervalSince1970: 20)
        same.capturedAt = later.capturedAt
        library.items = [item("unknown.jpg"), earlier, same, later]
        var query = MediaQuery()
        XCTAssertEqual(query.apply(to: library).map(\.filename), ["a.jpg", "b.jpg", "z.jpg", "unknown.jpg"])
        query.ascending = true
        XCTAssertEqual(query.apply(to: library).map(\.filename), ["z.jpg", "a.jpg", "b.jpg", "unknown.jpg"])
        let plus = CaptureDateReader.exifDate("2020:01:02 12:00:00", offset: "+09:00", fraction: "125")!
        let utc = CaptureDateReader.exifDate("2020:01:02 03:00:00", offset: "+00:00")!
        XCTAssertEqual(plus.timeIntervalSince(utc), 0.125)
        XCTAssertEqual(CaptureDateReader.exifDate("2020:01:01 22:00:00", offset: "-05:00"), utc)
        XCTAssertTrue(CaptureDateReader.exifDate("0000:00:00 00:00:00") == nil)
    }

    func testCaptureDatePersistenceAndLegacyCSV() throws {
        var library = Library()
        var value = item("dated.jpg", rating: 4)
        value.capturedAt = Date(timeIntervalSince1970: 123456.5)
        library.items = [value]
        XCTAssertEqual(try Library.fromCatalogCSV(library.catalogCSV()).items.first?.capturedAt, value.capturedAt)
        var rows = try CSVCodec.decode(library.catalogCSV())
        for index in rows.indices { rows[index].removeLast() }
        let legacy = try Library.fromCatalogCSV(CSVCodec.encode(rows))
        XCTAssertTrue(legacy.items[0].capturedAt == nil)
        XCTAssertEqual(legacy.items[0].rating, 4)
        XCTAssertEqual(legacy.categories, library.categories)
        var missing = value; missing.available = false
        let archive = DeletedArchive(categories: library.categories, records: [DeletedRecord(item: missing, deletedAt: Date(timeIntervalSince1970: 500000))])
        XCTAssertEqual(try DeletedArchive.fromCSV(archive.csv()), archive)
        rows = try CSVCodec.decode(library.catalogCSV())
        rows[2][rows[2].count - 1] = "nan"
        XCTAssertThrowsError(try Library.fromCatalogCSV(CSVCodec.encode(rows)))
    }

    func testCaptureMetadataScannerAndCache() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("dated.jpg")
        let context = CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let image = context.makeImage()!
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil)!
        let metadata = [kCGImagePropertyExifDateTimeOriginal: "2010:01:02 12:00:00", kCGImagePropertyExifOffsetTimeOriginal: "+09:00"]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyExifDictionary: metadata] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let fallbackURL = root.appendingPathComponent("no-date.jpg")
        let fallback = CGImageDestinationCreateWithURL(fallbackURL as CFURL, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(fallback, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(fallback))
        let videoURL = root.appendingPathComponent("dated.mov")
        let writer = try AVAssetWriter(outputURL: videoURL, fileType: .mov)
        let date = AVMutableMetadataItem()
        date.identifier = .quickTimeMetadataCreationDate
        date.value = "2011-01-02T12:00:00+09:00" as NSString
        writer.metadata = [date]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 16, AVVideoHeightKey: 16])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: 16, kCVPixelBufferHeightKey as String: 16])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var buffer: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_32ARGB, nil, &buffer), kCVReturnSuccess)
        CVPixelBufferLockBaseAddress(buffer!, [])
        memset(CVPixelBufferGetBaseAddress(buffer!), 0, CVPixelBufferGetDataSize(buffer!))
        CVPixelBufferUnlockBaseAddress(buffer!, [])
        XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: .zero))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
        let scanner = MediaScanner()
        let scanned = try await scanner.scan(folder: root, previous: [])
        let captured = CaptureDateReader.exifDate("2010:01:02 12:00:00", offset: "+09:00")
        XCTAssertEqual(scanned.first { $0.filename == "dated.jpg" }?.capturedAt, captured)
        XCTAssertEqual(scanned.first { $0.filename == "dated.mov" }?.capturedAt, CaptureDateReader.exifDate("2011:01:02 12:00:00", offset: "+09:00"))
        XCTAssertEqual(scanned.first { $0.filename == "no-date.jpg" }?.capturedAt, try fallbackURL.resourceValues(forKeys: [.creationDateKey]).creationDate)
        var cached = scanned
        let marker = Date(timeIntervalSince1970: 100)
        for index in cached.indices { cached[index].capturedAt = marker }
        let reused = try await scanner.scan(folder: root, previous: cached)
        XCTAssertTrue(reused.allSatisfy { $0.capturedAt == marker })
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: 5)], ofItemAtPath: url.path)
        let refreshed = try await scanner.scan(folder: root, previous: cached)
        XCTAssertEqual(refreshed.first { $0.filename == "dated.jpg" }?.capturedAt, captured)
        var library = Library(items: cached)
        library.merge(scanned)
        XCTAssertEqual(library.items.first { $0.filename == "dated.jpg" }?.capturedAt, captured)
    }

    func testCSVPreservesQuotesCommasAndMultilineNotes() {
        var library = Library()
        var a = item("a,\"b\".jpg", rating: 5)
        a.notes = "첫 줄\n둘째 줄, \"인용\""
        a.labels[library.categories[1].id.uuidString] = ["지수", "민수"]
        library.items = [a]
        let csv = library.csv()
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}"))
        XCTAssertTrue(csv.contains("\"a,\"\"b\"\".jpg\""))
        XCTAssertTrue(csv.contains("\"첫 줄\n둘째 줄, \"\"인용\"\"\""))
        XCTAssertTrue(csv.contains("\"지수; 민수\""))
    }

    func testAtomicPersistenceBackupAndCorruptFileProtection() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var library = Library()
        library.items = [item("one.jpg", rating: 4)]
        try LibraryDisk.save(library, root: root)
        XCTAssertEqual(try LibraryDisk.load(root: root).catalogCSV(), library.catalogCSV())
        library.items[0].rating = 5
        try LibraryDisk.save(library, root: root)
        let backup = root.appendingPathComponent(".gallery/gallery.backup.csv")
        XCTAssertEqual(try Library.fromCatalogCSV(String(contentsOf: backup, encoding: .utf8)).items[0].rating, 4)
        let invalid = Data("broken json".utf8)
        try invalid.write(to: LibraryDisk.metadataURL(root: root))
        XCTAssertThrowsError(try LibraryDisk.load(root: root))
        XCTAssertThrowsError(try LibraryDisk.save(library, root: root))
        XCTAssertEqual(try Data(contentsOf: LibraryDisk.metadataURL(root: root)), invalid)
    }

    func testCatalogCSVRoundTripAndMalformedInput() throws {
        var library = Library()
        var value = item("comma,\"name\".jpg", identity: "photos:some-asset/L0/001", rating: 3)
        value.notes = "line one\r\nline two, \"quote\""
        value.labels[library.categories[1].id.uuidString] = ["민수", "지수"]
        library.items = [value]
        let restored = try Library.fromCatalogCSV(library.catalogCSV())
        XCTAssertEqual(restored.catalogCSV(), library.catalogCSV())
        XCTAssertEqual(restored.items.first?.photoAssetIdentifier, "some-asset/L0/001")
        XCTAssertEqual(restored.items.first?.values(for: restored.categories[1]), ["민수", "지수"])
        XCTAssertThrowsError(try Library.fromCatalogCSV("bad,header\n"))
        XCTAssertThrowsError(try CSVCodec.decode("\"unterminated"))
        XCTAssertThrowsError(try CSVCodec.decode("\"closed\"trailing"))
    }

    func testScannerIgnoresNestedDirectoriesAndNonMedia() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("nested"), withIntermediateDirectories: true)
        try Data().write(to: root.appendingPathComponent("visible.jpg"))
        try Data().write(to: root.appendingPathComponent("nested/ignored.jpg"))
        try Data().write(to: root.appendingPathComponent(".hidden.jpg"))
        try Data().write(to: root.appendingPathComponent("notes.txt"))
        let scanner = MediaScanner()
        let items = try await scanner.scan(folder: root, previous: [])
        XCTAssertEqual(items.map(\.filename), ["visible.jpg"])
        XCTAssertEqual(items.first?.kind, .photo)
    }
}
