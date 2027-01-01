//
//  CursorDropAssignmentTests.swift
//  MousePointerTests
//
//  多文件拖放按文件名自动分配到鼠标指针状态。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("拖放文件名分配")
struct CursorDropAssignmentTests {

    private func url(_ name: String) -> URL {
        URL(fileURLWithPath: "/tmp/drop/\(name)")
    }

    private func state(_ name: String) -> String? {
        CursorDropAssigner.stateName(forFileURL: url(name))
    }

    // MARK: 名称匹配

    @Test("常见别名能识别")
    func matchesCommonAliases() {
        #expect(state("Normal.png") == "Normal")
        #expect(state("arrow.png") == "Normal")
        #expect(state("Hand.cur") == "Link")
        #expect(state("Wait.ani") == "Busy")
        #expect(state("SizeAll.png") == "Move")
        #expect(state("dgn1.png") == "Diagonal1")
    }

    @Test("展示名与注册表角色名能识别")
    func matchesDisplayAndRegistryNames() {
        #expect(state("Normal select.png") == "Normal")
        #expect(state("Horizontal resize.png") == "Horizontal")
        #expect(state("Vertical text select.png") == "VerticalText")
        #expect(state("AppStarting.png") == "Working")
        #expect(state("IBeam.png") == "Text")
    }

    @Test("中文展示名能识别")
    func matchesChineseDisplayNames() {
        #expect(state("正常选择.png") == "Normal")
        #expect(state("文本选择.png") == "Text")
        #expect(state("在后台工作.png") == "Working")
        #expect(state("拖拽.png") == "Grab")
        #expect(state("对角线调整大小 1.png") == "Diagonal1")
    }

    @Test("带序号/括号/副本等装饰的文件名能识别")
    func matchesDecoratedNames() {
        #expect(state("Busy_01.png") == "Busy")
        #expect(state("Busy-2.png") == "Busy")
        #expect(state("busy 10.png") == "Busy")
        #expect(state("Busy (2).png") == "Busy")
        #expect(state("Busy - 副本.png") == "Busy")
        #expect(state("Busy - Copy (2).png") == "Busy")
        #expect(state("01_Normal.png") == "Normal")
        #expect(state("Text select (2).png") == "Text")
        #expect(state("Zoom In.png") == "ZoomIn")
    }

    @Test("拆分单词与相邻词组合能识别")
    func matchesTokenCombinations() {
        #expect(state("text_select.png") == "Text")
        #expect(state("link-select-3.png") == "Link")
        #expect(state("diagonal resize 2.png") == "Diagonal2")
    }

    @Test("认不出状态的名字返回 nil")
    func rejectsUnknownNames() {
        #expect(state("screenshot.png") == nil)
        #expect(state("Miku 完整版 2.png") == nil)
        #expect(state("hello_world.png") == nil)
        #expect(state("icon (1).png") == nil)
    }

    // MARK: 分组

    @Test("按状态分组，状态按展示顺序、帧按文件名自然排序")
    func assignsGroups() {
        let result = CursorDropAssigner.assign([
            url("Busy_10.png"),
            url("Normal.png"),
            url("Busy_2.png"),
            url("Text select.png"),
            url("screenshot.png"),
        ])

        #expect(result.groups.map(\.state) == ["Normal", "Text", "Busy"])
        guard result.groups.count == 3 else { return }
        #expect(result.groups[0].urls.map(\.lastPathComponent) == ["Normal.png"])
        #expect(result.groups[1].urls.map(\.lastPathComponent) == ["Text select.png"])
        #expect(result.groups[2].urls.map(\.lastPathComponent) == ["Busy_2.png", "Busy_10.png"])
        #expect(result.unmatched.map(\.lastPathComponent) == ["screenshot.png"])
    }

    @Test("不支持的文件类型进入未识别列表")
    func rejectsUnsupportedExtensions() {
        let result = CursorDropAssigner.assign([
            url("Normal.png"),
            url("Busy.txt"),
        ])
        #expect(result.groups.count == 1)
        #expect(result.groups.first?.state == "Normal")
        #expect(result.unmatched.map(\.lastPathComponent) == ["Busy.txt"])
    }

    @Test("支持 .cur / .ani 扩展名大小写")
    func supportsCursorExtensions() {
        #expect(CursorDropAssigner.isSupportedFile(url("Normal.CUR")))
        #expect(CursorDropAssigner.isSupportedFile(url("Busy.Ani")))
        #expect(!CursorDropAssigner.isSupportedFile(url("a.txt")))
    }
}
