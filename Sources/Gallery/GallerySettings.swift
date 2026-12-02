import AppUpdates
import SwiftUI

struct GallerySettingsView: View {
    private static let settingsWindow = ProductSettingsWindow()

    static func show(for store: GalleryStore) {
        settingsWindow.show(AppBrand.name) {
            GallerySettingsView().environmentObject(store)
        }
    }

    @ObservedObject private var updates = GalleryUpdateController.shared
    @AppStorage(GalleryPreferences.photosPixels) private var photosPixels = GalleryPreferences.defaultPixels
    @AppStorage(GalleryPreferences.folderPixels) private var folderPixels = GalleryPreferences.defaultPixels
    @AppStorage(GalleryPreferences.photosNetwork) private var photosNetwork = true
    @AppStorage(GalleryPreferences.cardSize) private var cardSize = GalleryPreferences.defaultCardSize
    @AppStorage(GalleryPreferences.darkMode) private var darkMode: Bool?
    @AppStorage(GalleryPreferences.videoSkipSecondsKey) private var videoSkipSeconds = GalleryPreferences.defaultVideoSkipSeconds
    @AppStorage(GalleryPreferences.showInspector) private var showInspector = false
    @AppStorage("Gallery.settings.cardDisplay") private var cardDisplay = CardDisplayOptions()
    @AppStorage(GalleryPreferences.videoMutedKey) private var videoMuted = false
    @AppStorage(GalleryPreferences.videoVolumeKey) private var videoVolume = 1.0
    var body: some View {
        ProductSettings(AppBrand.name, slug: "pickly",
                        automatic: Binding(get: { updates.automaticallyChecks }, set: updates.setAutomaticChecks),
                        check: updates.installUpdate,
                        fallback: ProductUpdateFallback(checking: updates.isChecking, status: updates.status,
                                                       latestVersion: updates.availableRelease?.version?.description,
                                                       releaseURL: updates.availableRelease?.trustedURL, lastChecked: updates.lastChecked) {
                            updates.check()
                        }, permissionKeywords: "사진 보관함 개인정보 접근 사진 폴더",
                        restoreGeneral: { darkMode = nil }, panes: [
            ProductSettingsPane("catalog", "사진 목록", symbol: "square.grid.2x2.fill",
                                summary: "사진 목록의 카드 크기와 표시 항목을 설정합니다.",
                                keywords: "카드 크기 파일 이름 확장자 별점 특성 분류 미리보기", restore: {
                    cardSize = GalleryPreferences.defaultCardSize
                    cardDisplay = CardDisplayOptions()
                    showInspector = false
                }) { catalogSettings },
            ProductSettingsPane("playback", "영상 재생", symbol: "play.rectangle.fill",
                                summary: "영상 미리보기의 볼륨과 건너뛰기 시간을 조정합니다.",
                                keywords: "건너뛰기 시간 소리 음소거 볼륨 video", restore: {
                    videoSkipSeconds = GalleryPreferences.defaultVideoSkipSeconds
                    videoVolume = 1
                    videoMuted = false
                }) { playbackSettings },
            ProductSettingsPane("quality", "화질 및 iCloud", symbol: "icloud.fill",
                                summary: "미리보기 해상도와 iCloud 다운로드를 설정합니다.",
                                keywords: "사진 해상도 미리보기 네트워크 다운로드 품질", restore: {
                    photosPixels = GalleryPreferences.defaultPixels
                    folderPixels = GalleryPreferences.defaultPixels
                    photosNetwork = true
                }) { qualitySettings },
        ]) {
            ProductSettingsGroup { ProductAppearancePicker(dark: $darkMode, lightPreview: preview, darkPreview: preview) }
        } permissions: {
            GalleryAccessSettingsView()
        }
        .onAppear { videoSkipSeconds = GalleryPreferences.validVideoSkipSeconds(videoSkipSeconds) }
        .onChange(of: videoSkipSeconds) { _, value in
            videoSkipSeconds = min(GalleryPreferences.videoSkipRange.upperBound, max(GalleryPreferences.videoSkipRange.lowerBound, value))
        }
    }

    // The shared picker renders these adaptive colors in each sample's own appearance.
    private var preview: AppearancePreviewColors {
        AppearancePreviewColors(sidebar: GalleryTheme.panel, canvas: GalleryTheme.canvas,
                                ink: GalleryTheme.ink, rule: GalleryTheme.ink.opacity(0.2),
                                accent: GalleryTheme.accent)
    }

    private var catalogSettings: some View {
        Group {
            ProductSettingsGroup("카드") {
                LabeledContent("카드 크기", value: "\(Int(cardSize))")
                DiscreteSettingsSlider(index: Binding(get: { (cardSize - 160) / 10 }, set: { cardSize = 160 + $0 * 10 }),
                                       steps: 14, title: "카드 크기", selectedValue: "\(Int(cardSize))")
                ForEach(CardDisplayOptions.Field.allCases) { field in
                    ProductSettingsSwitch(field.title, isOn: Binding(get: { cardDisplay[field] }, set: { cardDisplay[field] = $0 }))
                }
            }
            ProductSettingsGroup("사이드바") {
                ProductSettingsSwitch("분류 편집 패널 보이기", isOn: $showInspector)
            }
        }
    }

    private var playbackSettings: some View {
        ProductSettingsGroup {
            LabeledContent("건너뛰기 시간") { VideoSkipSecondsControl(seconds: $videoSkipSeconds) }
            ProductSettingsSwitch("다음 영상 미리보기 음소거", isOn: $videoMuted)
            Slider(value: $videoVolume, in: 0...1) { Text("다음 영상 미리보기 음량") }
        }
    }

    private var qualitySettings: some View {
        Group {
            ProductSettingsGroup("목록 미리보기 화질") {
                ResolutionSlider(title: "사진 보관함", pixels: $photosPixels)
                ResolutionSlider(title: "일반 폴더", pixels: $folderPixels)
            }
            ProductSettingsGroup("iCloud") {
                ProductSettingsSwitch("목록 미리보기 추가 다운로드 허용", isOn: $photosNetwork)
                Text("끄면 목록에서 이 Mac에 저장된 미리보기를 사용합니다. 선택한 사진의 큰 미리보기는 필요할 때 다운로드합니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct VideoSkipSecondsControl: View {
    @Binding var seconds: Int
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var inputFocused: Bool

    private var enteredSeconds: Int {
        guard editing, let value = Int(draft.trimmingCharacters(in: .whitespacesAndNewlines)) else { return seconds }
        return min(GalleryPreferences.videoSkipRange.upperBound, max(GalleryPreferences.videoSkipRange.lowerBound, value))
    }

    private func finishEditing() {
        guard editing else { return }
        seconds = enteredSeconds
        editing = false
        inputFocused = false
    }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if editing {
                    TextField("", text: $draft)
                        .labelsHidden()
                        .focused($inputFocused)
                        .onAppear { inputFocused = true }
                        .onSubmit { finishEditing() }
                        .onExitCommand { editing = false; inputFocused = false }
                } else {
                    Button {
                        draft = String(seconds)
                        editing = true
                    } label: {
                        Text(String(seconds)).monospacedDigit()
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).focusable(false)
                    .help("클릭하여 초수 입력")
                }
            }
            .multilineTextAlignment(.trailing).frame(width: 62)
            .accessibilityLabel("영상 건너뛰기 시간 (초)")
            Text("초").foregroundStyle(.secondary)
            Stepper("건너뛰기 시간", value: Binding(get: { enteredSeconds }, set: { value in
                editing = false
                inputFocused = false
                seconds = value
            }), in: GalleryPreferences.videoSkipRange)
                .labelsHidden().fixedSize()
        }
        .onChange(of: inputFocused) { _, focused in
            if !focused { finishEditing() }
        }
        .onDisappear { finishEditing() }
    }
}

private struct ResolutionSlider: View {
    let title: String
    @Binding var pixels: Int
    private var index: Binding<Double> {
        Binding(get: {
            Double(GalleryPreferences.resolutions.firstIndex(of: GalleryPreferences.pixels(pixels))!)
        }, set: {
            let position = min(GalleryPreferences.resolutions.count - 1, max(0, Int($0.rounded())))
            pixels = GalleryPreferences.resolutions[position]
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                Spacer()
                Text("\(GalleryPreferences.pixels(pixels))px").monospacedDigit().foregroundStyle(.secondary)
            }
            DiscreteSettingsSlider(index: index, steps: GalleryPreferences.resolutions.count,
                                   labels: GalleryPreferences.resolutions.map(String.init), title: "\(title) 미리보기 해상도",
                                   selectedValue: "\(GalleryPreferences.pixels(pixels))픽셀")
        }.padding(.vertical, 4)
    }
}

private struct DiscreteSettingsSlider: View {
    @Binding var index: Double
    let steps: Int
    var labels: [String]? = nil
    let title: String
    let selectedValue: String
    @FocusState private var focused: Bool
    @AppStorage(GalleryPreferences.showInspector) private var showInspector = false
    @AppStorage("Gallery.settings.cardDisplay") private var cardDisplay = CardDisplayOptions()
    @AppStorage(GalleryPreferences.videoMutedKey) private var videoMuted = false
    @AppStorage(GalleryPreferences.videoVolumeKey) private var videoVolume = 1.0
    private let accent = Color.accentColor

    private func select(_ value: Double) {
        index = min(Double(steps - 1), max(0, value.rounded()))
    }

    var body: some View {
        GeometryReader { geometry in
            let inset: CGFloat = 16
            let span = max(1, geometry.size.width - inset * 2)
            let current = min(Double(steps - 1), max(0, index))
            let selectedX = inset + span * current / Double(steps - 1)
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color.primary.opacity(0.15))
                    .frame(width: span, height: 4).position(x: geometry.size.width / 2, y: 14)
                Capsule().fill(accent.opacity(0.6))
                    .frame(width: max(0, selectedX - inset), height: 4)
                    .position(x: (inset + selectedX) / 2, y: 14)
                ForEach(0..<steps, id: \.self) { position in
                    let x = inset + span * Double(position) / Double(steps - 1)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Double(position) <= current ? accent : Color.secondary.opacity(0.5))
                        .frame(width: 2, height: 8).position(x: x, y: 14)
                    if let labels {
                        Text(labels[position]).font(.system(size: 10)).monospacedDigit()
                            .foregroundStyle(Int(current.rounded()) == position ? Color.primary : Color.secondary)
                            .fixedSize().position(x: x, y: 40)
                    }
                }
                RoundedRectangle(cornerRadius: 4)
                    .fill(focused ? accent : Color.primary.opacity(0.8))
                    .frame(width: 9, height: 20).position(x: selectedX, y: 14)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                focused = true
                select(Double((event.location.x - inset) / span) * Double(steps - 1))
            })
        }
        .frame(maxWidth: .infinity).frame(height: labels == nil ? 28 : 52)
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(.leftArrow) { select(index - 1); return .handled }
        .onKeyPress(.rightArrow) { select(index + 1); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title).accessibilityValue(selectedValue)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: select(index + 1)
            case .decrement: select(index - 1)
            @unknown default: break
            }
        }
    }
}
