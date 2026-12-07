import SwiftUI

enum DiffSide {
    case left
    case right
}

/// 并排双栏视图：两栏放在同一个 ScrollView 中，天然保证行对齐与滚动同步。
struct SideBySideView: View {
    let lines: [DiffLine]
    let highlightIndex: Int?
    let leftTitle: String
    let rightTitle: String

    var body: some View {
        VStack(spacing: 0) {
            // 固定表头
            HStack(spacing: 0) {
                header(title: leftTitle, systemImage: "doc.text")
                    .frame(maxWidth: .infinity)
                Divider()
                header(title: rightTitle, systemImage: "doc.text")
                    .frame(maxWidth: .infinity)
            }
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            GeometryReader { geo in
                ScrollViewReader { proxy in
                    ScrollView([.horizontal, .vertical]) {
                        HStack(alignment: .top, spacing: 0) {
                            column(side: .left, width: columnWidth(in: geo))
                            Divider()
                            column(side: .right, width: columnWidth(in: geo))
                        }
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

    private func columnWidth(in geo: GeometryProxy) -> CGFloat {
        max(360, (geo.size.width - 1) / 2)
    }

    private func header(title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func column(side: DiffSide, width: CGFloat) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                if side == .left {
                    DiffLineRow(line: line, side: side, isHighlighted: highlightIndex == index)
                        .id(line.id)
                } else {
                    DiffLineRow(line: line, side: side, isHighlighted: highlightIndex == index)
                }
            }
        }
        .frame(width: width, alignment: .leading)
    }
}

// MARK: - 单行

struct DiffLineRow: View {
    let line: DiffLine
    let side: DiffSide
    let isHighlighted: Bool

    private var entry: LineEntry? {
        side == .left ? line.left : line.right
    }

    private var otherText: String? {
        switch side {
        case .left:  return line.right?.text
        case .right: return line.left?.text
        }
    }

    private var rowBackground: Color {
        if isHighlighted { return Color.accentColor.opacity(0.22) }
        switch line.type {
        case .equal:
            return Color.clear
        case .changed:
            return Color.orange.opacity(0.13)
        case .added:
            return side == .right ? Color.green.opacity(0.16) : Color.gray.opacity(0.07)
        case .removed:
            return side == .left ? Color.red.opacity(0.14) : Color.gray.opacity(0.07)
        }
    }

    private var inlineHighlight: Color {
        side == .left ? Color.red.opacity(0.24) : Color.green.opacity(0.24)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(entry?.number.formatted() ?? "")
                .frame(width: 42, alignment: .trailing)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)

            if let entry {
                HStack(spacing: 0) {
                    ForEach(Array(segments(for: entry.text, other: otherText).enumerated()), id: \.offset) { _, segment in
                        Text(segment.text)
                            .font(.system(size: 12.5, design: .monospaced))
                            .lineLimit(1)
                            .background(segment.highlight ? inlineHighlight : Color.clear)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            } else {
                Text(" ")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, 1.5)
        .padding(.horizontal, 8)
        .background(rowBackground)
    }

    /// 将 changed 行拆成「相同前缀 / 差异 / 相同后缀」三段，做行内细粒度高亮。
    private func segments(for text: String, other: String?) -> [(text: String, highlight: Bool)] {
        guard line.type == .changed, let other else {
            return [(text, false)]
        }

        let affix = side == .left
            ? DiffEngine.commonAffix(left: text, right: other)
            : DiffEngine.commonAffix(left: other, right: text)

        let chars = Array(text)
        let prefix = min(affix.prefix, chars.count)
        let suffixStart = max(prefix, chars.count - affix.suffix)

        var result: [(text: String, highlight: Bool)] = []
        if prefix > 0 {
            result.append((String(chars[0..<prefix]), false))
        }
        if suffixStart > prefix {
            result.append((String(chars[prefix..<suffixStart]), true))
        }
        if suffixStart < chars.count {
            result.append((String(chars[suffixStart...]), false))
        }
        return result.isEmpty ? [("", false)] : result
    }
}
