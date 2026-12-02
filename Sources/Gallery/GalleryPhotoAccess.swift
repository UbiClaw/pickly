import AppUpdates
import AppKit
import Photos
import SwiftUI

enum GalleryPhotoAccess {
    static var status: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }
    static func canRead(_ status: PHAuthorizationStatus) -> Bool {
        status == .authorized || status == .limited
    }
    static func label(for status: PHAuthorizationStatus) -> String {
        switch status {
        case .authorized: return "전체 사진 접근 허용됨"
        case .limited: return "선택한 사진만 허용됨"
        case .denied: return "사진 접근 꺼짐"
        case .restricted: return "이 Mac에서 사진 접근 제한됨"
        case .notDetermined: return "아직 요청하지 않음"
        @unknown default: return "사진 접근 상태 확인 필요"
        }
    }
}

/// This guide explains the Photos toggle. Photos permission cannot be added by dragging an app.
@MainActor
final class GalleryPhotoAccessGuide {
    static let shared = GalleryPhotoAccessGuide()
    private let guideSize = NSSize(width: 330, height: 300)
    private var panel: NSPanel?
    private var placementTask: Task<Void, Never>?

    func show() {
        if GalleryPhotoAccess.canRead(GalleryPhotoAccess.status) {
            close()
            openSettings()
            return
        }
        if panel == nil {
            let window = NSPanel(contentRect: NSRect(origin: .zero, size: guideSize),
                                 styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            window.title = "Pickly · 사진 접근"
            window.isReleasedWhenClosed = false
            window.isFloatingPanel = true
            window.hidesOnDeactivate = false
            let guide = GalleryPhotoAccessGuideView { [weak self] in self?.close() }
            let hosting = NSHostingView(rootView: guide.productInterfaceScale())
            hosting.sizingOptions = []
            window.contentView = hosting
            panel = window
        }
        guard let panel else { return }
        panel.orderOut(nil)
        let scale = ProductInterfaceSize.current.factor
        panel.setContentSize(NSSize(width: guideSize.width * scale, height: guideSize.height * scale))
        openSettings()
        placementTask?.cancel()
        placementTask = Task { @MainActor [weak self] in
            for attempt in 0..<12 {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled, let self, let panel = self.panel else { return }
                if GalleryPhotoAccess.canRead(GalleryPhotoAccess.status) { close(); return }
                if let settings = SettingsGuidePlacement.settingsWindowFrame() {
                    let frame = SettingsGuidePlacement.frame(size: panel.frame.size, beside: settings,
                                                            screens: NSScreen.screens.map(\.visibleFrame),
                                                            preferBelow: false, gap: 12)
                    panel.setFrameOrigin(frame.origin)
                    panel.makeKeyAndOrderFront(nil)
                    panel.orderFrontRegardless()
                    return
                }
                if attempt == 11 {
                    let frame = NSScreen.main?.visibleFrame ?? panel.frame
                    panel.setFrameOrigin(NSPoint(x: frame.maxX - panel.frame.width - 20, y: frame.maxY - panel.frame.height - 20))
                    panel.makeKeyAndOrderFront(nil)
                    panel.orderFrontRegardless()
                }
            }
        }
    }

    func close() {
        placementTask?.cancel()
        placementTask = nil
        panel?.close()
    }

    private func openSettings() {
        _ = NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!)
    }
}

private struct GalleryPhotoAccessGuideView: View {
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ProductSetupHeader("사진 접근 허용하기", symbol: "photo.badge.checkmark")
            Text("1. 개인정보 보호 및 보안 → 사진을 열어요.\n\n2. Pickly의 사진 접근을 켜주세요.\n\n3. Pickly로 돌아오면 허용 상태를 확인해요.")
                .font(.callout).fixedSize(horizontal: false, vertical: true)
            Text("목록에 Pickly가 없으면 앱에서 ‘사진 접근 허용하고 연결’을 먼저 눌러주세요.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); Button("안내 닫기", action: close) }
        }
        .padding(22).tint(GalleryTheme.accent)
    }
}

struct GalleryAccessSettingsView: View {
    @EnvironmentObject private var store: GalleryStore
    @State private var authorization = GalleryPhotoAccess.status
    @State private var requesting = false

    private var permissionState: ProductSettingsStatus.State {
        if requesting { return .checking }
        switch authorization {
        case .authorized: return .ready
        case .limited: return .limited
        case .restricted: return .unavailable
        case .notDetermined, .denied: return .needsAttention
        @unknown default: return .needsAttention
        }
    }

    var body: some View {
        Group {
            Section("사진 보관함") {
                PermissionGuide("사진 보관함 접근", reason: "Mac 사진 앱의 사진과 영상을 Pickly에서 열 때 사용해요.") {
                    ProductSettingsStatus(requesting ? "사진 접근 확인 중" : "현재 상태 · \(GalleryPhotoAccess.label(for: authorization))",
                                          state: permissionState)
                    if authorization == .restricted {
                        Text("이 Mac의 사용 제한으로 접근이 차단되어 있을 수 있어요.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                } actions: {
                    if authorization == .notDetermined {
                        Button("사진 접근 요청") {
                            requesting = true
                            PHPhotoLibrary.requestAuthorization(for: .readWrite) { _ in
                                Task { @MainActor in refreshAuthorization(); requesting = false }
                            }
                        }.disabled(requesting)
                    }
                    Button("시스템 설정 열기") { GalleryPhotoAccessGuide.shared.show() }
                }
            }
            Section("사진·영상 폴더") {
                Text("원하는 폴더만 직접 선택해 연결하세요. 폴더 사용에는 사진 보관함 권한이 필요하지 않습니다.")
                    .font(.callout)
                Button("연결할 폴더 선택…", action: store.chooseLibrary)
            }
            Section("내 기록") {
                Text("별점·분류·메모는 원본과 별도로 이 Mac의 CSV에 저장합니다. Pickly는 전체 디스크 접근이나 손쉬운 사용 권한을 요청하지 않습니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear(perform: refreshAuthorization)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshAuthorization() }
    }

    private func refreshAuthorization() {
        authorization = GalleryPhotoAccess.status
        if GalleryPhotoAccess.canRead(authorization) { GalleryPhotoAccessGuide.shared.close() }
    }
}
