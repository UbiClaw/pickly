import AppKit
import AVFoundation
import VideoToolbox

@main
struct VideoPlaybackTests {
    static func makeVideo(_ url: URL) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48,
            AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 90, AVVideoAllowFrameReorderingKey: true]])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 48])
        writer.add(input); assert(writer.startWriting()); writer.startSession(atSourceTime: .zero)
        for frame in 0..<900 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 1_000_000) }
            var buffer: CVPixelBuffer?
            assert(CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32ARGB, nil, &buffer) == kCVReturnSuccess)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let bytes = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
            for pixel in stride(from: 0, to: CVPixelBufferGetDataSize(buffer!), by: 4) {
                bytes[pixel] = 255
                bytes[pixel + 1] = UInt8(16 + frame * 17 % 220)
                bytes[pixel + 2] = UInt8(16 + frame * 7 % 220)
                bytes[pixel + 3] = UInt8(16 + frame * 3 % 220)
            }
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            assert(adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(frame), timescale: 30)))
        }
        writer.endSession(atSourceTime: CMTime(value: 30, timescale: 1))
        input.markAsFinished(); await writer.finishWriting(); assert(writer.status == .completed)
    }
    @MainActor static func assertMovingFrames(_ url: URL, destinations: [Double]) async throws {
        let item = AVPlayerItem(url: url)
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        item.add(output)
        let player = AVPlayer(playerItem: item); player.isMuted = true
        try await wait { item.status == .readyToPlay }
        for destination in destinations {
            let finished = await player.seek(to: CMTime(seconds: destination, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
            assert(finished)
            player.play()
            var frames: [Double] = [], colors = Set<Int>()
            for _ in 0..<12 {
                try await Task.sleep(nanoseconds: 50_000_000)
                var display = CMTime.invalid
                if let buffer = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: &display) {
                    CVPixelBufferLockBaseAddress(buffer, .readOnly)
                    let bytes = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
                    var digest = 0
                    for index in stride(from: 0, to: CVPixelBufferGetDataSize(buffer), by: 101) { digest = (digest &* 31) &+ Int(bytes[index]) }
                    CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
                    colors.insert(digest); frames.append(display.seconds)
                }
            }
            player.pause()
            assert(frames.count >= 3 && colors.count >= 2, "Video must deliver changing frames after an exact seek, not merely advance its playback clock")
            assert(frames.first! >= destination - 0.15 && frames.last! > frames.first!)
        }
        player.replaceCurrentItem(with: nil)
    }
    @MainActor static func wait(_ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline { try await Task.sleep(nanoseconds: 10_000_000) }
        assert(condition())
    }
    static func av1DecoderAvailable(_ url: URL) async throws -> Bool {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: tracks[0], outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ])
        reader.add(output)
        defer { reader.cancelReading() }
        if reader.startReading(), output.copyNextSampleBuffer() != nil { return true }
        guard let error = reader.error as NSError? else {
            throw NSError(domain: "Pickly.Tests", code: 1, userInfo: [NSLocalizedDescriptionKey: "AV1 fixture produced no decoded frame"])
        }
        var cause: NSError? = error
        while let current = cause {
            if (current.domain == AVFoundationErrorDomain && current.code == AVError.Code.decoderNotFound.rawValue)
                || (current.domain == NSOSStatusErrorDomain && current.code == Int(kVTCouldNotFindVideoDecoderErr)) {
                return false
            }
            cause = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        throw error
    }
    @MainActor static func main() async throws {
        setbuf(stdout, nil)
        let suite = "Gallery.playback-test.\(UUID())"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let firstAudioPlayer = AVPlayer()
        let firstAudioMemory = VideoVolumeMemory(player: firstAudioPlayer, defaults: preferences)
        assert(firstAudioPlayer.volume == 1 && !firstAudioPlayer.isMuted)
        firstAudioPlayer.volume = 0.35
        firstAudioPlayer.isMuted = true
        try await wait { abs(preferences.float(forKey: GalleryPreferences.videoVolumeKey) - 0.35) < 0.001 && preferences.bool(forKey: GalleryPreferences.videoMutedKey) }
        firstAudioMemory.stop()
        firstAudioPlayer.volume = 0.9
        firstAudioPlayer.isMuted = false
        let reopenedAudioDefaults = UserDefaults(suiteName: suite)!
        let secondAudioPlayer = AVPlayer()
        let secondAudioMemory = VideoVolumeMemory(player: secondAudioPlayer, defaults: reopenedAudioDefaults)
        assert(abs(secondAudioPlayer.volume - 0.35) < 0.001 && secondAudioPlayer.isMuted)
        secondAudioPlayer.volume = 0
        secondAudioPlayer.isMuted = false
        try await wait { reopenedAudioDefaults.float(forKey: GalleryPreferences.videoVolumeKey) == 0 && !reopenedAudioDefaults.bool(forKey: GalleryPreferences.videoMutedKey) }
        secondAudioMemory.stop()
        let thirdAudioPlayer = AVPlayer()
        let thirdAudioMemory = VideoVolumeMemory(player: thirdAudioPlayer, defaults: UserDefaults(suiteName: suite)!)
        assert(thirdAudioPlayer.volume == 0 && !thirdAudioPlayer.isMuted, "A saved zero volume must not reset to full volume")
        thirdAudioMemory.stop()
        let closingPlayer = AVPlayer()
        let closingMemory = VideoVolumeMemory(player: closingPlayer, defaults: preferences)
        closingPlayer.volume = 0.61
        closingPlayer.isMuted = true
        closingMemory.stop()
        let nextPlayer = AVPlayer()
        let nextMemory = VideoVolumeMemory(player: nextPlayer, defaults: preferences)
        assert(abs(nextPlayer.volume - 0.61) < 0.001 && nextPlayer.isMuted)
        nextPlayer.volume = 0.25
        nextPlayer.isMuted = false
        try await wait { abs(preferences.float(forKey: GalleryPreferences.videoVolumeKey) - 0.25) < 0.001 && !preferences.bool(forKey: GalleryPreferences.videoMutedKey) }
        nextMemory.stop()
        let existingPlayer = AVPlayer()
        let existingMemory = VideoVolumeMemory(player: existingPlayer, defaults: preferences)
        preferences.set(0.7, forKey: GalleryPreferences.videoVolumeKey)
        preferences.set(true, forKey: GalleryPreferences.videoMutedKey)
        existingMemory.stop()
        let settingsPlayer = AVPlayer()
        let settingsMemory = VideoVolumeMemory(player: settingsPlayer, defaults: preferences)
        assert(abs(settingsPlayer.volume - 0.7) < 0.001 && settingsPlayer.isMuted,
               "Closing an older preview must preserve settings for the next player")
        settingsMemory.stop()
        for invalid in [Float.nan, Float.infinity, -1, 2] {
            preferences.set(invalid, forKey: GalleryPreferences.videoVolumeKey)
            assert(VideoVolumeMemory.savedVolume(in: preferences) == 1)
        }
        preferences.set("invalid-volume", forKey: GalleryPreferences.videoVolumeKey)
        assert(VideoVolumeMemory.savedVolume(in: preferences) == 1)
        print("PASS: volume/mute restore across players/preferences, preserve zero, flush on immediate close and ignore detached players, stale callbacks or invalid saved values")
        assert(GalleryPreferences.videoSkipSeconds(in: preferences) == 5)
        for seconds in [1, 5, 10, 17, 60, 3600] {
            preferences.set(seconds, forKey: GalleryPreferences.videoSkipSecondsKey)
            assert(GalleryPreferences.videoSkipSeconds(in: UserDefaults(suiteName: suite)!) == seconds)
            assert(VideoKeyboardAction.resolve(keyCode: 123, modifiers: [], skipSeconds: seconds) == .seek(-Double(seconds)))
            assert(VideoKeyboardAction.resolve(keyCode: 124, modifiers: [], skipSeconds: seconds) == .seek(Double(seconds)))
            assert(VideoKeyboardAction.resolve(keyCode: 124, modifiers: .shift, skipSeconds: seconds) == .seek(Double(seconds)))
        }
        for invalid in [0, -5, 3601, Int.max] {
            preferences.set(invalid, forKey: GalleryPreferences.videoSkipSecondsKey)
            assert(GalleryPreferences.videoSkipSeconds(in: preferences) == 5)
        }
        print("PASS: default five seconds, persistent custom interval, left/right skipping and preserved configured intervals, and invalid setting fallback")
        for code: UInt16 in [123, 124, 125, 126, 49] {
            for modifiers: NSEvent.ModifierFlags in [.command, .option, .control] {
                assert(VideoKeyboardAction.resolve(keyCode: code, modifiers: modifiers) == nil)
            }
            assert(VideoKeyboardAction.resolve(keyCode: code, modifiers: [], editingText: true) == nil)
            assert(VideoKeyboardAction.resolve(keyCode: code, modifiers: [], menuOpen: true) == nil)
        }
        assert(VideoKeyboardAction.resolve(keyCode: 49, modifiers: []) == .togglePlayback)
        for navigationKey: UInt16 in [43, 47] {
            assert(VideoKeyboardAction.resolve(keyCode: navigationKey, modifiers: []) == nil)
        }
        for navigationKey: UInt16 in [123, 124, 125, 126] {
            assert(VideoKeyboardAction.resolve(keyCode: navigationKey, modifiers: .command) == nil)
        }
        assert(VideoKeyboardAction.resolve(keyCode: 49, modifiers: .shift) == nil)
        assert(VideoKeyboardAction.resolve(keyCode: 125, modifiers: []) == .volume(-0.05))
        assert(VideoKeyboardAction.resolve(keyCode: 126, modifiers: []) == .volume(0.05))
        assert(VideoKeyboardAction.resolve(keyCode: 125, modifiers: .shift) == nil)
        assert(VideoKeyboardAction.resolve(keyCode: 126, modifiers: .shift) == nil)
        let volumePlayer = AVPlayer()
        let volumeMemory = VideoVolumeMemory(player: volumePlayer, defaults: preferences)
        let volumeController = VideoSeekController(player: volumePlayer)
        volumePlayer.isMuted = false
        volumePlayer.volume = 0.5
        assert(VideoKeyboardAction.volume(0.05).perform(using: volumeController))
        assert(abs(volumePlayer.volume - 0.55) < 0.001)
        assert(VideoKeyboardAction.volume(-0.05).perform(using: volumeController))
        assert(abs(volumePlayer.volume - 0.5) < 0.001)
        volumePlayer.volume = 0.98
        VideoKeyboardAction.volume(0.05).perform(using: volumeController)
        assert(volumePlayer.volume == 1)
        volumePlayer.volume = 0.02
        VideoKeyboardAction.volume(-0.05).perform(using: volumeController)
        assert(volumePlayer.volume == 0)
        volumePlayer.volume = 0.7; volumePlayer.isMuted = true
        VideoKeyboardAction.volume(0.05).perform(using: volumeController)
        assert(abs(volumePlayer.volume - 0.05) < 0.001 && !volumePlayer.isMuted)
        volumeMemory.stop()
        let rememberedVolumePlayer = AVPlayer()
        let rememberedVolume = VideoVolumeMemory(player: rememberedVolumePlayer, defaults: preferences)
        assert(abs(rememberedVolumePlayer.volume - 0.05) < 0.001 && !rememberedVolumePlayer.isMuted)
        rememberedVolume.stop()
        print("PASS: up/down volume changes clamp at 0–100%, unmute on volume-up and persist across previews")
        assert(VideoKeyboardAction.seekTarget(current: 2, duration: 100, offset: -5) == 0)
        assert(VideoKeyboardAction.seekTarget(current: 98, duration: 100, offset: 5) == 100)
        assert(VideoKeyboardAction.seekTarget(current: 20, duration: nil, offset: 17) == 37)
        assert(VideoKeyboardAction.seekTarget(current: .nan, duration: 100, offset: 5) == nil)
        print("PASS: time bounds and text editing/menu/modified key protection")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-playback-tests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let video = root.appendingPathComponent("synthetic.mov")
        try await makeVideo(video)
        let player = AVPlayer(url: video)
        let seeker = VideoSeekController(player: player)
        try await wait { player.currentItem?.status == .readyToPlay }
        assert(abs(player.currentItem!.duration.seconds - 30) < 0.1)
        assert(VideoKeyboardAction.seek(5).perform(using: seeker))
        try await wait { abs(player.currentTime().seconds - 5) < 0.15 && !seeker.isSeeking }
        assert(VideoKeyboardAction.seek(17).perform(using: seeker))
        try await wait { abs(player.currentTime().seconds - 22) < 0.15 && !seeker.isSeeking }
        assert(VideoKeyboardAction.seek(-60).perform(using: seeker))
        try await wait { abs(player.currentTime().seconds) < 0.15 && !seeker.isSeeking }
        assert(VideoKeyboardAction.seek(60).perform(using: seeker))
        try await wait { abs(player.currentTime().seconds - 30) < 0.15 && !seeker.isSeeking }
        let space = VideoKeyboardAction.resolve(keyCode: 49, modifiers: [])!
        assert(space.perform(using: seeker))
        try await wait { player.rate > 0 && player.currentTime().seconds < 1 && !seeker.isSeeking }
        player.pause()
        assert(VideoKeyboardAction.seek(29.5 - player.currentTime().seconds).perform(using: seeker))
        try await wait { abs(player.currentTime().seconds - 29.5) < 0.15 && !seeker.isSeeking }
        player.play()
        try await wait { player.rate == 0 && player.currentTime().seconds > 29.9 }
        assert(space.perform(using: seeker))
        try await wait { player.rate > 0 && player.currentTime().seconds < 1 && !seeker.isSeeking }
        player.pause()
        print("PASS: Space rewinds and plays after seeking to the end and after natural playback completion")
        assert(VideoKeyboardAction.seek(60).perform(using: seeker))
        try await wait { abs(player.currentTime().seconds - 30) < 0.15 && !seeker.isSeeking }
        assert(VideoKeyboardAction.seek(-25).perform(using: seeker))
        try await wait { abs(player.currentTime().seconds - 5) < 0.15 && !seeker.isSeeking }
        assert(VideoKeyboardAction.togglePlayback.perform(using: seeker)); assert(player.rate != 0)
        assert(VideoKeyboardAction.togglePlayback.perform(using: seeker)); assert(player.rate == 0)
        var requests: [Double] = []
        var completions: [@Sendable (Bool) -> Void] = []
        let queued = VideoSeekController(player: player) { target, completion in requests.append(target); completions.append(completion) }
        assert(queued.skip(by: 5)); assert(queued.skip(by: 5)); assert(queued.skip(by: -2))
        assert(requests.count == 1, "Repeated keys must not cancel an in-flight decoder seek")
        completions[0](true)
        try await wait { requests.count == 2 }
        assert(abs(requests[1] - (requests[0] + 3)) < 0.01, "Repeated keys accumulate from the requested target, not the old playback clock")
        queued.togglePlayback()
        let stale = completions[1]
        queued.cancel(restorePlayback: false); stale(true)
        try await Task.sleep(nanoseconds: 30_000_000)
        assert(!queued.isSeeking && player.rate == 0, "A cancelled seek must never resume stale playback")
        player.play()
        let interrupted = VideoSeekController(player: player) { _, completion in completions.append(completion) }
        assert(interrupted.skip(by: 1)); assert(player.rate == 0)
        interrupted.cancel(restorePlayback: true)
        assert(player.rate > 0, "Handing control to the native scrubber must preserve the intended playback state")
        completions.last!(true)
        player.pause()
        player.replaceCurrentItem(with: nil)
        print("PASS: repeated key seeks coalesce without decoder cancellation; interruption restores transport control and stale completions cannot restart playback")
        try await assertMovingFrames(video, destinations: [3, 17, 2])
        let normalURL = try await VideoCompatibility.playbackURL(for: video, root: root.appendingPathComponent("unused-cache"))
        assert(normalURL == video && !FileManager.default.fileExists(atPath: root.appendingPathComponent("unused-cache").path))
        print("PASS: H.264 keeps the original URL and produces changing frames after forward/backward exact seeks")

        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/seek-av1.mp4")
        let source = root.appendingPathComponent("source.mp4")
        try FileManager.default.copyItem(at: fixture, to: source)
        let before = try Data(contentsOf: source)
        let requiresCopy = try await VideoCompatibility.requiresCopy(AVURLAsset(url: source))
        assert(requiresCopy)
        let cache = root.appendingPathComponent("compatibility-cache")
        let prepared: URL
        if try await av1DecoderAvailable(source) {
            prepared = try await VideoCompatibility.playbackURL(for: source, root: cache)
            let codec = try await VideoCompatibility.requiresCopy(AVURLAsset(url: prepared))
            assert(prepared != source && !codec)
            let after = try Data(contentsOf: source)
            assert(before == after, "Preparing compatibility playback must not modify the original")
            let duration = try await AVURLAsset(url: prepared).load(.duration)
            assert(abs(duration.seconds - 8) < 0.1)
            try await assertMovingFrames(prepared, destinations: [1, 5, 2])
            print("PASS: AV1 converts to H.264 with changing frames after exact seeks and preserves the original/duration")
        } else {
            // Probe a real decoded frame: virtual Macs may report hardware support
            // even when AVFoundation cannot actually obtain an AV1 decoder.
            // Seed a valid H.264 cache entry so cache behavior is still exercised.
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            prepared = cache.appendingPathComponent(try VideoCompatibility.cacheKey(for: source) + ".mp4")
            try FileManager.default.copyItem(at: video, to: prepared)
            print("SKIP: the system AV1 decoder is unavailable; cache tests continue using synthetic H.264")
        }
        let reused = try await VideoCompatibility.playbackURL(for: source, root: cache) { _ in assertionFailure("A cache hit must not re-export") }
        assert(reused == prepared)
        let oldKey = try VideoCompatibility.cacheKey(for: source)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(2)], ofItemAtPath: source.path)
        let newKey = try VideoCompatibility.cacheKey(for: source)
        assert(oldKey != newKey)
        let cancelledCache = root.appendingPathComponent("cancelled-cache")
        let cancelled = Task { try await VideoCompatibility.playbackURL(for: source, root: cancelledCache) }
        cancelled.cancel()
        do { _ = try await cancelled.value; assertionFailure("Expected cancellation") } catch is CancellationError { }
        assert(!FileManager.default.fileExists(atPath: cancelledCache.path))
        let interruptedCache = root.appendingPathComponent("interrupted-cache")
        var converting: Task<URL, Error>?
        converting = Task { try await VideoCompatibility.playbackURL(for: source, root: interruptedCache) { _ in converting?.cancel() } }
        do { _ = try await converting!.value; assertionFailure("Expected an interrupted export") }
        catch { assert(converting!.isCancelled) }
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: interruptedCache.path)) ?? []
        assert(leftovers.isEmpty, "Closing a preview during export must leave no partial or playable cache entry")
        print("PASS: compatibility cache reuse, source-change invalidation and export cancellation")
        let unrelated = cache.appendingPathComponent("unrelated.mp4")
        try Data([1]).write(to: unrelated)
        let symlink = cache.appendingPathComponent(String(repeating: "f", count: 64) + ".mp4")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: source)
        let now = Date(), expired = now.addingTimeInterval(-VideoCompatibility.retention - 1)
        try FileManager.default.setAttributes([.modificationDate: expired], ofItemAtPath: prepared.path)
        VideoCompatibility.cleanup(root: cache, at: now)
        assert(!FileManager.default.fileExists(atPath: prepared.path))
        assert(FileManager.default.fileExists(atPath: source.path) && FileManager.default.fileExists(atPath: unrelated.path))
        assert(FileManager.default.fileExists(atPath: symlink.path))
        print("PASS: compatibility cache cleanup removes only owned expired copies and preserves originals, unrelated files and symlink targets")
        print("PASS: actual AVPlayer seeks forward/backward by configured seconds, clamps at start/end, and toggles playback using only a synthetic video")
    }
}
