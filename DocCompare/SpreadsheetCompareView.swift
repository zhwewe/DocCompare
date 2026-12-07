import SwiftUI

private let rowHeight: CGFloat = 22
private let gutterWidth: CGFloat = 42
private let panelCorner: CGFloat = 8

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

    // MARK: - 侧栏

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

    // MARK: - 主区域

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

            if pair.hiddenRowCount > 0 || pair.hiddenColumnCount > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 9))
                    Text("已隐藏 \(pair.hiddenRowCount) 空行 · \(pair.hiddenColumnCount) 空列")
                        .font(.system(size: 9))
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            }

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

    // MARK: - 配色

    private func accent(_ side: DiffSide) -> Color {
        side == .left
            ? Color(red: 0.24, green: 0.50, blue: 0.92)
            : Color(red: 0.58, green: 0.34, blue: 0.85)
    }

    /// 单元格底色：左侧统一红系（旧值），右侧统一绿系（新值）
    private func cellTint(_ kinds: [CellChangeKind], side: DiffSide) -> Color {
        guard !kinds.isEmpty else { return .clear }
        if kinds.contains(.addedRow) {
            return side == .right ? Color.green.opacity(0.16) : .clear
        }
        if kinds.contains(.removedRow) {
            return side == .left ? Color.red.opacity(0.16) : .clear
        }
        return side == .left ? Color.red.opacity(0.12) : Color.green.opacity(0.15)
    }

    /// 行首色条：按最显著的变更类型
    private func markerColor(_ kind: CellChangeKind?, side: DiffSide) -> Color {
        guard let kind else { return .clear }
        switch kind {
        case .value:      return .orange
        case .formula:    return .blue
        case .typeChange: return .purple
        case .addedRow:   return side == .right ? .green : .clear
        case .removedRow: return side == .left ? .red : .clear
        }
    }

    private func kindColor(_ kind: CellChangeKind?) -> Color {
        switch kind {
        case .value?:      return .orange
        case .formula?:    return .blue
        case .typeChange?: return .purple
        case .addedRow?:   return .green
        case .removedRow?: return .red
        default:           return .gray
        }
    }

    // MARK: - 网格

    private func panelWidth(_ pair: SheetPair) -> CGFloat {
        let cells = pair.columns.reduce(0.0) { $0 + $1.width }
        return gutterWidth + 1 + CGFloat(cells)
    }

    private func gridView(pair: SheetPair) -> some View {
        ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: 14) {
                    sheetPanel(pair: pair, side: .left)
                    sheetPanel(pair: pair, side: .right)
                }
                .padding(12)
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            .onChange(of: highlightedRowID) { newID in
                guard let newID else { return }
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(newID, anchor: .center)
                }
            }
        }
    }

    private func sheetPanel(pair: SheetPair, side: DiffSide) -> some View {
        VStack(spacing: 0) {
            panelHeader(pair: pair, side: side)
            columnHeaderRow(pair: pair, side: side)
            Divider()

            LazyVStack(spacing: 0) {
                ForEach(Array(displayRows.enumerated()), id: \.element.id) { offset, row in
                    if side == .left {
                        gridRow(row: row, offset: offset, pair: pair, side: side)
                            .id(row.id)
                    } else {
                        gridRow(row: row, offset: offset, pair: pair, side: side)
                    }
                }
            }
        }
        .frame(width: panelWidth(pair), alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: panelCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: panelCorner, style: .continuous)
                .strokeBorder(accent(side).opacity(0.40), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.10), radius: 2, y: 1)
    }

    private func panelHeader(pair: SheetPair, side: DiffSide) -> some View {
        let name = side == .left ? pair.leftName : pair.rightName
        let file = side == .left ? diff.leftFileName : diff.rightFileName
        return HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(accent(side))
                .frame(width: 3, height: 13)

            Text(side == .left ? "原表" : "新表")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(accent(side))
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(accent(side).opacity(0.15), in: RoundedRectangle(cornerRadius: 3))

            Text(name)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 6)

            Text(file)
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, 8)
        .frame(height: 26)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(accent(side).opacity(0.08))
    }

    private func columnHeaderRow(pair: SheetPair, side: DiffSide) -> some View {
        HStack(spacing: 0) {
            Text("行")
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
                .frame(width: gutterWidth, height: 24, alignment: .trailing)
                .padding(.trailing, 6)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.9))

            ForEach(Array(pair.columns.enumerated()), id: \.offset) { _, column in
                columnHeaderCell(column: column, side: side)
            }
        }
        .frame(height: 24)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func columnHeaderCell(column: ColumnInfo, side: DiffSide) -> some View {
        let index = side == .left ? column.leftIndex : column.rightIndex
        let title = side == .left ? column.leftTitle : column.rightTitle
        let missing = index == nil
        return HStack(spacing: 3) {
            Text(SpreadsheetEngine.columnName(index))
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(missing ? Color.secondary.opacity(0.4) : accent(side).opacity(0.75))
                .frame(width: 11, alignment: .leading)
            Text(missing ? "" : title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .frame(width: CGFloat(column.width), height: 24, alignment: .leading)
        .background(missing ? Color.secondary.opacity(0.08) : Color.clear)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.secondary.opacity(0.18))
                .frame(width: 1)
        }
    }

    private func gridRow(row: DisplayRow, offset: Int, pair: SheetPair, side: DiffSide) -> some View {
        let cells = side == .left ? row.leftCells : row.rightCells
        let number = side == .left ? row.leftNumber : row.rightNumber
        return HStack(spacing: 0) {
            Rectangle()
                .fill(markerColor(row.marker, side: side))
                .frame(width: 3)

            Text(number.map { String($0) } ?? "")
                .font(.system(size: 9, weight: row.hasDiff ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(number == nil
                                 ? Color.secondary.opacity(0.35)
                                 : (row.hasDiff ? accent(side) : Color.secondary))
                .frame(width: gutterWidth - 3, height: rowHeight, alignment: .trailing)
                .padding(.trailing, 6)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))

            ForEach(Array(cells.enumerated()), id: \.offset) { colIndex, item in
                if colIndex < pair.columns.count {
                    cellView(item: item,
                             column: pair.columns[colIndex],
                             side: side,
                             zebra: offset % 2 == 1)
                }
            }
        }
        .frame(height: rowHeight)
    }

    private func cellView(item: DisplayCell,
                          column: ColumnInfo,
                          side: DiffSide,
                          zebra: Bool) -> some View {
        Text(item.cell.displayText)
            .font(.system(size: 10.5, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(item.cell.isReallyEmpty
                             ? Color.secondary.opacity(0.35)
                             : (item.kinds.isEmpty ? Color.primary : Color.primary.opacity(0.95)))
            .padding(.horizontal, 5)
            .frame(width: CGFloat(column.width), height: rowHeight, alignment: .leading)
            .background(zebra ? Color.primary.opacity(0.028) : Color.clear)
            .background(cellTint(item.kinds, side: side))
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(Color.secondary.opacity(0.14))
                    .frame(width: 1)
            }
            .help(item.kinds.isEmpty
                  ? item.cell.displayText
                  : "\(item.kinds.map { $0.label }.joined(separator: " / "))\n\(item.cell.displayText)")
    }

    // MARK: - 差异清单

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

                Spacer(minLength: 10)

                HStack(spacing: 9) {
                    legendDot(.orange, "值")
                    legendDot(.blue, "公式")
                    legendDot(.purple, "类型")
                    legendDot(.green, "新增行")
                    legendDot(.red, "删除行")
                    Rectangle()
                        .fill(Color.secondary.opacity(0.25))
                        .frame(width: 1, height: 10)
                    Text("红底 = 原表旧值　绿底 = 新表新值")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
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
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(kindColor(item.kinds.first))
                                    .frame(width: 3, height: 12)

                                Text(item.address)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .frame(width: 56, alignment: .leading)

                                Text(item.kinds.map { $0.label }.joined(separator: " / "))
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 96, alignment: .leading)

                                Text(item.oldText)
                                    .font(.system(size: 10, design: .monospaced))
                                    .lineLimit(1)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: 180, alignment: .leading)

                                Image(systemName: "arrow.right")
                                    .font(.system(size: 8))
                                    .foregroundStyle(.secondary.opacity(0.7))

                                Text(item.newText)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .lineLimit(1)
                                    .frame(maxWidth: 180, alignment: .leading)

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
        .frame(height: 152)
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
