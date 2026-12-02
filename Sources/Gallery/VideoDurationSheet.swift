import SwiftUI

struct VideoDurationSheet: View {
    @Environment(\.dismiss) private var dismiss
    let current: VideoDurationRange?
    let apply: (VideoDurationRange) -> Void
    @State private var minimumMinutes = ""
    @State private var minimumSeconds = ""
    @State private var maximumMinutes = ""
    @State private var maximumSeconds = ""
    @FocusState private var inputFocused: Bool

    private var inputError: String? {
        do { _ = try inputRange(); return nil }
        catch { return error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("영상 길이 직접 지정").font(.system(size: 20, weight: .semibold))
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("최소 시간").font(.system(size: 11)).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("0", text: $minimumMinutes).textFieldStyle(.roundedBorder).focused($inputFocused).onSubmit(save)
                            .accessibilityLabel("최소 시간의 분")
                        Text("분").foregroundStyle(.secondary)
                        TextField("0", text: $minimumSeconds).textFieldStyle(.roundedBorder).onSubmit(save)
                            .accessibilityLabel("최소 시간의 초")
                        Text("초부터").foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text("최대 시간").font(.system(size: 11)).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        TextField("0", text: $maximumMinutes).textFieldStyle(.roundedBorder).onSubmit(save)
                            .accessibilityLabel("최대 시간의 분")
                        Text("분").foregroundStyle(.secondary)
                        TextField("0", text: $maximumSeconds).textFieldStyle(.roundedBorder).onSubmit(save)
                            .accessibilityLabel("최대 시간의 초")
                        Text("초까지").foregroundStyle(.secondary)
                    }
                }
            }
            Text("분과 초를 나누어 입력하세요. 초는 0~59입니다.\n한쪽의 분·초를 모두 비우면 그쪽은 제한이 없습니다.\n직접 지정한 최소·최대 시간은 모두 포함합니다.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let inputError, [minimumMinutes, minimumSeconds, maximumMinutes, maximumSeconds].contains(where: { !$0.isEmpty }) {
                Text(inputError).font(.system(size: 11)).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("취소") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("적용", action: save).keyboardShortcut(.defaultAction).disabled(inputError != nil)
            }
        }.padding(28).frame(width: 390)
            .onAppear {
                if let current {
                    let lower = VideoDurationRange.timeComponents(current.minimum)
                    minimumMinutes = lower.minutes; minimumSeconds = lower.seconds
                    if let maximum = current.maximum {
                        let upper = VideoDurationRange.timeComponents(maximum)
                        maximumMinutes = upper.minutes; maximumSeconds = upper.seconds
                    }
                }
                inputFocused = true
            }
    }

    private func save() {
        guard let range = try? inputRange() else { return }
        apply(range)
        dismiss()
    }

    private func inputRange() throws -> VideoDurationRange {
        try VideoDurationRange.custom(minimumMinutes: minimumMinutes, minimumSeconds: minimumSeconds,
                                      maximumMinutes: maximumMinutes, maximumSeconds: maximumSeconds)
    }
}
