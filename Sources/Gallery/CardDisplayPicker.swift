import AppUpdates
import SwiftUI

struct CardDisplayOptions: RawRepresentable {
    // Save only hidden fields so new properties start visible. UUIDs survive renames.
    private var hidden: Set<String>
    init(rawValue: String = "") {
        hidden = Set(rawValue.split(separator: ",").map(String.init))
    }
    var rawValue: String { hidden.sorted().joined(separator: ",") }

    enum Field: String, CaseIterable, Identifiable {
        case name, fileExtension, rating, duration, properties
        var id: Self { self }
        var title: String {
            switch self {
            case .name: "파일 이름"
            case .fileExtension: "확장자"
            case .rating: "별점"
            case .duration: "영상 길이"
            case .properties: "특성"
            }
        }
    }

    subscript(_ field: Field) -> Bool {
        get { !hidden.contains(field.rawValue) }
        set { setVisible(newValue, key: field.rawValue) }
    }

    subscript(property id: UUID) -> Bool {
        get { !hidden.contains(id.uuidString) }
        set { setVisible(newValue, key: id.uuidString) }
    }

    private mutating func setVisible(_ visible: Bool, key: String) {
        if visible { hidden.remove(key) } else { hidden.insert(key) }
    }
}

struct CardDisplayPicker: View {
    @Binding var options: CardDisplayOptions
    let properties: [Category]
    let hasRating: Bool
    @State private var isPresented = false

    var body: some View {
        Button { isPresented.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.grid.2x2")
                Text("표시 항목")
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(GalleryTheme.accent)
            .padding(.horizontal, 10).frame(height: 28)
            .background(GalleryTheme.accent.opacity(isPresented ? 0.16 : 0.09), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("미디어 카드에 표시할 항목 선택")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                Text("카드에 표시").font(.headline).padding(.horizontal, 14).padding(.vertical, 12)
                Divider()
                VStack(spacing: 0) {
                    row(CardDisplayOptions.Field.name.title, icon: "textformat", visible: $options[.name])
                    row(CardDisplayOptions.Field.fileExtension.title, icon: "doc", visible: $options[.fileExtension])
                    if hasRating { row(CardDisplayOptions.Field.rating.title, icon: "star", visible: $options[.rating]) }
                    row(CardDisplayOptions.Field.duration.title, icon: "clock", visible: $options[.duration])
                }
                .padding(6)
                if !properties.isEmpty {
                    Divider()
                    row(CardDisplayOptions.Field.properties.title, icon: "tag", visible: $options[.properties])
                        .padding(.horizontal, 6).padding(.top, 6)
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(properties) { property in
                                row(property.name, icon: property.symbol, visible: $options[property: property.id])
                            }
                        }
                        .padding(.leading, 17)
                        .disabled(!options[.properties])
                        .opacity(options[.properties] ? 1 : 0.55)
                    }
                    .frame(height: CGFloat(min(properties.count, 5)) * 30)
                    .padding(.horizontal, 6).padding(.bottom, 6)
                }
            }
            .frame(width: 220)
            .background(GalleryTheme.panel)
            .productInterfaceScale()
        }
    }

    private func row(_ title: String, icon: String, visible: Binding<Bool>) -> some View {
        Toggle(isOn: visible) {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 18)
                Text(title).lineLimit(1).truncationMode(.tail)
            }
        }
        .toggleStyle(CardDisplayCheckStyle())
        .accessibilityLabel(title)
        .help(title)
    }
}

private struct CardDisplayCheckStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack {
                configuration.label
                Spacer(minLength: 8)
                Image(systemName: configuration.isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(configuration.isOn ? GalleryTheme.accent : .secondary)
                    .accessibilityHidden(true)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
