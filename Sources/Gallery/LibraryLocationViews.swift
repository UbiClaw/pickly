import AppUpdates
import SwiftUI
import AppKit

enum GalleryUtilityPanel: String, Identifiable {
    case deleted, shortcuts
    var id: String { rawValue }
}

struct LibraryScopeLabel: View {
    @EnvironmentObject var store: GalleryStore

    private var title: String {
        if store.source == .photos { return "Apple 사진 보관함" }
        let root = store.root.lastPathComponent
        guard let path = store.query.folderPath else { return "\(root) · 하위 폴더 포함" }
        return path.isEmpty ? "\(root) · 이 폴더만" : root + " › " + path.replacingOccurrences(of: "/", with: " › ")
    }

    var body: some View {
        if store.hasLibrary {
            Label(title, systemImage: store.source == .photos ? "photo.stack" : "folder")
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .lineLimit(1).truncationMode(.middle)
                .help(store.source == .photos ? "Apple 사진 보관함" : store.root.appendingPathComponent(store.query.folderPath ?? "").path)
        }
    }
}

struct SelectionStorageLocationView: View {
    @EnvironmentObject var store: GalleryStore
    @State private var showingFolders = false
    private let accent = GalleryTheme.accent
    private var folders: [String] { Array(Set(store.selectedItems.map(\.folderPath))).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    private func breadcrumb(_ folder: String) -> String {
        store.root.lastPathComponent + (folder.isEmpty ? "" : " › " + folder.replacingOccurrences(of: "/", with: " › "))
    }
    private var title: String {
        if store.source == .photos { return "이 Mac · 사진 보관함 분류" }
        return folders.count == 1 ? breadcrumb(folders[0]) : "\(folders.count)개 폴더에 저장"
    }
    private func openFolder(_ path: String) { NSWorkspace.shared.open(store.root.appendingPathComponent(path, isDirectory: true)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("저장 위치").font(.system(size: 10)).foregroundStyle(.secondary)
            Button {
                if store.source == .photos { store.showMetadataFolder() }
                else if folders.count == 1 { openFolder(folders[0]) }
                else { showingFolders.toggle() }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: folders.count > 1 && store.source == .folder ? "folder.badge.plus" : "folder")
                    Text(title).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: folders.count > 1 && store.source == .folder ? "chevron.down" : "arrow.up.right")
                        .font(.system(size: 9)).foregroundStyle(.secondary)
                }.font(.system(size: 11)).foregroundStyle(accent)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("분류 정보가 저장되는 폴더 보기")
                .popover(isPresented: $showingFolders, arrowEdge: .leading) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("\(folders.count)개 폴더에 나누어 저장").font(.system(size: 12, weight: .semibold))
                        ScrollView {
                            VStack(spacing: 3) {
                                ForEach(folders, id: \.self) { folder in
                                    Button { openFolder(folder) } label: {
                                        HStack(spacing: 9) {
                                            Image(systemName: "folder").foregroundStyle(accent)
                                            Text(breadcrumb(folder)).lineLimit(2).multilineTextAlignment(.leading)
                                            Spacer(minLength: 8)
                                            Text("\(store.selectedItems.filter { $0.folderPath == folder }.count)")
                                                .monospacedDigit().foregroundStyle(.secondary)
                                        }.font(.system(size: 11)).padding(9).contentShape(Rectangle())
                                    }.buttonStyle(.plain).help(store.root.appendingPathComponent(folder).path)
                                }
                            }
                        }.frame(maxHeight: 260)
                    }.padding(16).frame(width: 310)
                    .productInterfaceScale()
                }
        }.onChange(of: store.selection) { _, _ in showingFolders = false }
    }
}
