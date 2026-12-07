import Foundation

// MARK: - 模型

enum DiffLineType: Equatable, Sendable {
    case equal
    case changed
    case added
    case removed

    var label: String {
        switch self {
        case .equal:   return "相同"
        case .changed: return "修改"
        case .added:   return "新增"
        case .removed: return "删除"
        }
    }
}

struct LineEntry: Equatable, Sendable {
    /// 1-based 行号
    let number: Int
    let text: String
}

struct DiffLine: Identifiable, Sendable {
    let id = UUID()
    let type: DiffLineType
    let left: LineEntry?
    let right: LineEntry?
}

struct DiffStats: Sendable {
    var added = 0
    var removed = 0
    var changed = 0
    var equal = 0

    var totalChanges: Int { added + removed + changed }
}

struct DiffResult: Sendable {
    let lines: [DiffLine]
    /// 有差异的行在 lines 中的索引，供导航使用
    let changedIndices: [Int]
    let stats: DiffStats
}

// MARK: - Diff 引擎

/// 基于 Myers O(ND) 算法的换行级差异计算，纯函数、可后台调用。
enum DiffEngine {

    static func compare(left: [String], right: [String]) -> DiffResult {
        let edits = myersDiff(left, right)
        let lines = align(edits, left: left, right: right)

        var stats = DiffStats()
        var changedIndices: [Int] = []
        for (index, line) in lines.enumerated() {
            switch line.type {
            case .equal:
                stats.equal += 1
            case .changed:
                stats.changed += 1
                changedIndices.append(index)
            case .added:
                stats.added += 1
                changedIndices.append(index)
            case .removed:
                stats.removed += 1
                changedIndices.append(index)
            }
        }

        return DiffResult(lines: lines, changedIndices: changedIndices, stats: stats)
    }

    // MARK: Myers 算法

    private enum Edit {
        case equal
        case delete
        case insert
    }

    private static func myersDiff(_ a: [String], _ b: [String]) -> [Edit] {
        let n = a.count
        let m = b.count

        if n == 0 && m == 0 { return [] }
        if n == 0 { return Array(repeating: .insert, count: m) }
        if m == 0 { return Array(repeating: .delete, count: n) }

        let max = n + m
        let offset = max
        // 限制搜索深度：正常文档差异 D 远小于总行数；
        // 极端情况下退化后直接返回"全删+全插"，避免 O((N+M)^2) 内存膨胀。
        let depthLimit = min(max, 2000)
        var v = [Int](repeating: 0, count: 2 * max + 1)
        var trace: [[Int]] = []
        trace.reserveCapacity(depthLimit + 1)

        for d in 0...depthLimit {
            trace.append(v)
            var k = -d
            while k <= d {
                let kIndex = k + offset
                var x: Int
                if k == -d || (k != d && v[kIndex - 1] < v[kIndex + 1]) {
                    x = v[kIndex + 1]
                } else {
                    x = v[kIndex - 1] + 1
                }
                var y = x - k

                while x < n && y >= 0 && y < m && a[x] == b[y] {
                    x += 1
                    y += 1
                }
                v[kIndex] = x

                if x >= n && y >= m {
                    return backtrack(trace, a, b, d, offset)
                }
                k += 2
            }
        }

        // 超过深度上限：退化为整体替换
        return Array(repeating: .delete, count: n) + Array(repeating: .insert, count: m)
    }

    private static func backtrack(_ trace: [[Int]],
                                  _ a: [String],
                                  _ b: [String],
                                  _ d: Int,
                                  _ offset: Int) -> [Edit] {
        var x = a.count
        var y = b.count
        var edits: [Edit] = []

        for depth in stride(from: d, through: 1, by: -1) {
            let v = trace[depth]
            let k = x - y
            let kIndex = k + offset

            let prevK: Int
            if k == -depth || (k != depth && v[kIndex - 1] < v[kIndex + 1]) {
                prevK = k + 1
            } else {
                prevK = k - 1
            }

            let prevX = v[prevK + offset]
            let prevY = prevX - prevK

            while x > prevX && y > prevY {
                edits.append(.equal)
                x -= 1
                y -= 1
            }

            if x == prevX {
                edits.append(.insert)
                y -= 1
            } else {
                edits.append(.delete)
                x -= 1
            }
        }

        while x > 0 && y > 0 {
            edits.append(.equal)
            x -= 1
            y -= 1
        }
        while x > 0 {
            edits.append(.delete)
            x -= 1
        }
        while y > 0 {
            edits.append(.insert)
            y -= 1
        }

        return edits.reversed()
    }

    // MARK: 通用序列对齐（供表格行/列签名对齐复用）

    /// 返回左右序列的对齐结果；nil 表示该侧为插入或删除。
    static func alignedIndices(left: [String], right: [String]) -> [(Int?, Int?)] {
        let edits = myersDiff(left, right)
        var result: [(Int?, Int?)] = []
        var li = 0
        var ri = 0
        for edit in edits {
            switch edit {
            case .equal:
                result.append((li, ri))
                li += 1
                ri += 1
            case .delete:
                result.append((li, nil))
                li += 1
            case .insert:
                result.append((nil, ri))
                ri += 1
            }
        }
        return result
    }

    // MARK: 编辑脚本 → 对齐视图模型

    private static func align(_ edits: [Edit], left: [String], right: [String]) -> [DiffLine] {
        var result: [DiffLine] = []
        var leftNo = 1
        var rightNo = 1
        var i = 0

        while i < edits.count {
            switch edits[i] {
            case .equal:
                result.append(DiffLine(
                    type: .equal,
                    left: LineEntry(number: leftNo, text: left[leftNo - 1]),
                    right: LineEntry(number: rightNo, text: right[rightNo - 1])
                ))
                leftNo += 1
                rightNo += 1
                i += 1

            case .delete, .insert:
                var deleted: [String] = []
                var inserted: [String] = []
                var collecting = true

                while collecting && i < edits.count {
                    switch edits[i] {
                    case .delete:
                        deleted.append(left[leftNo - 1])
                        leftNo += 1
                        i += 1
                    case .insert:
                        inserted.append(right[rightNo - 1])
                        rightNo += 1
                        i += 1
                    case .equal:
                        collecting = false
                    }
                }

                let leftStart = leftNo - deleted.count
                let rightStart = rightNo - inserted.count
                let pairCount = min(deleted.count, inserted.count)

                for offset in 0..<pairCount {
                    result.append(DiffLine(
                        type: .changed,
                        left: LineEntry(number: leftStart + offset, text: deleted[offset]),
                        right: LineEntry(number: rightStart + offset, text: inserted[offset])
                    ))
                }
                if deleted.count > pairCount {
                    for offset in pairCount..<deleted.count {
                        result.append(DiffLine(
                            type: .removed,
                            left: LineEntry(number: leftStart + offset, text: deleted[offset]),
                            right: nil
                        ))
                    }
                }
                if inserted.count > pairCount {
                    for offset in pairCount..<inserted.count {
                        result.append(DiffLine(
                            type: .added,
                            left: nil,
                            right: LineEntry(number: rightStart + offset, text: inserted[offset])
                        ))
                    }
                }
            }
        }

        return result
    }

    // MARK: 行内字符级公共前后缀（供 UI 高亮）

    /// 返回左右文本的最长公共前缀与后缀长度（以 Character 计），用于行内细粒度高亮。
    static func commonAffix(left: String, right: String) -> (prefix: Int, suffix: Int) {
        let a = Array(left)
        let b = Array(right)

        var prefix = 0
        while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] {
            prefix += 1
        }

        var suffix = 0
        while suffix < a.count - prefix && suffix < b.count - prefix
                && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
            suffix += 1
        }

        return (prefix, suffix)
    }
}
