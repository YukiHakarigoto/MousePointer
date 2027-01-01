//
//  WorkingFolderRecoveryTests.swift
//  MousePointerTests
//
//  解压工作目录失效后的自愈。
//
//  背景（真实故障）：编辑 .poi 主题时，解压缓存目录可能被回收或替换，
//  编辑器手上的 sourceURL 就指向了不存在的目录。底层报错是
//  "Creating a temporary file via mktemp failed … errno 2"，
//  表现为"切换鼠标指针状态时每次都弹保存失败"。
//  自愈的做法是：重新解析主题目录，并把所有 sourceURL 指过去。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("工作目录恢复")
struct WorkingFolderRecoveryTests {

    /// 画一个实心方块：空 NSImage 没有 CGImage，无法编码成 CUR
    private func makeImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        NSColor.systemPink.setFill()
        NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        image.unlockFocus()
        return image
    }

    private func makeCursor(id: String, sourceURL: URL?) -> CursorDisplayItem {
        let image = makeImage()
        return CursorDisplayItem(
            id: id, name: id, frames: [image], frameCount: 1,
            frameDurationMs: nil, fps: nil, cursorSize: "32x32",
            hotspotX: 0, hotspotY: 0, isAnimated: false,
            image: image, sourceURL: sourceURL
        )
    }

    @Test("指向旧目录的路径被改到新目录，文件名保持不变")
    func remapsPointingCursors() {
        let old = URL(fileURLWithPath: "/tmp/unpacked/主题A-UUID1")
        let fresh = URL(fileURLWithPath: "/tmp/unpacked/主题A-UUID2")
        let cursors = [
            makeCursor(id: "Normal", sourceURL: old.appendingPathComponent("Normal select.ani")),
            makeCursor(id: "Text", sourceURL: old.appendingPathComponent("Text select.ani")),
        ]

        let remapped = WorkingFolderRecovery.remap(cursors, from: old, to: fresh)

        #expect(remapped[0].sourceURL?.path == fresh.appendingPathComponent("Normal select.ani").path)
        #expect(remapped[1].sourceURL?.path == fresh.appendingPathComponent("Text select.ani").path)
        // 其余字段原样保留
        #expect(remapped[0].id == "Normal")
        #expect(remapped[0].frames.count == 1)
    }

    @Test("不属于旧目录的条目原样保留（不该被误改）")
    func keepsUnrelatedCursors() {
        let old = URL(fileURLWithPath: "/tmp/unpacked/主题A-UUID1")
        let fresh = URL(fileURLWithPath: "/tmp/unpacked/主题A-UUID2")
        let other = URL(fileURLWithPath: "/tmp/unpacked/别的主题/Text.cur")
        let noURL = makeCursor(id: "Empty", sourceURL: nil)

        let cursors = [makeCursor(id: "Other", sourceURL: other), noURL]
        let remapped = WorkingFolderRecovery.remap(cursors, from: old, to: fresh)

        #expect(remapped[0].sourceURL?.path == other.path)
        #expect(remapped[1].sourceURL == nil)
    }

    @Test("旧目录是前缀相同的兄弟目录时不会被误判")
    func doesNotMatchSiblingWithCommonPrefix() {
        let old = URL(fileURLWithPath: "/tmp/unpacked/主题A-UUID1")
        let fresh = URL(fileURLWithPath: "/tmp/unpacked/主题A-UUID2")
        // "主题A-UUID10" 与 "主题A-UUID1" 前缀相同，但不是同一个目录
        let sibling = URL(fileURLWithPath: "/tmp/unpacked/主题A-UUID10/Text.cur")

        let remapped = WorkingFolderRecovery.remap(
            [makeCursor(id: "Sibling", sourceURL: sibling)], from: old, to: fresh)

        #expect(remapped[0].sourceURL?.path == sibling.path, "按目录比较，不能按字符串前缀")
    }

    @Test("目录真被删掉后，重新解析能拿到可用的新目录并含原文件")
    func rereresolveAfterDeletionWorks() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WorkingFolderRecovery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let service = CursorLibraryService(themesDirectoryOverride: dir)
        let folder = dir.appendingPathComponent("主题甲", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = ThemeProject(name: "主题甲")
        let projectData = try #require(project.encoded())
        try projectData.write(to: folder.appendingPathComponent(ThemeProject.fileName))
        try CursorThemeBuilder.setContent([makeImage()], forState: "Normal", in: folder)

        // 打包成 .poi，模拟"从压缩包打开"
        let poi = dir.appendingPathComponent("主题甲.poi")
        try ZipUtils.storeContents(folder: folder, to: poi)
        try FileManager.default.removeItem(at: folder)

        let first = service.resolveThemeFolder(named: "主题甲")
        #expect(FileManager.default.fileExists(atPath: first.path))

        // 模拟缓存目录被回收
        try FileManager.default.removeItem(at: first)
        #expect(!FileManager.default.fileExists(atPath: first.path))

        // 再次解析应重新解压出可用目录，且文件在里面 —— 自愈的关键一步
        let second = service.resolveThemeFolder(named: "主题甲")
        #expect(FileManager.default.fileExists(atPath: second.path))
        #expect(!service.loadThemeCursors(named: "主题甲").isEmpty,
                "重新解析后应能读到主题内容")
    }
}
