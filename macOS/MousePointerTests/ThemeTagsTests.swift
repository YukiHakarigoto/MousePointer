//
//  ThemeTagsTests.swift
//  MousePointerTests
//
//  标签批量解析与 Steam 打开链接的构造。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("标签批量解析")
struct ThemeTagsTests {

    @Test("中英文逗号、顿号、分号、换行、空格都能分隔标签")
    func splitsByCommonSeparators() {
        #expect(ThemeTagParser.split("像素, 可爱、紫色；治愈 ; 小猫\n动物") ==
                ["像素", "可爱", "紫色", "治愈", "小猫", "动物"])
    }

    @Test("连续分隔符与前后空白不会产生空标签")
    func ignoresEmptyEntries() {
        #expect(ThemeTagParser.split("  ,, 像素 , , ") == ["像素"])
        #expect(ThemeTagParser.split("").isEmpty)
        #expect(ThemeTagParser.split("   ").isEmpty)
    }

    @Test("重复标签只保留第一个，保持输入顺序")
    func deduplicatesPreservingOrder() {
        #expect(ThemeTagParser.split("像素,可爱,像素,可爱,紫色") == ["像素", "可爱", "紫色"])
    }

    @Test("合并新标签：已有顺序不变，新标签追加")
    func mergesIntoExisting() {
        let merged = ThemeTagParser.merge(existing: ["像素", "可爱"], adding: "可爱,紫色 治愈")
        #expect(merged == ["像素", "可爱", "紫色", "治愈"])
    }

    @Test("批量编辑按列表整体解析")
    func parsesList() {
        #expect(ThemeTagParser.parseList("像素\n可爱\n\n紫色") == ["像素", "可爱", "紫色"])
    }
}

@Suite("Steam 打开链接")
struct SteamOpenURLTests {

    @Test("构造 steam://openurl/ 链接")
    func buildsSteamOpenURL() throws {
        let target = try #require(URL(string: "https://steamcommunity.com/profiles/10000000000000001/myworkshopfiles/?appid=4855690"))
        let steamURL = try #require(ProjectLinkOpener.steamOpenURL(for: target))
        #expect(steamURL.absoluteString == "steam://openurl/https://steamcommunity.com/profiles/10000000000000001/myworkshopfiles/?appid=4855690")
        #expect(steamURL.scheme == "steam")
    }
}
