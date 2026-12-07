import Foundation

// MARK: - 支持的文档类型

enum DocumentType: String, Sendable {
    case text
    case docx
    case xlsx
    case pptx
    case unknown

    var displayName: String {
        switch self {
        case .text:   return "文本"
        case .docx:   return "Word 文档"
        case .xlsx:   return "Excel 表格"
        case .pptx:   return "PPT 演示"
        case .unknown:return "未知格式"
        }
    }

    static func detect(from url: URL) -> DocumentType {
        switch url.pathExtension.lowercased() {
        case "txt", "text", "md", "markdown", "json", "xml", "plist", "yaml", "yml",
             "csv", "tsv", "log", "rtf",
             "swift", "py", "js", "jsx", "ts", "tsx", "java", "kt", "scala",
             "c", "cc", "cpp", "h", "hpp", "m", "mm", "go", "rs", "rb", "php",
             "sh", "bash", "zsh", "fish", "sql", "html", "htm", "css", "scss",
             "vue", "svelte", "ini", "conf", "cfg", "toml", "properties", "gradle",
             "dockerfile", "makefile", "gitignore":
            return .text
        case "docx", "docm":
            return .docx
        case "xlsx", "xlsm":
            return .xlsx
        case "pptx", "pptm":
            return .pptx
        default:
            return .unknown
        }
    }
}

// MARK: - 解析结果

struct ParsedDocument: Sendable {
    let lines: [String]
    let fileName: String
    let type: DocumentType

    var isEmpty: Bool {
        lines.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

// MARK: - 解析错误

enum DocumentParseError: LocalizedError {
    case unsupportedFormat(String)
    case readFailed(String)
    case unzipFailed(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return ext.isEmpty ? "无法识别文件格式" : "暂不支持 .\(ext) 格式"
        case .readFailed(let detail):
            return "读取文件失败：\(detail)"
        case .unzipFailed(let entry):
            return "解压失败或缺少内容：\(entry)"
        }
    }
}

// MARK: - 文档解析器

enum DocumentParser {

    static func parse(url: URL) throws -> ParsedDocument {
        let type = DocumentType.detect(from: url)
        let lines: [String]

        switch type {
        case .text:
            lines = try parseText(url: url)
        case .docx:
            lines = try parseDocx(url: url)
        case .xlsx:
            lines = try parseXlsx(url: url)
        case .pptx:
            lines = try parsePptx(url: url)
        case .unknown:
            throw DocumentParseError.unsupportedFormat(url.pathExtension)
        }

        return ParsedDocument(lines: lines, fileName: url.lastPathComponent, type: type)
    }

    // MARK: 纯文本

    private static func parseText(url: URL) throws -> [String] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw DocumentParseError.readFailed(error.localizedDescription)
        }

        var content: String?
        let candidates: [String.Encoding] = [.utf8, .utf16, gb18030Encoding, .isoLatin1]
        for encoding in candidates {
            if let decoded = String(data: data, encoding: encoding) {
                content = decoded
                break
            }
        }
        let text = content ?? String(decoding: data, as: UTF8.self)
        return splitLines(text)
    }

    private static var gb18030Encoding: String.Encoding {
        // kCFStringEncodingGB_18030_2000 = 0x80000631 (CoreFoundation 常量数值)
        let cfEncoding = CFStringEncoding(0x80000631)
        return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
    }

    private static func splitLines(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        return normalized.components(separatedBy: "\n")
    }

    // MARK: Word (.docx)

    private static func parseDocx(url: URL) throws -> [String] {
        guard let xml = readZipEntry(zip: url, entry: "word/document.xml") else {
            throw DocumentParseError.unzipFailed("word/document.xml")
        }
        let extractor = XMLTextExtractor(
            lineBreakElements: ["p"],
            textElements: ["t"],
            tabElements: ["tab"],
            breakElements: ["br"]
        )
        parseXML(xml, with: extractor)
        return extractor.finish()
    }

    // MARK: Excel (.xlsx)

    private static func parseXlsx(url: URL) throws -> [String] {
        let entries = listZipEntries(zip: url)
        guard entries.contains("xl/workbook.xml") else {
            throw DocumentParseError.unzipFailed("xl/workbook.xml")
        }

        // 1. 共享字符串表
        var sharedStrings: [String] = []
        if let xml = readZipEntry(zip: url, entry: "xl/sharedStrings.xml") {
            let extractor = XMLTextExtractor(
                lineBreakElements: ["si"],
                textElements: ["t"],
                tabElements: [],
                breakElements: []
            )
            parseXML(xml, with: extractor)
            sharedStrings = extractor.finish()
        }

        // 2. 各工作表
        let sheetEntries = entries
            .filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { sheetNumber($0) < sheetNumber($1) }

        var result: [String] = []
        for (index, entry) in sheetEntries.enumerated() {
            guard let xml = readZipEntry(zip: url, entry: entry) else { continue }
            let extractor = XLSXSheetExtractor(sharedStrings: sharedStrings)
            parseXML(xml, with: extractor)

            if !result.isEmpty { result.append("") }
            result.append("[工作表 \(index + 1)]")
            result.append(contentsOf: extractor.rows.map { $0.joined(separator: " | ") })
        }
        return result
    }

    // MARK: PowerPoint (.pptx)

    private static func parsePptx(url: URL) throws -> [String] {
        let entries = listZipEntries(zip: url)
        let slides = entries
            .filter {
                $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml")
                    && !$0.contains("_rels")
            }
            .sorted { sheetNumber($0) < sheetNumber($1) }

        guard !slides.isEmpty else {
            throw DocumentParseError.unzipFailed("ppt/slides/")
        }

        var result: [String] = []
        for (index, entry) in slides.enumerated() {
            guard let xml = readZipEntry(zip: url, entry: entry) else { continue }
            let extractor = XMLTextExtractor(
                lineBreakElements: ["p"],
                textElements: ["t"],
                tabElements: [],
                breakElements: ["br"]
            )
            parseXML(xml, with: extractor)

            if !result.isEmpty { result.append("") }
            result.append("[幻灯片 \(index + 1)]")
            result.append(contentsOf: extractor.finish())
        }
        return result
    }

    // MARK: 底层工具

    private static func sheetNumber(_ path: String) -> Int {
        let base = (path as NSString).lastPathComponent
        let digits = base
            .replacingOccurrences(of: "sheet", with: "")
            .replacingOccurrences(of: "slide", with: "")
            .replacingOccurrences(of: ".xml", with: "")
        return Int(digits) ?? Int.max
    }

    private static func parseXML(_ xml: String, with delegate: XMLParserDelegate) {
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        _ = parser.parse()
    }

    /// 通过系统 unzip 读取压缩包内某个文件，零第三方依赖。
    private static func readZipEntry(zip: URL, entry: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", zip.path, entry]

        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return nil
        }

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// 列出压缩包内所有文件名。
    private static func listZipEntries(zip: URL) -> [String] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-Z1", zip.path]

        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return []
        }

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let text = String(data: data, encoding: .utf8) else { return [] }

        return text
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }
}

// MARK: - 通用 XML 文本提取器

/// 在指定的结束元素处提交一行；只收集指定文本元素内的字符。
private final class XMLTextExtractor: NSObject, XMLParserDelegate {
    private(set) var lines: [String] = []
    private var buffer = ""
    private var captureDepth = 0

    private let lineBreakElements: Set<String>
    private let textElements: Set<String>
    private let tabElements: Set<String>
    private let breakElements: Set<String>

    init(lineBreakElements: Set<String>,
         textElements: Set<String>,
         tabElements: Set<String>,
         breakElements: Set<String>) {
        self.lineBreakElements = lineBreakElements
        self.textElements = textElements
        self.tabElements = tabElements
        self.breakElements = breakElements
    }

    private func localName(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        let local = localName(elementName)
        if textElements.isEmpty || textElements.contains(local) {
            captureDepth += 1
        }
        if tabElements.contains(local) {
            buffer += "\t"
        }
        if breakElements.contains(local) {
            commitLine()
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if captureDepth > 0 {
            buffer += string
        }
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        let local = localName(elementName)
        if lineBreakElements.contains(local) {
            commitLine()
        }
        if textElements.isEmpty || textElements.contains(local) {
            captureDepth = max(0, captureDepth - 1)
        }
    }

    private func commitLine() {
        lines.append(buffer)
        buffer = ""
    }

    /// 返回收集到的行；若有残留缓冲则补作最后一行。
    func finish() -> [String] {
        if !buffer.isEmpty { commitLine() }
        return lines
    }
}

// MARK: - Excel 工作表提取器

private final class XLSXSheetExtractor: NSObject, XMLParserDelegate {
    private(set) var rows: [[String]] = []
    private var currentRow: [String] = []
    private var cellText = ""
    private var captureCell = false
    private var cellAppended = false
    private var isSharedIndex = false
    private var isInlineString = false
    private let sharedStrings: [String]

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    private func localName(_ name: String) -> String {
        name.split(separator: ":").last.map(String.init) ?? name
    }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch localName(elementName) {
        case "row":
            currentRow = []
        case "c":
            cellText = ""
            cellAppended = false
            isSharedIndex = attributeDict["t"] == "s"
            isInlineString = attributeDict["t"] == "inlineStr"
        case "is":
            isInlineString = true
        case "v", "t":
            captureCell = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if captureCell {
            cellText += string
        }
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        switch localName(elementName) {
        case "v":
            if isSharedIndex,
               let index = Int(cellText.trimmingCharacters(in: .whitespacesAndNewlines)),
               index >= 0, index < sharedStrings.count {
                currentRow.append(sharedStrings[index])
            } else {
                currentRow.append(cellText)
            }
            cellAppended = true
            cellText = ""
            captureCell = false
        case "t":
            if isInlineString {
                currentRow.append(cellText)
                cellAppended = true
                cellText = ""
            }
            captureCell = false
        case "c":
            if !cellAppended {
                currentRow.append("")
            }
            isSharedIndex = false
            isInlineString = false
        case "row":
            rows.append(currentRow)
        default:
            break
        }
    }
}
