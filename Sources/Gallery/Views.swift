import AppUpdates
import SwiftUI
import AVKit
import Photos
import UniformTypeIdentifiers

private let canvas = GalleryTheme.canvas
private let panel = GalleryTheme.panel
private let mint = GalleryTheme.accent

struct GalleryView: View {
    private static let sidebarWidth: CGFloat = 210
    private static let inspectorWidth: CGFloat = 296
    private static let browserMinimumWidth: CGFloat = 420
    private static let minimumWorkspaceWidth = sidebarWidth + browserMinimumWidth + inspectorWidth + 2

    @EnvironmentObject var store: GalleryStore
    @State private var categorySheet = false
    @State private var editingCategory: Category?
    @State private var propertyManager = false
    @State private var preview: MediaItem?
    @State private var previewColumns = 1
    @AppStorage(GalleryPreferences.cardSize) private var cardSize = GalleryPreferences.defaultCardSize
    @AppStorage(GalleryPreferences.showInspector) private var showInspector = false
    @AppStorage(ProductInterfaceSize.preferenceKey) private var interfaceSize = ProductInterfaceSize.standard
    @AppStorage("Gallery.settings.cardDisplay") private var cardDisplay = CardDisplayOptions()
    @State private var sourceMenu = false
    @State private var durationSheet = false
    @State private var utilityPanel: GalleryUtilityPanel?

    var body: some View {
        lifecycleContent
            .productInterfaceScale()
            .productMinimumWindowSize(width: max(1040, Self.minimumWorkspaceWidth * interfaceSize.factor), height: 650)
            .focusedSceneValue(\.galleryMetadataEditing, metadataEditingActions)
            .onChange(of: store.query.search) { _, _ in pruneSelection() }
            .onChange(of: store.query.kind) { _, _ in pruneSelection() }
            .onChange(of: store.query.videoDuration) { _, _ in pruneSelection() }
            .onChange(of: store.query.folderPath) { _, _ in pruneSelection() }
            .onChange(of: store.query.minimumRating) { _, _ in pruneSelection() }
            .onChange(of: store.query.facets) { _, _ in pruneSelection() }
            .onChange(of: store.query.emptyFacets) { _, _ in pruneSelection() }
            .onChange(of: store.query.unratedOnly) { _, _ in pruneSelection() }
            .onChange(of: store.query.unclassifiedOnly) { _, _ in pruneSelection() }
    }

    private var metadataEditingActions: MetadataEditingActions? {
        guard preview == nil, !propertyManager, !categorySheet, !durationSheet, utilityPanel == nil,
              !store.showPhotosSetup, store.deletionRequest == nil, store.error == nil else { return nil }
        return MetadataEditingActions(canUndo: store.canUndoMetadata, canRedo: store.canRedoMetadata,
                                      undoTitle: store.undoMetadataTitle, redoTitle: store.redoMetadataTitle,
                                      undo: store.undoMetadata, redo: store.redoMetadata)
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar.frame(width: Self.sidebarWidth)
                Divider()
                browser
                    .background(canvas)
                    .frame(minWidth: Self.browserMinimumWidth, maxWidth: .infinity, maxHeight: .infinity)
                if showInspector {
                    Divider()
                    InspectorView(showProperties: { propertyManager = true }).frame(width: Self.inspectorWidth)
                }
            }
            Divider()
            footer
        }
        .background(canvas)
        .tint(mint)

        .allowsHitTesting(!propertyManager && preview == nil)
        .disabled(propertyManager || preview != nil)
    }

    @ViewBuilder private var modalOverlays: some View {
        if propertyManager {
            ZStack {
                Color.black.opacity(0.4).ignoresSafeArea().contentShape(Rectangle())
                    .onTapGesture { propertyManager = false }
                PropertyManagerSheet(onClose: { propertyManager = false }).environmentObject(store)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .shadow(color: .black.opacity(0.4), radius: 24, y: 8)
            }
        }
        if let item = preview {
            ZStack {
                Color.black.opacity(0.5).ignoresSafeArea().contentShape(Rectangle())
                    .onTapGesture { preview = nil }
                ResizableMediaPreview(onMove: movePreview, onRate: { rating in store.setRating(rating, itemID: item.id) }) {
                    PreviewView(item: store.library.items.first(where: { $0.id == item.id }) ?? item,
                                url: store.url(for: item), onClose: { preview = nil })
                        .id(item.id)
                }
            }
        }
    }

    private var presentedContent: some View {
        mainContent
        .overlay { modalOverlays }
        .sheet(isPresented: $categorySheet) {
            CategorySheet(category: editingCategory).environmentObject(store).productInterfaceScale()
        }
        .sheet(isPresented: $durationSheet) {
            VideoDurationSheet(current: store.query.videoDuration) { store.selectVideoDuration($0) }
                .productInterfaceScale()
        }
        .sheet(isPresented: $store.showPhotosSetup) {
            PhotosSetupView().environmentObject(store).productInterfaceScale()
        }
        .sheet(item: $utilityPanel) { panel in
            Group {
                switch panel {
                case .deleted:
                    DeletedRecordsView(records: store.deletedRecords, categories: store.deletedProperties,
                                       isPhotos: store.source == .photos, onClose: { utilityPanel = nil })
                case .shortcuts:
                    ShortcutHelpView(onClose: { utilityPanel = nil })
                }
            }
            .productInterfaceScale()
        }
        .alert(store.deletionRequest?.title ?? "선택한 항목을 삭제하시겠습니까?", isPresented: Binding(get: { store.deletionRequest != nil }, set: { if !$0 { store.deletionRequest = nil } }), presenting: store.deletionRequest) { request in
            Button("취소", role: .cancel) { store.deletionRequest = nil }
            Button(request.source == .photos ? "삭제" : "휴지통으로 이동", role: .destructive) { store.confirmDeletion(request) }
        } message: { request in Text(request.message) }
        .alert("확인이 필요합니다", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("확인", role: .cancel) { store.error = nil }
        } message: { Text(store.error ?? "") }
    }

    private var lifecycleContent: some View {
        presentedContent
        .onPreferenceChange(GridColumnsKey.self) { previewColumns = $0 }
        .onReceive(NotificationCenter.default.publisher(for: .galleryPreview)) { _ in
            guard preview == nil, !propertyManager, !categorySheet, !durationSheet, utilityPanel == nil,
                  !store.showPhotosSetup, !store.locked, !store.deleting, store.deletionRequest == nil else { return }
            preview = store.selectedItems.first
        }
        .onReceive(NotificationCenter.default.publisher(for: .galleryShortcuts)) { _ in
            guard !categorySheet, !durationSheet, !store.showPhotosSetup, store.deletionRequest == nil else { return }
            utilityPanel = .shortcuts
        }
        .onChange(of: store.root) { _, _ in preview = nil; utilityPanel = nil }
        .onChange(of: store.source) { _, _ in preview = nil; utilityPanel = nil }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.restorePreviouslyConnectedPhotos()
            store.cleanupArchivedMetadata()
        }
    }

    private func pruneSelection() { store.selection.formIntersection(Set(store.visibleItems.map(\.id))) }

    private func movePreview(_ direction: GridNavigationDirection) {
        guard let current = preview, !store.deleting, !store.locked, store.deletionRequest == nil,
              let destination = store.gridDestination(from: current.id, direction: direction, columns: previewColumns),
              destination != current.id,
              let next = store.visibleItems.first(where: { $0.id == destination }) else { return }
        store.select(destination, modifiers: [])
        preview = next
    }


    private var header: some View {
        HStack(spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "camera.aperture")
                    .font(.system(size: 25, weight: .semibold))
                    .foregroundStyle(mint)
                Text(AppBrand.name)
                    .font(.system(size: 27, weight: .semibold, design: .serif))
            }
            .fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("파일명, 사람, 분류, 메모 검색", text: $store.query.search).textFieldStyle(.plain)
                if !store.query.search.isEmpty { Button { store.query.search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary) }
            }
            .padding(10).background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 8))
            .frame(maxWidth: 440)
            Spacer(minLength: 0)
            headerActions
        }
        .padding(.horizontal, 22).padding(.top, 28).padding(.bottom, 13)
        .background(panel)
    }

    private var headerActions: some View {
        HStack(spacing: 12) {
            Button(action: store.undoMetadata) {
                headerActionLabel { Image(systemName: "arrow.uturn.backward") }
            }
            .disabled(!store.canUndoMetadata)
            .help("\(store.undoMetadataTitle) · ⌘Z")
            .accessibilityLabel(store.undoMetadataTitle)
            Button(action: store.redoMetadata) {
                headerActionLabel { Image(systemName: "arrow.uturn.forward") }
            }
            .disabled(!store.canRedoMetadata)
            .help("\(store.redoMetadataTitle) · ⇧⌘Z")
            .accessibilityLabel(store.redoMetadataTitle)
            Button(action: store.rescan) {
                headerActionLabel { Image(systemName: "arrow.clockwise") }
            }
            .help("파일 목록 새로고침 · ⌘R")
            .accessibilityLabel("파일 목록 새로고침")
            .disabled(!store.hasLibrary)
            Button { showInspector.toggle() } label: {
                headerActionLabel { Label("분류 편집", systemImage: "sidebar.right") }
            }
            .foregroundStyle(showInspector ? mint : .secondary)
            .help(showInspector ? "분류 편집 패널 닫기" : "분류 편집 패널 열기")
            .accessibilityValue(showInspector ? "열림" : "닫힘")
            ProductSettingsButton(AppBrand.name) { GallerySettingsView.show(for: store) }
            Menu {
                Button("Apple 사진 보관함", action: store.choosePhotosSource)
                Button("사진·영상 폴더 연결…", action: store.chooseLibrary)
                Button(store.source == .photos ? "분류 CSV 폴더 열기" : "원본 폴더 열기") {
                    if store.source == .photos { store.showMetadataFolder() }
                    else { store.showFiles() }
                }.disabled(!store.hasLibrary)
                Divider()
                Button { utilityPanel = .deleted } label: { Label("최근 삭제 기록…", systemImage: "clock.arrow.circlepath") }
                    .disabled(!store.hasLibrary)
                Button("전체 분류를 CSV로 내보내기…", action: store.exportCSV).disabled(!store.hasLibrary)
                Button("분류 정보 폴더 보기", action: store.showMetadataFolder).disabled(!store.hasLibrary)
                Button("이 폴더의 속성 편집…") { propertyManager = true }.disabled(!store.hasLibrary)
            } label: {
                headerActionLabel { Image(systemName: "ellipsis.circle") }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .accessibilityLabel("라이브러리 메뉴")
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
    }

    private func headerActionLabel<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(minWidth: 32, minHeight: 32)
            .contentShape(Rectangle())
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 5) {
                        sectionTitle("라이브러리")
                        navRow("전체 미디어", icon: "square.grid.2x2", count: store.activeCount, selected: !store.query.isNarrowed) {
                            clearSearchAndFilters()
                        }
                        navRow("사진", icon: "photo", count: store.photoCount, selected: store.query.kind == .photo) {
                            store.selectMediaKind(.photo); store.query.unratedOnly = false; store.query.unclassifiedOnly = false
                        }
                        navRow("영상", icon: "play.rectangle", count: store.videoCount, selected: store.query.kind == .video && store.query.videoDuration == nil) {
                            store.selectMediaKind(.video); store.query.unratedOnly = false; store.query.unclassifiedOnly = false
                        }
                        if store.query.kind == .video { videoDurationSidebar }
                        if store.library.ratingProperty != nil {
                            navRow("아직 별점 없음", icon: "star", count: store.unratedCount, selected: store.query.unratedOnly) {
                                store.selectMediaKind(nil); store.query.unratedOnly = true; store.query.unclassifiedOnly = false; store.query.minimumRating = 0
                            }
                        }
                        navRow("아직 분류 없음", icon: "tag", count: store.unclassifiedCount, selected: store.query.unclassifiedOnly) {
                            store.selectMediaKind(nil); store.query.unclassifiedOnly = true; store.query.unratedOnly = false
                        }
                    }
                    ForEach(store.filterProperties) { category in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                sectionTitle(category.name)
                                Spacer()
                                if store.canEditProperty(category) { Button {
                                    editingCategory = category; categorySheet = true
                                } label: { Image(systemName: "pencil").font(.system(size: 10)) }.buttonStyle(.plain).foregroundStyle(.secondary).help("분류 이름 변경") }
                            }
                            let labels = store.labels(for: category)
                            if labels.isEmpty {
                                Text("파일을 선택해 직접 지정하세요")
                                    .font(.system(size: 11)).foregroundStyle(.tertiary).padding(.horizontal, 10).padding(.vertical, 4)
                            }
                            ForEach(labels, id: \.0) { label, count in
                                navRow(label, icon: category.symbol, count: count, selected: store.query.facets[category.id.uuidString] == label) {
                                    store.query.emptyFacets.remove(category.id.uuidString)
                                    if store.query.facets[category.id.uuidString] == label { store.query.facets.removeValue(forKey: category.id.uuidString) }
                                    else { store.query.facets[category.id.uuidString] = label }
                                }
                            }
                        }
                    }
                    Button {
                        editingCategory = nil; categorySheet = true
                    } label: { Label("속성 추가", systemImage: "plus.circle").font(.system(size: 12, weight: .medium)) }
                    .buttonStyle(.plain).foregroundStyle(mint).padding(.horizontal, 10).disabled(!store.hasLibrary)
                    Button { propertyManager = true } label: { Label("속성 편집", systemImage: "slider.horizontal.3").font(.system(size: 12)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal, 10).disabled(!store.hasLibrary)
                }
                .padding(.horizontal, 12).padding(.vertical, 22)
            }
            Divider()
            Button { sourceMenu.toggle() } label: {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "folder.badge.plus").foregroundStyle(mint)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("폴더 선택하기…").font(.system(size: 11, weight: .medium)).lineLimit(1)
                        Text(store.source == .none ? "보관함을 선택하세요" : store.source == .photos ? "현재: Apple 사진 보관함" : "현재: \(store.root.lastPathComponent)").font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up").font(.system(size: 10)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading).padding(18).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Apple 사진 보관함 또는 내 폴더 선택")
                .popover(isPresented: $sourceMenu, attachmentAnchor: .point(UnitPoint(x: 0.8, y: 0)), arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        sourceOption("Apple 사진 보관함", detail: "Mac 사진 앱에 바로 연결", icon: "photo.stack", selected: store.source == .photos) {
                            sourceMenu = false
                            Task { @MainActor in store.choosePhotosSource() }
                        }
                        Divider().padding(.horizontal, 10)
                        Text("최근 기록").font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary).padding(.horizontal, 10).padding(.top, 6)
                        if store.recentFolders.folders.isEmpty {
                            Text("최근에 연결한 폴더가 없습니다")
                                .font(.system(size: 11)).foregroundStyle(.tertiary).padding(10)
                        } else {
                            ScrollView {
                                VStack(spacing: 2) {
                                    ForEach(store.recentFolders.folders, id: \.path) { folder in
                                        recentFolderOption(folder)
                                    }
                                }
                            }.frame(height: min(CGFloat(store.recentFolders.paths.count) * 58, 290))
                        }
                        Divider().padding(.horizontal, 10)
                        sourceOption("내 폴더 선택…", detail: "선택한 폴더에 CSV로 분류 저장", icon: "folder.badge.plus", selected: false) {
                            sourceMenu = false
                            Task { @MainActor in store.chooseLibrary() }
                        }
                    }.padding(8).frame(width: 340)
                    .productInterfaceScale()
                }
        }.background(panel)
    }

    private func sourceOption(_ title: String, detail: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 18)).foregroundStyle(mint).frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").font(.system(size: 11)).foregroundStyle(mint) }
            }.padding(10).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(store.connectingPhotos || store.deleting)
    }

    private func recentFolderOption(_ folder: URL) -> some View {
        HStack(spacing: 2) {
            Button {
                sourceMenu = false
                Task { @MainActor in store.openLibrary(folder) }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "folder").font(.system(size: 18)).foregroundStyle(mint).frame(width: 24)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(folder.lastPathComponent).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Text(folder.path).font(.system(size: 10)).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    if store.source == .folder && store.root.standardizedFileURL == folder.standardizedFileURL {
                        Image(systemName: "checkmark").font(.system(size: 11)).foregroundStyle(mint)
                    }
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(store.connectingPhotos || store.deleting).help(folder.path)
            Button { store.removeRecentFolder(folder) } label: {
                Image(systemName: "xmark").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary).frame(width: 28, height: 32).contentShape(Rectangle())
            }.buttonStyle(.plain).help("최근 기록에서 제거 · 폴더와 CSV는 유지")
                .accessibilityLabel("\(folder.lastPathComponent) 최근 기록에서 제거")
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 4)
    }

    private var videoDurationSidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(VideoDurationPreset.allCases) { preset in
                navRow(preset.title, icon: "clock", count: store.videoCount(for: preset), selected: store.query.videoDuration == preset.range) {
                    store.selectVideoDuration(preset.range)
                }
            }
            Button { durationSheet = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "slider.horizontal.3").frame(width: 16)
                    Text(customDurationTitle).lineLimit(1)
                    Spacer(minLength: 0)
                }.font(.system(size: 11)).padding(.horizontal, 10).padding(.vertical, 9)
                    .foregroundStyle(customDurationSelected ? mint : .secondary)
                    .background(customDurationSelected ? mint.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help(customDurationTitle)
        }.padding(.leading, 18)
    }

    private var customDurationSelected: Bool {
        store.query.videoDuration != nil && store.query.videoDuration?.preset == nil
    }
    private var customDurationTitle: String {
        customDurationSelected ? "직접 지정: \(store.query.videoDuration!.title)" : "직접 지정…"
    }

    private func navRow(_ text: String, icon: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                GalleryIcons.view(icon).frame(width: 16)
                Text(text).lineLimit(1)
                Spacer(minLength: 3)
                Text(String(count)).font(.system(size: 11, design: .monospaced)).foregroundStyle(selected ? GalleryTheme.onAccent : .secondary)
            }
            .font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 9)
            .foregroundStyle(selected ? GalleryTheme.onAccent : Color.primary.opacity(0.88))
            .background(selected ? mint : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var browser: some View {
        if store.source == .none && !store.needsPhotosSetup && !store.locked && !store.scanning {
            welcome
        } else {
            libraryBrowser
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "photo.stack")
                .font(.system(size: 42, weight: .light)).foregroundStyle(GalleryTheme.accent)
                .padding(.bottom, 22)
            Text("어디에서 사진을 불러올까요?")
                .font(.system(size: 29, weight: .semibold))
            Text("사진을 원래 위치에 두고 둘러보거나 분류할 수 있어요.")
                .font(.system(size: 14)).foregroundStyle(.secondary).padding(.top, 9)
            VStack(spacing: 0) {
                welcomeSource("Apple 사진 보관함", detail: "연결할 때 사진 접근 권한을 요청해요.", icon: "photo.on.rectangle", action: store.choosePhotosSource)
                Divider()
                welcomeSource("내 폴더 선택", detail: "선택한 폴더와 하위 폴더의 사진·영상을 열어요.", icon: "folder", action: store.chooseLibrary)
            }
            .padding(.horizontal, 18)
            .background(GalleryTheme.mount.opacity(0.9), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(GalleryTheme.ink.opacity(0.16)))
            .padding(.top, 26)
        }
        .frame(maxWidth: 430)
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func welcomeSource(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 20)).frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "arrow.up.right").font(.callout)
            }
            .padding(.vertical, 18).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var libraryBrowser: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    libraryBrowserHeading
                    Spacer(minLength: 0)
                    libraryBrowserActions
                }
                VStack(alignment: .leading, spacing: 12) {
                    libraryBrowserHeading
                    libraryBrowserActions.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }.padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)
            if store.query.isNarrowed {
                filterSummary.padding(.horizontal, 24).padding(.bottom, 12)
            }
            HStack(spacing: 12) {
                filterBar.frame(maxWidth: .infinity, alignment: .leading)
                CardDisplayPicker(options: $cardDisplay, properties: store.filterProperties,
                                  hasRating: store.library.ratingProperty != nil)
                    .fixedSize()
            }
            .padding(.horizontal, 24).padding(.bottom, 14)
            if store.locked {
                emptyState(icon: "exclamationmark.folder", title: "라이브러리를 열 수 없습니다", detail: "분류 정보나 폴더 접근 권한을 확인한 뒤 다시 열어주세요.") {
                    Button("다른 라이브러리 열기…", action: store.chooseLibrary)
                }
            } else if store.activeCount == 0 && store.scanning {
                emptyState(icon: "arrow.triangle.2.circlepath", title: "미디어 목록을 불러오는 중", detail: store.source == .photos ? "사진 보관함에 연결하고 있습니다." : "폴더의 사진·영상을 확인하고 있습니다.") { ProgressView() }
            } else if store.needsPhotosSetup {
                emptyState(icon: "photo.stack", title: "사진 보관함 연결을 확인해 주세요", detail: "사진 접근을 허용하면 기존 보관함과 분류를 다시 불러옵니다.") {
                    Button("연결 설정", action: store.choosePhotosSource).buttonStyle(.borderedProminent)
                }
            } else if store.activeCount == 0 && store.source == .photos {
                emptyState(icon: "photo.stack", title: "접근 가능한 사진이 없습니다", detail: "사진 접근 권한과 보관함을 확인해주세요.") { Button("연결 설정") { store.showPhotosSetup = true } }
            } else if store.activeCount == 0 {
                emptyState(icon: "folder", title: "이 폴더에는 사진·영상이 없습니다", detail: "하위폴더까지 확인했습니다.\n미디어를 넣거나 다른 폴더를 선택하세요.") {
                    Button(action: store.showFiles) { Label("선택한 폴더 열기", systemImage: "folder") }.buttonStyle(.bordered)
                    Button(action: store.chooseLibrary) { Label("다른 폴더 선택…", systemImage: "folder.badge.plus") }.buttonStyle(.borderedProminent)
                }
            } else if store.visibleItems.isEmpty {
                emptyState(icon: "line.3.horizontal.decrease.circle", title: "조건에 맞는 파일이 없습니다", detail: "검색어나 필터를 바꿔보세요.") {
                    Button("필터 초기화", action: clearSearchAndFilters)
                }
            } else {
                MediaGridView(preview: $preview, cardSize: cardSize, display: cardDisplay,
                              displayedProperties: cardDisplay[.properties] ? store.filterProperties.filter { cardDisplay[property: $0.id] } : [],
                              enabled: !store.deleting && !store.locked && store.deletionRequest == nil && preview == nil && utilityPanel == nil && !durationSheet && !categorySheet && !propertyManager && !store.showPhotosSetup)
            }
        }
    }

    private var libraryBrowserHeading: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(browserTitle).font(.system(size: 28, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                if !store.query.isNarrowed { resultCount }
            }
            LibraryScopeLabel().environmentObject(store)
        }
    }

    private var libraryBrowserActions: some View {
        HStack(spacing: 8) {
            Button("전체 선택", systemImage: "checkmark.circle", action: store.selectAllVisible)
                .buttonStyle(.bordered)
                .fixedSize()
                .disabled(store.visibleItems.isEmpty || store.locked || store.deleting || store.deletionRequest != nil)
                .help("현재 검색·필터에 맞는 \(store.visibleItems.count)개 모두 선택 · ⌘A")
            if store.deleting {
                Label { Text("삭제 중…") } icon: { ProgressView().controlSize(.small) }
                    .foregroundStyle(.secondary)
                    .fixedSize()
            } else if !store.selectedItems.isEmpty {
                Button("\(store.selectedItems.count)개 삭제", systemImage: "trash") { store.requestDeletion() }
                    .buttonStyle(.bordered)
                    .fixedSize()
                    .help("선택한 항목 삭제 · Delete")
            }
            librarySortMenu
            Button { store.query.ascending.toggle() } label: {
                Image(systemName: store.query.ascending ? "arrow.up" : "arrow.down")
            }
            .buttonStyle(.plain)
            .help(store.query.ascending ? "오름차순" : "내림차순")
            if store.source == .folder {
                Toggle("폴더별", isOn: $store.query.groupsByFolder)
                    .toggleStyle(.checkbox)
                    .fixedSize()
                    .help("폴더를 가나다순으로 나누고 각 폴더 안에 현재 정렬 기준을 적용합니다.")
            }
        }
        .font(.system(size: 12))
    }

    private var librarySortMenu: some View {
        let title = store.query.sortCategory?.name ?? sortTitle(store.query.sort)
        return Menu {
            ForEach(SortOrder.allCases.filter { $0 != .rating || store.library.ratingProperty != nil }) { order in
                Button {
                    store.query.sort = order
                    store.query.sortCategory = nil
                } label: {
                    if store.query.sortCategory == nil && store.query.sort == order {
                        Label(sortTitle(order), systemImage: "checkmark")
                    } else {
                        Text(sortTitle(order))
                    }
                }
                .disabled(store.source == .photos && order == .size)
            }
            Divider()
            ForEach(store.filterProperties) { category in
                Button { store.query.sortCategory = category } label: {
                    if store.query.sortCategory?.id == category.id {
                        Label(category.name, systemImage: "checkmark")
                    } else {
                        Text(category.name)
                    }
                }
            }
        } label: {
            Label(title, systemImage: "arrow.up.arrow.down").lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .help(title)
    }

    private func sortTitle(_ order: SortOrder) -> String {
        order == .rating ? store.library.ratingProperty?.name ?? order.rawValue : order.rawValue
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                kindFilter
                if store.source == .folder {
                    FolderFilterPicker(nodes: store.folderTree, selection: Binding(
                        get: { store.query.folderPath }, set: { store.selectFolderFilter($0) }
                    )).fixedSize()
                }
                if store.library.ratingProperty != nil { ratingFilter }
                ForEach(store.filterProperties) { category in propertyFilter(category) }
            }
        }
    }

    private var browserTitle: String {
        if !store.query.searchTerm.isEmpty { return "검색 결과" }
        return store.query.hasFilters ? "필터 결과" : "전체 미디어"
    }

    private var resultCount: some View {
        let count = store.visibleItems.count
        let text: String
        if store.query.kind == .photo || (store.query.kind == nil && store.videoCount == 0 && store.photoCount > 0) {
            text = "사진 \(count)장"
        } else if store.query.kind == .video || (store.query.kind == nil && store.photoCount == 0 && store.videoCount > 0) {
            text = "영상 \(count)개"
        } else {
            text = "항목 \(count)개"
        }
        return Text(text).font(.system(size: 12, weight: .medium)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
    }

    private func clearSearchAndFilters() {
        store.query = MediaQuery(sort: store.query.sort, sortCategory: store.query.sortCategory,
                                 ascending: store.query.ascending, groupsByFolder: store.query.groupsByFolder)
    }

    private var filterSummary: some View {
        HStack(spacing: 12) {
            resultCount
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    if !store.query.searchTerm.isEmpty {
                        filterChip("“\(store.query.searchTerm)”") { store.query.search = "" }
                    }
                    if let kind = store.query.kind {
                        filterChip(kind == .photo ? "사진" : "영상") { store.selectMediaKind(nil) }
                    }
                    if let duration = store.query.videoDuration {
                        filterChip(duration.title) { store.query.videoDuration = nil }
                    }
                    if let path = store.query.folderPath {
                        filterChip(path.isEmpty ? "선택한 폴더만" : path) { store.selectFolderFilter(nil) }
                    }
                    if store.query.minimumRating > 0 {
                        filterChip("\(store.query.minimumRating)점 이상") { store.query.minimumRating = 0 }
                    }
                    if store.query.unratedOnly { filterChip("별점 없음") { store.query.unratedOnly = false } }
                    if store.query.unclassifiedOnly { filterChip("분류 없음") { store.query.unclassifiedOnly = false } }
                    ForEach(store.filterProperties) { category in
                        let key = category.id.uuidString
                        if let value = store.query.facets[key] {
                            filterChip("\(category.name) · \(value)") { store.query.facets.removeValue(forKey: key) }
                        }
                        if store.query.emptyFacets.contains(key) {
                            filterChip("\(category.name) · 비어 있음") { store.query.emptyFacets.remove(key) }
                        }
                    }
                }
            }.scrollIndicators(.automatic)
            Button("모두 해제", action: clearSearchAndFilters)
                .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
                .help("검색어와 필터 모두 해제")
        }
    }

    private var kindFilter: some View {
        FlatFilterPicker(
            title: store.query.kind == .photo ? "사진" : store.query.kind == .video ? store.query.videoDuration.map { "영상 · \($0.title)" } ?? "영상" : "형식",
            symbol: store.query.kind == .video ? "play.rectangle" : "photo.on.rectangle",
            options: [FilterMenuOption("전체", symbol: "square.grid.2x2"),
                      FilterMenuOption("사진", value: MediaKind.photo.rawValue, symbol: "photo"),
                      FilterMenuOption("영상", value: MediaKind.video.rawValue, symbol: "play.rectangle")]
                + VideoDurationPreset.allCases.map { FilterMenuOption($0.title, value: "duration:" + $0.rawValue, symbol: "clock", indentation: 1) }
                + [FilterMenuOption(customDurationTitle, value: "duration:custom", symbol: "slider.horizontal.3", indentation: 1)],
            selection: store.query.videoDuration.map { "duration:" + ($0.preset?.rawValue ?? "custom") } ?? store.query.kind?.rawValue
        ) { value in
            if value == "duration:custom" {
                durationSheet = true
            } else if let value, value.hasPrefix("duration:"), let preset = VideoDurationPreset(rawValue: String(value.dropFirst(9))) {
                store.selectVideoDuration(preset.range)
            } else {
                store.selectMediaKind(value.flatMap { MediaKind(rawValue: $0) })
            }
        }
    }

    private var ratingFilter: some View {
        FlatFilterPicker(
            title: store.query.unratedOnly ? "별점 없음" : store.query.minimumRating == 0 ? "별점 필터" : "\(store.query.minimumRating)점 이상",
            symbol: "star.fill",
            options: [FilterMenuOption("모든 별점", symbol: "star"), FilterMenuOption("별점 없음", value: "empty", symbol: "star.slash")]
                + (1...5).map { FilterMenuOption("\($0)점 이상", value: String($0), symbol: "star.fill") },
            selection: store.query.unratedOnly ? "empty" : store.query.minimumRating == 0 ? nil : String(store.query.minimumRating)
        ) { value in
            store.query.minimumRating = value.flatMap(Int.init) ?? 0
            store.query.unratedOnly = value == "empty"
        }
    }

    private func propertyFilter(_ category: Category) -> some View {
        let key = category.id.uuidString
        let symbol = category.symbol
        let options = [FilterMenuOption("모든 \(category.name)", symbol: symbol), FilterMenuOption("비어 있음", value: "empty", symbol: "minus.circle")]
            + store.labels(for: category).map { FilterMenuOption("\($0.0) (\($0.1))", value: "value:" + $0.0, symbol: symbol) }
        return FlatFilterPicker(title: category.name, symbol: symbol, options: options,
                                selection: store.query.emptyFacets.contains(key) ? "empty" : store.query.facets[key].map { "value:" + $0 }) { value in
            store.query.facets.removeValue(forKey: key)
            store.query.emptyFacets.remove(key)
            if value == "empty" {
                store.query.emptyFacets.insert(key)
            } else if let value, value.hasPrefix("value:") {
                store.query.facets[key] = String(value.dropFirst(6))
            }
        }
    }

    private func filterChip(_ title: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 6) { Text(title).lineLimit(1).truncationMode(.middle).frame(maxWidth: 224); Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                .font(.system(size: 11)).foregroundStyle(GalleryTheme.accent).padding(.horizontal, 10).padding(.vertical, 7)
                .background(mint.opacity(0.10), in: Capsule())
        }.buttonStyle(.plain).help("\(title) 해제").accessibilityLabel("\(title) 해제")
    }

    private func emptyState<Actions: View>(icon: String, title: String, detail: String, @ViewBuilder actions: () -> Actions) -> some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 46, weight: .ultraLight)).foregroundStyle(GalleryTheme.accent).padding(.bottom, 4)
            Text(title).font(.system(size: 20, weight: .medium))
            Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(5)
            VStack(spacing: 8, content: actions).padding(.top, 8)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(24)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if store.deleting { ProgressView().controlSize(.mini); Text("선택한 항목 삭제 중…") }
            else if store.scanning { ProgressView().controlSize(.mini); Text("파일 확인 중…") }
            else { Circle().fill(store.locked ? Color.orange : mint).frame(width: 5, height: 5); Text(store.locked ? "라이브러리 오류" : store.source == .none ? "보관함 선택 대기" : store.source == .photos ? "사진 보관함 · iCloud 필요 시 다운로드" : "폴더 · CSV 자동 저장") }
            if !store.selection.isEmpty { Text("· \(store.selection.count)개 선택") }
            if store.deletedRecordCount > 0 {
                Button { utilityPanel = .deleted } label: {
                    Label("최근 삭제 \(store.deletedRecordCount)", systemImage: "clock.arrow.circlepath")
                }.buttonStyle(.plain).help("최근 삭제한 파일의 별점·분류 기록")
            }
            Spacer()
            Text("드래그 선택 · ⌘클릭 추가 · ⇧클릭 범위").foregroundStyle(.tertiary)
            Button { utilityPanel = .shortcuts } label: { Image(systemName: "keyboard").font(.system(size: 12)) }
                .buttonStyle(.plain).padding(.leading, 6).help("단축키 · ⌘/").accessibilityLabel("단축키 도움말")
            Image(systemName: "square.grid.2x2").padding(.leading, 12)
            Slider(value: $cardSize, in: 160...290).frame(width: 90).controlSize(.mini)
        }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 10).background(panel)
    }
}

// Scroll geometry changes stay in the grid, keeping the sidebar and inspector out of each frame update.
private struct MediaGridView: View {
    private static let inset: CGFloat = 24
    private static let columnSpacing: CGFloat = 16
    private static let rowSpacing: CGFloat = 18

    @EnvironmentObject var store: GalleryStore
    @Binding var preview: MediaItem?
    let cardSize: Double
    let display: CardDisplayOptions
    let displayedProperties: [Category]
    let enabled: Bool
    @State private var mediaFrames: [UUID: CGRect] = [:]
    @State private var marquee: CGRect?
    @State private var gridScrollTarget = GridScrollTarget()

    @State private var ratingRevision = 0

    var body: some View {
        GeometryReader { geometry in
            let availableWidth = max(0, geometry.size.width - 2 * Self.inset)
            let columns = max(1, Int((availableWidth + Self.columnSpacing) / (cardSize + Self.columnSpacing)))
            let cardWidth = min(cardSize + 70, (availableWidth - CGFloat(columns - 1) * Self.columnSpacing) / CGFloat(columns))
            let folderGrid = store.query.groupsByFolder ? store.folderGrid(columns: columns) : nil
            ScrollViewReader { proxy in
                grid(columns: columns, cardWidth: cardWidth, folderGrid: folderGrid) { id in
                    if let folderGrid {
                        // The lazy stack can locate offscreen rows before their cards exist.
                        if let rowID = folderGrid.rowID(containing: id) { proxy.scrollTo(rowID) }
                    } else {
                        proxy.scrollTo(id)
                    }
                }
            }.preference(key: GridColumnsKey.self, value: columns)
        }
    }

    @ViewBuilder private func cards(folderGrid: MediaFolderGrid?, cardWidth: CGFloat) -> some View {
        if let folderGrid {
            LazyVStack(alignment: .leading, spacing: Self.rowSpacing) {
                ForEach(folderGrid.rows) { row in
                    switch row {
                    case .folder(let path):
                        folderHeading(path)
                    case .items(let items):
                        HStack(alignment: .top, spacing: Self.columnSpacing) {
                            ForEach(items) { item in
                                mediaCard(item).frame(width: cardWidth)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: cardSize, maximum: cardSize + 70), spacing: Self.columnSpacing)], spacing: Self.rowSpacing) {
                ForEach(store.visibleItems) { item in
                    mediaCard(item)
                }
            }
        }
    }

    private func folderHeading(_ path: String) -> some View {
        let title = path.isEmpty ? store.root.lastPathComponent : path
        return Text(title.isEmpty ? "선택한 폴더" : title)
            .font(.system(size: 13, weight: .light))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }

    private func mediaCard(_ item: MediaItem) -> some View {
        MediaCard(item: item, display: display, displayedProperties: displayedProperties, selected: store.selection.contains(item.id), open: { preview = item })
            .id(item.id)
            .background(GeometryReader { geometry in
                Color.clear.preference(key: MediaFramesKey.self, value: [item.id: geometry.frame(in: .named("mediaViewport"))])
            })
    }

    private func grid(columns: Int, cardWidth: CGFloat, folderGrid: MediaFolderGrid?, reveal: @escaping (UUID) -> Void) -> some View {
        ScrollView {
            cards(folderGrid: folderGrid, cardWidth: cardWidth)
                .padding(.horizontal, Self.inset)
                .padding(.bottom, Self.inset)
                .background(GridScrollProbe(target: gridScrollTarget))
        }
            .coordinateSpace(name: "mediaViewport")
            .onPreferenceChange(MediaFramesKey.self) { mediaFrames = $0 }
            .onChange(of: ratingRevision) { _, _ in
                // Ratings can reorder the grid; reveal the selected item in the updated layout.
                if store.selection.count == 1, let id = store.selection.first, store.visibleOrder.contains(id) {
                    reveal(id)
                }
            }
            .overlay {
                interaction(columns: columns, reveal: reveal)
                selectionMarquee
            }.clipped()
    }

    private func interaction(columns: Int, reveal: @escaping (UUID) -> Void) -> some View {
        GridInteraction(scrollTarget: gridScrollTarget, frames: mediaFrames, order: store.visibleOrder, enabled: enabled,
                        selection: store.selection, select: { store.selection = $0 },
                        click: { store.select($0, modifiers: $1) }, marquee: { marquee = $0 },
                        delete: { store.requestDeletion() }, selectAll: store.selectAllVisible,
                        move: { store.moveSingleSelection($0, columns: columns) }, reveal: reveal,
                        rate: { rating in
                            guard store.setSingleSelectionRating(rating) else { return false }
                            ratingRevision += 1
                            return true
                        })
            .allowsHitTesting(false)
    }

    @ViewBuilder private var selectionMarquee: some View {
        if let marquee {
            Rectangle().fill(GalleryTheme.accent.opacity(0.13)).overlay(Rectangle().stroke(GalleryTheme.accent.opacity(0.9), lineWidth: 1))
                .frame(width: marquee.width, height: marquee.height)
                .position(x: marquee.midX, y: marquee.midY).allowsHitTesting(false)
        }
    }
}

struct MediaCard: View {
    @EnvironmentObject var store: GalleryStore
    @AppStorage(GalleryPreferences.photosPixels) private var photosPixels = GalleryPreferences.defaultPixels
    @AppStorage(GalleryPreferences.folderPixels) private var folderPixels = GalleryPreferences.defaultPixels
    let item: MediaItem
    let display: CardDisplayOptions
    let displayedProperties: [Category]
    let selected: Bool
    let open: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .aspectRatio(1.5, contentMode: .fit)
                .overlay {
                    MediaThumbnail(item: item, url: store.url(for: item), size: GalleryPreferences.pixels(item.photoAssetIdentifier == nil ? folderPixels : photosPixels))
                }
                .background(GalleryTheme.ink.opacity(0.08))
                .clipped()
                .overlay(alignment: .bottomTrailing) {
                    if display[.duration], item.kind == .video {
                        Label(item.durationText, systemImage: "play.fill")
                            .font(.system(size: 10, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(.white).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.black.opacity(0.75), in: Capsule()).padding(7)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                            .foregroundStyle(GalleryTheme.onAccent, GalleryTheme.accent)
                            .font(.system(size: 18)).padding(7)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel((item.filename as NSString).lastPathComponent)
            caption
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(selected ? GalleryTheme.accent.opacity(0.14) : GalleryTheme.mount)
        .clipShape(RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(selected ? GalleryTheme.accent : GalleryTheme.ink.opacity(0.13), lineWidth: selected ? 2 : 1))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: open)
        .contextMenu {
            Button(item.kind == .video ? "재생" : "미리보기", action: open)
            Button(item.photoAssetIdentifier == nil ? "Finder에서 보기" : "사진 앱 열기") { store.reveal(item) }
            if item.kind == .photo && item.photoAssetIdentifier == nil { Button("기본 앱으로 열기") { NSWorkspace.shared.open(store.url(for: item)) } }
            Divider()
            Button(store.selection.contains(item.id) && store.selectedItems.count > 1 ? "선택한 \(store.selectedItems.count)개 삭제…" : "삭제…", role: .destructive) {
                store.requestDeletion(of: item)
            }.disabled(store.deleting || store.locked)
        }
    }

    @ViewBuilder private var caption: some View {
        let filename = (item.filename as NSString).lastPathComponent as NSString
        let showRating = display[.rating] && store.library.ratingProperty != nil
        let labels = displayedProperties.flatMap { item.values(for: $0) }
        if display[.name] || display[.fileExtension] || showRating || !labels.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                if display[.name] {
                    Text(filename.deletingPathExtension)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        .help(filename.deletingPathExtension)
                }
                if showRating || display[.fileExtension] {
                    HStack(spacing: 2) {
                        if showRating {
                            ForEach(1...5, id: \.self) { value in
                                Button {
                                    store.selection = [item.id]; store.setRating(item.rating == value ? 0 : value)
                                } label: {
                                    Image(systemName: value <= item.rating ? "star.fill" : "star")
                                        .font(.system(size: 11)).foregroundStyle(value <= item.rating ? GalleryTheme.accent : .secondary)
                                        .frame(minWidth: 17, minHeight: 19).contentShape(Rectangle())
                                }.buttonStyle(.plain).modifier(RatingAccessibility(value: value, current: item.rating))
                            }
                        }
                        Spacer(minLength: 0)
                        if display[.fileExtension] {
                            let ext = filename.pathExtension
                            Text(ext.isEmpty ? (item.kind == .photo ? "사진" : "영상") : ext.uppercased())
                                .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                if !labels.isEmpty {
                    Text(labels.joined(separator: " · ")).font(.system(size: 11)).foregroundStyle(GalleryTheme.accent).lineLimit(1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
        }
    }
}

struct InspectorView: View {
    @EnvironmentObject var store: GalleryStore
    let showProperties: () -> Void
    @State private var activeProperty: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("분류 편집").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button(action: showProperties) { Image(systemName: "slider.horizontal.3") }.buttonStyle(.plain).foregroundStyle(.secondary).help("이 폴더의 속성 편집")
                if !store.selectedItems.isEmpty { Text("\(store.selectedItems.count)개 선택").font(.system(size: 10)).foregroundStyle(mint) }
            }.padding(20)
            Divider()
            if store.selectedItems.isEmpty {
                VStack(spacing: 13) {
                    Image(systemName: "cursorarrow.click.2").font(.system(size: 30, weight: .ultraLight)).foregroundStyle(.secondary)
                    Text("파일을 선택하세요").font(.system(size: 14, weight: .medium))
                    Text("별점과 분류를 자유롭게 지정하세요.\n여러 개를 선택하면 한 번에 적용됩니다.").font(.system(size: 11)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(4)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if let item = store.selectedItems.first, store.selectedItems.count == 1 {
                            MediaThumbnail(item: item, url: store.url(for: item), size: 600, fit: true).frame(height: 170).clipShape(RoundedRectangle(cornerRadius: 7))
                            VStack(alignment: .leading, spacing: 6) {
                                Text((item.filename as NSString).lastPathComponent).font(.system(size: 13, weight: .medium)).textSelection(.enabled)
                                Text("\(item.kind == .photo ? "사진" : "영상 · " + item.durationText) · \(item.photoAssetIdentifier == nil ? ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file) : "사진 보관함")").font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        } else {
                            Label("선택한 파일을 함께 편집합니다", systemImage: "square.stack").font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        SelectionStorageLocationView().environmentObject(store)
                        ForEach(store.inspectorProperties) { category in
                            if category.kind == .rating { RatingEditor(category: category) }
                            else { LabelEditor(category: category, activeProperty: $activeProperty) }
                        }
                        if let item = store.selectedItems.first, store.selectedItems.count == 1 {
                            Divider()
                            if !item.notes.isEmpty { NotesEditor(item: item).id(item.id) }
                            Button { store.reveal(item) } label: { Label(item.photoAssetIdentifier == nil ? "Finder에서 보기" : "사진 앱 열기", systemImage: "arrow.up.forward.square").font(.system(size: 11)) }.buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }.padding(20)
                }
                Divider()
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield").foregroundStyle(mint)
                    Text("분류와 별점은 자동 저장됩니다").foregroundStyle(.secondary)
                }.font(.system(size: 10)).padding(16)
            }
        }.background(panel)
    }
}

private func inspectorTitle(_ title: String) -> some View {
    Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
}

private struct RatingAccessibility: ViewModifier {
    let value: Int
    let current: Int?

    func body(content: Content) -> some View {
        let action = current == value ? "\(value)점 해제" : "\(value)점 주기"
        let currentValue = current.map { $0 == 0 ? "별점 없음" : "현재 \($0)점" } ?? "파일마다 별점이 다릅니다"
        content.help(action).accessibilityLabel(action).accessibilityValue(currentValue)
    }
}

struct RatingEditor: View {
    @EnvironmentObject var store: GalleryStore
    let category: Category
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            inspectorTitle(category.name)
            HStack(spacing: 10) {
                ForEach(1...5, id: \.self) { value in
                    Button { store.setRating(store.selectedRating == value ? 0 : value) } label: {
                        Image(systemName: value <= (store.selectedRating ?? 0) ? "star.fill" : "star")
                            .font(.system(size: 21)).foregroundStyle(value <= (store.selectedRating ?? 0) ? mint : .secondary)
                    }.buttonStyle(.plain).modifier(RatingAccessibility(value: value, current: store.selectedRating))
                }
            }
            HStack {
                Text(store.selectedRating.map { $0 == 0 ? "비어 있음" : "\($0) / 5" } ?? "파일마다 별점이 다릅니다")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                if store.selectedRating != 0 { Button("지우기") { store.setRating(0) }.buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
        }
    }
}

struct LabelEditor: View {
    @EnvironmentObject var store: GalleryStore
    let category: Category
    @Binding var activeProperty: UUID?
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                inspectorTitle(category.name)
                Spacer()
                Text(store.hasMixedSelectionKinds(for: category) ? "폴더별 설정" : category.kind == .multiSelect ? "다중 선택" : "단일 선택")
                    .font(.system(size: 9)).foregroundStyle(.tertiary)
            }
            if store.hasMixedSelectionKinds(for: category) {
                Text("단일은 바꾸고, 다중은 추가해요.")
                    .font(.system(size: 10)).foregroundStyle(.secondary)
            }
            PropertyOptionPicker(category: category, activeProperty: $activeProperty)
        }.onChange(of: store.selection) { _, _ in activeProperty = nil }
    }
}

struct PropertyOptionPicker: View {
    @EnvironmentObject var store: GalleryStore
    let category: Category
    @Binding var activeProperty: UUID?
    @State private var search = ""
    @State private var highlighted: String?
    @State private var hovered: String?
    @State private var dragged: String?
    @State private var editingOption: String?
    @State private var renamedOption = ""
    @State private var deletingOption: String?
    @FocusState private var searchFocused: Bool
    private var current: Category { store.inspectorProperties.first { $0.id == category.id } ?? category }
    private var expanded: Bool { activeProperty == category.id }
    private var selectedLabels: [String] {
        options.filter { label in store.selectedItems.contains { $0.values(for: current).contains(label) } }
    }
    private var options: [String] { store.propertyOptions(for: current) }
    private var matches: [String] { PropertyOptions.filtered(options, search: search) }
    private var term: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canCreate: Bool { !term.isEmpty && PropertyOptions.exact(options, search: term) == nil }
    private var rowIDs: [String] { matches.map { "option:" + $0 } + (canCreate ? ["create"] : []) }
    private var pickerContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            valueField
            if expanded {
            Divider()
            Text("옵션 선택 또는 생성").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(matches, id: \.self) { option in
                            optionRow(option).id("option:" + option)
                                .onDrag { dragged = option; return NSItemProvider(object: option as NSString) }
                                .onDrop(of: [UTType.plainText], delegate: OptionReorderDrop(target: option, dragged: $dragged, move: { value in
                                    store.moveOption(value, before: option, category: current)
                                }))
                        }
                        if canCreate {
                            Button { apply(term) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "plus").foregroundStyle(.secondary)
                                    Text("생성").foregroundStyle(.secondary)
                                    optionPill(term)
                                    Spacer(minLength: 0)
                                    Image(systemName: "return").font(.system(size: 10)).foregroundStyle(.tertiary)
                                }.font(.system(size: 12)).padding(.horizontal, 10).padding(.vertical, 8)
                                    .background(highlighted == "create" ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 5))
                            }.buttonStyle(.plain).id("create")
                        }
                        if rowIDs.isEmpty {
                            Text("입력하고 Enter를 눌러 새 옵션을 만드세요.").font(.system(size: 11)).foregroundStyle(.tertiary).padding(10)
                        }
                    }.padding(.horizontal, 5).padding(.bottom, 8)
                }.frame(height: min(280, max(48, CGFloat(rowIDs.count) * 38 + 12)))
                    .onChange(of: highlighted) { _, id in if let id { proxy.scrollTo(id, anchor: .center) } }
            }
            if store.selectedItems.contains(where: { !$0.values(for: current).isEmpty }) {
                Divider()
                Button("선택 비우기") {
                    store.clearLabels(category: current)
                    if current.kind == .singleSelect { close() }
                }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary).padding(12)
            }
            }
        }
    }
    private var renamePresented: Binding<Bool> {
        Binding(get: { editingOption != nil }, set: { if !$0 { editingOption = nil } })
    }
    private var deletePresented: Binding<Bool> {
        Binding(get: { deletingOption != nil }, set: { if !$0 { deletingOption = nil } })
    }
    private func renameOption() {
        if let old = editingOption { store.renameOption(old, to: renamedOption, category: current) }
        editingOption = nil
    }
    private func deleteOption() {
        if let value = deletingOption { store.deleteOption(value, category: current) }
        deletingOption = nil
    }
    var body: some View {
        pickerContent.frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(expanded ? mint.opacity(0.35) : Color.primary.opacity(0.07)))
            .onChange(of: searchFocused) { _, focused in
                if focused { activeProperty = category.id }
            }
            .onChange(of: activeProperty) { _, id in
                if id != category.id { searchFocused = false; search = ""; highlighted = nil }
            }
            .onChange(of: search) { _, _ in highlighted = nil }
            .alert("옵션 이름 변경", isPresented: renamePresented) {
                TextField("옵션 이름", text: $renamedOption)
                Button("취소", role: .cancel) { editingOption = nil }
                Button("저장", action: renameOption)
            } message: { Text("이 폴더의 모든 파일과 삭제 기록에 같은 이름으로 적용됩니다.") }
            .alert("옵션을 삭제하시겠습니까?", isPresented: deletePresented) {
                Button("취소", role: .cancel) { deletingOption = nil }
                Button("삭제", role: .destructive, action: deleteOption)
            } message: { Text("‘\(deletingOption ?? "")’ 옵션과 이 폴더의 파일에 지정한 해당 값이 제거됩니다. 사진·영상 원본은 그대로 유지됩니다.") }
    }
    private var valueField: some View {
        VStack(alignment: .leading, spacing: 7) {
            if !selectedLabels.isEmpty {
                FlowLayout(spacing: 5) {
                    ForEach(selectedLabels, id: \.self) { label in
                        let count = store.selectedItems.filter { $0.values(for: current).contains(label) }.count
                        HStack(spacing: 4) {
                            Text(label)
                            if count < store.selectedItems.count { Text("\(count)/\(store.selectedItems.count)").foregroundStyle(.secondary) }
                            Button { store.removeLabel(label, category: current) } label: {
                                Image(systemName: "xmark").font(.system(size: 8))
                            }.buttonStyle(.plain).help("선택한 파일에서 이 값 제거")
                        }.font(.system(size: 11)).foregroundStyle(mint).padding(.horizontal, 7).padding(.vertical, 4)
                            .background(mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
            }
            HStack(spacing: 8) {
                TextField(selectedLabels.isEmpty && !expanded ? "비어 있음" : "옵션 검색 또는 입력", text: $search)
                    .textFieldStyle(.plain).font(.system(size: 11)).focused($searchFocused)
                    .onTapGesture { activeProperty = category.id }
                    .onSubmit(submit)
                    .onKeyPress(.downArrow) { activeProperty = category.id; moveHighlight(1); return .handled }
                    .onKeyPress(.upArrow) { activeProperty = category.id; moveHighlight(-1); return .handled }
                    .onExitCommand(perform: close)
                Button {
                    if expanded { close() }
                    else { activeProperty = category.id; searchFocused = true }
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.system(size: 9)).foregroundStyle(.secondary)
                }.buttonStyle(.plain).help(expanded ? "옵션 목록 닫기" : "옵션 목록 열기")
            }.frame(minHeight: 18)
        }.padding(9).contentShape(Rectangle())
            .onTapGesture { activeProperty = category.id; searchFocused = true }
    }
    private func close() {
        activeProperty = nil
        searchFocused = false
        search = ""; highlighted = nil
    }
    private func optionPill(_ value: String) -> some View {
        Text(value).font(.system(size: 12)).foregroundStyle(mint).lineLimit(1)
            .padding(.horizontal, 7).padding(.vertical, 3).background(mint.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
    }
    private func optionRow(_ option: String) -> some View {
        let count = store.selectedItems.filter { $0.values(for: current).contains(option) }.count
        return HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal").font(.system(size: 10)).foregroundStyle(.tertiary).frame(width: 16).help("드래그해서 옵션 순서 변경")
            Button {
                if current.kind == .multiSelect && count == store.selectedItems.count { store.removeLabel(option, category: current); searchFocused = true }
                else { apply(option) }
            } label: {
                HStack(spacing: 8) {
                    optionPill(option)
                    Spacer(minLength: 0)
                    if count > 0 {
                        if count < store.selectedItems.count { Text("\(count)/\(store.selectedItems.count)").font(.system(size: 10)).foregroundStyle(.secondary) }
                        Image(systemName: count == store.selectedItems.count ? "checkmark" : "minus").font(.system(size: 11)).foregroundStyle(mint)
                    }
                }.contentShape(Rectangle()).padding(.vertical, 6)
            }.buttonStyle(.plain)
            Menu {
                Button("이름 변경…") { renamedOption = option; editingOption = option }
                Button("삭제…", role: .destructive) { deletingOption = option }
            } label: { Image(systemName: "ellipsis").font(.system(size: 11)) }
                .menuStyle(.borderlessButton).fixedSize().frame(width: 20)
        }.padding(.horizontal, 7)
            .background(highlighted == "option:" + option || hovered == option ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .onHover { hovered = $0 ? option : nil }
    }
    private func moveHighlight(_ direction: Int) {
        guard !rowIDs.isEmpty else { return }
        let next = highlighted.flatMap { rowIDs.firstIndex(of: $0) }.map { ($0 + direction + rowIDs.count) % rowIDs.count }
            ?? (direction > 0 ? 0 : rowIDs.count - 1)
        highlighted = rowIDs[next]
    }
    private func submit() {
        if let highlighted, highlighted.hasPrefix("option:") { apply(String(highlighted.dropFirst(7))); return }
        if !term.isEmpty { apply(PropertyOptions.exact(options, search: term) ?? term) }
        else if let first = matches.first { apply(first) }
    }
    private func apply(_ value: String) {
        store.addLabel(value, category: current)
        search = ""; highlighted = nil
        if current.kind == .singleSelect { close() }
        else { searchFocused = true }
    }
}

struct OptionReorderDrop: DropDelegate {
    let target: String
    @Binding var dragged: String?
    let move: (String) -> Void
    func dropEntered(info: DropInfo) { if let dragged, dragged != target { move(dragged) } }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool { let local = dragged != nil; dragged = nil; return local }
}

struct NotesEditor: View {
    @EnvironmentObject var store: GalleryStore
    let item: MediaItem
    @State private var draft = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                inspectorTitle("메모")
                Spacer()
                if draft != item.notes { Button("저장", action: save).buttonStyle(.plain).font(.system(size: 10)).foregroundStyle(mint) }
            }
            TextField("이 파일에 남길 메모", text: $draft, axis: .vertical).lineLimit(3...6).textFieldStyle(.plain).font(.system(size: 11)).padding(10).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 6)).onSubmit(save)
        }.onAppear { draft = item.notes }.onDisappear(perform: save)
    }
    private func save() { store.setNotes(draft, itemID: item.id) }
}

struct PropertyManagerSheet: View {
    @EnvironmentObject var store: GalleryStore
    let onClose: () -> Void
    @State private var adding = false
    @State private var editing: Category?
    @State private var deleting: Category?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("속성 편집").font(.system(size: 20, weight: .semibold))
                    Text("\(store.query.folderPath.flatMap { $0.isEmpty ? nil : ($0 as NSString).lastPathComponent } ?? store.root.lastPathComponent) 폴더의 속성").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("완료", action: onClose).keyboardShortcut(.cancelAction)
            }
            Text("별점은 맨 위에 고정됩니다. 다른 속성의 이름·순서를 바꾸거나 새 속성을 추가하세요.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(Array(store.editableProperties.enumerated()), id: \.element.id) { index, category in
                        HStack(spacing: 12) {
                            GalleryIcons.view(category.symbol)
                                .foregroundStyle(mint).frame(width: 20)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(category.name).font(.system(size: 13, weight: .medium))
                                Text(category.kind == .rating ? "별점 · 0~5점 · 고정 속성" : category.kind == .multiSelect ? "다중 선택" : "단일 선택")
                                    .font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if category.kind == .rating {
                                Image(systemName: "lock.fill").font(.system(size: 11)).foregroundStyle(.secondary)
                                    .help("별점은 항상 맨 위에 표시되며 이름 변경·이동·삭제할 수 없습니다")
                            } else {
                                Button { store.moveCategory(category, by: -1) } label: { Image(systemName: "chevron.up") }
                                    .disabled(index <= 1).help("위로 이동")
                                Button { store.moveCategory(category, by: 1) } label: { Image(systemName: "chevron.down") }
                                    .disabled(index == store.editableProperties.count - 1).help("아래로 이동")
                                Button { editing = category } label: { Image(systemName: "pencil") }.help("속성 이름 변경")
                                Button { deleting = category } label: { Image(systemName: "trash") }.help("속성 삭제")
                            }
                        }.buttonStyle(.plain).padding(12).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7))
                    }
                }
            }.frame(maxHeight: .infinity)
            Button { adding = true } label: { Label("속성 추가…", systemImage: "plus") }.buttonStyle(.borderedProminent)
        }.padding(24).frame(width: 500, height: 520).background(panel)
            .contentShape(Rectangle()).onTapGesture { }
            .onExitCommand(perform: onClose)
            .sheet(isPresented: $adding) {
                CategorySheet(category: nil).environmentObject(store).productInterfaceScale()
            }
            .sheet(item: $editing) {
                CategorySheet(category: $0).environmentObject(store).productInterfaceScale()
            }
            .alert("속성을 삭제하시겠습니까?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
                Button("취소", role: .cancel) { deleting = nil }
                Button("삭제", role: .destructive) { if let category = deleting { store.removeCategory(category) }; deleting = nil }
            } message: {
                Text("‘\(deleting?.name ?? "")’ 속성과 이 폴더에 지정한 해당 값이 제거됩니다. 사진·영상 원본은 그대로 유지됩니다.")
            }
    }
}

struct CategorySheet: View {
    @EnvironmentObject var store: GalleryStore
    @Environment(\.dismiss) var dismiss
    let category: Category?
    @State private var name = ""
    @State private var kind: PropertyKind = .singleSelect
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(category == nil ? "새 속성" : "속성 이름 변경").font(.system(size: 20, weight: .semibold))
            Text("이 폴더에 사용할 나만의 속성을 만드세요.").font(.system(size: 12)).foregroundStyle(.secondary)
            TextField("속성 이름", text: $name).textFieldStyle(.roundedBorder).onSubmit(save)
            if category == nil {
                Picker("속성 유형", selection: $kind) {
                    Text("단일 선택").tag(PropertyKind.singleSelect)
                    Text("다중 선택").tag(PropertyKind.multiSelect)
                }
                Text(kind == .singleSelect ? "파일마다 옵션 하나를 선택합니다." : kind == .multiSelect ? "파일마다 여러 옵션을 함께 선택합니다." : "파일마다 0~5점으로 평가합니다.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(category == nil ? "만들기" : "저장", action: save).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(28).frame(width: 370).onAppear { name = category?.name ?? "" }
    }
    private func save() {
        if let category { store.renameCategory(category, to: name); if store.error == nil { dismiss() } }
        else if store.addCategory(name, kind: kind) { dismiss() }
    }
}

struct PreviewView: View {
    let item: MediaItem
    let url: URL
    let onClose: () -> Void
    @AppStorage(GalleryPreferences.videoSkipSecondsKey) private var skipSeconds = GalleryPreferences.defaultVideoSkipSeconds
    @State private var player: AVPlayer?
    @State private var volumeMemory: VideoVolumeMemory?
    @State private var videoRequest: PHImageRequestID?
    @State private var videoTask: Task<Void, Never>?
    @State private var preparationLabel = "영상을 준비하는 중…"
    @State private var downloadProgress: Double?
    @State private var loadError: String?
    @State private var active = false
    @State private var generation = UUID()

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(item.filename).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer()
                Label(item.rating > 0 ? "\(item.rating)" : "–", systemImage: item.rating > 0 ? "star.fill" : "star")
                    .font(.system(size: 12)).foregroundStyle(item.rating > 0 ? mint : .secondary)
                    .help("0~5 키로 별점 지정 · 0은 지우기").accessibilityLabel("별점 \(item.rating)점")
                if item.photoAssetIdentifier == nil { Button("기본 앱으로 열기") { NSWorkspace.shared.open(url) } }
                Button(action: onClose) { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
            }.padding(18)
            Divider()
            if item.kind == .video {
                if let player {
                    NativeVideoPlayer(player: player).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 14) {
                        if let loadError {
                            Text(loadError).font(.system(size: 12)).foregroundStyle(.secondary)
                            Button("다시 시도", action: loadVideo)
                        } else {
                            ProgressView()
                            Text(downloadProgress.map { "\(preparationLabel) · \(Int($0 * 100))%" } ?? preparationLabel)
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else {
                MediaThumbnail(item: item, url: url, size: 1800, fit: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(20)
            }
            HStack {
                if item.kind == .video {
                    Text("←/→ \(GalleryPreferences.validVideoSkipSeconds(skipSeconds))초 · ↑/↓ 음량 · Space 재생")
                }
                Spacer(minLength: 8)
                Text("0–5 별점 · ⌘+방향키 · , / . 항목 이동")
            }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 20).padding(.vertical, 10)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).background(canvas)
            .onAppear {
                active = true
                if item.kind == .video { loadVideo() }
            }
            .onDisappear {
                active = false; cancelVideo()
                volumeMemory?.stop(); volumeMemory = nil
                player?.pause(); player = nil
            }
    }
    private func cancelVideo() {
        generation = UUID()
        if let videoRequest { PHImageManager.default().cancelImageRequest(videoRequest) }
        videoRequest = nil
        videoTask?.cancel(); videoTask = nil
    }
    private func loadVideo() {
        cancelVideo()
        volumeMemory?.stop(); volumeMemory = nil
        player?.pause(); player = nil; loadError = nil; downloadProgress = nil
        let token = generation
        guard let identifier = item.photoAssetIdentifier else {
            preparationLabel = "영상을 준비하는 중…"
            videoTask = Task { @MainActor in
                do {
                    let playbackURL = try await VideoCompatibility.playbackURL(for: url) { value in
                        guard active, generation == token else { return }
                        preparationLabel = "호환 재생용 영상 준비 중"
                        downloadProgress = min(1, max(0, value))
                    }
                    guard active, generation == token, !Task.isCancelled else { return }
                    beginPlayback(AVPlayer(url: playbackURL))
                    videoTask = nil
                } catch is CancellationError { }
                catch {
                    guard active, generation == token else { return }
                    loadError = error.localizedDescription
                    videoTask = nil
                }
            }
            return
        }
        preparationLabel = "iCloud에서 준비 중"
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [identifier], options: nil).firstObject else {
            loadError = "영상을 찾을 수 없습니다. 목록을 새로고침한 뒤 다시 시도해주세요."; return
        }
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = true
        options.version = .current
        options.progressHandler = { value, _, _, _ in
            DispatchQueue.main.async {
                guard active, generation == token else { return }
                downloadProgress = min(1, max(0, value))
            }
        }
        videoRequest = PHImageManager.default().requestPlayerItem(forVideo: asset, options: options) { result, info in
            DispatchQueue.main.async {
                guard active, generation == token else { return }
                videoRequest = nil
                if let result { beginPlayback(AVPlayer(playerItem: result)) }
                else { loadError = (info?[PHImageErrorKey] as? Error)?.localizedDescription ?? "영상을 불러오지 못했습니다. 네트워크 연결을 확인한 뒤 다시 시도해주세요." }
            }
        }
    }
    private func beginPlayback(_ newPlayer: AVPlayer) {
        volumeMemory?.stop()
        volumeMemory = VideoVolumeMemory(player: newPlayer)
        player = newPlayer
        newPlayer.play()
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 5
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { positions(width: proposal.width ?? 260, subviews: subviews).size }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = positions(width: bounds.width, subviews: subviews)
        for (index, point) in result.points.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: ProposedViewSize(subviews[index].sizeThatFits(.unspecified)))
        }
    }
    private func positions(width: CGFloat, subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        var points: [CGPoint] = []
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += row + spacing; row = 0 }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
        }
        return (CGSize(width: width, height: y + row), points)
    }
}
