import Foundation

// MARK: - 表格差异模型

/// 表格比较模式：只比数值，或连公式一起比。
enum SpreadsheetCompareMode: String, CaseIterable, Identifiable, Sendable {
    case values
    case formulas

    var id: String { rawValue }

    var label: String {
        switch self {
        case .values:   return "只比数值"
        case .formulas: return "比较公式"
        }
    }

    var shortLabel: String {
        switch self {
        case .values:   return "数值"
        case .formulas: return "公式"
        }
    }

    var helpText: String {
        switch self {
        case .values:
            return "忽略公式差异，只比较单元格的计算结果。公式写法不同但结果一致时视为无差异。"
        case .formulas:
            return "同时比较公式与计算结果，公式被改写（即使结果相同）也会被标出。"
        }
    }

    /// 展示文本：数值模式显示结果，公式模式显示公式
    var showsFormulaText: Bool { self == .formulas }
}

enum CellChangeKind: String, Sendable {
    case value
    case formula
    case typeChange
    case addedRow
    case removedRow

    var label: String {
        switch self {
        case .value:       return "值变更"
        case .formula:     return "公式变更"
        case .typeChange:  return "类型变更"
        case .addedRow:    return "新增行"
        case .removedRow:  return "删除行"
        }
    }
}

struct CellDiff: Sendable, Identifiable {
    let id = UUID()
    let row: Int
    let col: Int
    let leftRow: Int?
    let rightRow: Int?
    let leftCol: Int?
    let rightCol: Int?
    let left: CellData
    let right: CellData
    let kinds: [CellChangeKind]
    /// 按当前比较模式预计算好的两侧文本（公式模式显示公式，数值模式显示结果）
    let oldText: String
    let newText: String

    var address: String {
        if let rightRow, let rightCol {
            return "\(columnLetter(rightCol) + String(rightRow + 1))"
        }
        if let leftRow, let leftCol {
            return "\(columnLetter(leftCol) + String(leftRow + 1))"
        }
        return "R\(row + 1)C\(col + 1)"
    }

    private func columnLetter(_ index: Int) -> String {
        var value = index
        var result = ""
        while value >= 0 {
            result = String(UnicodeScalar(65 + value % 26)!) + result
            value = value / 26 - 1
        }
        return result
    }
}

struct DisplayCell: Sendable {
    let cell: CellData
    let kinds: [CellChangeKind]
    /// 按当前比较模式决定展示的文本
    let text: String
}

struct DisplayRow: Sendable, Identifiable {
    let id = UUID()
    let index: Int
    let leftNumber: Int?
    let rightNumber: Int?
    let leftCells: [DisplayCell]
    let rightCells: [DisplayCell]
    let hasDiff: Bool
    /// 行首色条类型（取该行最显著的变更类别）
    let marker: CellChangeKind?
}

/// 一列在对齐后的渲染信息：两侧标题、源列索引、统一列宽与该列差异数。
struct ColumnInfo: Sendable {
    let leftTitle: String
    let rightTitle: String
    let leftIndex: Int?
    let rightIndex: Int?
    let width: Double
    /// 该列包含的差异单元格数量，用于列头热度提示
    let diffCount: Int

    var onlyRight: Bool { leftIndex == nil }
    var onlyLeft: Bool { rightIndex == nil }
    var hasDiff: Bool { diffCount > 0 }
}

/// 同一显示行内的全部差异单元格聚合，用于「一行一条」的差异清单。
struct RowDiffGroup: Sendable, Identifiable {
    let id = UUID()
    /// 显示行序号（对应 DisplayRow.index）
    let rowIndex: Int
    let leftRow: Int?
    let rightRow: Int?
    /// 该行首个差异在 SheetPair.diffs 中的下标，供导航使用
    let firstDiffIndex: Int
    let items: [CellDiff]
    /// 差异所在列的字母标识，如 ["C", "E"]
    let columnLabels: [String]
    /// 整行级差异（新增行 / 删除行）
    let isRowLevel: Bool

    /// 列表里展示的行号，优先取右侧（新表）真实行号
    var displayNumber: Int {
        (rightRow ?? leftRow ?? rowIndex) + 1
    }
}

enum SheetPairKind: String, Sendable {
    case paired
    case renamed
    case onlyLeft
    case onlyRight

    var label: String {
        switch self {
        case .paired:   return "已配对"
        case .renamed:  return "重命名"
        case .onlyLeft: return "仅左侧"
        case .onlyRight:return "仅右侧"
        }
    }
}

struct SheetPair: Sendable, Identifiable {
    let id = UUID()
    let kind: SheetPairKind
    let leftName: String
    let rightName: String
    let matchedBy: String
    let columns: [ColumnInfo]
    let rows: [DisplayRow]
    let diffs: [CellDiff]
    /// 按显示行聚合后的差异（同一行的多个差异单元格合并为一条）
    let rowGroups: [RowDiffGroup]
    /// 「只看差异列」时保留的列序号（差异列 + 左右各一列上下文），升序
    let diffColumnFocus: [Int]
    /// 被裁掉的稀疏空白行/列数量，用于界面提示
    let hiddenRowCount: Int
    let hiddenColumnCount: Int

    var diffCount: Int { diffs.count }
    var diffRowCount: Int { rowGroups.count }
    var diffColumnCount: Int { columns.filter { $0.hasDiff }.count }
    var title: String {
        switch kind {
        case .paired:   return leftName
        case .renamed:  return "\(leftName) → \(rightName)"
        case .onlyLeft: return "\(leftName)（仅左侧）"
        case .onlyRight:return "\(rightName)（仅右侧）"
        }
    }
}

struct WorkbookDiff: Sendable {
    let pairs: [SheetPair]
    let leftFileName: String
    let rightFileName: String
    /// 本次比较使用的模式，供界面提示与导出标注
    let mode: SpreadsheetCompareMode

    var totalDiffs: Int { pairs.reduce(0) { $0 + $1.diffCount } }
}

// MARK: - 工作簿比较引擎

enum SpreadsheetEngine {
    static func compare(_ left: WorkbookData,
                        _ right: WorkbookData,
                        manualPairs: [String: String] = [:],
                        mode: SpreadsheetCompareMode = .values) -> WorkbookDiff {
        var leftMatch: [Int: Int] = [:]
        var matchMode: [Int: String] = [:]
        var usedRight = Set<Int>()

        // 0. 用户手动改配优先
        for (leftName, rightName) in manualPairs {
            guard let li = left.sheets.firstIndex(where: { $0.name == leftName }),
                  let ri = right.sheets.firstIndex(where: { $0.name == rightName }) else { continue }
            leftMatch[li] = ri
            matchMode[li] = "手动"
            usedRight.insert(ri)
        }

        // 1. 名称精确匹配
        for (li, sheet) in left.sheets.enumerated() where leftMatch[li] == nil {
            if let ri = right.sheets.indices.first(where: {
                right.sheets[$0].name == sheet.name && !usedRight.contains($0)
            }) {
                leftMatch[li] = ri
                matchMode[li] = "同名"
                usedRight.insert(ri)
            }
        }

        // 2. 归一化名称（忽略大小写、空格、下划线）
        for (li, sheet) in left.sheets.enumerated() where leftMatch[li] == nil {
            let key = normalize(sheet.name)
            guard !key.isEmpty else { continue }
            if let ri = right.sheets.indices.first(where: {
                normalize(right.sheets[$0].name) == key && !usedRight.contains($0)
            }) {
                leftMatch[li] = ri
                matchMode[li] = "名称相近"
                usedRight.insert(ri)
            }
        }

        // 3. 顺序对齐兜底：仅当两边各剩一张表时才配对，避免误配多张单边表
        let unmatchedLeft = left.sheets.indices.filter { leftMatch[$0] == nil }
        let unmatchedRight = right.sheets.indices.filter { !usedRight.contains($0) }
        if unmatchedLeft.count == 1, unmatchedRight.count == 1,
           let li = unmatchedLeft.first, let ri = unmatchedRight.first {
            leftMatch[li] = ri
            matchMode[li] = "按位置"
            usedRight.insert(ri)
        }

        var pairs: [SheetPair] = []
        for (li, leftSheet) in left.sheets.enumerated() {
            if let ri = leftMatch[li] {
                let rightSheet = right.sheets[ri]
                let kind: SheetPairKind = leftSheet.name == rightSheet.name ? .paired : .renamed
                pairs.append(makePair(
                    kind: kind,
                    left: leftSheet,
                    right: rightSheet,
                    matchedBy: matchMode[li] ?? "自动",
                    leftOnly: false,
                    mode: mode
                ))
            } else {
                pairs.append(makePair(
                    kind: .onlyLeft,
                    left: leftSheet,
                    right: nil,
                    matchedBy: "单边",
                    leftOnly: true,
                    mode: mode
                ))
            }
        }
        for (ri, rightSheet) in right.sheets.enumerated() where !usedRight.contains(ri) {
            pairs.append(makePair(
                kind: .onlyRight,
                left: nil,
                right: rightSheet,
                matchedBy: "单边",
                leftOnly: false,
                mode: mode
            ))
        }

        return WorkbookDiff(
            pairs: pairs,
            leftFileName: left.fileName,
            rightFileName: right.fileName,
            mode: mode
        )
    }

    private static func normalize(_ name: String) -> String {
        let cleaned = name.lowercased()
            .replacingOccurrences(of: "_", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: " ", with: "")
        return cleaned.filter { $0.isLetter || $0.isNumber }
    }

    // MARK: 签名

    /// 行签名用于对齐。"只比数值"模式下不把公式计入签名，
    /// 否则公式改写会误判为整行增删。
    private static func rowSignature(_ sheet: SheetData,
                                     _ row: Int,
                                     mode: SpreadsheetCompareMode) -> String {
        var parts: [String] = []
        for col in 0...max(0, sheet.maxCol) {
            let cell = sheet.cell(row: row, col: col)
            if cell.isReallyEmpty { continue }
            if mode.showsFormulaText {
                parts.append("\(col):\(cell.kind.rawValue):\(cell.value):\(cell.formula ?? "")")
            } else {
                parts.append("\(col):\(cell.kind.rawValue):\(cell.value)")
            }
        }
        return parts.joined(separator: "|")
    }

    private static func columnSignature(_ sheet: SheetData,
                                        _ col: Int,
                                        mode: SpreadsheetCompareMode) -> String {
        var parts: [String] = []
        for row in 0...max(0, sheet.maxRow) {
            let cell = sheet.cell(row: row, col: col)
            if cell.isReallyEmpty {
                parts.append("-")
            } else if mode.showsFormulaText {
                parts.append("\(cell.kind.rawValue):\(cell.value):\(cell.formula ?? "")")
            } else {
                parts.append("\(cell.kind.rawValue):\(cell.value)")
            }
        }
        return parts.joined(separator: ";")
    }

    // MARK: 单元格比较

    private static func valuesEqual(_ a: CellData, _ b: CellData) -> Bool {
        if a.kind == .number, b.kind == .number,
           let av = Double(a.value), let bv = Double(b.value) {
            let difference = abs(av - bv)
            if difference <= 1e-12 { return true }
            let scale = max(abs(av), abs(bv))
            // Excel 只保留 15 位有效数字
            return scale > 0 ? difference / scale < 1e-15 : false
        }
        return a.value == b.value
    }

    private static func changes(left: CellData,
                                right: CellData,
                                mode: SpreadsheetCompareMode) -> [CellChangeKind] {
        var result: [CellChangeKind] = []
        if left.kind != right.kind { result.append(.typeChange) }
        if !valuesEqual(left, right) { result.append(.value) }
        // 「只比数值」模式完全忽略公式差异
        if mode.showsFormulaText, (left.formula ?? "") != (right.formula ?? "") {
            result.append(.formula)
        }
        return result
    }

    private static func cell(_ sheet: SheetData?, row: Int?, col: Int?) -> CellData {
        guard let sheet, let row, let col, row >= 0, col >= 0 else { return .empty }
        return sheet.cell(row: row, col: col)
    }

    // MARK: 空白区域判定

    /// 该行在该表内是否完全无内容（超出范围也算空）
    private static func rowIsBlank(_ sheet: SheetData?, _ row: Int?) -> Bool {
        guard let sheet, let row, row >= 0, row <= sheet.maxRow, sheet.maxCol >= 0 else { return true }
        if sheet.cells[row] == nil { return true }
        for col in 0...sheet.maxCol {
            if !sheet.cell(row: row, col: col).isReallyEmpty { return false }
        }
        return true
    }

    /// 该列在该表内是否完全无内容
    private static func columnIsBlank(_ sheet: SheetData?, _ col: Int?) -> Bool {
        guard let sheet, let col, col >= 0, col <= sheet.maxCol, sheet.maxRow >= 0 else { return true }
        for row in 0...sheet.maxRow {
            if !sheet.cell(row: row, col: col).isReallyEmpty { return false }
        }
        return true
    }

    static func columnName(_ index: Int?) -> String {
        guard let index, index >= 0 else { return "—" }
        var value = index
        var result = ""
        while value >= 0 {
            result = String(UnicodeScalar(65 + value % 26)!) + result
            value = value / 26 - 1
        }
        return result
    }

    // MARK: 列宽估算

    /// 中文等宽字符按 2 计，用于估算显示宽度
    private static func displayWidth(_ text: String) -> Int {
        var width = 0
        for scalar in text.unicodeScalars {
            width += scalar.value > 0x2E80 ? 2 : 1
            if width > 40 { return 40 }
        }
        return width
    }

    private static func columnWidth(left: SheetData?,
                                    right: SheetData?,
                                    leftCol: Int?,
                                    rightCol: Int?,
                                    rows: [(Int?, Int?)],
                                    headerTitles: (String, String),
                                    mode: SpreadsheetCompareMode) -> Double {
        var widest = max(displayWidth(headerTitles.0), displayWidth(headerTitles.1))
        widest = max(widest, 3)
        for (leftRow, rightRow) in rows {
            if let leftRow, let leftCol {
                widest = max(widest, displayWidth(cell(left, row: leftRow, col: leftCol).displayText(for: mode)))
            }
            if let rightRow, let rightCol {
                widest = max(widest, displayWidth(cell(right, row: rightRow, col: rightCol).displayText(for: mode)))
            }
        }
        return min(260, max(84, Double(widest) * 6.9 + 20))
    }

    /// 行首色条取最显著的变更类别
    private static func dominantKind(_ kinds: [CellChangeKind], isAdded: Bool, isRemoved: Bool) -> CellChangeKind? {
        if isAdded { return .addedRow }
        if isRemoved { return .removedRow }
        if kinds.contains(.value) { return .value }
        if kinds.contains(.formula) { return .formula }
        if kinds.contains(.typeChange) { return .typeChange }
        return nil
    }

    // MARK: 构建配对结果

    private static func makePair(kind: SheetPairKind,
                                 left: SheetData?,
                                 right: SheetData?,
                                 matchedBy: String,
                                 leftOnly: Bool,
                                 mode: SpreadsheetCompareMode) -> SheetPair {
        let leftRowSigs: [String] = left.map { sheet in
            let rows: [String] = sheet.maxRow < 0
                ? []
                : (0...sheet.maxRow).map { rowSignature(sheet, $0, mode: mode) }
            return rows
        } ?? []
        let rightRowSigs: [String] = right.map { sheet in
            let rows: [String] = sheet.maxRow < 0
                ? []
                : (0...sheet.maxRow).map { rowSignature(sheet, $0, mode: mode) }
            return rows
        } ?? []
        let leftColSigs: [String] = left.map { sheet in
            let columns: [String] = sheet.maxCol < 0
                ? []
                : (0...sheet.maxCol).map { columnSignature(sheet, $0, mode: mode) }
            return columns
        } ?? []
        let rightColSigs: [String] = right.map { sheet in
            let columns: [String] = sheet.maxCol < 0
                ? []
                : (0...sheet.maxCol).map { columnSignature(sheet, $0, mode: mode) }
            return columns
        } ?? []

        let rawRows = DiffEngine.alignedIndices(left: leftRowSigs, right: rightRowSigs)
        let rawColumns = DiffEngine.alignedIndices(left: leftColSigs, right: rightColSigs)

        // 两侧同时无内容的行/列直接剔除，避免稀疏表大面积铺空白
        let rowAlignments = rawRows.filter { alignment in
            !(rowIsBlank(left, alignment.0) && rowIsBlank(right, alignment.1))
        }
        let columnAlignments = rawColumns.filter { alignment in
            !(columnIsBlank(left, alignment.0) && columnIsBlank(right, alignment.1))
        }
        let hiddenRowCount = rawRows.count - rowAlignments.count
        let hiddenColumnCount = rawColumns.count - columnAlignments.count

        var columns: [ColumnInfo] = []
        for (leftCol, rightCol) in columnAlignments {
            let leftTitle = cell(left, row: 0, col: leftCol).displayText(for: mode)
            let rightTitle = cell(right, row: 0, col: rightCol).displayText(for: mode)
            let titles = (
                leftTitle.isEmpty ? columnName(leftCol) : leftTitle,
                rightTitle.isEmpty ? columnName(rightCol) : rightTitle
            )
            columns.append(ColumnInfo(
                leftTitle: titles.0,
                rightTitle: titles.1,
                leftIndex: leftCol,
                rightIndex: rightCol,
                width: columnWidth(left: left,
                                   right: right,
                                   leftCol: leftCol,
                                   rightCol: rightCol,
                                   rows: rowAlignments,
                                   headerTitles: titles,
                                   mode: mode),
                diffCount: 0
            ))
        }

        var displayRows: [DisplayRow] = []
        var diffs: [CellDiff] = []

        for (index, alignment) in rowAlignments.enumerated() {
            let leftRow = alignment.0
            let rightRow = alignment.1

            var leftCells: [DisplayCell] = []
            var rightCells: [DisplayCell] = []
            var rowHasDiff = false
            var rowKinds: [CellChangeKind] = []

            for (columnIndex, column) in columns.enumerated() {
                let leftCell = cell(left, row: leftRow, col: column.leftIndex)
                let rightCell = cell(right, row: rightRow, col: column.rightIndex)

                let kinds: [CellChangeKind]
                if leftRow == nil {
                    kinds = rightCell.isReallyEmpty ? [] : [.addedRow]
                } else if rightRow == nil {
                    kinds = leftCell.isReallyEmpty ? [] : [.removedRow]
                } else {
                    kinds = changes(left: leftCell, right: rightCell, mode: mode)
                }

                leftCells.append(DisplayCell(cell: leftCell,
                                             kinds: kinds,
                                             text: leftCell.displayText(for: mode)))
                rightCells.append(DisplayCell(cell: rightCell,
                                              kinds: kinds,
                                              text: rightCell.displayText(for: mode)))

                if !kinds.isEmpty {
                    rowHasDiff = true
                    rowKinds.append(contentsOf: kinds)
                    diffs.append(CellDiff(
                        row: index,
                        col: columnIndex,
                        leftRow: leftRow,
                        rightRow: rightRow,
                        leftCol: column.leftIndex,
                        rightCol: column.rightIndex,
                        left: leftCell,
                        right: rightCell,
                        kinds: kinds,
                        oldText: leftCell.isReallyEmpty ? "（空）" : leftCell.displayText(for: mode),
                        newText: rightCell.isReallyEmpty ? "（空）" : rightCell.displayText(for: mode)
                    ))
                }
            }

            displayRows.append(DisplayRow(
                index: index,
                leftNumber: leftRow.map { $0 + 1 },
                rightNumber: rightRow.map { $0 + 1 },
                leftCells: leftCells,
                rightCells: rightCells,
                hasDiff: rowHasDiff,
                marker: dominantKind(rowKinds, isAdded: leftRow == nil, isRemoved: rightRow == nil)
            ))
        }

        // 统计每列差异数，供列头热度提示
        var columnDiffCounts = [Int](repeating: 0, count: columns.count)
        for item in diffs where item.col >= 0 && item.col < columnDiffCounts.count {
            columnDiffCounts[item.col] += 1
        }
        for index in columns.indices {
            let info = columns[index]
            columns[index] = ColumnInfo(
                leftTitle: info.leftTitle,
                rightTitle: info.rightTitle,
                leftIndex: info.leftIndex,
                rightIndex: info.rightIndex,
                width: info.width,
                diffCount: columnDiffCounts[index]
            )
        }

        // 同一显示行的多个差异合并为一条，便于「一行看全该行问题」
        var rowGroups: [RowDiffGroup] = []
        var start = 0
        while start < diffs.count {
            let rowIndex = diffs[start].row
            var end = start + 1
            while end < diffs.count && diffs[end].row == rowIndex { end += 1 }

            let bucket = Array(diffs[start..<end])
            var labels: [String] = []
            for item in bucket {
                if item.col >= 0 && item.col < columns.count {
                    let column = columns[item.col]
                    labels.append(columnName(column.rightIndex ?? column.leftIndex))
                } else {
                    labels.append("?")
                }
            }
            let rowLevel = bucket.contains {
                $0.kinds.contains(.addedRow) || $0.kinds.contains(.removedRow)
            }
            rowGroups.append(RowDiffGroup(
                rowIndex: rowIndex,
                leftRow: bucket.first?.leftRow,
                rightRow: bucket.first?.rightRow,
                firstDiffIndex: start,
                items: bucket,
                columnLabels: labels,
                isRowLevel: rowLevel
            ))
            start = end
        }

        // 预计算「只看差异列」需要保留的列：差异列 + 左右各一列上下文
        var focusSet = Set<Int>()
        for item in diffs {
            focusSet.insert(item.col)
            if item.col > 0 { focusSet.insert(item.col - 1) }
            if item.col + 1 < columns.count { focusSet.insert(item.col + 1) }
        }
        let diffColumnFocus = focusSet.filter { $0 >= 0 && $0 < columns.count }.sorted()

        return SheetPair(
            kind: kind,
            leftName: left?.name ?? "",
            rightName: right?.name ?? "",
            matchedBy: matchedBy,
            columns: columns,
            rows: displayRows,
            diffs: diffs,
            rowGroups: rowGroups,
            diffColumnFocus: diffColumnFocus,
            hiddenRowCount: hiddenRowCount,
            hiddenColumnCount: hiddenColumnCount
        )
    }
}
