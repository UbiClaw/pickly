import AppKit
import Photos
import SwiftUI

struct PhotosSetupView: View {
    @EnvironmentObject var store: GalleryStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var authorization = GalleryPhotoAccess.status
    @State private var waitingForAccess = false

    private var permitted: Bool { GalleryPhotoAccess.canRead(authorization) }
    private var denied: Bool { authorization == .denied || authorization == .restricted }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                Image(systemName: "photo.stack").font(.system(size: 32)).foregroundStyle(GalleryTheme.accent)
                VStack(alignment: .leading, spacing: 5) {
                    Text("Apple 사진 보관함 연결").font(.system(size: 21, weight: .semibold))
                    Text("폴더 경로를 찾을 필요 없이 Mac 사진 앱에 연결합니다.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 16) {
                setupStep("1", title: "이 Mac의 사진 앱을 사용해요", detail: "iCloud 사진과 Mac에만 저장한 사진을 함께 불러옵니다. iCloud 사진이 안 보이면 사진 앱 → 설정 → iCloud에서 ‘iCloud 사진’을 켜주세요. 다른 보관함은 설정 → 일반에서 시스템 사진 보관함으로 지정해주세요.")
                Button("사진 앱 열기") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Photos.app")) }.padding(.leading, 34)
                setupStep("2", title: "사진 접근을 한 번 허용해주세요", detail: "아래 연결 버튼을 누르고 macOS 창에서 사진 접근을 허용하세요. 전체 보관함을 보려면 전체 접근을 선택합니다. 허용 범위는 나중에 시스템 설정에서 바꿀 수 있습니다.")
            }.padding(16).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            Label("‘Mac 저장 공간 최적화’를 그대로 사용해도 됩니다.", systemImage: "checkmark.circle").font(.system(size: 12)).foregroundStyle(GalleryTheme.accent)
            Text("필요한 미리보기·영상만 iCloud에서 받습니다. 별점과 분류는 \(AppBrand.name)의 CSV에 저장합니다.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("폴더의 사진만 사용한다면 이 권한 없이 ‘내 폴더 선택’으로 시작할 수 있어요.")
                .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if authorization == .limited {
                Text("현재 선택한 사진에만 접근할 수 있어요. 전체 보관함을 보려면 시스템 설정에서 접근 범위를 바꿔주세요.")
                    .font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Button("사진 접근 설정 열기", action: openPrivacySettings)
            } else if denied {
                Text(authorization == .restricted ? "이 Mac에서 사진 접근이 제한되어 있습니다. 시스템 설정을 확인해주세요." : "사진 접근이 꺼져 있어요. 시스템 설정 → 개인정보 보호 및 보안 → 사진에서 \(AppBrand.name) 접근을 허용해주세요.")
                    .font(.system(size: 12)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else if permitted {
                Label("사진 접근이 이미 허용되어 있습니다.", systemImage: "checkmark.shield").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            HStack {
                Button("나중에") { store.showPhotosSetup = false }.keyboardShortcut(.cancelAction)
                Spacer()
                if denied {
                    Button("사진 접근 설정 열기", action: openPrivacySettings).buttonStyle(.borderedProminent)
                } else {
                    Button(store.connectingPhotos ? "연결 중…" : permitted ? "보관함 연결" : "사진 접근 허용하고 연결") { store.connectPhotos() }
                        .buttonStyle(.borderedProminent).disabled(store.connectingPhotos).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(28).frame(width: 490).tint(GalleryTheme.accent)
        .onAppear { refreshAuthorization() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refreshAuthorization() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refreshAuthorization() }
        .onChange(of: store.connectingPhotos) { _, _ in refreshAuthorization() }
    }
    private func setupStep(_ number: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number).font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24)
                .background(GalleryTheme.accent.opacity(0.12), in: Circle()).foregroundStyle(GalleryTheme.accent)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    private func refreshAuthorization() {
        authorization = GalleryPhotoAccess.status
        guard permitted else { return }
        GalleryPhotoAccessGuide.shared.close()
        guard waitingForAccess, !store.connectingPhotos else { return }
        waitingForAccess = false
        store.connectPhotos()
    }

    private func openPrivacySettings() {
        waitingForAccess = !permitted
        GalleryPhotoAccessGuide.shared.show()
    }
}
