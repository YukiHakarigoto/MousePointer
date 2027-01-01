//
//  ThemeCategoryTests.swift
//  MousePointerTests
//
//  品类保留标签：解析、过滤、发布合并，以及 ThemeProject 的向后兼容。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("品类标签")
struct ThemeCategoryTests {

    // MARK: 线上标签 → 品类

    @Test("没有品类标签的旧作品按鼠标指针处理")
    func defaultsToCursor() {
        #expect(ThemeCategory.fromWorkshopTags([]) == .cursor)
        #expect(ThemeCategory.fromWorkshopTags(["Miku", "可爱"]) == .cursor)
    }

    @Test("能识别品类标签，忽略大小写与空格")
    func parsesReservedTag() {
        #expect(ThemeCategory.fromWorkshopTags(["鼠标指针"]) == .cursor)
        #expect(ThemeCategory.fromWorkshopTags([" 鼠标 指针 "]) == .cursor)
        #expect(ThemeCategory.fromWorkshopTags(["Miku", "鼠标指针"]) == .cursor)
    }

    @Test("保留标签判断")
    func detectsReservedTags() {
        #expect(ThemeCategory.isReservedTag("鼠标指针"))
        #expect(ThemeCategory.isReservedTag(" 鼠标指针 "))
        #expect(!ThemeCategory.isReservedTag("Miku"))
        #expect(!ThemeCategory.isReservedTag(""))
    }

    // MARK: 用户标签过滤

    @Test("过滤品类标签并保序去重")
    func filtersReservedTags() {
        let tags = ["鼠标指针", "Miku", "miku", " 标签 ", "鼠标指针", ""]
        #expect(ThemeCategory.userTags(from: tags) == ["Miku", "标签"])
    }

    // MARK: 发布合并

    @Test("发布标签 = 品类标签 + 用户标签，去重后品类在前")
    func mergesTagsForPublish() {
        let merged = ThemeCategory.mergedWorkshopTags(
            userTags: ["Miku", "鼠标指针", "可爱"],
            category: .cursor
        )
        #expect(merged == ["鼠标指针", "Miku", "可爱"])
    }

    @Test("空标签也至少带上品类标签")
    func alwaysIncludesCategoryTag() {
        #expect(ThemeCategory.mergedWorkshopTags(userTags: [], category: .cursor) == ["鼠标指针"])
    }

    @Test("合并后不超过 Steam 的 32 个标签上限")
    func capsAtSteamLimit() {
        let many = (1...40).map { "标签\($0)" }
        let merged = ThemeCategory.mergedWorkshopTags(userTags: many, category: .cursor)
        #expect(merged.count == ThemeCategory.maxWorkshopTags)
        #expect(merged.first == "鼠标指针")
        #expect(merged.last == "标签\(ThemeCategory.maxWorkshopTags - 1)")
    }

    // MARK: ThemeProject 兼容

    private func decodeProject(_ json: String) throws -> ThemeProject {
        let data = try #require(json.data(using: .utf8))
        return try #require(ThemeProject.decode(from: data))
    }

    @Test("旧项目没有 category 字段时默认鼠标指针")
    func decodesLegacyProject() throws {
        let project = try decodeProject(#"{"name":"测试","version":"1.0","tags":["可爱"]}"#)
        #expect(project.category == .cursor)
        #expect(project.tags == ["可爱"])
    }

    @Test("未知品类值回退为鼠标指针，不让整份元数据解码失败")
    func fallsBackOnUnknownCategory() throws {
        let project = try decodeProject(#"{"name":"测试","category":"pet"}"#)
        #expect(project.category == .cursor)
        #expect(project.name == "测试")
    }

    @Test("编码会写出 category，重新解码保持不变，本地标签不掺品类标签")
    func roundTripsCategory() throws {
        var project = try decodeProject(#"{"name":"测试","tags":["可爱"]}"#)
        project.category = .cursor
        let data = try #require(project.encoded())
        let decoded = try #require(ThemeProject.decode(from: data))
        #expect(decoded.category == .cursor)
        #expect(decoded.tags == ["可爱"])
    }
}
