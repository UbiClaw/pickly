import Photos
import AppKit
import SwiftUI

enum LibrarySource: String { case none, folder, photos }

enum PhotosCatalogLocation {
    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Gallery/Photos", isDirectory: true)
    }

    static func prepare(destination: URL = defaultDirectory, legacyDirectories: [URL]? = nil) throws -> URL {
        let manager = FileManager.default
        func validateDirectory(_ url: URL) throws {
            let attributes = try manager.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw CocoaError(.fileReadInvalidFileName)
            }
        }
        if manager.fileExists(atPath: destination.path) {
            try validateDirectory(destination)
            return destination
        }
        let legacy = legacyDirectories ?? [
            manager.homeDirectoryForCurrentUser.appendingPathComponent("gallery/Photos", isDirectory: true),
            Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Photos", isDirectory: true)
        ]
        try manager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        for directory in legacy where directory.standardizedFileURL != destination.standardizedFileURL {
            guard manager.fileExists(atPath: directory.path) else { continue }
            try validateDirectory(directory)
            // Move the complete catalog together; never merge or overwrite an
            // existing destination, and keep pending recovery records intact.
            try manager.moveItem(at: directory, to: destination)
            return destination
        }
        try manager.createDirectory(at: destination, withIntermediateDirectories: false)
        return destination
    }
}

extension MediaScanner {
    func scanPhotos() throws -> [MediaItem] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let assets = PHAsset.fetchAssets(with: options)
        var result: [MediaItem] = []
        for index in 0..<assets.count {
            try Task.checkCancellation()
            let asset = assets.object(at: index)
            guard asset.mediaType == .image || asset.mediaType == .video else { continue }
            PhotosThumbnailCache.shared.register(asset)
            let resources = PHAssetResource.assetResources(for: asset)
            let resource = resources.first { $0.type == .photo || $0.type == .video } ?? resources.first
            let name = resource?.originalFilename ?? "사진-\(index + 1)"
            result.append(MediaItem(filename: name, fileIdentity: "photos:" + asset.localIdentifier,
                                    kind: asset.mediaType == .image ? .photo : .video, size: 0,
                                    modified: asset.modificationDate ?? asset.creationDate ?? .distantPast,
                                    added: asset.creationDate ?? .distantPast,
                                    duration: asset.mediaType == .video ? asset.duration : nil,
                                    capturedAt: asset.creationDate))
        }
        return result
    }
}

final class PhotosChangeObserver: NSObject, PHPhotoLibraryChangeObserver {
    var onChange: (() -> Void)?
    func photoLibraryDidChange(_ changeInstance: PHChange) {
        DispatchQueue.main.async { [weak self] in self?.onChange?() }
    }
    deinit { PHPhotoLibrary.shared().unregisterChangeObserver(self) }
}

final class PhotosThumbnailCache: @unchecked Sendable {
    static let shared = PhotosThumbnailCache()
    let manager = PHCachingImageManager()
    private let images = NSCache<NSString, NSImage>()
    private let assets = NSCache<NSString, PHAsset>()
    private init() {
        manager.allowsCachingHighQualityImages = true
        images.totalCostLimit = 96 * 1024 * 1024; images.countLimit = 800
        assets.countLimit = 3000
    }
    func register(_ asset: PHAsset) { assets.setObject(asset, forKey: asset.localIdentifier as NSString) }
    func asset(_ identifier: String) -> PHAsset? {
        if let cached = assets.object(forKey: identifier as NSString) { return cached }
        let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject
        if let asset { register(asset) }
        return asset
    }
    func image(_ key: String) -> NSImage? { images.object(forKey: key as NSString) }
    func store(_ image: NSImage, key: String, size: Int) {
        images.setObject(image, forKey: key as NSString, cost: size * size * 4)
    }
}

enum PhotosThumbnailRequest {
    static func options(fit: Bool, allowListDownloads: Bool) -> PHImageRequestOptions {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = fit || allowListDownloads
        options.deliveryMode = .opportunistic
        options.resizeMode = .exact
        return options
    }
    static func key(identifier: String, revision: TimeInterval, size: Int, fit: Bool, allowListDownloads: Bool) -> String {
        "\(identifier)\0\(revision)\0\(size)\0\(fit)\0\(fit || allowListDownloads)\0sharp"
    }
}

struct PhotosThumbnailResult {
    var image: NSImage?
    var failed = false
    var settled = false

    // Low-resolution results are temporary and must never become the cached final image.
    mutating func receive(_ result: NSImage?, info: [AnyHashable: Any]?) -> Bool {
        guard info?[PHImageCancelledKey] as? Bool != true else { return false }
        let degraded = info?[PHImageResultIsDegradedKey] as? Bool == true
        if degraded {
            if !settled, image == nil { image = result }
            return false
        }
        settled = true
        if let result, info?[PHImageErrorKey] == nil {
            image = result; failed = false
            return true
        }
        failed = image == nil
        return false
    }
}

struct PhotosThumbnail: View {
    let identifier: String
    let size: Int
    let fit: Bool
    let revision: TimeInterval
    @AppStorage(GalleryPreferences.photosNetwork) private var allowListDownloads = true
    @State private var result = PhotosThumbnailResult()
    @State private var request: PHImageRequestID?
    @State private var token = UUID()
    @State private var progress: Double?
    private var requestKey: String {
        PhotosThumbnailRequest.key(identifier: identifier, revision: revision, size: size, fit: fit, allowListDownloads: allowListDownloads)
    }
    var body: some View {
        ZStack {
            if let image = result.image {
                ThumbnailImage(image: image, fit: fit)
            } else if result.failed {
                VStack(spacing: 6) {
                    Image(systemName: "icloud.slash").font(.system(size: 24)).foregroundStyle(.secondary)
                    Text(!fit && !allowListDownloads ? "Mac에 미리보기가 없습니다" : "미리보기를 불러올 수 없습니다").font(.system(size: 10)).foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    if let progress { Text("iCloud \(Int(progress * 100))%").font(.system(size: 10)).foregroundStyle(.secondary) }
                }
            }
        }.clipped()
        .onAppear(perform: load)
        .onChange(of: requestKey) { _, _ in load() }
        .onDisappear { cancel(); result = PhotosThumbnailResult(); progress = nil }
    }
    private func cancel() {
        token = UUID()
        if let request { PhotosThumbnailCache.shared.manager.cancelImageRequest(request) }
        request = nil
    }
    private func load() {
        cancel()
        let current = token
        result = PhotosThumbnailResult(); progress = nil
        let cache = PhotosThumbnailCache.shared
        let key = requestKey
        if let cached = cache.image(key) { result.image = cached; result.settled = true; return }
        guard let asset = cache.asset(identifier) else { result.failed = true; return }
        let options = PhotosThumbnailRequest.options(fit: fit, allowListDownloads: allowListDownloads)
        options.progressHandler = { value, _, _, _ in
            DispatchQueue.main.async {
                if current == token, progress == nil || abs((progress ?? 0) - value) >= 0.05 || value == 1 { progress = value }
            }
        }
        request = cache.manager.requestImage(for: asset, targetSize: CGSize(width: size, height: size), contentMode: fit ? .aspectFit : .aspectFill, options: options) { deliveredImage, info in
            DispatchQueue.main.async {
                guard current == token else { return }
                if result.receive(deliveredImage, info: info), let image = result.image {
                    cache.store(image, key: key, size: size)
                }
                if result.settled { progress = nil }
            }
        }
    }
}
