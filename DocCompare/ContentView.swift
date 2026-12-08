import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

// MARK: - 辅助类型

enum ViewMode: String, CaseIterable, Identifiable {
    case sideBySide = "并排"
    case unified = "统一"

    var id: String { rawValue }

    var iconName: String {
        switch self {
        case .sideBySide: return "rectangle.split.2x1"
        case .unified: return "rectangle"
        }
    }
}

private enum ImportTarget {
    case left
    case right
}

extension DocumentType {
    var iconName: String {
        switch self {
        case .text:    return "doc.text"
        case .docx:    return "doc.richtext"
        case .xlsx:    return "tablecells"
        case .pptx:    return "rectangle.on.rectangle.angled"
        case .unknown: return "questionmark.folder"
        }
    }

    var badgeColor: Color {
        switch self {
        case .text:    return .blue
        case .docx:    return .indigo
        case .xlsx:    return .green
        case .pptx:    return .orange
        case .unknown: return .gray
        }
    }
}

// MARK: - 主视图

struct ContentView: View {
    @State private var leftURL: URL?
    @State private var rightURL: URL?
    @State private var leftDoc: ParsedDocument?
    @State private var rightDoc: ParsedDocument?
    @State private var diff: DiffResult?

    @State private var leftWorkbook: WorkbookData?
    @State private var rightWorkbook: WorkbookData?
    @State private var workbookDiff: WorkbookDiff?
    @State private var manualPairs: [String: String] = [:]

    @State private var isComparing = false
    @State private var errorMessage: String?
    @State private var viewMode: ViewMode = .sideBySide
    @State private var currentDiffIndex = 0
    @State private var importTarget: ImportTarget = .left
    @State private var showImporter = false
    @State private var isWindowDropTarget = false

    @AppStorage("DocCompare.onlyDifferences") private var onlyDifferences = false
    @AppStorage("DocCompare.compareMode") private var compareModeRaw = SpreadsheetCompareMode.values.rawValue

    @State private var showAbout = false

    private var compareMode: SpreadsheetCompareMode {
        SpreadsheetCompareMode(rawValue: compareModeRaw) ?? .values
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.5"
        let build = info?["CFBundleVersion"] as? String ?? "6"
        return "\(short) (\(build))"
    }

    private var comparisonKey: String {
        "\(leftURL?.path ?? "")||\(rightURL?.path ?? "")"
    }

    /// 当前实际展示的行：开启「只看差异」时隐藏所有相同行。
    private var displayLines: [DiffLine] {
        guard let diff else { return [] }
        return onlyDifferences ? diff.lines.filter { $0.type != .equal } : diff.lines
    }

    /// 差异导航位置 → 展示列表中的索引。
    private var highlightIndex: Int? {
        guard let diff, !diff.changedIndices.isEmpty else { return nil }
        let original = diff.changedIndices[currentDiffIndex]
        guard onlyDifferences else { return original }
        var visible = 0
        for (index, line) in diff.lines.enumerated() {
            if line.type == .equal { continue }
            if index == original { return visible }
            visible += 1
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()

            if let errorMessage {
                errorBanner(errorMessage)
            }

            content
            Divider()
            statusBar
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .onDrop(of: [.fileURL], isTargeted: $isWindowDropTarget) { providers in
            handleGlobalDrop(providers)
        }
        .task(id: comparisonKey) {
            await performComparison()
        }
        .onChange(of: compareModeRaw) { _ in
            recomputeWorkbook()
        }
        .onReceive(NotificationCenter.default.publisher(for: .docCompareShowAbout)) { _ in
            showAbout = true
        }
        .sheet(isPresented: $showAbout) {
            AboutView(version: appVersion)
        }
    }

    // MARK: 顶部工具栏

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "doc.on.doc.fill")
                    .font(.system(size: 21))
                    .foregroundStyle(Color.accentColor)
                    .symbolRenderingMode(.hierarchical)
                VStack(alignment: .leading, spacing: 0) {
                    Text("DocCompare")
                        .font(.system(size: 13, weight: .bold))
                    Text("文档对比")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 118, alignment: .leading)

            Divider()
                .frame(height: 30)

            FileSlot(
                title: "左侧文件",
                url: leftURL,
                document: leftDoc,
                onSelect: {
                    importTarget = .left
                    showImporter = true
                },
                onDropURL: { url in
                    _ = url.startAccessingSecurityScopedResource()
                    leftURL = url
                    errorMessage = nil
                }
            )

            Button {
                let oldLeft = leftURL
                leftURL = rightURL
                rightURL = oldLeft
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("交换左右文件")
            .disabled(leftURL == nil || rightURL == nil)

            FileSlot(
                title: "右侧文件",
                url: rightURL,
                document: rightDoc,
                onSelect: {
                    importTarget = .right
                    showImporter = true
                },
                onDropURL: { url in
                    _ = url.startAccessingSecurityScopedResource()
                    rightURL = url
                    errorMessage = nil
                }
            )

            Spacer(minLength: 8)

            if workbookDiff != nil {
                HStack(spacing: 5) {
                    Image(systemName: "function")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .help("表格比较内容")

                    Picker("", selection: Binding(
                        get: { compareMode },
                        set: { compareModeRaw = $0.rawValue }
                    )) {
                        ForEach(SpreadsheetCompareMode.allCases) { mode in
                            Text(mode.shortLabel).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 124)
                    .help("「数值」忽略公式差异只比结果；「公式」连公式写法一起比")
                }
            }

            Picker("", selection: $viewMode) {
                ForEach(ViewMode.allCases) { mode in
                    Label(mode.rawValue, systemImage: mode.iconName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 164)
            .help("切换对比视图")

            Button {
                exportReport()
            } label: {
                Label("导出报告", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(diff == nil && workbookDiff == nil)

            Button {
                showAbout = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 13))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .help("关于 DocCompare · 联系方式 e24@foxmail.com")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: 主体

    @ViewBuilder
    private var content: some View {
        if isComparing {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.large)
                Text("正在解析并比较文档…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let workbookDiff {
            SpreadsheetCompareView(diff: workbookDiff, onRemap: performRemap)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let diff, let leftDoc, let rightDoc {
            VStack(spacing: 0) {
                diffToolbar(diff: diff)
                Divider()

                if diff.changedIndices.isEmpty {
                    identicalView(diff: diff)
                } else {
                    Group {
                        switch viewMode {
                        case .sideBySide:
                            SideBySideView(
                                lines: displayLines,
                                highlightIndex: highlightIndex,
                                leftTitle: leftDoc.fileName,
                                rightTitle: rightDoc.fileName
                            )
                        case .unified:
                            UnifiedView(
                                lines: displayLines,
                                highlightIndex: highlightIndex,
                                title: "\(leftDoc.fileName) ↔ \(rightDoc.fileName)"
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else {
            emptyState
        }
    }

    private func diffToolbar(diff: DiffResult) -> some View {
        HStack(spacing: 10) {
            StatChip(label: "相同", count: diff.stats.equal, color: .gray)
            StatChip(label: "新增", count: diff.stats.added, color: .green)
            StatChip(label: "删除", count: diff.stats.removed, color: .red)
            StatChip(label: "修改", count: diff.stats.changed, color: .orange)

            Spacer(minLength: 8)

            Toggle(isOn: $onlyDifferences) {
                Label("只看差异", systemImage: "line.3.horizontal.decrease.circle")
                    .font(.system(size: 11))
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("隐藏内容完全相同的行，聚焦差异")

            Divider()
                .frame(height: 18)

            HStack(spacing: 4) {
                Button {
                    moveDifference(-1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.borderless)
                .help("上一个差异")

                Text("\(currentDiffIndex + 1) / \(diff.changedIndices.count)")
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
                .help("下一个差异")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(message)
                .font(.system(size: 12))
            Spacer()
            Button {
                self.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .foregroundStyle(.red)
        .background(Color.red.opacity(0.09))
    }

    // MARK: 空状态 / 一致状态

    private var emptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 26)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.18), Color.accentColor.opacity(0.03)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 122, height: 122)

                Image(systemName: isWindowDropTarget ? "arrow.down.doc.fill" : "doc.on.doc.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(Color.accentColor)
                    .symbolRenderingMode(.hierarchical)
                    .scaleEffect(isWindowDropTarget ? 1.08 : 1.0)
                    .animation(.easeInOut(duration: 0.16), value: isWindowDropTarget)
            }

            Text("拖入两个文件，立即开始对比")
                .font(.system(size: 21, weight: .semibold))

            Text("也可点击上方文件槽选择；两个文件拖到任意位置都会自动比较")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Button {
                importTarget = .left
                showImporter = true
            } label: {
                Label("选择文件", systemImage: "folder.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)

            HStack(spacing: 8) {
                FormatBadge(text: "TXT / MD", color: .blue)
                FormatBadge(text: "DOCX", color: .indigo)
                FormatBadge(text: "XLSX", color: .green)
                FormatBadge(text: "PPTX", color: .orange)
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .stroke(
                    isWindowDropTarget ? Color.accentColor : Color(nsColor: .separatorColor),
                    style: StrokeStyle(lineWidth: isWindowDropTarget ? 2 : 1, dash: [6, 4])
                )
                .padding(20)
        )
    }

    private func identicalView(diff: DiffResult) -> some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.green.opacity(0.12))
                    .frame(width: 96, height: 96)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.green)
            }
            Text("两个文档内容完全一致")
                .font(.system(size: 19, weight: .semibold))
            Text("共比较 \(diff.stats.equal) 行 · 未发现差异")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)

            if let leftWorkbook, let rightWorkbook {
                Text("\(leftWorkbook.fileName)  \(leftWorkbook.sheets.count) 个工作表   ↔   \(rightWorkbook.fileName)  \(rightWorkbook.sheets.count) 个工作表")
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else if let leftDoc, let rightDoc {
                Text("\(leftDoc.fileName)  \(leftDoc.lines.count) 行   ↔   \(rightDoc.fileName)  \(rightDoc.lines.count) 行")
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                Text("等待选择文件")
            }

            Spacer()

            if let workbookDiff {
                Text(workbookDiff.mode == .formulas ? "公式模式" : "数值模式")
                    .foregroundStyle(.secondary)
                Text("·")
                    .foregroundStyle(.secondary)
                Text("\(workbookDiff.totalDiffs) 处差异")
                    .foregroundStyle(Color.accentColor)
                Text("·")
                    .foregroundStyle(.secondary)
            } else if let diff, !diff.changedIndices.isEmpty {
                Text("\(diff.changedIndices.count) 处差异")
                    .foregroundStyle(Color.accentColor)
                Text("·")
                    .foregroundStyle(.secondary)
            }
            Button {
                showAbout = true
            } label: {
                Text("DocCompare v\(appVersion) · e24@foxmail.com")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("查看关于与联系方式")
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    // MARK: 行为

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            if urls.count >= 2 {
                applyDroppedURLs(urls)
            } else if let url = urls.first {
                _ = url.startAccessingSecurityScopedResource()
                switch importTarget {
                case .left:  leftURL = url
                case .right: rightURL = url
                }
                errorMessage = nil
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    /// 支持一次拖入两个（或更多）文件：前两个自动分配左右并触发比较。
    private func handleGlobalDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []

        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            self.applyDroppedURLs(urls)
        }
        return true
    }

    private func applyDroppedURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        urls.forEach { _ = $0.startAccessingSecurityScopedResource() }

        if urls.count >= 2 {
            leftURL = urls[0]
            rightURL = urls[1]
        } else {
            let url = urls[0]
            if leftURL == nil {
                leftURL = url
            } else if rightURL == nil {
                rightURL = url
            } else {
                rightURL = url
            }
        }
        errorMessage = nil
    }

    @MainActor
    private func performComparison() async {
        guard let leftURL, let rightURL else {
            leftDoc = nil
            rightDoc = nil
            diff = nil
            leftWorkbook = nil
            rightWorkbook = nil
            workbookDiff = nil
            return
        }

        isComparing = true
        errorMessage = nil
        defer { isComparing = false }

        let bothSpreadsheets = DocumentType.detect(from: leftURL) == .xlsx
            && DocumentType.detect(from: rightURL) == .xlsx

        do {
            if bothSpreadsheets {
                let mode = compareMode
                let result = try await Task.detached(priority: .userInitiated) {
                    let l = try WorkbookParser.parse(url: leftURL)
                    let r = try WorkbookParser.parse(url: rightURL)
                    let d = SpreadsheetEngine.compare(l, r, manualPairs: [:], mode: mode)
                    return (l, r, d)
                }.value

                leftWorkbook = result.0
                rightWorkbook = result.1
                workbookDiff = result.2
                manualPairs = [:]
                leftDoc = nil
                rightDoc = nil
                diff = nil
            } else {
                let result = try await Task.detached(priority: .userInitiated) {
                    let l = try DocumentParser.parse(url: leftURL)
                    let r = try DocumentParser.parse(url: rightURL)
                    let d = DiffEngine.compare(left: l.lines, right: r.lines)
                    return (l, r, d)
                }.value

                leftDoc = result.0
                rightDoc = result.1
                diff = result.2
                currentDiffIndex = 0
                leftWorkbook = nil
                rightWorkbook = nil
                workbookDiff = nil
            }
        } catch let error as DocumentParseError {
            errorMessage = error.errorDescription ?? "解析文档失败"
            diff = nil
            workbookDiff = nil
        } catch {
            errorMessage = error.localizedDescription
            diff = nil
            workbookDiff = nil
        }
    }

    private func performRemap(_ pairs: [String: String]) {
        guard let leftWorkbook, let rightWorkbook else { return }
        manualPairs = pairs
        workbookDiff = SpreadsheetEngine.compare(leftWorkbook,
                                                 rightWorkbook,
                                                 manualPairs: pairs,
                                                 mode: compareMode)
    }

    /// 切换「数值 / 公式」模式后，用已解析的两份工作簿重新比较，无需再次读文件。
    private func recomputeWorkbook() {
        guard let leftWorkbook, let rightWorkbook else { return }
        workbookDiff = SpreadsheetEngine.compare(leftWorkbook,
                                                 rightWorkbook,
                                                 manualPairs: manualPairs,
                                                 mode: compareMode)
    }

    private func moveDifference(_ direction: Int) {
        guard let diff, !diff.changedIndices.isEmpty else { return }
        let count = diff.changedIndices.count
        currentDiffIndex = (currentDiffIndex + direction + count) % count
    }

    private func exportWorkbookReport(_ workbook: WorkbookDiff) {
        let html = WorkbookExporter.html(workbook)
        let panel = NSSavePanel()
        panel.title = "导出表格对比报告"
        panel.nameFieldStringValue = "DocCompare_Workbook_Report.html"
        panel.allowedContentTypes = [.html]

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try html.write(to: url, atomically: true, encoding: .utf8)
                let base = url.deletingPathExtension().lastPathComponent
                let csvURL = url.deletingLastPathComponent()
                    .appendingPathComponent(base + "_diffs.csv")
                try WorkbookExporter.csv(workbook).write(to: csvURL, atomically: true, encoding: .utf8)
                NSWorkspace.shared.open(url)
            } catch {
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = "导出失败"
                    alert.informativeText = error.localizedDescription
                    alert.alertStyle = .warning
                    alert.runModal()
                }
            }
        }
    }

    private func exportReport() {
        if let workbookDiff {
            exportWorkbookReport(workbookDiff)
            return
        }

        guard let diff, let leftDoc, let rightDoc else { return }

        let html = HTMLExporter.generate(
            diff: diff,
            leftName: leftDoc.fileName,
            rightName: rightDoc.fileName,
            onlyDifferences: onlyDifferences
        )

        let panel = NSSavePanel()
        panel.title = "导出对比报告"
        panel.nameFieldStringValue = "DocCompare_Report.html"
        panel.allowedContentTypes = [.html]

        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try html.write(to: url, atomically: true, encoding: .utf8)
                NSWorkspace.shared.open(url)
            } catch {
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = "导出失败"
                    alert.informativeText = error.localizedDescription
                    alert.alertStyle = .warning
                    alert.runModal()
                }
            }
        }
    }
}

// MARK: - 关于

extension Notification.Name {
    static let docCompareShowAbout = Notification.Name("DocCompareShowAbout")
}

struct AboutView: View {
    let version: String

    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    private let contact = "e24@foxmail.com"

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            detailGrid
            Divider()
            contactCard
            Divider()
            footer
        }
        .frame(width: 392)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(nsImage: NSApplication.shared.applicationIconImage
                  ?? NSImage(named: "AppIcon")
                  ?? NSImage(size: NSSize(width: 82, height: 82)))
                .resizable()
                .frame(width: 82, height: 82)
                .shadow(color: .black.opacity(0.16), radius: 6, y: 3)

            Text("DocCompare")
                .font(.system(size: 21, weight: .bold))

            Text("文档对比 · 版本 \(version)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Text("Apple Silicon 原生 · 无需登录 · 本地比较不上传")
                .font(.system(size: 10))
                .foregroundStyle(.secondary.opacity(0.85))
        }
        .padding(.top, 22)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity)
    }

    private var detailGrid: some View {
        VStack(alignment: .leading, spacing: 9) {
            aboutRow(icon: "doc.text", color: .blue,
                     title: "纯文本 / 代码",
                     detail: "txt、md、json、swift、py 等，行级差异并排与统一视图")

            aboutRow(icon: "doc.richtext", color: .indigo,
                     title: "Word 文档",
                     detail: "docx 段落级比较")

            aboutRow(icon: "tablecells", color: .green,
                     title: "Excel 表格",
                     detail: "多工作表自动配对；数值 / 公式两种比较模式；列可隐藏")

            aboutRow(icon: "rectangle.on.rectangle.angled", color: .orange,
                     title: "PowerPoint",
                     detail: "pptx 幻灯片文本比较")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private func aboutRow(icon: String, color: Color, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11))
                .foregroundStyle(color)
                .frame(width: 16, height: 14)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                Text(detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }

    private var contactCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("联系方式")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Image(systemName: "envelope.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)

                Text(contact)
                    .font(.system(size: 13, weight: .medium, design: .monospaced))
                    .textSelection(.enabled)

                Spacer(minLength: 6)

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(contact, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Link(destination: URL(string: "mailto:\(contact)")!) {
                    Label("写邮件", systemImage: "paperplane")
                        .font(.system(size: 10))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor.opacity(0.20), lineWidth: 1)
            )

            Text("遇到问题、想要新功能，或发现对比结果不对，直接发邮件说明即可。")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text("© 2026 DocCompare")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
            Spacer()
            Button("关闭") { dismiss() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }
}

// MARK: - 界面组件

private struct FileSlot: View {
    let title: String
    let url: URL?
    let document: ParsedDocument?
    let onSelect: () -> Void
    let onDropURL: (URL) -> Void

    @State private var isTargeted = false

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill((document?.type.badgeColor ?? Color.secondary).opacity(0.15))
                        .frame(width: 34, height: 34)
                    Image(systemName: document?.type.iconName ?? "doc.badge.plus")
                        .font(.system(size: 16))
                        .foregroundStyle(document?.type.badgeColor ?? Color.secondary)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(url?.lastPathComponent ?? title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 176, alignment: .leading)

                    if let document {
                        Text("\(document.lines.count) 行 · \(document.type.displayName)")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("点击选择或拖入文件")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(width: 240, height: 50, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9)
                    .fill(isTargeted
                          ? Color.accentColor.opacity(0.14)
                          : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9)
                    .stroke(isTargeted
                            ? Color.accentColor
                            : Color(nsColor: .separatorColor).opacity(0.5),
                            lineWidth: isTargeted ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
            guard let provider = providers.first else { return false }
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                guard let data = item as? Data,
                      let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
                DispatchQueue.main.async {
                    onDropURL(url)
                }
            }
            return true
        }
    }
}

private struct StatChip: View {
    let label: String
    let count: Int
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Text("\(count)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 6))
    }
}

private struct FormatBadge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.system(size: 9, weight: .semibold, design: .monospaced))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 5))
    }
}

// MARK: - 表格报告导出

private enum WorkbookExporter {
    static func html(_ workbook: WorkbookDiff) -> String {
        var sections = ""
        for pair in workbook.pairs {
            sections += "<h2>\(escape(pair.title)) <small>\(pair.kind.label) · \(pair.diffCount) 处差异</small></h2>\n"
            if pair.diffs.isEmpty {
                sections += "<p class=\"none\">无差异</p>\n"
                continue
            }
            sections += "<table><thead><tr><th>单元格</th><th>类型</th><th>旧值</th><th>新值</th></tr></thead><tbody>\n"
            for item in pair.diffs {
                let kinds = item.kinds.map { $0.label }.joined(separator: "/")
                sections += "<tr><td>\(escape(item.address))</td><td>\(escape(kinds))</td>"
                    + "<td>\(escape(item.oldText))</td><td>\(escape(item.newText))</td></tr>\n"
            }
            sections += "</tbody></table>\n"
        }

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <title>DocCompare 表格对比报告</title>
        <style>
        body { font-family: -apple-system, "PingFang SC", Menlo, monospace; font-size: 12px; margin: 24px; color: #1d1d1f; }
        h1 { font-size: 20px; margin-bottom: 4px; }
        h2 { font-size: 14px; margin-top: 22px; border-bottom: 1px solid #e5e5e5; padding-bottom: 4px; }
        h2 small { font-weight: normal; color: #86868b; margin-left: 8px; }
        .meta { color: #6e6e73; margin-bottom: 12px; }
        .none { color: #86868b; }
        table { border-collapse: collapse; width: 100%; table-layout: fixed; }
        th, td { border-bottom: 1px solid #e5e5e5; padding: 3px 8px; text-align: left; word-break: break-all; }
        th { background: #f5f5f7; }
        td:nth-child(1) { width: 90px; font-family: Menlo, monospace; }
        td:nth-child(2) { width: 120px; }
        </style>
        </head>
        <body>
        <h1>DocCompare 表格对比报告</h1>
        <div class="meta">\(escape(workbook.leftFileName)) &nbsp;↔&nbsp; \(escape(workbook.rightFileName)) · 共 \(workbook.totalDiffs) 处差异 · \(workbook.mode == .formulas ? "公式模式" : "数值模式")</div>
        \(sections)
        </body>
        </html>
        """
    }

    static func csv(_ workbook: WorkbookDiff) -> String {
        var lines = ["sheet,cell,kind,old_value,new_value"]
        for pair in workbook.pairs {
            for item in pair.diffs {
                let kinds = item.kinds.map { $0.label }.joined(separator: "/")
                let row = [pair.title, item.address, kinds, item.oldText, item.newText]
                    .map { csvCell($0) }
                    .joined(separator: ",")
                lines.append(row)
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func csvCell(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}

// MARK: - HTML 报告导出

private enum HTMLExporter {
    static func generate(diff: DiffResult,
                         leftName: String,
                         rightName: String,
                         onlyDifferences: Bool) -> String {
        var rows = ""
        let sourceLines = onlyDifferences ? diff.lines.filter { $0.type != .equal } : diff.lines
        rows.reserveCapacity(sourceLines.count * 120)

        for line in sourceLines {
            let cssClass: String
            switch line.type {
            case .equal:   cssClass = "eq"
            case .changed: cssClass = "ch"
            case .added:   cssClass = "ad"
            case .removed: cssClass = "rm"
            }
            let leftNo = line.left?.number.description ?? ""
            let rightNo = line.right?.number.description ?? ""
            let leftText = escape(line.left?.text ?? "")
            let rightText = escape(line.right?.text ?? "")
            rows += "<tr class=\"\(cssClass)\"><td class=\"num\">\(leftNo)</td><td>\(leftText)</td>"
                + "<td class=\"num\">\(rightNo)</td><td>\(rightText)</td></tr>\n"
        }

        let filterNote = onlyDifferences ? "（仅差异）" : ""

        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <title>DocCompare 对比报告</title>
        <style>
        body { font-family: -apple-system, "PingFang SC", Menlo, monospace; font-size: 12px; margin: 24px; color: #1d1d1f; }
        h1 { font-size: 20px; margin-bottom: 4px; }
        .meta { color: #6e6e73; margin-bottom: 12px; }
        .stats { color: #424245; margin-bottom: 14px; }
        .stats span { margin-right: 18px; }
        table { border-collapse: collapse; width: 100%; table-layout: fixed; }
        th, td { border-bottom: 1px solid #e5e5e5; padding: 2px 8px; vertical-align: top; word-break: break-all; }
        th { background: #f5f5f7; text-align: left; position: sticky; top: 0; }
        td.num { width: 48px; color: #86868b; text-align: right; user-select: none; }
        .ch td { background: #fff4e5; }
        .ad td:nth-child(3), .ad td:nth-child(4) { background: #e8f7ec; }
        .rm td:nth-child(1), .rm td:nth-child(2) { background: #fdeaea; }
        </style>
        </head>
        <body>
        <h1>DocCompare 对比报告 \(filterNote)</h1>
        <div class="meta">\(escape(leftName)) &nbsp;↔&nbsp; \(escape(rightName))</div>
        <div class="stats">
          <span>相同 \(diff.stats.equal)</span>
          <span>新增 \(diff.stats.added)</span>
          <span>删除 \(diff.stats.removed)</span>
          <span>修改 \(diff.stats.changed)</span>
        </div>
        <table>
        <thead><tr><th></th><th>\(escape(leftName))</th><th></th><th>\(escape(rightName))</th></tr></thead>
        <tbody>
        \(rows)
        </tbody>
        </table>
        </body>
        </html>
        """
    }

    /// 转义用户内容，防止 HTML 注入。
    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
}
