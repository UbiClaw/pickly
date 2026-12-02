import AppKit
import SwiftUI
#if canImport(Sparkle)
import Sparkle
import AppUpdates
#endif

@MainActor
final class GalleryUpdateController: NSObject, ObservableObject {
    static let shared = GalleryUpdateController()
    static let automaticKey = "Gallery.updates.automaticChecks"
    private static let lastAttemptKey = "Gallery.updates.lastAttempt"
    private static let lastSuccessKey = "Gallery.updates.lastSuccess"
    private static let notifiedVersionKey = "Gallery.updates.notifiedVersion"
    @Published private(set) var automaticallyChecks: Bool
    @Published private(set) var isChecking = false
    @Published private(set) var availableRelease: GalleryRelease?
    @Published private(set) var status = "새 버전이 있는지 확인해 보세요."
    @Published private(set) var lastChecked: Date?
    private var updateWindow: NSWindow?
    #if canImport(Sparkle)
    private var sparkle: SPUStandardUpdaterController?
    private var sparkleChecksObservation: NSKeyValueObservation?
    #endif
    private let defaults: UserDefaults
    private let fetchReleases: () async throws -> [GalleryRelease]

    init(defaults: UserDefaults = .standard, fetchReleases: @escaping () async throws -> [GalleryRelease] = GalleryReleaseService.fetch) {
        self.defaults = defaults
        self.fetchReleases = fetchReleases
        automaticallyChecks = defaults.object(forKey: "SUEnableAutomaticChecks") as? Bool ?? defaults.object(forKey: Self.automaticKey) as? Bool ?? true
        lastChecked = defaults.object(forKey: Self.lastSuccessKey) as? Date
        super.init()
        #if canImport(Sparkle)
        if Bundle.main.bundleURL.pathExtension == "app",
           !CommandLine.arguments.contains("--library"),
           Bundle.main.object(forInfoDictionaryKey: "PicklyDistributionBuild") as? Bool == true,
           Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String != nil {
            let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
            controller.updater.automaticallyChecksForUpdates = automaticallyChecks
            sparkle = controller
            sparkleChecksObservation = controller.updater.observe(\.automaticallyChecksForUpdates, options: [.new]) { [weak self] updater, _ in
                let enabled = updater.automaticallyChecksForUpdates
                Task { @MainActor [weak self] in
                    self?.automaticallyChecks = enabled
                    self?.defaults.set(enabled, forKey: Self.automaticKey)
                }
            }
            do { try UpdatePolicy.start(controller.updater) }
            catch { status = "업데이트를 시작하지 못했습니다. 잠시 후 다시 확인해 주세요." }
        }
        #endif
    }

    func setAutomaticChecks(_ enabled: Bool) {
        automaticallyChecks = enabled
        defaults.set(enabled, forKey: Self.automaticKey)
        #if canImport(Sparkle)
        sparkle?.updater.automaticallyChecksForUpdates = enabled
        #endif
        if enabled { checkAutomaticallyIfNeeded() }
    }

    func checkAutomaticallyIfNeeded() {
        #if canImport(Sparkle)
        if sparkle != nil { return }
        #endif
        // Command-line runs and test libraries never perform background network work.
        guard Bundle.main.bundleURL.pathExtension == "app",
              !CommandLine.arguments.contains("--library"), automaticallyChecks, !isChecking else { return }
        if let last = defaults.object(forKey: Self.lastAttemptKey) as? Date,
           Date().timeIntervalSince(last) >= 0, Date().timeIntervalSince(last) < 86_400 { return }
        check(manual: false)
    }

    func showAndCheck() {
        #if canImport(Sparkle)
        if let sparkle { sparkle.checkForUpdates(nil); return }
        #endif
        showWindow(activate: true)
        check(manual: true)
    }

    func check(manual: Bool = true) {
        guard !isChecking else { return }
        guard let current = GalleryVersion(AppBrand.version) else {
            status = "현재 버전을 확인할 수 없습니다. 릴리스 페이지를 확인해 주세요."
            return
        }
        isChecking = true
        status = "새 버전을 확인하고 있습니다…"
        availableRelease = nil
        defaults.set(Date(), forKey: Self.lastAttemptKey)
        Task {
            defer { isChecking = false }
            do {
                let releases = try await fetchReleases()
                let checked = Date()
                lastChecked = checked
                defaults.set(checked, forKey: Self.lastSuccessKey)
                guard let release = GalleryRelease.newest(in: releases, current: current), let version = release.version else {
                    status = "다운로드 가능한 배포 버전을 찾지 못했습니다. 릴리스 페이지를 확인해 주세요."
                    return
                }
                if version > current {
                    availableRelease = release
                    status = "v\(version.description) 업데이트가 있습니다."
                    if !manual, automaticallyChecks,
                       defaults.string(forKey: Self.notifiedVersionKey) != release.tag_name {
                        defaults.set(release.tag_name, forKey: Self.notifiedVersionKey)
                        showWindow(activate: false)
                    }
                } else {
                    status = "최신 버전을 사용하고 있습니다."
                }
            } catch {
                status = "업데이트를 확인하지 못했습니다. 인터넷 연결을 확인하거나 잠시 후 다시 시도해 주세요."
            }
        }
    }

    func installUpdate() {
        #if canImport(Sparkle)
        if let sparkle { sparkle.checkForUpdates(nil); return }
        #endif
        openRelease()
    }

    func openRelease() {
        NSWorkspace.shared.open(availableRelease?.trustedURL ?? GalleryReleaseService.releasesURL)
    }

    private func showWindow(activate: Bool) {
        let baseSize = NSSize(width: 480, height: 410)
        if updateWindow == nil {
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: baseSize),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.title = "Pickly 업데이트"
            window.isReleasedWhenClosed = false
            let content = GalleryUpdateView(updates: self)
#if canImport(Sparkle)
            let hosting = NSHostingView(rootView: content.productInterfaceScale())
#else
            let hosting = NSHostingView(rootView: content)
#endif
            hosting.sizingOptions = []
            window.contentView = hosting
            window.center()
            updateWindow = window
        }
#if canImport(Sparkle)
        let scale = ProductInterfaceSize.current.factor
        updateWindow?.setContentSize(NSSize(width: baseSize.width * scale, height: baseSize.height * scale))
#endif
        if activate {
            updateWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            updateWindow?.orderFront(nil)
        }
    }
}

struct GalleryUpdateView: View {
    @ObservedObject var updates: GalleryUpdateController
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 24, weight: .medium)).foregroundStyle(GalleryTheme.accent)
                    .frame(width: 48, height: 48)
                    .background(GalleryTheme.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 5) {
                    Text("Pickly 업데이트").font(.system(size: 21, weight: .semibold))
                    Text("현재 버전 v\(AppBrand.version)").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top, spacing: 10) {
                if updates.isChecking { ProgressView().controlSize(.small) }
                Text(updates.status).font(.callout).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("update-status")
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle("새 버전 자동 알림", isOn: Binding(get: { updates.automaticallyChecks }, set: updates.setAutomaticChecks))
                    .toggleStyle(.checkbox).accessibilityIdentifier("automatic-updates")
                Text("앱을 사용할 때 하루 한 번 확인하고, 새 버전이 있으면 알려드려요. 업데이트 창에서 다운로드와 설치를 선택할 수 있어요.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let date = updates.lastChecked {
                    Text("마지막 확인: \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("사진·영상과 별점·분류 기록은 업데이트 후에도 그대로 유지됩니다.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("릴리스 보기", action: updates.openRelease)
                Spacer()
                if updates.availableRelease != nil {
                    Button("다운로드 및 설치", action: updates.installUpdate)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(updates.isChecking ? "확인 중…" : "지금 확인") { updates.check() }
                        .buttonStyle(.borderedProminent).disabled(updates.isChecking)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(28).tint(GalleryTheme.accent)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
