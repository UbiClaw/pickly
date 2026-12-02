import AppKit
import AVFoundation
import ImageIO
import SwiftUI

@MainActor
final class ThumbnailCache {
    static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, CGImage>()
    private final class Job {
        let key: String
        let url: URL
        let item: MediaItem
        let size: Int
        var waiters: [UUID: CheckedContinuation<CGImage?, Never>] = [:]
        var task: Task<Void, Never>?
        init(key: String, url: URL, item: MediaItem, size: Int) {
            self.key = key; self.url = url; self.item = item; self.size = size
        }
    }
    private var jobs: [String: Job] = [:]
    private var pending: [Job] = []
    private var running = 0
    private(set) var decodeCount = 0
    private(set) var peakConcurrentLoads = 0
    private init() { cache.totalCostLimit = 128 * 1024 * 1024; cache.countLimit = 1000 }

    nonisolated static func key(url: URL, item: MediaItem, size: Int) -> String {
        [url.absoluteString, item.fileIdentity, String(item.modified.timeIntervalSince1970), String(item.size), String(size)].joined(separator: "\0")
    }
    func cachedImage(url: URL, item: MediaItem, size: Int) -> NSImage? {
        cache.object(forKey: Self.key(url: url, item: item, size: size) as NSString).map(Self.nsImage)
    }
    func image(url: URL, item: MediaItem, size: Int) async -> NSImage? {
        guard !Task.isCancelled else { return nil }
        if let cached = cachedImage(url: url, item: item, size: size) { return cached }
        let key = Self.key(url: url, item: item, size: size)
        let client = UUID()
        let cg: CGImage? = await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                let job = jobs[key] ?? Job(key: key, url: url, item: item, size: size)
                if jobs[key] == nil { jobs[key] = job; pending.append(job) }
                job.waiters[client] = continuation
                startNext()
            }
        } onCancel: {
            Task { @MainActor in self.cancel(key: key, client: client) }
        }
        return cg.map(Self.nsImage)
    }

    private func cancel(key: String, client: UUID) {
        guard let job = jobs[key] else { return }
        job.waiters.removeValue(forKey: client)?.resume(returning: nil)
        if job.waiters.isEmpty {
            jobs.removeValue(forKey: key)
            pending.removeAll { $0 === job }
            job.task?.cancel()
        }
    }
    private func startNext() {
        while running < 3, !pending.isEmpty {
            let job = pending.removeFirst()
            guard !job.waiters.isEmpty else { continue }
            running += 1; decodeCount += 1
            peakConcurrentLoads = max(peakConcurrentLoads, running)
            job.task = Task {
                let result = await Self.decode(url: job.url, item: job.item, size: job.size)
                if let result, !Task.isCancelled, !job.waiters.isEmpty {
                    cache.setObject(result, forKey: job.key as NSString, cost: result.bytesPerRow * result.height)
                }
                if jobs[job.key] === job { jobs.removeValue(forKey: job.key) }
                for waiter in job.waiters.values { waiter.resume(returning: result) }
                job.waiters.removeAll()
                running -= 1
                startNext()
            }
        }
    }
    private static func nsImage(_ cg: CGImage) -> NSImage { NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)) }

    nonisolated private static func decode(url: URL, item: MediaItem, size: Int) async -> CGImage? {
        let work = Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard !Task.isCancelled else { return nil }
            if item.kind == .video {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: size, height: size)
                generator.requestedTimeToleranceBefore = CMTime(seconds: 0.5, preferredTimescale: 600)
                generator.requestedTimeToleranceAfter = generator.requestedTimeToleranceBefore
                let time = CMTime(seconds: min(1, (item.duration ?? 0) / 2), preferredTimescale: 600)
                return await withTaskCancellationHandler {
                    (try? await generator.image(at: time))?.image
                } onCancel: { generator.cancelAllCGImageGeneration() }
            }
            return autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: size, kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
                      !Task.isCancelled else { return nil }
                return cg
            }
        }
        return await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
}

struct ThumbnailImage: View {
    let image: NSImage
    let fit: Bool

    var body: some View {
        GeometryReader { geometry in
            Image(nsImage: image)
                .resizable()
                .aspectRatio(contentMode: fit ? .fit : .fill)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .center)
                .clipped()
        }
    }
}

struct MediaThumbnail: View {
    let item: MediaItem
    let url: URL
    var size: Int = 500
    var fit = false
    @State private var image: NSImage?
    @State private var loaded = false
    var body: some View {
        ZStack {
            Color.primary.opacity(0.035)
            if let identifier = item.photoAssetIdentifier {
                PhotosThumbnail(identifier: identifier, size: size, fit: fit, revision: item.modified.timeIntervalSince1970)
            } else if let image {
                ThumbnailImage(image: image, fit: fit)
            } else if loaded {
                VStack(spacing: 8) {
                    Image(systemName: item.kind == .photo ? "photo" : "video").font(.system(size: 25)).foregroundStyle(.secondary)
                    Text("미리보기 없음").font(.caption).foregroundStyle(.secondary)
                }
            } else { ProgressView().controlSize(.small) }
        }
        .clipped()
        .onDisappear { image = nil; loaded = false }
        .task(id: ThumbnailCache.key(url: url, item: item, size: size)) {
            guard item.photoAssetIdentifier == nil else { return }
            if let cached = ThumbnailCache.shared.cachedImage(url: url, item: item, size: size) {
                image = cached; loaded = true; return
            }
            image = nil
            loaded = false
            let result = await ThumbnailCache.shared.image(url: url, item: item, size: size)
            guard !Task.isCancelled else { return }
            image = result
            loaded = true
        }
    }
}
