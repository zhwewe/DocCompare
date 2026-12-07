import SwiftUI

/// 统一视图：单栏按序展示差异，修改行拆成「−旧 / +新」两行。
struct UnifiedView: View {
    let lines: [DiffLine]
    let highlightIndex: Int?
    let title: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color(nsColor: .controlBackgroundColor))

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
                .onChange(of: highlightIndex) { _, newIndex in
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
                    text: line.left?.text ?? "",
                    background: .clear)

            case .changed:
                row(leftNo: line.left?.number,
                    rightNo: nil,
                    marker: "−",
                    text: line.left?.text ?? "",
                    background: Color.red.opacity(0.12))
                row(leftNo: nil,
                    rightNo: line.right?.number,
                    marker: "+",
                    text: line.right?.text ?? "",
                    background: Color.green.opacity(0.12))

            case .removed:
                row(leftNo: line.left?.number,
                    rightNo: nil,
                    marker: "−",
                    text: line.left?.text ?? "",
                    background: Color.red.opacity(0.12))

            case .added:
                row(leftNo: nil,
                    rightNo: line.right?.number,
                    marker: "+",
                    text: line.right?.text ?? "",
                    background: Color.green.opacity(0.12))
            }
        }
        .background(isHighlighted ? Color.accentColor.opacity(0.22) : Color.clear)
    }

    private func row(leftNo: Int?,
                     rightNo: Int?,
                     marker: String,
                     text: String,
                     background: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(leftNo?.formatted() ?? "")
                .frame(width: 38, alignment: .trailing)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)

            Text(rightNo?.formatted() ?? "")
                .frame(width: 38, alignment: .trailing)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)

            Text(marker)
                .frame(width: 14, alignment: .center)
                .font(.system(size: 12, weight: .bold, design: .monospaced))
                .foregroundStyle(marker == "+" ? Color.green : (marker == "−" ? Color.red : Color.secondary))

            Text(text.isEmpty ? " " : text)
                .font(.system(size: 12.5, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
        .padding(.vertical, 1.5)
        .padding(.horizontal, 8)
        .background(background)
    }
}
