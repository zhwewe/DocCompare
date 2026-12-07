import SwiftUI
import AppKit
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
}

// MARK: - 主视图

struct ContentView: View {
    @State private var leftURL: URL?
    @State private var rightURL: URL?
    @State private var leftDoc: ParsedDocument?
    @State private var rightDoc: ParsedDocument?
    @State private var diff: DiffResult?

    @State private var isComparing = false
    @State private var errorMessage: String?
    @State private var viewMode: ViewMode = .sideBySide
    @State private var currentDiffIndex = 0
    @State private var importTarget: ImportTarget = .left
    @State private var showImporter = false

    private var comparisonKey: String {
        "\(leftURL?.path ?? "")||\(rightURL?.path ?? "")"
    }

    private var highlightIndex: Int? {
        guard let diff, !diff.changedIndices.isEmpty else { return nil }
        return diff.changedIndices[currentDiffIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()

            if let errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text(errorMessage)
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
                .background(Color.red.opacity(0.08))
            }

            content
            Divider()
            statusBar
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.item],
            allowsMultipleSelection: false
        ) { result in
            handleImport(result)
        }
        .task(id: comparisonKey) {
            await performComparison()
        }
    }

    // MARK: 工具栏

    private var toolbar: some View {
        HStack(spacing: 10) {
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
                }
            )

            Button {
                let oldLeft = leftURL
                leftURL = rightURL
                rightURL = oldLeft
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 14))
                    .frame(width: 26, height: 26)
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
                }
            )

            Spacer(minLength: 8)

            Picker("", selection: $viewMode) {
                ForEach(ViewMode.allCases) { mode in
                    Label(mode.rawValue, systemImage: mode.iconName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(width: 176)
            .help("切换对比视图")

            Button {
                exportReport()
            } label: {
                Label("导出报告", systemImage: "square.and.arrow.up")
            }
            .disabled(diff == nil)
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
                Text("正在解析并比较文档…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let diff, let leftDoc, let rightDoc {
            VStack(spacing: 0) {
                diffToolbar(diff: diff)
                Divider()

                Group {
                    switch viewMode {
                    case .sideBySide:
                        SideBySideView(
                            lines: diff.lines,
                            highlightIndex: highlightIndex,
                            leftTitle: leftDoc.fileName,
                            rightTitle: rightDoc.fileName
                        )
                    case .unified:
                        UnifiedView(
                            lines: diff.lines,
                            highlightIndex: highlightIndex,
                            title: "\(leftDoc.fileName) ↔ \(rightDoc.fileName)"
                        )
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            emptyState
        }
    }

    private func diffToolbar(diff: DiffResult) -> some View {
        HStack(spacing: 14) {
            StatBadge(label: "相同", count: diff.stats.equal, color: .secondary)
            StatBadge(label: "新增", count: diff.stats.added, color: .green)
            StatBadge(label: "删除", count: diff.stats.removed, color: .red)
            StatBadge(label: "修改", count: diff.stats.changed, color: .orange)

            Spacer()

            if diff.changedIndices.isEmpty {
                Label("两个文档内容完全一致", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.green)
            } else {
                Button {
                    moveDifference(-1)
                } label: {
                    Image(systemName: "chevron.up")
                }
                .buttonStyle(.borderless)
                .help("上一个差异 (⌘↑)")

                Text("\(currentDiffIndex + 1) / \(diff.changedIndices.count)")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 62)

                Button {
                    moveDifference(1)
                } label: {
                    Image(systemName: "chevron.down")
                }
                .buttonStyle(.borderless)
                .help("下一个差异 (⌘↓)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.5))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.on.doc")
                .font(.system(size: 54))
                .foregroundStyle(.secondary.opacity(0.45))

            Text("文档对比工具")
                .font(.title2.weight(.semibold))

            Text("在上方选择，或直接把两个文件拖进来")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                supportRow(icon: "doc.text", text: "纯文本  txt / md / json / yaml / 代码源文件 …")
                supportRow(icon: "doc.richtext", text: "Word  docx / docm")
                supportRow(icon: "tablecells", text: "Excel  xlsx / xlsm")
                supportRow(icon: "rectangle.on.rectangle.angled", text: "PowerPoint  pptx / pptm")
            }
            .padding(16)
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func supportRow(icon: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .frame(width: 20)
                .foregroundStyle(Color.accentColor)
            Text(text)
                .font(.system(size: 12))
            Spacer()
        }
    }

    private var statusBar: some View {
        HStack {
            if let leftDoc, let rightDoc {
                Text("\(leftDoc.fileName) (\(leftDoc.lines.count) 行)   ↔   \(rightDoc.fileName) (\(rightDoc.lines.count) 行)")
            } else {
                Text("等待选择文件")
            }
            Spacer()
            Text("DocCompare · Apple Silicon 原生")
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
    }

    // MARK: 行为

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            _ = url.startAccessingSecurityScopedResource()
            switch importTarget {
            case .left:  leftURL = url
            case .right: rightURL = url
            }
            errorMessage = nil
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    @MainActor
    private func performComparison() async {
        guard let leftURL, let rightURL else {
            leftDoc = nil
            rightDoc = nil
            diff = nil
            return
        }

        isComparing = true
        errorMessage = nil
        defer { isComparing = false }

        do {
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
        } catch let error as DocumentParseError {
            errorMessage = error.errorDescription ?? "解析文档失败"
            diff = nil
        } catch {
            errorMessage = error.localizedDescription
            diff = nil
        }
    }

    private func moveDifference(_ direction: Int) {
        guard let diff, !diff.changedIndices.isEmpty else { return }
        let count = diff.changedIndices.count
        currentDiffIndex = (currentDiffIndex + direction + count) % count
    }

    private func exportReport() {
        guard let diff, let leftDoc, let rightDoc else { return }

        let html = HTMLExporter.generate(
            diff: diff,
            leftName: leftDoc.fileName,
            rightName: rightDoc.fileName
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

// MARK: - 文件槽（可拖拽）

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
                Image(systemName: document?.type.iconName ?? "doc.badge.plus")
                    .font(.system(size: 20))
                    .foregroundStyle(document == nil ? Color.secondary : Color.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(url?.lastPathComponent ?? title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 168, alignment: .leading)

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
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: 226, height: 48, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(isTargeted
                          ? Color.accentColor.opacity(0.16)
                          : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isTargeted
                            ? Color.accentColor
                            : Color(nsColor: .separatorColor).opacity(0.55),
                            lineWidth: isTargeted ? 2 : 1)
            )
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

private struct StatBadge: View {
    let label: String
    let count: Int
    let color: Color

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
            Text("\(label) \(count)")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - HTML 报告导出

private enum HTMLExporter {
    static func generate(diff: DiffResult, leftName: String, rightName: String) -> String {
        var rows = ""
        rows.reserveCapacity(diff.lines.count * 120)

        for line in diff.lines {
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
        <h1>DocCompare 对比报告</h1>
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
