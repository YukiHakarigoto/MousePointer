//
//  PlainTextRenderer.swift
//  MousePointer
//
//  把 Markdown 说明转换成纯文本，供 Windows/README.txt、Linux/安装说明.txt 等
//  “没有 Markdown 阅读器也能直接看”的文件使用。
//
//  只做展示层去符号，不改变模板本身：模板仍然按 Markdown 维护。
//

import Foundation

nonisolated enum PlainTextRenderer {

    /// Markdown → 纯文本（去标题/加粗/行内代码/引用等符号，链接保留文字）
    static func plainText(from markdown: String) -> String {
        var lines = markdown.components(separatedBy: "\n")
        var inCodeFence = false

        for index in lines.indices {
            var line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 代码围栏 ``` 整行去掉
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                lines[index] = ""
                continue
            }
            if inCodeFence { continue }

            // 标题：去掉开头的 #
            if let match = line.range(of: "^[ \t]*#{1,6}[ \t]+", options: .regularExpression) {
                line.removeSubrange(match)
                line = line.trimmingCharacters(in: .whitespaces)
            }

            // 引用：去掉开头的 >
            line = line.replacingOccurrences(of: "^[ \t]*>[ \t]?", with: "", options: .regularExpression)

            // 无序列表：- * + → 统一成 ·（纯文本里也常见）
            line = line.replacingOccurrences(of: "^([ \t]*)[-*+][ \t]+",
                                             with: "$1· ",
                                             options: .regularExpression)

            // 链接 [文字](地址) → 文字
            line = line.replacingOccurrences(of: "\\[([^\\]]*)\\]\\([^)]*\\)",
                                             with: "$1",
                                             options: .regularExpression)

            // 行内代码 `code` → code
            line = line.replacingOccurrences(of: "`([^`]*)`", with: "$1", options: .regularExpression)

            // 加粗 **x** / __x__ → x；斜体 *x* / _x_ → x
            line = line.replacingOccurrences(of: "\\*\\*([^*]+)\\*\\*", with: "$1", options: .regularExpression)
            line = line.replacingOccurrences(of: "__([^_]+)__", with: "$1", options: .regularExpression)
            line = line.replacingOccurrences(of: "(?<![\\*\\w])\\*([^*\\n]+)\\*(?![\\*\\w])", with: "$1", options: .regularExpression)

            // 标题用下划线装饰时保留文字，去掉多余空白
            lines[index] = line
        }

        // 合并多余空行并去掉行尾空格
        let cleaned = lines
            .map { $0.replacingOccurrences(of: "[ \t]+$", with: "", options: .regularExpression) }
            .joined(separator: "\n")
        var result = cleaned
        while result.contains("\n\n\n") {
            result = result.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }
}
