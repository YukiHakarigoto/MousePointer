//
//  ThemeTags.swift
//  MousePointer
//
//  标签的批量解析：支持一次输入/粘贴多个标签，并保持顺序去重。
//

import Foundation

nonisolated enum ThemeTagParser {
    /// 分隔符：中英文逗号、顿号、分号、换行、制表符与空格
    private static let separators: Set<Character> = [
        ",", "，", "、", ";", "；", "\n", "\r", "\t", " "
    ]

    /// 把一段文本拆成标签数组：去空白、去空项、保序去重
    static func split(_ raw: String) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        var current = ""

        func flush() {
            let tag = current.trimmingCharacters(in: .whitespacesAndNewlines)
            current = ""
            guard !tag.isEmpty else { return }
            guard seen.insert(tag).inserted else { return }
            result.append(tag)
        }

        for character in raw {
            if separators.contains(character) {
                flush()
            } else {
                current.append(character)
            }
        }
        flush()
        return result
    }

    /// 合并新输入的标签：保留已有顺序，新标签追加在后面
    static func merge(existing: [String], adding raw: String) -> [String] {
        var result = existing
        var seen = Set(existing)
        for tag in split(raw) where seen.insert(tag).inserted {
            result.append(tag)
        }
        return result
    }

    /// 批量编辑用：一行一个标签（也接受逗号分隔），整体替换
    static func parseList(_ raw: String) -> [String] {
        split(raw)
    }
}
