//
//  SystemCursorCatalogTests.swift
//  MousePointerTests
//
//  验证系统鼠标指针枚举：确保 CGSCursorNameForSystemCursor 在本机可用，
//  并且能稳定枚举出系统定义鼠标指针。macOS 更新导致接口变动时，这里会先失败。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("系统鼠标指针枚举")
struct SystemCursorCatalogTests {

    @Test("能枚举出至少一个系统鼠标指针")
    func enumeratesSomething() {
        let entries = SystemCursorCatalog.entries()
        #expect(!entries.isEmpty, "枚举结果为空，说明系统接口不可用或返回格式变了")
    }

    @Test("包含最基本的 Arrow 与 IBeam")
    func containsCoreCursors() {
        let names = Set(SystemCursorCatalog.entries().map(\.name))
        #expect(names.contains("com.apple.coregraphics.Arrow"))
        #expect(names.contains("com.apple.coregraphics.IBeam"))
    }

    @Test("结果按 ID 升序且不重复")
    func sortedAndUnique() {
        let entries = SystemCursorCatalog.entries()
        let ids = entries.map(\.id)
        #expect(ids == ids.sorted(), "应按 ID 升序")
        #expect(Set(ids).count == ids.count, "ID 不应重复")
    }

    @Test("名称都有统一前缀，且标记了是否已映射")
    func namesAreWellFormed() {
        let entries = SystemCursorCatalog.entries()
        #expect(entries.allSatisfy { !$0.name.isEmpty })
        // 系统定义鼠标指针都带 com.apple.coregraphics. 前缀
        #expect(entries.allSatisfy { $0.name.hasPrefix("com.apple.coregraphics.") })

        // 映射表里的名称应被判定为已映射
        let arrow = entries.first { $0.name == "com.apple.coregraphics.Arrow" }
        #expect(arrow?.isMapped == true)
    }

    @Test("名称到 ID 的映射可用于激活系统鼠标指针")
    func nameToID() {
        let map = SystemCursorCatalog.nameToID()
        #expect(map["com.apple.coregraphics.Arrow"] == 0)
        #expect(map["com.apple.coregraphics.IBeam"] == 1)
        // 映射里不应出现重复名称（一个名字只对应一个 ID）
        #expect(map.count == SystemCursorCatalog.entries().count)
    }

    @Test("纯文本清单包含每个条目")
    func plainTextCoversAll() {
        let entries = SystemCursorCatalog.entries()
        let text = SystemCursorCatalog.plainText(entries)
        for entry in entries {
            #expect(text.contains(entry.name))
        }
    }
}
