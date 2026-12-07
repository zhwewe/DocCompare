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
            HStack(spacing: 0) {
                header(title: leftTitle, systemImage: "doc.text", tint: .blue)
                    .frame(maxWidth: .infinity)
                Divider()
                header(title: rightTitle, systemImage: "doc.text", tint: .green)
                    .frame(maxWidth: .infinity)
            }
            .background(Color(nsColor: .controlBackgroundColor).opacity(0.65))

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

    private func columnWidth(in geo: GeometryProxy) -> CGFloat {
        max(360, (geo.size.width - 1) / 2)
    }

    private func header(title: String, systemImage: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 5)
                    .fill(tint.opacity(0.14))
                    .frame(width: 20, height: 20)
                Image(systemName: systemImage)
                    .font(.system(size: 11))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(.system(size: 11, weight: .semibold))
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
                DiffLineRow(line: line, side: side, isHighlighted: highlightIndex == index)
                    .id(line.id)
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

    private var markerColor: Color {
        switch line.type {
        case .equal:   return Color.clear
        case .changed: return Color.orange
        case .added:   return side == .right ? Color.green : Color.clear
        case .removed: return side == .left ? Color.red : Color.clear
        }
    }

    private var rowBackground: Color {
        if isHighlighted { return Color.accentColor.opacity(0.20) }
        switch line.type {
        case .equal:
            return Color.clear
        case .changed:
            return Color.orange.opacity(0.09)
        case .added:
            return side == .right ? Color.green.opacity(0.12) : Color.gray.opacity(0.05)
        case .removed:
            return side == .left ? Color.red.opacity(0.10) : Color.gray.opacity(0.05)
        }
    }

    private var inlineHighlight: Color {
        side == .left ? Color.red.opacity(0.26) : Color.green.opacity(0.26)
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Rectangle()
                .fill(markerColor)
                .frame(width: 3)

            Text(entry?.number.formatted() ?? "")
                .frame(width: 40, alignment: .trailing)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.trailing, 9)

            if let entry {
                HStack(spacing: 0) {
                    ForEach(Array(segments(for: entry.text, other: otherText).enumerated()), id: \.offset) { _, segment in
                        Text(segment.text.isEmpty ? " " : segment.text)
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
        .padding(.vertical, 2)
        .padding(.trailing, 8)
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
