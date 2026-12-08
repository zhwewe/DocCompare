import Foundation

// MARK: - 结构化工作簿模型

enum CellKind: String, Sendable {
    case number
    case text
    case bool
    case date
    case errorValue
    case empty

    var label: String {
        switch self {
        case .number:     return "数字"
        case .text:       return "文本"
        case .bool:       return "布尔"
        case .date:       return "日期"
        case .errorValue: return "错误"
        case .empty:      return "空"
        }
    }
}

struct CellData: Equatable, Sendable {
    let kind: CellKind
    let value: String
    let formula: String?

    static let empty = CellData(kind: .empty, value: "", formula: nil)

    var isReallyEmpty: Bool {
        kind == .empty && value.isEmpty && (formula?.isEmpty ?? true)
    }

    /// 网格里显示的内容：公式优先，否则显示值。
    var displayText: String {
        if let formula, !formula.isEmpty {
            return formula.hasPrefix("=") ? formula : "=" + formula
        }
        return value
    }

    /// 按比较模式取展示文本。
    /// - 数值模式：显示计算结果（公式单元格显示缓存值），便于核对数据。
    /// - 公式模式：显示公式（无公式时显示值），便于核对计算逻辑。
    func displayText(for mode: SpreadsheetCompareMode) -> String {
        switch mode {
        case .values:   return value
        case .formulas: return displayText
        }
    }
}

struct SheetData: Sendable {
    let name: String
    let isHidden: Bool
    /// row(0-based) -> col(0-based) -> cell，只存非空单元格。
    let cells: [Int: [Int: CellData]]
    let maxRow: Int
    let maxCol: Int

    func cell(row: Int, col: Int) -> CellData {
        cells[row]?[col] ?? CellData.empty
    }
}

struct WorkbookData: Sendable {
    let sheets: [SheetData]
    let fileName: String
}

// MARK: - 工作簿解析

enum WorkbookParser {
    static func parse(url: URL) throws -> WorkbookData {
        let entries = DocumentParser.listZipEntries(zip: url)
        guard entries.contains("xl/workbook.xml") else {
            throw DocumentParseError.unzipFailed("xl/workbook.xml")
        }

        let shared = parseSharedStrings(url: url, entries: entries)
        let styles = parseStyles(url: url, entries: entries)
        let meta = parseWorkbookMeta(url: url)

        var sheets: [SheetData] = []
        for (index, item) in meta.enumerated() {
            let target = item.target.isEmpty
                ? "worksheets/sheet\(index + 1).xml"
                : item.target
            let entry = normalizeEntry(target)
            guard entries.contains(entry),
                  let xml = DocumentParser.readZipEntry(zip: url, entry: entry) else {
                continue
            }

            let extractor = WorksheetExtractor(sharedStrings: shared, styles: styles)
            let parser = XMLParser(data: Data(xml.utf8))
            parser.delegate = extractor
            _ = parser.parse()

            sheets.append(SheetData(
                name: item.name,
                isHidden: item.state.lowercased() != "visible",
                cells: extractor.cells,
                maxRow: extractor.maxRow,
                maxCol: extractor.maxCol
            ))
        }

        return WorkbookData(sheets: sheets, fileName: url.lastPathComponent)
    }

    private static func normalizeEntry(_ target: String) -> String {
        var value = target
        if value.hasPrefix("/") { value.removeFirst() }
        if value.hasPrefix("xl/") { return value }
        return "xl/" + value
    }

    // MARK: 内部 XML 提取器

    private struct SheetMeta {
        let name: String
        let state: String
        let rid: String
        var target: String = ""
    }

    private final class WorkbookMetaExtractor: NSObject, XMLParserDelegate {
        private(set) var items: [SheetMeta] = []

        func parser(_ parser: XMLParser,
                    didStartElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "sheet" {
                items.append(SheetMeta(
                    name: attributeDict["name"] ?? "Sheet",
                    state: attributeDict["state"] ?? "visible",
                    rid: attributeDict["r:id"] ?? attributeDict["id"] ?? ""
                ))
            } else if local == "Relationship" {
                let rid = attributeDict["Id"] ?? ""
                let target = attributeDict["Target"] ?? ""
                if let index = items.firstIndex(where: { $0.rid == rid }) {
                    items[index].target = target
                }
            }
        }
    }

    private static func parseWorkbookMeta(url: URL) -> [SheetMeta] {
        var result: [SheetMeta] = []
        if let xml = DocumentParser.readZipEntry(zip: url, entry: "xl/workbook.xml") {
            let extractor = WorkbookMetaExtractor()
            let parser = XMLParser(data: Data(xml.utf8))
            parser.delegate = extractor
            _ = parser.parse()
            result = extractor.items
        }
        if let rels = DocumentParser.readZipEntry(zip: url, entry: "xl/_rels/workbook.xml.rels") {
            let extractor = WorkbookMetaExtractor()
            let parser = XMLParser(data: Data(rels.utf8))
            parser.delegate = extractor
            _ = parser.parse()
            for rel in extractor.items {
                if let index = result.firstIndex(where: { $0.rid == rel.rid }) {
                    result[index].target = rel.target
                }
            }
        }
        return result
    }

    private final class SharedStringsExtractor: NSObject, XMLParserDelegate {
        private(set) var strings: [String] = []
        private var current = ""
        private var inText = false

        func parser(_ parser: XMLParser,
                    didStartElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "si" { current = "" }
            if local == "t" { inText = true }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inText { current += string }
        }

        func parser(_ parser: XMLParser,
                    didEndElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "t" { inText = false }
            if local == "si" { strings.append(current) }
        }
    }

    private static func parseSharedStrings(url: URL, entries: [String]) -> [String] {
        guard entries.contains("xl/sharedStrings.xml"),
              let xml = DocumentParser.readZipEntry(zip: url, entry: "xl/sharedStrings.xml") else {
            return []
        }
        let extractor = SharedStringsExtractor()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = extractor
        _ = parser.parse()
        return extractor.strings
    }

    private final class StylesExtractor: NSObject, XMLParserDelegate {
        private(set) var numFmtIds: [Int] = []
        private(set) var customDateFormats: Set<Int> = []
        private var inCellXfs = false
        private var inNumFmts = false

        func parser(_ parser: XMLParser,
                    didStartElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "cellXfs" { inCellXfs = true }
            if local == "numFmts" { inNumFmts = true }
            if local == "xf" && inCellXfs {
                numFmtIds.append(Int(attributeDict["numFmtId"] ?? "0") ?? 0)
            }
            if local == "numFmt" && inNumFmts {
                let code = attributeDict["formatCode"] ?? ""
                let lowered = code.lowercased()
                let looksDate = lowered.contains("yy") || lowered.contains("mm") ||
                                lowered.contains("dd") || lowered.contains("hh")
                if looksDate, let identifier = Int(attributeDict["numFmtId"] ?? "") {
                    customDateFormats.insert(identifier)
                }
            }
        }

        func parser(_ parser: XMLParser,
                    didEndElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?) {
            let local = elementName.split(separator: ":").last.map(String.init) ?? elementName
            if local == "cellXfs" { inCellXfs = false }
            if local == "numFmts" { inNumFmts = false }
        }

        func isDate(styleIndex: Int) -> Bool {
            guard styleIndex >= 0, styleIndex < numFmtIds.count else { return false }
            let identifier = numFmtIds[styleIndex]
            if (14...22).contains(identifier) || (45...47).contains(identifier) { return true }
            return customDateFormats.contains(identifier)
        }
    }

    private struct StyleInfo {
        let extractor: StylesExtractor

        func isDate(styleIndex: Int) -> Bool {
            extractor.isDate(styleIndex: styleIndex)
        }
    }

    private static func parseStyles(url: URL, entries: [String]) -> StyleInfo {
        var extractor = StylesExtractor()
        if entries.contains("xl/styles.xml"),
           let xml = DocumentParser.readZipEntry(zip: url, entry: "xl/styles.xml") {
            let parser = XMLParser(data: Data(xml.utf8))
            parser.delegate = extractor
            _ = parser.parse()
        }
        return StyleInfo(extractor: extractor)
    }

    private final class WorksheetExtractor: NSObject, XMLParserDelegate {
        private(set) var cells: [Int: [Int: CellData]] = [:]
        private(set) var maxRow = -1
        private(set) var maxCol = -1

        private let sharedStrings: [String]
        private let styles: StyleInfo

        private var currentRow = 0
        private var currentCol = 0
        private var currentType = ""
        private var currentStyle = 0
        private var formulaText = ""
        private var valueText = ""
        private var inFormula = false
        private var inValue = false
        private var inInlineText = false

        init(sharedStrings: [String], styles: StyleInfo) {
            self.sharedStrings = sharedStrings
            self.styles = styles
        }

        private func localName(_ name: String) -> String {
            name.split(separator: ":").last.map(String.init) ?? name
        }

        private func columnIndex(_ letters: String) -> Int {
            var value = 0
            for char in letters.uppercased() {
                guard let scalar = char.unicodeScalars.first,
                      scalar.value >= 65, scalar.value <= 90 else { continue }
                value = value * 26 + Int(scalar.value - 64)
            }
            return max(0, value - 1)
        }

        private func position(from ref: String) -> (row: Int, col: Int)? {
            let letters = ref.prefix { $0.isLetter }
            let digits = ref.drop { $0.isLetter }
            guard !letters.isEmpty, let rowNumber = Int(digits), rowNumber > 0 else { return nil }
            return (rowNumber - 1, columnIndex(String(letters)))
        }

        func parser(_ parser: XMLParser,
                    didStartElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?,
                    attributes attributeDict: [String: String] = [:]) {
            switch localName(elementName) {
            case "c":
                currentType = attributeDict["t"] ?? ""
                currentStyle = Int(attributeDict["s"] ?? "0") ?? 0
                formulaText = ""
                valueText = ""
                inFormula = false
                inValue = false
                inInlineText = false
                if let position = position(from: attributeDict["r"] ?? "") {
                    currentRow = position.row
                    currentCol = position.col
                }
            case "f":
                inFormula = true
            case "v":
                inValue = true
            case "is":
                inInlineText = true
            case "t":
                if inInlineText { inInlineText = true }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inFormula { formulaText += string }
            if inValue { valueText += string }
            if inInlineText { valueText += string }
        }

        func parser(_ parser: XMLParser,
                    didEndElement elementName: String,
                    namespaceURI: String?,
                    qualifiedName qName: String?) {
            switch localName(elementName) {
            case "f":
                inFormula = false
            case "v":
                inValue = false
            case "t":
                if inInlineText { inInlineText = false }
            case "c":
                commitCell()
            default:
                break
            }
        }

        private func commitCell() {
            let kind: CellKind
            var display = valueText

            switch currentType {
            case "s":
                kind = .text
                if let index = Int(valueText.trimmingCharacters(in: .whitespacesAndNewlines)),
                   index >= 0, index < sharedStrings.count {
                    display = sharedStrings[index]
                }
            case "inlineStr", "str":
                kind = .text
            case "b":
                kind = .bool
                display = valueText == "1" ? "TRUE" : "FALSE"
            case "e":
                kind = .errorValue
            case "d":
                kind = .date
                display = formatDateSerial(display)
            default:
                if styles.isDate(styleIndex: currentStyle) {
                    kind = .date
                    display = formatDateSerial(display)
                } else {
                    kind = .number
                }
            }

            let formula = formulaText.trimmingCharacters(in: .whitespacesAndNewlines)
            let cell = CellData(
                kind: kind,
                value: display,
                formula: formula.isEmpty ? nil : formula
            )

            guard !cell.isReallyEmpty else { return }
            cells[currentRow, default: [:]][currentCol] = cell
            maxRow = max(maxRow, currentRow)
            maxCol = max(maxCol, currentCol)
        }

        private func formatDateSerial(_ raw: String) -> String {
            guard let serial = Double(raw), serial > 0 else { return raw }
            // Excel 1900 日期系统含虚构的 1900-02-29，serial > 60 需回退一天
            let epoch: TimeInterval = serial > 60 ? -2209075200 : -2208988800
            let offset = serial > 60 ? serial : serial - 1
            let date = Date(timeIntervalSince1970: epoch + offset * 86400)
            let formatter = DateFormatter()
            formatter.dateFormat = serial < 2 ? "yyyy-MM-dd HH:mm" : "yyyy-MM-dd"
            return formatter.string(from: date)
        }
    }
}
