import SwiftUI

struct DeletedRecordsView: View {
    let records: [DeletedRecord]
    let categories: [Category]
    let isPhotos: Bool
    let onClose: () -> Void
    @State private var search = ""

    private func matchingRecords(at now: Date) -> [DeletedRecord] {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return records.filter { record in
            guard now.timeIntervalSince(record.deletedAt) < DeletedArchive.retention else { return false }
            return term.isEmpty || record.item.filename.localizedCaseInsensitiveContains(term)
                || record.item.notes.localizedCaseInsensitiveContains(term)
                || record.item.labels.values.joined().contains { $0.localizedCaseInsensitiveContains(term) }
        }.sorted { $0.deletedAt > $1.deletedAt }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let visible = matchingRecords(at: context.date)
            VStack(spacing: 0) {
                UtilityPanelHeader(title: "최근 삭제 기록", symbol: "clock.arrow.circlepath", onClose: onClose)
                    .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 18)
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("파일명 · 사람 · 태그 검색", text: $search)
                        .textFieldStyle(.plain)
                        .accessibilityLabel("삭제 기록 검색")
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).help("검색 지우기").accessibilityLabel("검색 지우기")
                    }
                    Text("\(visible.count)").monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 13).padding(.vertical, 11)
                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
                .padding(.horizontal, 24).padding(.bottom, 16)

                if visible.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: search.isEmpty ? "checkmark.circle" : "magnifyingglass")
                            .font(.system(size: 31, weight: .light)).foregroundStyle(GalleryTheme.accent.opacity(0.8))
                        Text(search.isEmpty ? "보관 중인 삭제 기록이 없어요" : "일치하는 기록이 없어요")
                            .font(.system(size: 14, weight: .medium))
                        if search.isEmpty {
                            Text("사라진 항목의 별점과 속성을 잠시 보관합니다.")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 8) {
                            ForEach(visible, id: \.item.id) { record in
                                DeletedRecordRow(record: record, categories: categories, isPhotos: isPhotos, now: context.date)
                            }
                        }
                        .padding(.horizontal, 24).padding(.bottom, 18)
                    }
                }

                HStack(spacing: 7) {
                    Image(systemName: "info.circle").foregroundStyle(GalleryTheme.accent.opacity(0.8))
                    Text("분류 기록만 7일 보관 · 원본 복구는 \(isPhotos ? "사진 앱" : "Finder 휴지통")에서")
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 11))
                .padding(.horizontal, 24).padding(.vertical, 16)
                .background(.primary.opacity(0.025))
            }
        }
        .frame(width: 650, height: 560)

        .background(GalleryTheme.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.09)))
        .onExitCommand(perform: onClose)
    }
}

private struct DeletedRecordRow: View {
    let record: DeletedRecord
    let categories: [Category]
    let isPhotos: Bool
    let now: Date
    @State private var expanded = false

    private var expiry: Date { record.deletedAt.addingTimeInterval(DeletedArchive.retention) }
    private var remainingDays: Int { min(7, max(1, Int(ceil(expiry.timeIntervalSince(now) / 86_400)))) }
    private var properties: [Category] { categories.filter { $0.kind != .rating && !record.item.values(for: $0).isEmpty } }
    private var folder: String {
        if isPhotos { return "Apple 사진 보관함" }
        return record.item.folderPath.isEmpty ? "선택한 폴더" : record.item.folderPath.replacingOccurrences(of: "/", with: " › ")
    }
    private var compactLabels: String {
        properties.flatMap { record.item.values(for: $0) }.prefix(4).joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() } } label: {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: record.item.kind == .video ? "film" : "photo")
                        .font(.system(size: 17, weight: .light)).foregroundStyle(GalleryTheme.accent)
                        .frame(width: 34, height: 34)
                        .background(GalleryTheme.accent.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 6) {
                        Text((record.item.filename as NSString).lastPathComponent)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1).truncationMode(.middle)
                        HStack(spacing: 5) {
                            Image(systemName: isPhotos ? "photo.stack" : "folder").font(.system(size: 10))
                            Text(folder).lineLimit(1).truncationMode(.middle)
                        }.font(.system(size: 11)).foregroundStyle(.secondary)
                        if record.item.rating > 0 || !compactLabels.isEmpty {
                            HStack(spacing: 8) {
                                if record.item.rating > 0 {
                                    Label("\(record.item.rating)", systemImage: "star.fill")
                                        .foregroundStyle(GalleryTheme.accent)
                                }
                                if !compactLabels.isEmpty {
                                    Text(compactLabels).lineLimit(1).foregroundStyle(.secondary)
                                }
                            }.font(.system(size: 11))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 7) {
                        Text("\(remainingDays)일 남음")
                            .font(.system(size: 10, weight: .medium)).monospacedDigit()
                            .foregroundStyle(remainingDays == 1 ? Color.orange.opacity(0.9) : GalleryTheme.accent)
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(.primary.opacity(0.045), in: Capsule())
                        HStack(spacing: 7) {
                            Text(record.deletedAt, format: .dateTime.month().day())
                            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                                .rotationEffect(.degrees(expanded ? 180 : 0))
                        }.font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle()).padding(13)
            }
            .buttonStyle(.plain)
            .help("분류 기록 보기 · 보관 기한 \(expiry.formatted(date: .abbreviated, time: .shortened))")
            .accessibilityLabel("\((record.item.filename as NSString).lastPathComponent), 분류 기록 \(remainingDays)일 남음")
            .accessibilityValue(expanded ? "펼침" : "접힘")
            if expanded {
                VStack(alignment: .leading, spacing: 10) {
                    Divider().overlay(.primary.opacity(0.04))
                    HStack(alignment: .firstTextBaseline) {
                        Label("별점", systemImage: "star").frame(width: 92, alignment: .leading).foregroundStyle(.secondary)
                        Text(record.item.rating == 0 ? "없음" : "\(record.item.rating)점")
                    }
                    ForEach(properties) { property in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Label(property.name, systemImage: property.symbol)
                                .frame(width: 92, alignment: .leading).foregroundStyle(.secondary)
                            Text(record.item.values(for: property).joined(separator: " · "))
                                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }
                    }
                    if !record.item.notes.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            Label("메모", systemImage: "text.alignleft").frame(width: 92, alignment: .leading).foregroundStyle(.secondary)
                            Text(record.item.notes).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }
                    }
                    Text("기록 삭제 예정 · \(expiry.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 10)).foregroundStyle(.tertiary).padding(.top, 2)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 14).padding(.bottom, 14)
            }
        }
        .background(GalleryTheme.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.045)))
    }
}

struct ShortcutHelpView: View {
    let onClose: () -> Void
    @AppStorage(GalleryPreferences.videoSkipSecondsKey) private var skipSeconds = GalleryPreferences.defaultVideoSkipSeconds

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            UtilityPanelHeader(title: "단축키", symbol: "keyboard", onClose: onClose)
            ScrollView {
            VStack(spacing: 12) {
                ShortcutSection(title: "목록", symbol: "square.grid.2x2") {
                    ShortcutRow(title: "선택 이동", detail: "하나 선택 시", keys: ["← ↑ ↓ →"])
                    ShortcutRow(title: "별점", detail: "하나 선택 시 · 0은 지우기", keys: ["0–5"])
                    ShortcutRow(title: "현재 목록 모두 선택", keys: ["⌘", "A"])
                    ShortcutRow(title: "미리보기", keys: ["Space"])
                    ShortcutRow(title: "삭제", keys: ["Delete"])
                    ShortcutRow(title: "실행 취소 / 다시 실행", keys: ["⌘ Z", "⇧ ⌘ Z"])
                }
                ShortcutSection(title: "미리보기", symbol: "arrow.up.left.and.arrow.down.right") {
                    ShortcutRow(title: "별점 · 0은 지우기", keys: ["0–5"])
                    ShortcutRow(title: "이전 / 다음", keys: [",", "."])
                    ShortcutRow(title: "목록의 방향대로 이동", keys: ["⌘", "← ↑ ↓ →"])
                    ShortcutRow(title: "닫기", keys: ["Esc"])
                }
                ShortcutSection(title: "영상", symbol: "play.rectangle") {
                    ShortcutRow(title: "\(GalleryPreferences.validVideoSkipSeconds(skipSeconds))초 뒤로 / 앞으로", keys: ["←", "→"])
                    ShortcutRow(title: "음량 5% 조절", keys: ["↑", "↓"])
                    ShortcutRow(title: "재생 / 일시정지", keys: ["Space"])
                }
            }
            }
        }
        .padding(24)
        .frame(width: 560, height: 620)

        .background(GalleryTheme.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.primary.opacity(0.09)))
        .onExitCommand(perform: onClose)
    }
}

private struct UtilityPanelHeader: View {
    let title: String
    let symbol: String
    let onClose: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 20, weight: .light)).foregroundStyle(GalleryTheme.accent)
            Text(title).font(.system(size: 19, weight: .semibold))
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary).frame(width: 28, height: 28)
                    .background(.primary.opacity(0.055), in: Circle())
            }
            .buttonStyle(.plain).keyboardShortcut(.cancelAction)
            .help("닫기 · Esc").accessibilityLabel("닫기")
        }
    }
}

private struct ShortcutSection<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(GalleryTheme.accent)
            VStack(spacing: 9, content: content)
        }
        .padding(15)
        .background(GalleryTheme.panel, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.045)))
    }
}

private struct ShortcutRow: View {
    let title: String
    var detail: String? = nil
    let keys: [String]
    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12))
                if let detail { Text(detail).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            HStack(spacing: 4) {
                ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                    Text(key).font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.primary.opacity(0.82))
                        .padding(.horizontal, 7).frame(minWidth: 24, minHeight: 23)
                        .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.08)))
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}
