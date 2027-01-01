//
//  LibraryPreviewTests.swift
//  MousePointerTests
//
//  库页预览只解析 Normal：以前 loadNormalCursor 会解析整个主题的所有鼠标指针，
//  大主题下拖慢列表。这里确保行为仍然正确。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("库页预览加载")
struct LibraryPreviewTests {

    private func makeFolderTheme(sandbox: TempThemesSandbox,
                                 name: String,
                                 files: [String: Data]) throws {
        let folder = sandbox.root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (filename, data) in files {
            try data.write(to: folder.appendingPathComponent(filename))
        }
    }

    @Test("有 Normal 时预览取 Normal")
    func prefersNormal() throws {
        let sandbox = try TempThemesSandbox()
        try makeFolderTheme(sandbox: sandbox, name: "多状态主题", files: [
            "Text select.cur": makeCurData(hotspotX: 2, hotspotY: 2),
            "Normal select.cur": makeCurData(hotspotX: 9, hotspotY: 1),
        ])

        let preview = try #require(sandbox.library.loadNormalCursor(themeName: "多状态主题"))
        #expect(preview.id == "Normal")
        #expect(preview.hotspotX == 9)
    }

    @Test("没有 Normal 时回退取第一个鼠标指针")
    func fallsBackToFirstCursor() throws {
        let sandbox = try TempThemesSandbox()
        try makeFolderTheme(sandbox: sandbox, name: "只有文本", files: [
            "Text select.cur": makeCurData(hotspotX: 3, hotspotY: 4),
        ])

        let preview = try #require(sandbox.library.loadNormalCursor(themeName: "只有文本"))
        #expect(preview.id == "Text")
    }

    @Test("空主题不会崩，返回 nil")
    func returnsNilForEmptyTheme() throws {
        let sandbox = try TempThemesSandbox()
        try makeFolderTheme(sandbox: sandbox, name: "空主题", files: [:])
        #expect(sandbox.library.loadNormalCursor(themeName: "空主题") == nil)
    }
}

// MARK: - 发布请求

@Suite("发布请求字段")
struct WorkshopPublishRequestTests {

    @Test("默认不带更新说明")
    func defaultsToEmptyChangeNote() {
        let request = WorkshopPublishRequest(themeName: "主题", title: "标题", description: "")
        #expect(request.changeNote == "")
    }

    @Test("更新说明会带进请求")
    func carriesChangeNote() {
        let request = WorkshopPublishRequest(themeName: "主题", title: "标题", description: "",
                                             changeNote: "修复了鼠标指针在忙碌状态下闪烁的问题")
        #expect(request.changeNote == "修复了鼠标指针在忙碌状态下闪烁的问题")
    }

    @Test("品类标签合并后进请求，用户标签保持干净")
    func mergesCategoryTag() {
        let request = WorkshopPublishRequest(
            themeName: "主题",
            title: "标题",
            description: "",
            tags: ThemeCategory.mergedWorkshopTags(userTags: ["可爱"], category: .cursor)
        )
        #expect(request.tags == ["鼠标指针", "可爱"])
    }
}
