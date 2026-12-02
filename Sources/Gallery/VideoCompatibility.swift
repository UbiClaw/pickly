import AVFoundation
import CryptoKit
import Foundation

/// The system AV1 decoder can stop producing frames after sample-accurate seeks.
/// Keep originals untouched and give AVKit a cached, seekable H.264 representation.
enum VideoCompatibility {
    static let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("local.hoon.gallery/VideoCompatibility", isDirectory: true)
    static let retention: TimeInterval = 7 * 24 * 60 * 60
    static let byteBudget = 2 * 1024 * 1024 * 1024

    static func requiresCopy(_ asset: AVAsset) async throws -> Bool {
        for track in try await asset.loadTracks(withMediaType: .video) {
            let descriptions = try await track.load(.formatDescriptions)
            if descriptions.contains(where: { CMFormatDescriptionGetMediaSubType($0) == kCMVideoCodecType_AV1 }) { return true }
        }
        return false
    }
    static func cacheKey(for source: URL) throws -> String {
        let canonical = source.standardizedFileURL.resolvingSymlinksInPath()
        // URL resource values can remain cached after the source changes.
        let values = try FileManager.default.attributesOfItem(atPath: canonical.path)
        let revision = ["h264-v1", canonical.path,
                        String((values[.size] as? NSNumber)?.int64Value ?? -1),
                        String((values[.modificationDate] as? Date)?.timeIntervalSince1970 ?? -1),
                        String((values[.creationDate] as? Date)?.timeIntervalSince1970 ?? -1)].joined(separator: "\n")
        return SHA256.hash(data: Data(revision.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    private static func usable(_ file: URL) -> Bool {
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true && (values.fileSize ?? 0) > 0
    }
    static func cleanup(root: URL = root, preserving: URL? = nil, at now: Date = Date()) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]) else { return }
        var retained: [(URL, Date, Int)] = []
        for file in files {
            guard file != preserving, let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            let name = file.deletingPathExtension().lastPathComponent
            let owned = file.pathExtension == "mp4" && name.count == 64 && name.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            let partial = file.lastPathComponent.hasPrefix(".preparing-") && file.pathExtension == "mp4"
            guard owned || partial else { continue }
            let modified = values.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(modified) >= (partial ? 24 * 60 * 60 : retention) {
                try? FileManager.default.removeItem(at: file)
            } else if owned { retained.append((file, modified, values.fileSize ?? 0)) }
        }
        var bytes = retained.reduce(0) { $0 + $1.2 }
        if let preserving { bytes += (try? preserving.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 }
        for (file, _, size) in retained.sorted(by: { $0.1 < $1.1 }) where bytes > byteBudget {
            do { try FileManager.default.removeItem(at: file); bytes -= size } catch { }
        }
    }
    @MainActor
    static func playbackURL(for source: URL, root: URL = root, progress: @escaping @MainActor (Double) -> Void = { _ in }) async throws -> URL {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: source)
        guard try await requiresCopy(asset) else { return source }
        let key = try cacheKey(for: source)
        let target = root.appendingPathComponent(key + ".mp4")
        cleanup(root: root, preserving: target)
        if usable(target) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: target.path)
            return target
        }
        // Do not leave an empty or externally interrupted cache entry blocking an atomic move.
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw NSError(domain: "Gallery.Video", code: 1, userInfo: [NSLocalizedDescriptionKey: "이 AV1 영상의 호환 재생용 사본을 만들 수 없습니다."])
        }
        let partial = root.appendingPathComponent(".preparing-\(UUID()).mp4")
        defer { try? FileManager.default.removeItem(at: partial) }
        progress(0)
        let observer = Task { @MainActor in
            for await state in session.states(updateInterval: 0.25) {
                if case .exporting(let value) = state { progress(value.fractionCompleted) }
            }
        }
        defer { observer.cancel() }
        try await session.export(to: partial, as: .mp4)
        try Task.checkCancellation()
        guard try cacheKey(for: source) == key, usable(partial) else {
            throw NSError(domain: "Gallery.Video", code: 2, userInfo: [NSLocalizedDescriptionKey: "영상 파일이 변경되었습니다. 미리보기를 다시 열어주세요."])
        }
        // Only a complete, independently seekable file may enter the cache.
        let prepared = AVURLAsset(url: partial)
        guard try await !requiresCopy(prepared) else {
            throw NSError(domain: "Gallery.Video", code: 3, userInfo: [NSLocalizedDescriptionKey: "호환 재생용 영상의 변환을 완료하지 못했습니다."])
        }
        try Task.checkCancellation()
        do { try FileManager.default.moveItem(at: partial, to: target) }
        catch { if !usable(target) { throw error } }
        progress(1)
        cleanup(root: root, preserving: target)
        return target
    }
}
