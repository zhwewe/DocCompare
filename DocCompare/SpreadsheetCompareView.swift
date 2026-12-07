import SwiftUI

struct SpreadsheetCompareView: View {
    let diff: WorkbookDiff
    let onRemap: ([String: String]) -> Void

    @State private var selectedPairID: UUID?
    @State private var currentDiffIndex = 0
    @State private var showPairingEditor = false
    @State private var manualPairs: [String: String] = [:]
    @AppStorage("DocCompare.onlyDifferences") private var onlyDifferences = false

    private var selectedPair: SheetPair? {
        diff.pairs.first { $0.id == selectedPairID } ?? diff.pairs.first
    }

    private var displayRows: [DisplayRow] {
        guard let pair = selectedPair else { return [] }
        return onlyDifferences ? pair.rows.filter { $0.hasDiff } : pair.rows
    }

    private var highlightedRowID: UUID? {
        guard let pair = selectedPair, !pair.diffs.isEmpty else { return nil }
        let target = pair.diffs[min(currentDiffIndex, pair.diffs.count - 1)]
        return displayRows.first { $0.index == target.row }?.id
    }

    private var leftSheetNames: [String] {
        diff.pairs.compactMap { $0.kind == .onlyRight ? nil : $0.leftName }
    }

    private var rightSheetNames: [String] {
        diff.pairs.compactMap { $0.kind == .onlyLeft ? nil : $0.rightName }
    }

    var body: some View {
        HSplitView {
            sidebar
            mainArea
        }
        .frame(minWidth: 880, minHeight: 460)
    }

    // MARK: 侧栏

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
                Text("工作表")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    showPairingEditor.toggle()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                .help("手动配对工作表")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)

            Divider()

            ScrollView {
                VStack(spacing: 3) {
                    ForEach(diff.pairs) { pair in
                        Button {
                            selectedPairID = pair.id
                            currentDiffIndex = 0
                        } label: {
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(statusColor(pair))
                                    .frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(pair.title)
                                        .font(.system(size: 11, weight: .medium))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Text("\(pair.kind.label) · \(pair.diffCount) 处差异")
                                        .font(.system(size: 9))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(pair.id == selectedPair?.id
                                          ? Color.accentColor.opacity(0.12)
                                          : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
            }

            if showPairingEditor {
                Divider()
                pairingEditor
            }
        }
        .frame(width: 208)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.35))
    }

    private func statusColor(_ pair: SheetPair) -> Color {
        if pair.kind == .onlyLeft || pair.kind == .onlyRight { return .gray }
        if pair.kind == .renamed { return .blue }
        return pair.diffCount == 0 ? .green : .orange
    }

    private var pairingEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("手动配对")
                .font(.system(size: 11, weight: .semibold))
            ForEach(leftSheetNames, id: \.self) { name in
                HStack(spacing: 4) {
                    Text(name)
                        .font(.system(size: 10))
                        .lineLimit(1)
                        .frame(maxWidth: 74, alignment: .leading)
                    Picker("", selection: Binding(
                        get: { manualPairs[name] ?? "" },
                        set: { newValue in
                            if newValue.isEmpty {
                                manualPairs.removeValue(forKey: name)
                            } else {
                                manualPairs[name] = newValue
                            }
                        }
                    )) {
                        Text("自动").tag("")
                        ForEach(rightSheetNames, id: \.self) { rightName in
                            Text(rightName).tag(rightName)
                        }
                    }
                    .frame(width: 96)
                }
            }
            Button {
                onRemap(manualPairs)
                showPairingEditor = false
            } label: {
                Text("应用配对")
                    .font(.system(size: 10))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(8)
    }

    // MARK: 主区域

    private var mainArea: some View {
        VStack(spacing: 0) {
            if let pair = selectedPair {
                sheetToolbar(pair: pair)
                Divider()

                if pair.rows.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "tablecells")
                            .font(.system(size: 38))
                            .foregroundStyle(.secondary.opacity(0.5))
                        Text(pair.kind == .onlyLeft || pair.kind == .onlyRight
                             ? "此工作表仅存在于一侧" : "此工作表为空")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    gridView(pair: pair)
                    Divider()
                    differenceList(pair: pair)
                }
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "tablecells")
                        .font(.system(size: 38))
                        .foregroundStyle(.secondary.opacity(0.5))
                    Text("工作簿中没有工作表")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func sheetToolbar(pair: SheetPair) -> some View {
        HStack(spacing: 10) {
            Image(systemName: pair.kind == .onlyLeft || pair.kind == .onlyRight
                  ? "exclamationmark.triangle" : "tablecells")
                .font(.system(size: 12))
                .foregroundStyle(statusColor(pair))

            Text("\(pair.leftName) ↔ \(pair.rightName)")
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)

            Text(pair.matchedBy)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))

            Spacer(minLength: 8)

            Toggle(isOn: $onlyDifferences) {
                Label("只看差异", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 11))
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            Divider().frame(height: 18)

            HStack(spacing: 4) {
                Button {
                    moveDifference(-1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.borderless)
                .disabled(pair.diffs.isEmpty)

                Text(pair.diffs.isEmpty
                     ? "0 / 0"
                     : "\(currentDiffIndex + 1) / \(pair.diffs.count)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 54)

                Button {
                    moveDifference(1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.borderless)
                .disabled(pair.diffs.isEmpty)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    private func moveDifference(_ direction: Int) {
        guard let pair = selectedPair, !pair.diffs.isEmpty else { return }
        currentDiffIndex = (currentDiffIndex + direction + pair.diffs.count) % pair.diffs.count
    }

    // MARK: 网格

    private func gridView(pair: SheetPair) -> some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical]) {
                    VStack(spacing: 0) {
                        HStack(spacing: 0) {
                            gridHeader(
                                title: "原表 · \(pair.leftName)",
                                headers: pair.columnHeaders.map { $0.0 },
                                width: gridWidth(in: geo, pair: pair)
                            )
                            Divider()
                            gridHeader(
                                title: "新表 · \(pair.rightName)",
                                headers: pair.columnHeaders.map { $0.1 },
                                width: gridWidth(in: geo, pair: pair)
                            )
                        }
                        Divider()
                        HStack(alignment: .top, spacing: 0) {
                            gridColumn(
                                pair: pair,
                                rows: displayRows,
                                side: .left,
                                width: gridWidth(in: geo, pair: pair)
                            )
                            Divider()
                            gridColumn(
                                pair: pair,
                                rows: displayRows,
                                side: .right,
                                width: gridWidth(in: geo, pair: pair)
                            )
                        }
                    }
                }
                .onChange(of: highlightedRowID) { newID in
                    guard let newID else { return }
                    withAnimation(.easeInOut(duration: 0.18)) {
                        proxy.scrollTo(newID, anchor: .center)
                    }
                }
            }
        }
    }

    private func gridWidth(in geo: GeometryProxy, pair: SheetPair) -> CGFloat {
        let needed = 58 + 112 * CGFloat(max(1, pair.columnHeaders.count))
        return max((geo.size.width - 1) / 2, needed)
    }

    private func gridHeader(title: String, headers: [String], width: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                Image(systemName: "doc.text")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)

            HStack(spacing: 0) {
                Text("#")
                    .font(.system(size: 9, weight: .semibold))
                    .frame(width: 38, alignment: .trailing)
                    .padding(.trailing, 6)
                ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                    Text(header)
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 112, alignment: .leading)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 6)
                    Divider()
                }
            }
            .foregroundStyle(.secondary)
            .padding(.bottom, 4)
        }
        .frame(width: width, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
    }

    private func gridColumn(pair: SheetPair,
                            rows: [DisplayRow],
                            side: DiffSide,
                            width: CGFloat) -> some View {
        LazyVStack(spacing: 0) {
            ForEach(rows) { row in
                HStack(spacing: 0) {
                    Text((side == .left ? row.leftNumber : row.rightNumber).map { String($0) } ?? "")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .frame(width: 38, alignment: .trailing)
                        .padding(.trailing, 6)

                    let cells = side == .left ? row.leftCells : row.rightCells
                    ForEach(Array(cells.enumerated()), id: \.offset) { colIndex, item in
                        cellView(item, diff: pair.diffs.first(where: {
                            $0.row == row.index && $0.col == colIndex
                        }))
                        Divider()
                    }
                }
                .id(row.id)
            }
        }
        .frame(width: width, alignment: .leading)
    }

    private func cellView(_ item: DisplayCell, diff: CellDiff?) -> some View {
        Text(item.cell.displayText)
            .font(.system(size: 11, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(width: 112, alignment: .leading)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(cellBackground(item.kinds))
            .help(cellHelp(diff: diff, kinds: item.kinds))
    }

    private func cellBackground(_ kinds: [CellChangeKind]) -> Color {
        guard let first = kinds.first else { return Color.clear }
        switch first {
        case .value:       return Color.orange.opacity(0.20)
        case .formula:     return Color.blue.opacity(0.18)
        case .typeChange:  return Color.purple.opacity(0.20)
        case .addedRow:    return Color.green.opacity(0.18)
        case .removedRow:  return Color.red.opacity(0.18)
        }
    }

    private func cellHelp(diff: CellDiff?, kinds: [CellChangeKind]) -> String {
        guard let diff else { return "" }
        return "\(diff.kinds.map { $0.label }.joined(separator: " / "))\n旧：\(diff.oldText)\n新：\(diff.newText)"
    }

    // MARK: 差异清单

    private func differenceList(pair: SheetPair) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text("差异清单")
                    .font(.system(size: 10, weight: .semibold))
                Text("\(pair.diffs.count) 项")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                Spacer()

                HStack(spacing: 10) {
                    legendDot(Color.orange, "值")
                    legendDot(Color.blue, "公式")
                    legendDot(Color.purple, "类型")
                    legendDot(Color.green, "新增")
                    legendDot(Color.red, "删除")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)

            Divider()

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(pair.diffs.enumerated()), id: \.element.id) { index, item in
                        Button {
                            currentDiffIndex = index
                        } label: {
                            HStack(spacing: 6) {
                                Text(item.address)
                                    .font(.system(size: 10, design: .monospaced))
                                    .frame(width: 52, alignment: .leading)
                                Text(item.kinds.map { $0.label }.joined(separator: "/"))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 88, alignment: .leading)
                                Text(item.oldText)
                                    .font(.system(size: 10))
                                    .lineLimit(1)
                                    .frame(maxWidth: 160, alignment: .leading)
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                Text(item.newText)
                                    .font(.system(size: 10))
                                    .lineLimit(1)
                                    .frame(maxWidth: 160, alignment: .leading)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(index == currentDiffIndex
                                        ? Color.accentColor.opacity(0.12)
                                        : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(height: 148)
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 3) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
    }
}
