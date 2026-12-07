import Foundation

// MARK: - 表格差异模型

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

    var oldText: String { left.isReallyEmpty ? "（空）" : left.displayText }
    var newText: String { right.isReallyEmpty ? "（空）" : right.displayText }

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
}

struct DisplayRow: Sendable, Identifiable {
    let id = UUID()
    let index: Int
    let leftNumber: Int?
    let rightNumber: Int?
    let leftCells: [DisplayCell]
    let rightCells: [DisplayCell]
    let hasDiff: Bool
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
    let columnHeaders: [(String, String)]
    let rows: [DisplayRow]
    let diffs: [CellDiff]

    var diffCount: Int { diffs.count }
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

    var totalDiffs: Int { pairs.reduce(0) { $0 + $1.diffCount } }
}

// MARK: - 工作簿比较引擎

enum SpreadsheetEngine {
    static func compare(_ left: WorkbookData,
                        _ right: WorkbookData,
                        manualPairs: [String: String] = [:]) -> WorkbookDiff {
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
                    leftOnly: false
                ))
            } else {
                pairs.append(makePair(
                    kind: .onlyLeft,
                    left: leftSheet,
                    right: nil,
                    matchedBy: "单边",
                    leftOnly: true
                ))
            }
        }
        for (ri, rightSheet) in right.sheets.enumerated() where !usedRight.contains(ri) {
            pairs.append(makePair(
                kind: .onlyRight,
                left: nil,
                right: rightSheet,
                matchedBy: "单边",
                leftOnly: false
            ))
        }

        return WorkbookDiff(
            pairs: pairs,
            leftFileName: left.fileName,
            rightFileName: right.fileName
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

    private static func rowSignature(_ sheet: SheetData, _ row: Int) -> String {
        var parts: [String] = []
        for col in 0...max(0, sheet.maxCol) {
            let cell = sheet.cell(row: row, col: col)
            if cell.isReallyEmpty { continue }
            parts.append("\(col):\(cell.kind.rawValue):\(cell.value):\(cell.formula ?? "")")
        }
        return parts.joined(separator: "|")
    }

    private static func columnSignature(_ sheet: SheetData, _ col: Int) -> String {
        var parts: [String] = []
        for row in 0...max(0, sheet.maxRow) {
            let cell = sheet.cell(row: row, col: col)
            if cell.isReallyEmpty {
                parts.append("-")
            } else {
                parts.append("\(cell.kind.rawValue):\(cell.value):\(cell.formula ?? "")")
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

    private static func changes(left: CellData, right: CellData) -> [CellChangeKind] {
        var result: [CellChangeKind] = []
        if left.kind != right.kind { result.append(.typeChange) }
        if !valuesEqual(left, right) { result.append(.value) }
        if (left.formula ?? "") != (right.formula ?? "") { result.append(.formula) }
        return result
    }

    private static func cell(_ sheet: SheetData?, row: Int?, col: Int?) -> CellData {
        guard let sheet, let row, let col, row >= 0, col >= 0 else { return .empty }
        return sheet.cell(row: row, col: col)
    }

    // MARK: 构建配对结果

    private static func makePair(kind: SheetPairKind,
                                 left: SheetData?,
                                 right: SheetData?,
                                 matchedBy: String,
                                 leftOnly: Bool) -> SheetPair {
        let leftSignatures: [String] = left.map { sheet in
            let rows: [String] = sheet.maxRow < 0
                ? []
                : (0...sheet.maxRow).map { rowSignature(sheet, $0) }
            return rows
        } ?? []
        let rightSignatures: [String] = right.map { sheet in
            let rows: [String] = sheet.maxRow < 0
                ? []
                : (0...sheet.maxRow).map { rowSignature(sheet, $0) }
            return rows
        } ?? []
        let leftColumnSignatures: [String] = left.map { sheet in
            let columns: [String] = sheet.maxCol < 0
                ? []
                : (0...sheet.maxCol).map { columnSignature(sheet, $0) }
            return columns
        } ?? []
        let rightColumnSignatures: [String] = right.map { sheet in
            let columns: [String] = sheet.maxCol < 0
                ? []
                : (0...sheet.maxCol).map { columnSignature(sheet, $0) }
            return columns
        } ?? []

        let rowAlignments = DiffEngine.alignedIndices(left: leftSignatures, right: rightSignatures)
        let columnAlignments = DiffEngine.alignedIndices(left: leftColumnSignatures, right: rightColumnSignatures)

        var headers: [(String, String)] = []
        for (leftCol, rightCol) in columnAlignments {
            let lName = cell(left, row: 0, col: leftCol).displayText
            let rName = cell(right, row: 0, col: rightCol).displayText
            headers.append((lName.isEmpty ? "—" : lName, rName.isEmpty ? "—" : rName))
        }

        var displayRows: [DisplayRow] = []
        var diffs: [CellDiff] = []

        for (index, alignment) in rowAlignments.enumerated() {
            let leftRow = alignment.0
            let rightRow = alignment.1

            var leftCells: [DisplayCell] = []
            var rightCells: [DisplayCell] = []
            var rowHasDiff = false

            for columnAlignment in columnAlignments {
                let leftCol = columnAlignment.0
                let rightCol = columnAlignment.1

                let leftCell = cell(left, row: leftRow, col: leftCol)
                let rightCell = cell(right, row: rightRow, col: rightCol)

                let kinds: [CellChangeKind]
                if leftRow == nil {
                    kinds = rightCell.isReallyEmpty ? [] : [.addedRow]
                } else if rightRow == nil {
                    kinds = leftCell.isReallyEmpty ? [] : [.removedRow]
                } else {
                    kinds = changes(left: leftCell, right: rightCell)
                }

                leftCells.append(DisplayCell(cell: leftCell, kinds: kinds))
                rightCells.append(DisplayCell(cell: rightCell, kinds: kinds))

                if !kinds.isEmpty {
                    rowHasDiff = true
                    diffs.append(CellDiff(
                        row: index,
                        col: leftCells.count - 1,
                        leftRow: leftRow,
                        rightRow: rightRow,
                        leftCol: leftCol,
                        rightCol: rightCol,
                        left: leftCell,
                        right: rightCell,
                        kinds: kinds
                    ))
                }
            }

            displayRows.append(DisplayRow(
                index: index,
                leftNumber: leftRow.map { $0 + 1 },
                rightNumber: rightRow.map { $0 + 1 },
                leftCells: leftCells,
                rightCells: rightCells,
                hasDiff: rowHasDiff
            ))
        }

        return SheetPair(
            kind: kind,
            leftName: left?.name ?? "",
            rightName: right?.name ?? "",
            matchedBy: matchedBy,
            columnHeaders: headers,
            rows: displayRows,
            diffs: diffs
        )
    }
}
