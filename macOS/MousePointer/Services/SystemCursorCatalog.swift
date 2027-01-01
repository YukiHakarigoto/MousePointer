//
//  SystemCursorCatalog.swift
//  MousePointer
//
//  系统鼠标指针总览：把 macOS 当前实际存在的「系统定义鼠标指针」枚举出来。
//
//  为什么需要：
//  macOS 每个大版本都可能新增系统鼠标指针（例如新版新增了 ID 100 ArrowS、101 IBeamS）。
//  硬编码的映射表一旦落后，就会出现「某些场景鼠标指针没变」的问题，且很难发现漏了哪个。
//  这里直接问系统，枚举出的清单既用于开发页诊断，也方便发现新增鼠标指针后补映射。
//
//  信息来自我们自己发现的系统接口：CGSCursorNameForSystemCursor。
//  注意它只覆盖「系统定义鼠标指针」；映射表里那批 com.apple.cursor.N 属于运行时注册鼠标指针，
//  不在此列（见开发页说明）。
//

import Foundation

/// 一个系统定义鼠标指针
nonisolated struct SystemCursorEntry: Identifiable, Hashable {
    /// 系统鼠标指针 ID
    let id: Int32
    /// 系统鼠标指针名称，形如 com.apple.coregraphics.IBeam
    let name: String
    /// 我们的映射表里是否已经用到这个名称
    let isMapped: Bool
}

nonisolated enum SystemCursorCatalog {
    /// 枚举范围：沿用实际可用的 0..<128（越界 ID 返回空，不会崩）
    private static let probeRange: Range<Int32> = 0..<128

    /// 当前全部系统定义鼠标指针，按 ID 升序
    static func entries() -> [SystemCursorEntry] {
        let mappedNames = Set(CURSOR_NAME_MAPPING.values.flatMap { $0 })
        var result: [SystemCursorEntry] = []
        for raw in probeRange {
            guard let pointer = CGSCursorNameForSystemCursor(raw),
                  let name = String(validatingUTF8: pointer),
                  !name.isEmpty else { continue }
            result.append(SystemCursorEntry(id: raw, name: name, isMapped: mappedNames.contains(name)))
        }
        return result.sorted { $0.id < $1.id }
    }

    /// 名称 → 数字 ID。应用器注册完鼠标指针后要用 ID 激活，这里统一查一次。
    static func nameToID() -> [String: Int32] {
        var map: [String: Int32] = [:]
        for entry in entries() { map[entry.name] = entry.id }
        return map
    }

    /// 复制到剪贴板用的纯文本清单
    static func plainText(_ entries: [SystemCursorEntry]) -> String {
        entries.map { entry in
            "ID \(entry.id)\t\(entry.name)\t\(entry.isMapped ? "已映射" : "未映射")"
        }.joined(separator: "\n")
    }
}
