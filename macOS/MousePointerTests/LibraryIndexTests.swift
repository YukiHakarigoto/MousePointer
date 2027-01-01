//
//  LibraryIndexTests.swift
//  MousePointerTests
//
//  库索引与轻量元数据读取：压缩包只读单个条目，索引缓存可复用、可失效、可重建。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("库索引")
struct LibraryIndexTests {

    /// 在用户根直接造一个文件夹主题（避免走导入流程）
    private func makeFolderTheme(in sandbox: TempThemesSandbox,
                                 name: String,
                                 info: ThemeProject?) throws -> URL {
        let folder = sandbox.root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let info {
            let data = try #require(info.encoded())
            try data.write(to: folder.appendingPathComponent(ThemeProject.fileName))
        }
        return folder
    }

    @Test("压缩包单条目读取：存在的条目能读出，不存在返回 nil")
    func readsSingleZipEntry() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "zip源", filenames: ["Normal select.cur"])
        let info = ThemeProject(name: "zip源", author: "作者", version: "3.0")
        let data = try #require(info.encoded())
        try data.write(to: source.appendingPathComponent(ThemeProject.fileName))

        let zipURL = sandbox.root.deletingLastPathComponent().appendingPathComponent("entry.zip")
        try ZipUtils.storeContents(folder: source, to: zipURL)

        let read = try #require(try ZipUtils.readEntry(named: ThemeProject.fileName, from: zipURL))
        let decoded = try #require(ThemeProject.decode(from: read))
        #expect(decoded.name == "zip源")
        #expect(decoded.version == "3.0")

        #expect(try ZipUtils.readEntry(named: "不存在.json", from: zipURL) == nil)
    }

    @Test("索引包含用户根与工坊根，并给出展示名")
    func snapshotCoversBothRoots() throws {
        let sandbox = try TempThemesSandbox()
        _ = try makeFolderTheme(in: sandbox, name: "本地主题",
                                info: ThemeProject(name: "本地展示名", author: "我"))

        // 工坊根主题
        let base = sandbox.root.deletingLastPathComponent()
        let workshopRoot = base.appendingPathComponent("WorkshopThemes", isDirectory: true)
        let workshopFolder = workshopRoot.appendingPathComponent("作品-作者-42", isDirectory: true)
        try FileManager.default.createDirectory(at: workshopFolder, withIntermediateDirectories: true)
        var info = ThemeProject(name: "作品-作者-42")
        info.recordWorkshopImport(publishedFileId: "42", ownerSteamId: "7",
                                  title: "线上标题", authorName: "作者")
        let data = try #require(info.encoded())
        try data.write(to: workshopFolder.appendingPathComponent(ThemeProject.fileName))

        let entries = sandbox.library.librarySnapshot()
        let byName = Dictionary(uniqueKeysWithValues: entries.map { ($0.name, $0) })

        #expect(byName["本地主题"]?.location == .user)
        #expect(byName["本地主题"]?.displayName == "本地展示名")
        #expect(byName["本地主题"]?.hasWorkshopInfo == false)

        #expect(byName["作品-作者-42"]?.location == .workshop)
        #expect(byName["作品-作者-42"]?.displayName == "线上标题")
        #expect(byName["作品-作者-42"]?.title == "线上标题")
        #expect(byName["作品-作者-42"]?.ownerSteamID == "7")
    }

    @Test("内容没变时索引稳定；变了会重新读取")
    func snapshotInvalidatesOnChange() async throws {
        let sandbox = try TempThemesSandbox()
        let folder = try makeFolderTheme(in: sandbox, name: "会变",
                                         info: ThemeProject(name: "第一版"))

        let first = try #require(sandbox.library.librarySnapshot().first { $0.name == "会变" })
        #expect(first.displayName == "第一版")

        // 改元数据（写文件后修改时间变化）
        try await Task.sleep(for: .milliseconds(1100))
        var updated = ThemeProject(name: "第二版")
        updated.author = "新作者"
        let data = try #require(updated.encoded())
        try data.write(to: folder.appendingPathComponent(ThemeProject.fileName))

        let second = try #require(sandbox.library.librarySnapshot().first { $0.name == "会变" })
        #expect(second.displayName == "第二版")
        #expect(second.fingerprint != first.fingerprint)
    }

    @Test("索引会把作者主页与项目发布页带出来")
    func snapshotIncludesLinks() throws {
        let sandbox = try TempThemesSandbox()
        var info = ThemeProject(name: "带链接")
        info.authorURL = "https://space.bilibili.com/9"
        info.projectURL = "https://www.bilibili.com/video/BV9"
        info.recordWorkshopImport(publishedFileId: "7", ownerSteamId: "765", title: "标题", authorName: "作者")
        _ = try makeFolderTheme(in: sandbox, name: "带链接", info: info)

        let entry = try #require(sandbox.library.librarySnapshot().first { $0.name == "带链接" })
        #expect(entry.authorURL == "https://space.bilibili.com/9")
        #expect(entry.projectURL == "https://www.bilibili.com/video/BV9")
        #expect(entry.ownerSteamID == "765")
    }

    @Test("主题被删除后不再出现在索引里")
    func snapshotDropsDeletedThemes() throws {
        let sandbox = try TempThemesSandbox()
        let folder = try makeFolderTheme(in: sandbox, name: "会被删",
                                         info: ThemeProject(name: "会被删"))
        #expect(sandbox.library.librarySnapshot().contains { $0.name == "会被删" })

        try FileManager.default.removeItem(at: folder)
        #expect(!sandbox.library.librarySnapshot().contains { $0.name == "会被删" })
    }

    @Test("压缩包主题的元数据可以不解压直接读到")
    func readsArchiveMetadataWithoutUnpacking() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "压缩主题", filenames: ["Normal select.cur"])
        var info = ThemeProject(name: "压缩主题", author: "压缩作者", version: "4.2")
        info.recordWorkshopPublish(publishedFileId: "99", steamId: "7", title: "线上名")
        let data = try #require(info.encoded())
        try data.write(to: source.appendingPathComponent(ThemeProject.fileName))

        let poiURL = sandbox.root.appendingPathComponent("压缩主题.poi")
        try ZipUtils.storeContents(folder: source, to: poiURL)

        let loaded = sandbox.library.loadThemeInfo(named: "压缩主题")
        #expect(loaded.author == "压缩作者")
        #expect(loaded.version == "4.2")
        #expect(loaded.workshop?.title == "线上名")

        // 并没有因此产生解压缓存（不是通过解包读取的）
        let entries = sandbox.library.librarySnapshot()
        #expect(entries.first { $0.name == "压缩主题" }?.format == .poi)
    }

    @Test("索引记录导入时间：内容修改后仍保留最初导入时间")
    func recordsImportedAtAndPreservesIt() throws {
        let sandbox = try TempThemesSandbox()
        let folder = try makeFolderTheme(in: sandbox, name: "导入时间",
                                         info: ThemeProject(name: "导入时间"))
        try Data(makeCurData()).write(to: folder.appendingPathComponent("Normal select.cur"))

        let first = try #require(sandbox.library.librarySnapshot().first { $0.name == "导入时间" })
        let importedAt = try #require(first.importedAt)
        #expect(importedAt > 0)
        let firstFingerprint = first.fingerprint

        // 改内容（模拟编辑）→ 指纹变化，但导入时间不变
        Thread.sleep(forTimeInterval: 1.1)   // 文件系统修改时间精度
        try Data(makeCurData(hotspotX: 8, hotspotY: 8))
            .write(to: folder.appendingPathComponent("Normal select.cur"))

        let second = try #require(sandbox.library.librarySnapshot().first { $0.name == "导入时间" })
        #expect(second.fingerprint != firstFingerprint)
        #expect(second.importedAt == importedAt)
    }
}
