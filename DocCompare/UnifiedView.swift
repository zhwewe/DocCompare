import SwiftUI

/// 统一视图：单栏按序展示差异，修改行拆成「−旧 / +新」两行。
struct UnifiedView: View {
    let lines: [DiffLine]
    let highlightIndex: Int?
    let title: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(Color.accentColor.opacity(0.14))
                        .frame(width: 20, height: 20)
                    Image(systemName: "rectangle")
                        .font(.system(size: 11))
                        .foregroundStyle(Color.accentColor)
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))

            Divider()

            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                            UnifiedLineRow(line: line, isHighlighted: highlightIndex == index)
                                .id(line.id)
                        }
                    }
                    .frame(minWidth: 480, alignment: .leading)
                }
                .onChange(of: highlightIndex) { newIndex in
                    guard let newIndex, newIndex < lines.count else { return }
                    withAnimation(.easeInOut(duration: 0.18)) {
                        proxy.scrollTo(lines[newIndex].id, anchor: .center)
                    }
                }
            }
        }
    }
}

// MARK: - 统一视图单行

struct UnifiedLineRow: View {
    let line: DiffLine
    let isHighlighted: Bool

    var body: some View {
        VStack(spacing: 0) {
            switch line.type {
            case .equal:
                row(leftNo: line.left?.number,
                    rightNo: line.right?.number,
                    marker: " ",
                    markerColor: .clear,
                    hasMarker: false,
                    text: line.left?.text ?? "",
                    background: .clear)

            case .changed:
                row(leftNo: line.left?.number,
                    rightNo: nil,
                    marker: "−",
                    markerColor: .red,
                    hasMarker: true,
                    text: line.left?.text ?? "",
                    background: Color.red.opacity(0.11))
                row(leftNo: nil,
                    rightNo: line.right?.number,
                    marker: "+",
                    markerColor: .green,
                    hasMarker: true,
                    text: line.right?.text ?? "",
                    background: Color.green.opacity(0.11))

            case .removed:
                row(leftNo: line.left?.number,
                    rightNo: nil,
                    marker: "−",
                    markerColor: .red,
                    hasMarker: true,
                    text: line.left?.text ?? "",
                    background: Color.red.opacity(0.11))

            case .added:
                row(leftNo: nil,
                    rightNo: line.right?.number,
                    marker: "+",
                    markerColor: .green,
                    hasMarker: true,
                    text: line.right?.text ?? "",
                    background: Color.green.opacity(0.11))
            }
        }
        .background(isHighlighted ? Color.accentColor.opacity(0.20) : Color.clear)
    }

    private func row(leftNo: Int?,
                     rightNo: Int?,
                     marker: String,
                     markerColor: Color,
                     hasMarker: Bool,
                     text: String,
                     background: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Rectangle()
                .fill(markerColor)
                .frame(width: 3)

            Text(leftNo?.formatted() ?? "")
                .frame(width: 38, alignment: .trailing)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.trailing, 6)

            Text(rightNo?.formatted() ?? "")
                .frame(width: 38, alignment: .trailing)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.trailing, 8)

            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(markerColor.opacity(hasMarker ? 0.18 : 0))
                    .frame(width: 16, height: 16)
                Text(marker)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(hasMarker ? markerColor : Color.secondary)
            }
            .padding(.trailing, 8)

            Text(text.isEmpty ? " " : text)
                .font(.system(size: 12.5, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.vertical, 2)
        .padding(.trailing, 8)
        .background(background)
    }
}
