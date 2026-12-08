import SwiftUI

private let rowHeight: CGFloat = 24
private let gutterWidth: CGFloat = 46
private let panelCorner: CGFloat = 8

/// 语义配色：旧值红系、新值绿系、差异列橙系
private enum Palette {
    static let old = Color(red: 0.86, green: 0.23, blue: 0.18)
    static let new = Color(red: 0.09, green: 0.60, blue: 0.28)
    static let oldText = Color(red: 0.68, green: 0.11, blue: 0.09)
    static let newText = Color(red: 0.05, green: 0.38, blue: 0.17)
    static let dirty = Color(red: 0.92, green: 0.55, blue: 0.10)
    static let formula = Color(red: 0.24, green: 0.50, blue: 0.92)
    static let typeChange = Color(red: 0.58, green: 0.34, blue: 0.85)
    static let sameText = Color.primary.opacity(0.66)
}

/// 参与渲染的列：id 为对齐后列序号（对应 DisplayRow 中 cells 的下标）
private struct VisibleColumn: Identifiable {
    let id: Int
    let info: ColumnInfo
}

/// 列头单元格：悬停时露出「隐藏此列」按钮，右键菜单同样可隐藏。
private struct ColumnHeaderCell: View {
    let column: ColumnInfo
    let side: DiffSide
    let accentColor: Color
    let onHide: () -> Void

    @State private var hovering = false

    private var index: Int? { side == .left ? column.leftIndex : column.rightIndex }
    private var title: String { side == .left ? column.leftTitle : column.rightTitle }
    private var missing: Bool { index == nil }
    private var dirty: Bool { column.hasDiff }

    var body: some View {
        HStack(spacing: 3) {
            Text(SpreadsheetEngine.columnName(index))
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(missing
                                 ? Color.secondary.opacity(0.35)
                                 : (dirty ? Palette.dirty : accentColor.opacity(0.72)))

            Text(missing ? "" : title)
                .font(.system(size: 10, weight: dirty ? .bold : .semibold))
                .foregroundStyle(dirty ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)

            if hovering {
                Button(action: onHide) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 13, height: 13)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("隐藏此列（\(SpreadsheetEngine.columnName(index))）")
            } else if dirty {
                Text("\(column.diffCount)")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 3.5)
                    .padding(.vertical, 0.5)
                    .background(Palette.dirty, in: Capsule())
            }
        }
        .padding(.horizontal, 5)
        .frame(width: CGFloat(column.width), height: 24, alignment: .leading)
        .background(missing
                    ? Color.secondary.opacity(0.08)
                    : (dirty ? Palette.dirty.opacity(0.10) : Color.clear))
        .overlay(alignment: .bottom) {
            if dirty {
                Rectangle()
                    .fill(Palette.dirty.opacity(0.70))
                    .frame(height: 2)
            }
        }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.secondary.opacity(0.18))
                .frame(width: 1)
        }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("隐藏此列 \(SpreadsheetEngine.columnName(index))") { onHide() }
        }
    }
}

struct SpreadsheetCompareView: View {
    let diff: WorkbookDiff
    let onRemap: ([String: String]) -> Void

    @State private var selectedPairID: UUID?
    @State private var currentDiffIndex = 0
    @State private var showPairingEditor = false
    @State private var manualPairs: [String: String] = [:]
    /// 用户手动隐藏的列（值为对齐后的列序号，左右两侧同时隐藏）
    @State private var hiddenColumns: Set<Int> = []
    @AppStorage("DocCompare.onlyDifferences") private var onlyDifferences = false
    @AppStorage("DocCompare.onlyDiffColumns") private var onlyDiffColumns = true

    private var selectedPair: SheetPair? {
        diff.pairs.first { $0.id == selectedPairID } ?? diff.pairs.first
    }

    private var displayRows: [DisplayRow] {
        guard let pair = selectedPair else { return [] }
        return onlyDifferences ? pair.rows.filter { $0.hasDiff } : pair.rows
    }

    /// 未手动隐藏时应当展示的列：开了「只看差异列」则收窄到差异列及左右各一列
    private var baseColumnIDs: [Int] {
        guard let pair = selectedPair else { return [] }
        if onlyDiffColumns, !pair.diffColumnFocus.isEmpty {
            return pair.diffColumnFocus
        }
        return Array(pair.columns.indices)
    }

    private var visibleColumns: [VisibleColumn] {
        guard let pair = selectedPair else { return [] }
        return baseColumnIDs
            .filter { $0 >= 0 && $0 < pair.columns.count && !hiddenColumns.contains($0) }
            .map { VisibleColumn(id: $0, info: pair.columns[$0]) }
    }

    /// 用户手动隐藏且当前确实存在的列
    private var manuallyHiddenColumns: [Int] {
        baseColumnIDs.filter { hiddenColumns.contains($0) }
    }

    /// 被「只看差异列」自动收起的列数
    private var collapsedColumnCount: Int {
        guard let pair = selectedPair else { return 0 }
        return max(0, pair.columns.count - baseColumnIDs.count)
    }

    private var currentDiffTarget: CellDiff? {
        guard let pair = selectedPair, !pair.diffs.isEmpty else { return nil }
        return pair.diffs[min(currentDiffIndex, pair.diffs.count - 1)]
    }

    private var focusRowIndex: Int? {
        currentDiffTarget?.row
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
        .onChange(of: selectedPair?.id) { _ in
            hiddenColumns.removeAll()
        }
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
                                    Text(pair.diffCount == 0
                                         ? "\(pair.kind.label) · 一致"
                                         : "\(pair.kind.label) · \(pair.diffRowCount) 行 / \(pair.diffCount) 处")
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
        if pair.kind == .renamed { return Palette.formula }
        return pair.diffCount == 0 ? Color.green : Palette.dirty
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
                    emptyHint(pair)
                } else if visibleColumns.isEmpty {
                    emptyHint(pair)
                } else {
                    gridView(pair: pair)
                    Divider()
                    differenceList(pair: pair)
                }
            } else {
                emptyHint(nil)
            }
        }
    }

    private func emptyHint(_ pair: SheetPair?) -> some View {
        VStack(spacing: 10) {
            Image(systemName: pair == nil ? "tablecells" : "rectangle.split.2x1")
                .font(.system(size: 38))
                .foregroundStyle(.secondary.opacity(0.5))
            Text(emptyText(pair))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func emptyText(_ pair: SheetPair?) -> String {
        guard let pair else { return "工作簿中没有工作表" }
        if pair.diffCount == 0 { return "两张表完全一致" }
        if pair.rows.isEmpty { return "此工作表为空" }
        if pair.kind == .onlyLeft || pair.kind == .onlyRight { return "此工作表仅存在于一侧" }
        return "没有需要展示的列"
    }

    private func sheetToolbar(pair: SheetPair) -> some View {
        HStack(spacing: 8) {
            Image(systemName: pair.kind == .onlyLeft || pair.kind == .onlyRight
                  ? "exclamationmark.triangle" : "tablecells")
                .font(.system(size: 12))
                .foregroundStyle(statusColor(pair))

            Text("\(pair.leftName) ↔ \(pair.rightName)")
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)

            Text(diff.mode.shortLabel)
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(diff.mode == .formulas ? Palette.formula : Color.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(
                    (diff.mode == .formulas ? Palette.formula : Color.secondary).opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 3)
                )
                .help(diff.mode.helpText)

            if pair.diffCount > 0 {
                HStack(spacing: 4) {
                    Text("\(pair.diffRowCount) 行")
                    Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 1, height: 9)
                    Text("\(pair.diffColumnCount) 列")
                    Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 1, height: 9)
                    Text("\(pair.diffCount) 格")
                }
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(Palette.dirty)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Palette.dirty.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
                .help("该工作表有差异的行数 / 列数 / 单元格数")
            }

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

            Spacer(minLength: 6)

            Toggle(isOn: $onlyDiffColumns) {
                Text("只看差异列")
                    .font(.system(size: 11))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("仅显示有差异的列，并保留左右各一列上下文")

            if collapsedColumnCount > 0 {
                Text("收起 \(collapsedColumnCount) 列")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }

            if !manuallyHiddenColumns.isEmpty {
                Menu {
                    ForEach(manuallyHiddenColumns, id: \.self) { columnID in
                        Button("恢复 \(columnHeaderLabel(columnID))") {
                            hiddenColumns.remove(columnID)
                        }
                    }
                    Divider()
                    Button("全部恢复") { hiddenColumns.removeAll() }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 9))
                        Text("已隐藏 \(manuallyHiddenColumns.count) 列")
                            .font(.system(size: 9, weight: .medium))
                    }
                    .foregroundStyle(Palette.typeChange)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Palette.typeChange.opacity(0.12), in: RoundedRectangle(cornerRadius: 4))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("点击恢复被隐藏的列")
            }

            Divider().frame(height: 18)

            Toggle(isOn: $onlyDifferences) {
                Text("只看差异行")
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

    /// 隐藏列菜单里的可读标签：列字母 + 列名
    private func columnHeaderLabel(_ columnID: Int) -> String {
        guard let pair = selectedPair, columnID >= 0, columnID < pair.columns.count else {
            return "该列"
        }
        let info = pair.columns[columnID]
        let letter = SpreadsheetEngine.columnName(info.rightIndex ?? info.leftIndex)
        let title = info.rightTitle.isEmpty ? info.leftTitle : info.rightTitle
        return title.isEmpty || title == letter ? letter : "\(letter) · \(title)"
    }

    // MARK: - 配色

    private func accent(_ side: DiffSide) -> Color {
        side == .left ? Palette.formula : Palette.typeChange
    }

    /// 差异单元格底色：左红右绿，相同单元格保持透明
    private func cellFill(_ kinds: [CellChangeKind], side: DiffSide) -> Color {
        guard !kinds.isEmpty else { return .clear }
        if kinds.contains(.addedRow) {
            return side == .right ? Palette.new.opacity(0.17) : .clear
        }
        if kinds.contains(.removedRow) {
            return side == .left ? Palette.old.opacity(0.17) : .clear
        }
        return side == .left ? Palette.old.opacity(0.16) : Palette.new.opacity(0.18)
    }

    /// 差异单元格描边：强化边界，让其在整行中"跳出来"
    private func cellBorder(_ kinds: [CellChangeKind], side: DiffSide) -> Color {
        guard !kinds.isEmpty else { return .clear }
        if kinds.contains(.addedRow) { return side == .right ? Palette.new.opacity(0.75) : .clear }
        if kinds.contains(.removedRow) { return side == .left ? Palette.old.opacity(0.75) : .clear }
        return side == .left ? Palette.old.opacity(0.62) : Palette.new.opacity(0.62)
    }

    private func cellTextColor(_ kinds: [CellChangeKind], side: DiffSide, empty: Bool) -> Color {
        if !kinds.isEmpty {
            return side == .left ? Palette.oldText : Palette.newText
        }
        return empty ? Color.secondary.opacity(0.32) : Palette.sameText
    }

    /// 行首色条：按最显著的变更类型
    private func markerColor(_ kind: CellChangeKind?, side: DiffSide) -> Color {
        guard let kind else { return .clear }
        switch kind {
        case .value:      return Palette.dirty
        case .formula:    return Palette.formula
        case .typeChange: return Palette.typeChange
        case .addedRow:   return side == .right ? Palette.new : .clear
        case .removedRow: return side == .left ? Palette.old : .clear
        }
    }

    private func kindColor(_ kind: CellChangeKind?) -> Color {
        switch kind {
        case .value?:      return Palette.dirty
        case .formula?:    return Palette.formula
        case .typeChange?: return Palette.typeChange
        case .addedRow?:   return Palette.new
        case .removedRow?: return Palette.old
        default:           return .gray
        }
    }

    // MARK: - 网格

    private func panelWidth(_ columns: [VisibleColumn]) -> CGFloat {
        let cells = columns.reduce(0.0) { $0 + $1.info.width }
        return gutterWidth + 3 + CGFloat(cells)
    }

    private func gridView(pair: SheetPair) -> some View {
        let columns = visibleColumns
        return ScrollViewReader { proxy in
            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: 14) {
                    sheetPanel(pair: pair, side: .left, columns: columns)
                    sheetPanel(pair: pair, side: .right, columns: columns)
                }
                .padding(12)
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            .onChange(of: currentDiffIndex) { _ in
                guard let target = currentDiffTarget else { return }
                // 跳到被隐藏的列时先恢复该列，否则用户会觉得「下一处」没反应
                if hiddenColumns.contains(target.col) {
                    hiddenColumns.remove(target.col)
                }
                let identifier = cellIdentifier(row: target.row, col: target.col)
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(identifier, anchor: .center)
                }
            }
        }
    }

    private func cellIdentifier(row: Int, col: Int) -> String {
        "cell-\(row)-\(col)"
    }

    private func sheetPanel(pair: SheetPair, side: DiffSide, columns: [VisibleColumn]) -> some View {
        VStack(spacing: 0) {
            panelHeader(pair: pair, side: side)
            columnHeaderRow(pair: pair, side: side, columns: columns)
            Divider()

            LazyVStack(spacing: 0) {
                ForEach(Array(displayRows.enumerated()), id: \.element.id) { offset, row in
                    if side == .left {
                        gridRow(row: row, offset: offset, side: side, columns: columns)
                            .id(row.id)
                    } else {
                        gridRow(row: row, offset: offset, side: side, columns: columns)
                    }
                }
            }
        }
        .frame(width: panelWidth(columns), alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: panelCorner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: panelCorner, style: .continuous)
                .strokeBorder(accent(side).opacity(0.42), lineWidth: 1)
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

    private func columnHeaderRow(pair: SheetPair, side: DiffSide, columns: [VisibleColumn]) -> some View {
        HStack(spacing: 0) {
            Text("行")
                .font(.system(size: 8))
                .foregroundStyle(.secondary)
                .frame(width: gutterWidth, height: 24, alignment: .trailing)
                .padding(.trailing, 6)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.9))

            ForEach(columns) { entry in
                ColumnHeaderCell(column: entry.info,
                                 side: side,
                                 accentColor: accent(side),
                                 onHide: { hiddenColumns.insert(entry.id) })
            }
        }
        .frame(height: 24)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func gridRow(row: DisplayRow, offset: Int, side: DiffSide, columns: [VisibleColumn]) -> some View {
        let number = side == .left ? row.leftNumber : row.rightNumber
        let focused = row.index == focusRowIndex
        return HStack(spacing: 0) {
            Rectangle()
                .fill(markerColor(row.marker, side: side))
                .frame(width: focused ? 4 : 3)

            Text(number.map { String($0) } ?? "")
                .font(.system(size: 9, weight: row.hasDiff ? .bold : .regular, design: .monospaced))
                .foregroundStyle(number == nil
                                 ? Color.secondary.opacity(0.30)
                                 : (row.hasDiff ? accent(side) : Color.secondary.opacity(0.75)))
                .frame(width: gutterWidth - 3, height: rowHeight, alignment: .trailing)
                .padding(.trailing, 6)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))

            ForEach(columns) { entry in
                cellFor(row: row,
                        entry: entry,
                        side: side,
                        zebra: offset % 2 == 1,
                        focused: focused)
            }
        }
        .frame(height: rowHeight)
        .background(focused ? accent(side).opacity(0.07) : Color.clear)
    }

    @ViewBuilder
    private func cellFor(row: DisplayRow,
                         entry: VisibleColumn,
                         side: DiffSide,
                         zebra: Bool,
                         focused: Bool) -> some View {
        let cells = side == .left ? row.leftCells : row.rightCells
        if entry.id >= 0 && entry.id < cells.count {
            if side == .left {
                cellView(item: cells[entry.id],
                         column: entry.info,
                         side: side,
                         zebra: zebra,
                         focused: focused)
                    .id(cellIdentifier(row: row.index, col: entry.id))
            } else {
                cellView(item: cells[entry.id],
                         column: entry.info,
                         side: side,
                         zebra: zebra,
                         focused: focused)
            }
        }
    }

    private func cellView(item: DisplayCell,
                          column: ColumnInfo,
                          side: DiffSide,
                          zebra: Bool,
                          focused: Bool) -> some View {
        let hasDiff = !item.kinds.isEmpty
        let fill = cellFill(item.kinds, side: side)
        let border = cellBorder(item.kinds, side: side)
        let textColor = cellTextColor(item.kinds, side: side, empty: item.cell.isReallyEmpty)
        return Text(item.text)
            .font(.system(size: 10.5, weight: hasDiff ? .semibold : .regular, design: .monospaced))
            .lineLimit(1)
            .truncationMode(.tail)
            .foregroundStyle(textColor)
            .padding(.horizontal, 5)
            .frame(width: CGFloat(column.width), height: rowHeight, alignment: .leading)
            .background(zebra ? Color.primary.opacity(0.022) : Color.clear)
            .background(fill)
            .overlay {
                if hasDiff {
                    Rectangle()
                        .strokeBorder(border, lineWidth: focused ? 1.6 : 1)
                }
            }
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(Color.secondary.opacity(0.12))
                    .frame(width: 1)
            }
            .help(hasDiff
                  ? "\(item.kinds.map { $0.label }.joined(separator: " / "))\n\(item.text)"
                  : item.text)
    }

    // MARK: - 差异清单（同一行的差异合并为一条）

    private func differenceList(pair: SheetPair) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "list.bullet")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Text("差异明细")
                    .font(.system(size: 10, weight: .semibold))
                Text("\(pair.diffRowCount) 行 · \(pair.diffCount) 格")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 10)

                HStack(spacing: 9) {
                    legendDot(Palette.dirty, "值")
                    legendDot(Palette.formula, "公式")
                    legendDot(Palette.typeChange, "类型")
                    legendDot(Palette.new, "新增行")
                    legendDot(Palette.old, "删除行")
                    Rectangle()
                        .fill(Color.secondary.opacity(0.25))
                        .frame(width: 1, height: 10)
                    Text("每行显示该行所有差异列")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)

            Divider()

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(pair.rowGroups) { group in
                        Button {
                            currentDiffIndex = group.firstDiffIndex
                        } label: {
                            groupRow(group: group)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .frame(height: 172)
    }

    private func groupRow(group: RowDiffGroup) -> some View {
        let selected = group.firstDiffIndex == currentDiffIndex
        let shown = Array(group.items.prefix(4))
        let rest = group.items.count - shown.count
        return HStack(spacing: 5) {
            Text("行 \(group.displayNumber)")
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                .frame(width: 44, alignment: .leading)

            ForEach(shown) { item in
                diffChip(item)
            }

            if rest > 0 {
                Text("+\(rest)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(selected ? Color.accentColor.opacity(0.10) : Color.clear)
        .contentShape(Rectangle())
    }

    private func diffChip(_ item: CellDiff) -> some View {
        let color = kindColor(item.kinds.first)
        let letter = SpreadsheetEngine.columnName(item.rightCol ?? item.leftCol)
        return HStack(spacing: 4) {
            Text(letter)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(color)

            Text(item.oldText)
                .font(.system(size: 9, design: .monospaced))
                .foregroundStyle(Palette.oldText.opacity(0.80))
                .lineLimit(1)
                .frame(maxWidth: 92, alignment: .leading)

            Image(systemName: "arrow.right")
                .font(.system(size: 7, weight: .semibold))
                .foregroundStyle(.secondary.opacity(0.55))

            Text(item.newText)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.newText)
                .lineLimit(1)
                .frame(maxWidth: 92, alignment: .leading)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 4))
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(color.opacity(0.30), lineWidth: 0.8)
        )
        .help("\(letter) 列 · \(item.kinds.map { $0.label }.joined(separator: " / "))")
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
