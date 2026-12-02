import AppKit
import AVKit
import SwiftUI

@MainActor
final class VideoVolumeMemory {
    private var observations: [NSKeyValueObservation] = []
    private weak var player: AVPlayer?
    private let defaults: UserDefaults
    private var stopped = false
    private var rememberedVolume: Float
    private var rememberedMute: Bool

    static func savedVolume(in defaults: UserDefaults) -> Float {
        guard let number = defaults.object(forKey: GalleryPreferences.videoVolumeKey) as? NSNumber else { return 1 }
        let volume = number.floatValue
        return volume.isFinite && (0...1).contains(volume) ? volume : 1
    }

    init(player: AVPlayer, defaults: UserDefaults = .standard) {
        self.player = player
        self.defaults = defaults
        rememberedVolume = Self.savedVolume(in: defaults)
        rememberedMute = defaults.bool(forKey: GalleryPreferences.videoMutedKey)
        // Restore before playback starts; observing only later avoids overwriting saved values
        // with the default volume of a newly created player.
        player.volume = rememberedVolume
        player.isMuted = rememberedMute
        observations = [
            player.observe(\.volume, options: [.new]) { [weak self] _, change in
                guard let volume = change.newValue, volume.isFinite else { return }
                Task { @MainActor [weak self] in
                    guard let self, !self.stopped else { return }
                    self.saveVolume(volume)
                }
            },
            player.observe(\.isMuted, options: [.new]) { [weak self] _, change in
                guard let muted = change.newValue else { return }
                Task { @MainActor [weak self] in
                    guard let self, !self.stopped else { return }
                    self.saveMute(muted)
                }
            }
        ]
    }

    func stop() {
        guard !stopped else { return }
        stopped = true
        // Flush the final values even when a preview closes before its KVO tasks run.
        if let player {
            saveVolume(player.volume)
            saveMute(player.isMuted)
        }
        observations.forEach { $0.invalidate() }
        observations.removeAll()
    }

    private func saveVolume(_ volume: Float) {
        // A setting changed outside this player applies to the next preview.
        guard volume.isFinite, Self.savedVolume(in: defaults) == rememberedVolume else { return }
        let next = min(1, max(0, volume))
        guard next != rememberedVolume else { return }
        rememberedVolume = next
        defaults.set(next, forKey: GalleryPreferences.videoVolumeKey)
    }

    private func saveMute(_ muted: Bool) {
        guard defaults.bool(forKey: GalleryPreferences.videoMutedKey) == rememberedMute,
              muted != rememberedMute else { return }
        rememberedMute = muted
        defaults.set(muted, forKey: GalleryPreferences.videoMutedKey)
    }
}

enum VideoKeyboardAction: Equatable {
    case seek(Double), togglePlayback, volume(Float)
    static func resolve(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, editingText: Bool = false, menuOpen: Bool = false, skipSeconds: Int = GalleryPreferences.defaultVideoSkipSeconds) -> Self? {
        guard !editingText, !menuOpen, modifiers.intersection([.command, .option, .control]).isEmpty else { return nil }
        let seconds = Double(GalleryPreferences.validVideoSkipSeconds(skipSeconds))
        switch keyCode {
        case 123: return .seek(-seconds)
        case 124: return .seek(seconds)
        case 125 where !modifiers.contains(.shift): return .volume(-0.05)
        case 126 where !modifiers.contains(.shift): return .volume(0.05)
        case 49 where !modifiers.contains(.shift): return .togglePlayback
        default: return nil
        }
    }
    static func seekTarget(current: Double, duration: Double?, offset: Double) -> Double? {
        guard current.isFinite, offset.isFinite else { return nil }
        let target = max(0, current + offset)
        if let duration, duration.isFinite, duration >= 0 { return min(target, duration) }
        return target
    }
    @MainActor @discardableResult
    func perform(using seeker: VideoSeekController) -> Bool {
        switch self {
        case .seek(let seconds): return seeker.skip(by: seconds)
        case .togglePlayback: seeker.togglePlayback(); return true
        case .volume(let change):
            let player = seeker.player
            let audibleVolume = player.isMuted ? 0 : player.volume
            player.volume = min(1, max(0, audibleVolume + change))
            if player.volume > 0 { player.isMuted = false }
            return true
        }
    }
}

/// Keep only the newest requested position while a seek is decoding, rather than
/// repeatedly cancelling the decoder. The native scrubber takes over on mouse-down.
@MainActor
final class VideoSeekController {
    typealias Seek = (Double, @escaping @Sendable (Bool) -> Void) -> Void
    let player: AVPlayer
    private let seek: Seek
    private var target: Double?
    private var inFlight = false
    private var resumeRate: Float?
    private var generation = UUID()
    var isSeeking: Bool { resumeRate != nil }

    init(player: AVPlayer, seek: Seek? = nil) {
        self.player = player
        self.seek = seek ?? { [weak player] seconds, completion in
            guard let player else { completion(false); return }
            let tolerance = CMTime(seconds: 0.1, preferredTimescale: 600)
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                        toleranceBefore: tolerance, toleranceAfter: tolerance, completionHandler: completion)
        }
    }
    @discardableResult
    func skip(by offset: Double) -> Bool {
        guard player.currentItem?.status == .readyToPlay,
              let next = VideoKeyboardAction.seekTarget(current: target ?? player.currentTime().seconds,
                  duration: player.currentItem?.duration.seconds, offset: offset) else { return false }
        if resumeRate == nil { resumeRate = player.rate; player.pause() }
        target = next
        if !inFlight { seekNext() }
        return true
    }
    func togglePlayback() {
        if let rate = resumeRate {
            resumeRate = rate == 0 ? 1 : 0
        } else if player.rate != 0 {
            player.pause()
        } else if let duration = player.currentItem?.duration, duration.isNumeric,
                  duration > .zero, player.currentTime() >= duration {
            resumeRate = player.defaultRate
            target = 0
            seekNext()
        } else {
            player.play()
        }
    }
    func cancel(restorePlayback: Bool) {
        let rate = resumeRate
        generation = UUID(); target = nil; inFlight = false; resumeRate = nil
        if rate != nil { player.currentItem?.cancelPendingSeeks() }
        if restorePlayback, let rate, rate > 0 { player.rate = rate }
    }
    private func seekNext() {
        guard let destination = target, let item = player.currentItem else { cancel(restorePlayback: false); return }
        let token = generation
        inFlight = true
        seek(destination) { [weak self, weak item] finished in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                guard self.player.currentItem === item else { self.cancel(restorePlayback: false); return }
                self.inFlight = false
                if finished, self.target != destination { self.seekNext(); return }
                let rate = self.resumeRate
                self.target = nil; self.resumeRate = nil
                if let rate, rate > 0 { self.player.rate = rate }
            }
        }
    }
}

struct NativeVideoPlayer: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> VideoPlayerHostView { VideoPlayerHostView(player: player) }
    func updateNSView(_ view: VideoPlayerHostView, context: Context) { view.bind(player) }
    static func dismantleNSView(_ view: VideoPlayerHostView, coordinator: ()) { view.detachPlayer() }
}

/// Keep AVKit's movable controls alive for the process, including between previews.
/// SwiftUI can recreate the lightweight host without recreating the native player view.
@MainActor
final class VideoPlayerHostView: NSView {
    private static let sessionPlayerView: GalleryVideoPlayerView = {
        let view = GalleryVideoPlayerView()
        view.controlsStyle = .floating
        view.videoGravity = .resizeAspect
        return view
    }()
    private var playback: AVPlayer
    init(player: AVPlayer) { playback = player; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func bind(_ player: AVPlayer) {
        playback = player
        if Self.sessionPlayerView.superview === self { Self.sessionPlayerView.bind(player) }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { detachPlayer() }
        else { attachPlayer() }
    }
    override func layout() { super.layout(); attachPlayer() }
    private func attachPlayer() {
        guard window != nil, bounds.width > 0, bounds.height > 0 else { return }
        let view = Self.sessionPlayerView
        if view.superview !== self {
            view.removeFromSuperview()
            view.frame = bounds
            addSubview(view)
        } else if view.frame != bounds { view.frame = bounds }
        view.bind(playback)
    }
    func detachPlayer() {
        let view = Self.sessionPlayerView
        // The old host may dismantle after the next host has already attached.
        guard view.superview === self else { return }
        view.stopPlayback()
        view.removeFromSuperview()
    }
}

final class GalleryVideoPlayerView: AVPlayerView {
    private static let controlsHideDelay: TimeInterval = 3
    private var keyboardMonitor: Any?
    private var seeker: VideoSeekController?
    private var controlsHideWork: DispatchWorkItem?
    private var controlsVisibleUntil: TimeInterval = 0
    private var draggingControls = false
    private var repositioningControls = false
    private var controlsDragStart: NSPoint?
    private var controlsDragOrigin: NSPoint?
    private var movementTrackingArea: NSTrackingArea?
    private weak var mouseEventWindow: NSWindow?
    private var previouslyAcceptedMouseMoves = false
    private weak var positionedControlsPane: NSView?
    private var defaultControlsPosition: NSLayoutConstraint?
    private var horizontalControlsPosition: NSLayoutConstraint?
    private weak var observedControlsPane: NSView?
    private var controlsVisibilityObservations: [NSKeyValueObservation] = []
    private var restoringControlsVisibility = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let movementTrackingArea { removeTrackingArea(movementTrackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.inVisibleRect, .activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited], owner: self)
        addTrackingArea(area)
        movementTrackingArea = area
    }
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        DispatchQueue.main.async { [weak self] in self?.revealPlaybackControls() }
    }
    override func layout() {
        super.layout()
        guard positionedControlsPane == nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil, let pane = self.controlsPane() else { return }
            self.positionDefaultControls(pane)
        }
    }
    private func positionDefaultControls(_ pane: NSView) {
        guard positionedControlsPane !== pane, let parent = pane.superview else { return }
        positionedControlsPane = pane
        horizontalControlsPosition?.isActive = false
        horizontalControlsPosition = nil
        // Apply only once; subsequent drags and previews keep the user's position.
        let lowerY = pane.frame.minY + (parent.isFlipped ? 32 : -32)
        let lowerBound = parent.bounds.minY + (parent.isFlipped ? 16 : 8)
        let upperInset: CGFloat = parent.isFlipped ? 8 : 16
        let upperBound = max(lowerBound, parent.bounds.maxY - pane.frame.height - upperInset)
        let y = min(upperBound, max(lowerBound, lowerY))
        // A frame change alone is undone by AVKit's autoresizing constraints.
        // Update this anchor when dragging rather than fighting native autoresizing.
        defaultControlsPosition?.isActive = false
        let bottomInset = parent.isFlipped ? parent.bounds.maxY - y - pane.frame.height : y - parent.bounds.minY
        let anchor = pane.bottomAnchor.constraint(equalTo: parent.bottomAnchor, constant: -bottomInset)
        anchor.priority = .defaultHigh
        anchor.isActive = true
        defaultControlsPosition = anchor
    }

    private func controlsPane() -> NSView? {
        func containsControl(_ view: NSView) -> Bool {
            view is NSControl || view.subviews.contains(where: containsControl)
        }
        func find(_ view: NSView) -> NSView? {
            for child in view.subviews {
                if child is NSVisualEffectView, containsControl(child),
                   let pane = child.superview, pane !== self,
                   pane.bounds.height >= 40, pane.bounds.height <= 200 {
                    return pane
                }
                if let pane = find(child) { return pane }
            }
            return nil
        }
        return find(self)
    }
    func bind(_ player: AVPlayer) {
        guard self.player !== player else { return }
        seeker?.cancel(restorePlayback: false)
        self.player = player
        seeker = VideoSeekController(player: player)
        controlsVisibleUntil = 0
    }
    func stopPlayback() {
        stopKeyboardMonitoring()
        seeker?.cancel(restorePlayback: false); seeker = nil
        player?.pause()
        // Release the media without discarding AVKit's controls or their position.
        player?.replaceCurrentItem(with: nil)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopKeyboardMonitoring()
        guard let window else { return }
        mouseEventWindow = window
        previouslyAcceptedMouseMoves = window.acceptsMouseMovedEvents
        window.acceptsMouseMovedEvents = true
        keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .mouseMoved, .mouseEntered]) { [weak self] event in
            guard let self, let window = self.window, event.window === window, window.isKeyWindow,
                  window.attachedSheet == nil, NSApp.modalWindow == nil, let seeker = self.seeker else { return event }
            let insideVideo = self.bounds.contains(self.convert(event.locationInWindow, from: nil))
            if event.type == .leftMouseUp {
                let wasDragging = self.draggingControls
                let wasRepositioning = self.repositioningControls
                self.draggingControls = false
                self.repositioningControls = false
                self.controlsDragStart = nil
                self.controlsDragOrigin = nil
                if insideVideo || wasDragging { self.revealPlaybackControls() }
                return wasRepositioning ? nil : event
            }
            if event.type == .leftMouseDown {
                if insideVideo {
                    seeker.cancel(restorePlayback: true)
                    self.draggingControls = self.mouseIsOverControls(at: event.locationInWindow)
                    self.repositioningControls = self.controlsBackgroundContains(event.locationInWindow)
                    self.revealPlaybackControls()
                    if self.repositioningControls, let pane = self.controlsPane(), let parent = pane.superview {
                        self.controlsDragStart = parent.convert(event.locationInWindow, from: nil)
                        self.controlsDragOrigin = pane.frame.origin
                        return nil
                    }
                }
                return event
            }
            if event.type == .mouseMoved || event.type == .leftMouseDragged || event.type == .mouseEntered {
                guard insideVideo || self.draggingControls else { return event }
                if event.type == .leftMouseDragged, self.repositioningControls {
                    self.moveControls(to: event.locationInWindow)
                    self.revealPlaybackControls()
                    return nil
                }
                // Let AVKit create its floating pane on entry before revealing it.
                DispatchQueue.main.async { [weak self] in self?.revealPlaybackControls() }
                return event
            }
            guard let action = VideoKeyboardAction.resolve(keyCode: event.keyCode, modifiers: event.modifierFlags,
                      editingText: window.firstResponder is NSTextView || window.firstResponder is NSTextField,
                      menuOpen: RunLoop.current.currentMode == .eventTracking,
                      skipSeconds: GalleryPreferences.videoSkipSeconds(in: .standard)) else { return event }
            guard action.perform(using: seeker) else { return event }
            self.revealPlaybackControls()
            return nil
        }
    }
    private func revealPlaybackControls() {
        // The monitor consumes these keys, so AVKit never gets the interaction
        // that normally reveals its controls. Reveal the existing pane: changing
        // controlsStyle recreates AVKit's movable view and discards its position.
        controlsVisibleUntil = ProcessInfo.processInfo.systemUptime + Self.controlsHideDelay
        guard let pane = controlsPane() else { return }
        positionDefaultControls(pane)
        observeControlsVisibility(pane)
        controlsHideWork?.cancel()
        showPlaybackControls()
        scheduleControlsHide(after: Self.controlsHideDelay)
    }
    private func showPlaybackControls() {
        guard !restoringControlsVisibility, let pane = controlsPane() else { return }
        restoringControlsVisibility = true
        defer { restoringControlsVisibility = false }
        var container: NSView? = pane
        while let view = container, view !== self {
            if view.isHidden { view.isHidden = false }
            if view.alphaValue != 1 { view.alphaValue = 1 }
            view.layer?.removeAnimation(forKey: "opacity")
            view.layer?.opacity = 1
            container = view.superview
        }
    }
    private func observeControlsVisibility(_ pane: NSView) {
        guard observedControlsPane !== pane || controlsVisibilityObservations.isEmpty else { return }
        controlsVisibilityObservations.removeAll()
        observedControlsPane = pane
        // AVKit also has its own hide timer. Keep it from shortening our delay
        // or hiding the bar while the pointer/drag is still using it.
        let keepVisible = { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.window != nil,
                      self.controlsVisibleUntil > ProcessInfo.processInfo.systemUptime
                        || self.draggingControls || self.mouseIsOverControls() else { return }
                self.showPlaybackControls()
            }
        }
        var container: NSView? = pane
        while let view = container, view !== self {
            controlsVisibilityObservations.append(view.observe(\.isHidden) { _, _ in keepVisible() })
            controlsVisibilityObservations.append(view.observe(\.alphaValue) { _, _ in keepVisible() })
            container = view.superview
        }
    }
    private func mouseIsOverControls(at location: NSPoint? = nil) -> Bool {
        guard let pane = controlsPane(), let window else { return false }
        return pane.bounds.contains(pane.convert(location ?? window.mouseLocationOutsideOfEventStream, from: nil))
    }
    private func controlsBackgroundContains(_ location: NSPoint) -> Bool {
        guard let pane = controlsPane(), let parent = pane.superview,
              mouseIsOverControls(at: location) else { return false }
        var hit = pane.hitTest(parent.convert(location, from: nil))
        while let view = hit, view !== pane {
            if view is NSControl { return false }
            hit = view.superview
        }
        return hit === pane
    }
    private func moveControls(to location: NSPoint) {
        guard let pane = controlsPane(), let parent = pane.superview,
              let start = controlsDragStart, let origin = controlsDragOrigin else { return }
        let point = parent.convert(location, from: nil)
        let x = min(max(parent.bounds.minX + 8, parent.bounds.maxX - pane.frame.width - 8),
                    max(parent.bounds.minX + 8, origin.x + point.x - start.x))
        let y = min(max(parent.bounds.minY + 8, parent.bounds.maxY - pane.frame.height - 8),
                    max(parent.bounds.minY + 8, origin.y + point.y - start.y))
        if horizontalControlsPosition == nil {
            let anchor = pane.leftAnchor.constraint(equalTo: parent.leftAnchor)
            anchor.priority = .defaultHigh
            anchor.isActive = true
            horizontalControlsPosition = anchor
        }
        horizontalControlsPosition?.constant = x - parent.bounds.minX
        defaultControlsPosition?.constant = -(parent.isFlipped ? parent.bounds.maxY - y - pane.frame.height : y - parent.bounds.minY)
        parent.layoutSubtreeIfNeeded()
    }
    private func scheduleControlsHide(after delay: TimeInterval) {
        controlsHideWork?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            guard let self, self.window != nil else { return }
            let remaining = self.controlsVisibleUntil - ProcessInfo.processInfo.systemUptime
            if remaining > 0 { self.scheduleControlsHide(after: remaining) }
            else if self.draggingControls || self.mouseIsOverControls() { self.scheduleControlsHide(after: 0.25) }
            else { self.controlsPane()?.alphaValue = 0 }
        }
        controlsHideWork = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: hide)
    }
    func stopKeyboardMonitoring() {
        controlsHideWork?.cancel(); controlsHideWork = nil
        controlsVisibleUntil = 0
        draggingControls = false
        repositioningControls = false
        controlsDragStart = nil
        controlsDragOrigin = nil
        controlsVisibilityObservations.removeAll()
        observedControlsPane = nil
        mouseEventWindow?.acceptsMouseMovedEvents = previouslyAcceptedMouseMoves
        mouseEventWindow = nil
        if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor) }
        keyboardMonitor = nil
    }
}
