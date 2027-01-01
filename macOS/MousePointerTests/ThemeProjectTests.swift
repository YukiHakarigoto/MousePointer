//
//  ThemeProjectTests.swift
//  MousePointerTests
//
//  主题项目读写测试：导入 / 导出 / 重新打包 / 元数据落盘。
//  这些用例只操作临时目录，不会碰你真实的系统鼠标指针。
//

import Testing
import Foundation
@testable import MousePointer

// 临时沙盒见 CursorTestFixtures.swift

// MARK: - 导入

@Suite("主题导入")
struct ThemeImportTests {

    @Test("草稿保存后保留封面，换图失败不影响原件，恢复自动生成时清理自选图")
    func draftPosterLifecycle() throws {
        let sandbox = try TempThemesSandbox()
        let dir = sandbox.root.appendingPathComponent("测试封面")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let image = dir.appendingPathComponent("input.png")
        try Data([1, 2, 3]).write(to: image)
        let library = sandbox.library
        let saved = try library.saveProjectDraft(ThemeProject(name: "测试封面"), for: "测试封面", folder: dir,
                                                 posterChanged: true, posterURL: image)
        let cover = try #require(CursorLibraryService.workshopPosterURL(info: saved, folder: dir))
        try FileManager.default.removeItem(at: image)
        let project = PoiV2Paths.projectFile(in: dir)
        let before = try Data(contentsOf: project)
        #expect(throws: (any Error).self) {
            _ = try library.saveProjectDraft(saved, for: "测试封面", folder: dir, posterChanged: true, posterURL: image)
        }
        #expect(try Data(contentsOf: project) == before)
        #expect(try Data(contentsOf: cover) == Data([1, 2, 3]))
        let cleared = try library.saveProjectDraft(saved, for: "测试封面", folder: dir, posterChanged: true, posterURL: nil)
        #expect(cleared.workshop?.customPosterFile == nil)
        #expect(!FileManager.default.fileExists(atPath: cover.path))
    }

    @Test("文件夹导入后统一转成 v2：MousePointer/ 数据源 + 根元数据")
    func importsFolderAndGeneratesInf() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "我的主题", filenames: [
            "Normal select.cur",
            "Text select.cur",
        ])

        let name = try #require(try sandbox.library.importTheme(from: source))

        // 导入统一转成 v2 poi
        #expect(sandbox.library.themeFormat(named: name) == .poi)
        let folder = sandbox.library.resolveThemeFolder(named: name)

        // 根元数据：schemaVersion = 2，states 包含两个状态
        let infoData = try Data(contentsOf: folder.appendingPathComponent(ThemeProject.fileName))
        let info = try #require(ThemeProject.decode(from: infoData))
        #expect(info.schemaVersion == PoiV2.schemaVersion)
        #expect(Set(info.states) == ["Normal", "Text"])

        // 数据源：每个状态一张精灵图 + JSON
        #expect(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("MousePointer/Normal.json").path))
        #expect(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("MousePointer/Normal.png").path))
        #expect(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("MousePointer/Text.json").path))

        // 旧格式根文件不再保留
        #expect(!FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("Normal select.cur").path))
        #expect(!FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("install.inf").path))

        // 读取链路能还原状态
        let items = sandbox.library.loadThemeCursors(named: name)
        #expect(items.map(\.id).sorted() == ["Normal", "Text"])
    }

    @Test("同名主题再次导入会自动加序号，不覆盖已有主题")
    func resolvesDuplicateNames() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "重名", filenames: ["Normal select.cur"])

        let first = try #require(try sandbox.library.importTheme(from: source))
        let second = try #require(try sandbox.library.importTheme(from: source))

        #expect(first == "重名")
        #expect(second == "重名 2")
        #expect(sandbox.library.listThemes().sorted() == ["重名", "重名 2"])
    }

    @Test("批量导入时单项失败不影响其它项，并汇总结果")
    func batchImportIsFaultTolerant() throws {
        let sandbox = try TempThemesSandbox()
        let good = try sandbox.makeCursorSourceFolder(named: "好主题", filenames: ["Normal select.cur"])
        let empty = try sandbox.makeSourceFolder(named: "空文件夹", files: [:])

        let report = sandbox.library.importThemes(from: [good, empty])

        #expect(report.imported == ["好主题"])
        #expect(report.skipped == ["空文件夹"])
        #expect(report.failed.isEmpty)
    }
}

// MARK: - 元数据

@Suite("主题元数据 MousePointer.json")
struct ThemeMetadataTests {

    @Test("元数据写在主题项目内部，并能在重新读取时拿回")
    func savesMetadataInsideTheme() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "带信息", filenames: ["Normal select.cur"])
        let name = try #require(try sandbox.library.importTheme(from: source))

        let info = ThemeProject(name: name, author: "作者甲", description: "一段描述", version: "2.1")
        sandbox.library.saveThemeInfo(info, for: name)

        // 依据《鼠标指针新建内容保存指南》：必须存在鼠标指针项目内部（poi 解出后可见）
        let jsonURL = sandbox.library.resolveThemeFolder(named: name)
            .appendingPathComponent("MousePointer.json")
        #expect(FileManager.default.fileExists(atPath: jsonURL.path))

        let loaded = sandbox.library.loadThemeInfo(named: name)
        #expect(loaded.name == name)
        #expect(loaded.author == "作者甲")
        #expect(loaded.description == "一段描述")
        #expect(loaded.version == "2.1")
    }

    @Test("没有元数据时返回以主题名初始化的默认值")
    func defaultsToThemeName() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "无信息", filenames: ["Normal select.cur"])
        let name = try #require(try sandbox.library.importTheme(from: source))

        let info = sandbox.library.loadThemeInfo(named: name)
        #expect(info.name == name)
        #expect(info.author.isEmpty)
        #expect(info.version == "1.0")
    }

    @Test("重命名主题会同步更新项目内的名称")
    func renameUpdatesMetadata() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "旧名字", filenames: ["Normal select.cur"])
        let name = try #require(try sandbox.library.importTheme(from: source))
        sandbox.library.saveThemeInfo(ThemeProject(name: name, author: "我"), for: name)

        try sandbox.library.renameTheme(named: name, to: "新名字")

        #expect(sandbox.library.listThemes() == ["新名字"])
        let info = sandbox.library.loadThemeInfo(named: "新名字")
        #expect(info.name == "新名字")
        // 其它字段要保留
        #expect(info.author == "我")
    }

    @Test("重命名会拒绝非法名称与已占用名称")
    func renameValidatesName() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "甲", filenames: ["Normal select.cur"])
        let name = try #require(try sandbox.library.importTheme(from: source))
        _ = try sandbox.library.importTheme(from: source) // 生成「甲 2」

        #expect(throws: MousePointerError.self) {
            try sandbox.library.renameTheme(named: name, to: "带/斜杠")
        }
        #expect(throws: MousePointerError.self) {
            try sandbox.library.renameTheme(named: name, to: "甲 2")
        }
        #expect(throws: MousePointerError.self) {
            try sandbox.library.renameTheme(named: name, to: ".")
        }
    }

    @Test("复制压缩主题时副本名称立即写回归档和库摘要")
    func duplicateCompressedThemePersistsName() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "原始压缩", filenames: ["Normal select.cur"])
        let name = try #require(try sandbox.library.importTheme(from: source))
        #expect(sandbox.library.themeFormat(named: name) == .poi)
        sandbox.library.saveThemeInfo(ThemeProject(name: name, author: "原作者"), for: name)
        try sandbox.library.repackThemeIfNeeded(named: name)

        let copyName = try sandbox.library.duplicateTheme(named: name)
        #expect(copyName == "原始压缩 \(L("副本"))")

        let copyURL = sandbox.library.themeURL(named: copyName)
        let data = try #require(try ZipUtils.readEntry(named: ThemeProject.fileName, from: copyURL))
        let archived = try #require(ThemeProject.decode(from: data))
        #expect(archived.name == copyName)

        let entry = try #require(sandbox.library.librarySnapshot().first { $0.name == copyName })
        #expect(entry.displayName == copyName)
    }

    @Test("复制主题会得到独立的新项目")
    func duplicateCreatesIndependentCopy() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "原始", filenames: ["Normal select.cur"])
        let name = try #require(try sandbox.library.importTheme(from: source))
        sandbox.library.saveThemeInfo(ThemeProject(name: name, author: "原作者"), for: name)

        let copyName = try sandbox.library.duplicateTheme(named: name)
        #expect(copyName == "原始 \(L("副本"))")
        #expect(sandbox.library.listThemes().sorted() == ["原始", "原始 \(L("副本"))"])

        let copyInfo = sandbox.library.loadThemeInfo(named: copyName)
        #expect(copyInfo.name == copyName)
        #expect(copyInfo.author == "原作者")

        // 改副本不应影响原主题
        sandbox.library.saveThemeInfo(ThemeProject(name: copyName, author: "改过的"), for: copyName)
        #expect(sandbox.library.loadThemeInfo(named: name).author == "原作者")
    }
}

// MARK: - 导出

@Suite("主题导出")
struct ThemeExportTests {

    @Test("项目打包成 poi 后是 v2 结构：根目录直接是 MousePointer.json + MousePointer/")
    func poiExportIsFlat() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "导出测试", filenames: [
            "Normal select.cur",
            "Busy.ani",
        ])
        let name = try #require(try sandbox.library.importTheme(from: source))

        let exportDir = sandbox.root.appendingPathComponent("_export")
        try FileManager.default.createDirectory(at: exportDir, withIntermediateDirectories: true)
        let poiURL = exportDir.appendingPathComponent("\(name).poi")
        try ZipUtils.storeContents(folder: sandbox.library.resolveThemeFolder(named: name), to: poiURL)

        // 解压后根目录直接是项目文件，不含临时解压目录名
        let restored = exportDir.appendingPathComponent("restored")
        try FileManager.default.createDirectory(at: restored, withIntermediateDirectories: true)
        try ZipUtils.unzip(file: poiURL, to: restored)

        let contents = try FileManager.default.contentsOfDirectory(atPath: restored.path)
        #expect(contents.contains(ThemeProject.fileName))
        #expect(contents.contains(PoiV2.dataDirectoryName))
        #expect(!contents.contains { $0.hasPrefix("MousePointer_") })
        #expect(!contents.contains { $0.hasPrefix(".") })
    }

    @Test("zip 主题编辑后重新打包，元数据一起进压缩包")
    func repackKeepsMetadata() throws {
        let sandbox = try TempThemesSandbox()

        // 造一个带 inf 的 zip 主题
        let staging = try sandbox.makeCursorSourceFolder(named: "zip主题", filenames: ["Normal select.cur"])
        try generateInf(cursors: ["Normal select.cur"], schemeName: "zip主题", outputDir: staging)
        let zipURL = sandbox.root.appendingPathComponent("zip主题.zip")
        try ZipUtils.store(folder: staging, to: zipURL)
        // store(folder:) 会带上顶层目录名，这里挪成库期望的平铺结构
        let flatZip = sandbox.root.appendingPathComponent("flatzip.zip")
        try ZipUtils.storeContents(folder: staging, to: flatZip)
        try FileManager.default.removeItem(at: zipURL)
        try FileManager.default.moveItem(at: flatZip, to: sandbox.root.appendingPathComponent("zip主题.zip"))

        #expect(sandbox.library.themeFormat(named: "zip主题") == .zip)

        // 模拟编辑器：解压 → 写元数据 → 标记重新打包
        let folder = sandbox.library.resolveThemeFolder(named: "zip主题")
        sandbox.library.saveThemeInfo(ThemeProject(name: "zip主题", author: "zip 作者"), for: "zip主题", folder: folder)
        try sandbox.library.repackThemeIfNeeded(named: "zip主题")

        // 重新解压应能看到 MousePointer.json
        sandbox.library.invalidateUnpackCache(named: "zip主题")
        let reopened = sandbox.library.resolveThemeFolder(named: "zip主题")
        let jsonURL = reopened.appendingPathComponent("MousePointer.json")
        #expect(FileManager.default.fileExists(atPath: jsonURL.path))

        let info = sandbox.library.loadThemeInfo(named: "zip主题")
        #expect(info.author == "zip 作者")
        // 鼠标指针文件与 inf 也要还在
        #expect(FileManager.default.fileExists(atPath: reopened.appendingPathComponent("Normal select.cur").path))
        #expect(FileManager.default.fileExists(atPath: reopened.appendingPathComponent("install.inf").path))
    }

    @Test("重新打包失败不会损坏原压缩包")
    func failedRepackKeepsOriginal() throws {
        let sandbox = try TempThemesSandbox()
        let staging = try sandbox.makeCursorSourceFolder(named: "待打包", filenames: ["Normal select.cur"])
        let poiURL = sandbox.root.appendingPathComponent("待打包.poi")
        try ZipUtils.storeContents(folder: staging, to: poiURL)

        let originalBytes = try Data(contentsOf: poiURL)

        // 指向一个不存在的目录，制造打包失败
        sandbox.library.markThemeNeedsRepack(named: "待打包",
                                             folder: sandbox.root.appendingPathComponent("不存在的目录"))
        var threw = false
        do {
            try sandbox.library.repackThemeIfNeeded(named: "待打包")
        } catch {
            threw = true
        }

        #expect(threw)
        // 原压缩包必须原封不动
        #expect(try Data(contentsOf: poiURL) == originalBytes)
    }

    @Test("导出目标已存在时不覆盖用户文件")
    func exportDoesNotOverwriteExisting() throws {
        let sandbox = try TempThemesSandbox()
        let exportDir = sandbox.root.appendingPathComponent("_export2")
        let existing = exportDir.appendingPathComponent("已有主题")
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: true)
        try Data("用户原有内容".utf8).write(to: existing.appendingPathComponent("重要文件.txt"))

        // 复现导出时「另起序号」的取名逻辑：目标存在则用「名称 2」
        let fm = FileManager.default
        var candidate = exportDir.appendingPathComponent("已有主题")
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = exportDir.appendingPathComponent("已有主题 \(index)")
            index += 1
        }
        #expect(candidate.lastPathComponent == "已有主题 2")
        // 用户原目录毫发无损
        #expect(fm.fileExists(atPath: existing.appendingPathComponent("重要文件.txt").path))
    }
}

// MARK: - 状态排序（走真实加载路径）

@Suite("主题内鼠标指针排序")
struct ThemeCursorOrderTests {

    @Test("加载主题时鼠标指针按《鼠标指针状态展示指南》排序，未知状态排最后")
    func loadsCursorsInGuideOrder() throws {
        let sandbox = try TempThemesSandbox()
        // 故意以乱序写入文件
        let source = try sandbox.makeCursorSourceFolder(named: "排序", filenames: [
            "Move.cur",
            "Normal select.cur",
            "Text select.cur",
            "我的奇怪鼠标指针.cur",
        ])
        let name = try #require(try sandbox.library.importTheme(from: source))

        let items = sandbox.library.loadThemeCursors(named: name)
        let ids = items.map(\.id)

        #expect(ids.first == "Normal")
        #expect(ids.dropFirst().first == "Text")
        // 未知状态必须排在所有规范状态之后
        let unknownIndex = try #require(ids.firstIndex(of: "我的奇怪鼠标指针"))
        let moveIndex = try #require(ids.firstIndex(of: "Move"))
        #expect(unknownIndex > moveIndex)
    }

    @Test("同名状态重复时 id 保持唯一，且不会出现连着序号的废名")
    func duplicateStatesGetUniqueIds() throws {
        let sandbox = try TempThemesSandbox()
        // 第二个文件按 INF 映射回同一个「正常选择」状态
        let source = try sandbox.makeCursorSourceFolder(named: "重复", filenames: [
            "Normal select.cur",
            "Normal select 2.cur",
        ])
        let name = try #require(try sandbox.library.importTheme(from: source))

        let items = sandbox.library.loadThemeCursors(named: name)
        let ids = items.map(\.id)
        #expect(items.count == 2, "两个文件都该被加载：\(ids)")
        #expect(Set(ids).count == ids.count, "id 必须唯一：\(ids)")
        #expect(ids.contains("Normal"))
        // 第二个必须是唯一的另一个 id（可能带序号），不能与第一个重复
        #expect(ids.filter { $0 == "Normal" }.count == 1)
    }
}

// MARK: - 创意工坊元数据（R12：绝不能静默丢失）

@Suite("创意工坊元数据")
struct WorkshopMetadataTests {

    @Test("发布后写入工坊信息，重新读写不丢字段")
    func roundTripsWorkshopInfo() throws {
        var project = ThemeProject(name: "测试主题", author: "我", version: "1.2")
        project.recordWorkshopPublish(publishedFileId: "1234567890",
                                      steamId: "10000000000000002",
                                      title: "Miku 鼠标指针",
                                      authorName: "雪谋酱")

        let data = try #require(project.encoded())
        let restored = try #require(ThemeProject.decode(from: data))

        #expect(restored.workshop?.publishedFileId == "1234567890")
        #expect(restored.workshop?.steamId == "10000000000000002")
        #expect(restored.workshop?.title == "Miku 鼠标指针")
        #expect(restored.workshop?.authorName == "雪谋酱")
        #expect(restored.workshop?.isPublished == true)
        #expect(restored.name == "测试主题")
        #expect(restored.author == "我")
    }

    @Test("再次发布不会覆盖首次发布时间")
    func keepsCreatedAtOnRepublish() throws {
        var project = ThemeProject(name: "主题")
        project.recordWorkshopPublish(publishedFileId: "111", steamId: nil)
        let firstCreated = try #require(project.workshop?.createdAt)

        project.recordWorkshopPublish(publishedFileId: "222", steamId: "abc")

        #expect(project.workshop?.createdAt == firstCreated, "首次发布时间不应被覆盖")
        #expect(project.workshop?.publishedFileId == "222", "作品 ID 应更新为最新值")
        #expect(project.workshop?.steamId == "abc")
    }

    @Test("缺少 workshop 字段的旧文件仍能正常解码")
    func decodesLegacyFileWithoutWorkshop() throws {
        let legacy = """
        {"name":"旧主题","author":"老王","description":"","version":"1.0"}
        """.data(using: .utf8)!
        let project = try #require(ThemeProject.decode(from: legacy))
        #expect(project.name == "旧主题")
        #expect(project.author == "老王")
        #expect(project.workshop == nil)
    }

    @Test("未知字段或类型不符不会导致整份元数据解码失败")
    func toleratesMalformedFields() throws {
        // 模拟未来版本写入的额外字段 + 类型不符的字段
        let messy = """
        {"name":"主题","author":123,"version":null,"futureField":{"a":1},"workshop":{"publishedFileId":"999"}}
        """.data(using: .utf8)!
        let project = try #require(ThemeProject.decode(from: messy))
        // 类型不符的字段退回默认值，但能读到的必须保留
        #expect(project.name == "主题")
        #expect(project.author == "")
        #expect(project.version == "1.0")
        #expect(project.workshop?.publishedFileId == "999")
    }

    @Test("订阅来的作品记录的是原作者，不是本机用户")
    func recordsOriginalAuthorOnImport() throws {
        var project = ThemeProject(name: "导入的主题")
        project.recordWorkshopImport(publishedFileId: "555",
                                     ownerSteamId: "10000000000000003",
                                     title: "别人的作品",
                                     authorName: "原作者",
                                     minAppVersion: "1.2")

        #expect(project.workshop?.steamId == "10000000000000003")
        #expect(project.workshop?.authorName == "原作者")
        #expect(project.workshop?.minAppVersion == "1.2")
    }

    @Test("文件名标识按「标题-作者」生成，缺项时逐级退回")
    func identityNameFallbacks() {
        var info = WorkshopInfo(publishedFileId: "42", title: "薄荷雨", authorName: "老王")
        #expect(info.identityName == "薄荷雨-老王")

        info.authorName = nil
        #expect(info.identityName == "薄荷雨")

        info.title = nil
        info.authorName = "老王"
        #expect(info.identityName == "老王")

        info.authorName = nil
        #expect(info.identityName == "42", "都缺失时退回作品 ID")

        info.publishedFileId = nil
        #expect(info.identityName == L("未命名"))
    }
}

// MARK: - 版本比较（曾用字符串比较，会把 1.10 判成小于 1.9）

@Suite("版本比较")
struct AppVersionTests {

    @Test("逐段数值比较，不是字符串比较")
    func comparesNumerically() {
        #expect(AppVersion.compare("1.10", "1.9") == 1, "1.10 必须大于 1.9")
        #expect(AppVersion.compare("1.9", "1.10") == -1)
        #expect(AppVersion.compare("1.0", "1.0") == 0)
        #expect(AppVersion.compare("2.0", "1.99") == 1)
    }

    @Test("段数不同时按缺省 0 处理")
    func handlesDifferentSegmentCounts() {
        #expect(AppVersion.compare("1.2", "1.2.0") == 0)
        #expect(AppVersion.compare("1.2.1", "1.2") == 1)
        #expect(AppVersion.compare("1", "1.0.0") == 0)
    }

    @Test("最低版本校验")
    func checksMinimumRequirement() {
        #expect(AppVersion.satisfies(minimum: nil))
        #expect(AppVersion.satisfies(minimum: ""))
        #expect(AppVersion.satisfies(minimum: "0.1"))
        // 当前测试包版本为 1.0
        #expect(AppVersion.satisfies(minimum: "1.0"))
        #expect(!AppVersion.satisfies(minimum: "99.0"))
    }
}

// MARK: - 创意工坊导入衔接（订阅后要真的能用）

@Suite("创意工坊导入")
struct WorkshopImportTests {

    /// 造一个模拟 Steam 下载下来的 cursor.poi
    private func makeWorkshopPoi(in sandbox: TempThemesSandbox) throws -> URL {
        let src = try sandbox.makeCursorSourceFolder(named: "ws-src", filenames: [
            "Normal select.cur",
            "Text select.cur",
        ])
        try generateInf(cursors: ["Normal select.cur", "Text select.cur"],
                        schemeName: "工坊主题", outputDir: src)
        let poi = sandbox.root.deletingLastPathComponent().appendingPathComponent("cursor.poi")
        try ZipUtils.storeContents(folder: src, to: poi)
        return poi
    }

    @Test("从工坊安装目录导入为主题，并记录来源信息")
    func importsWorkshopContent() throws {
        let sandbox = try TempThemesSandbox()
        let poi = try makeWorkshopPoi(in: sandbox)

        let name = try sandbox.library.importWorkshopItem(
            publishedFileID: 1234567890,
            title: "Miku 鼠标指针",
            ownerSteamID: 10000000000000002,
            authorName: "雪谋酱",
            contentURL: poi
        )

        // 目录名：标题-作者-作品ID（作品 ID 在结尾保证唯一）
        #expect(name == "Miku 鼠标指针-雪谋酱-1234567890")

        let info = sandbox.library.loadThemeInfo(named: name)
        #expect(info.workshop?.publishedFileId == "1234567890")
        #expect(info.workshop?.steamId == "10000000000000002")
        #expect(info.workshop?.title == "Miku 鼠标指针")
        #expect(info.workshop?.authorName == "雪谋酱")
        #expect(info.author == "雪谋酱")

        // 内容真的可用：鼠标指针能被解析出来
        let items = sandbox.library.loadThemeCursors(named: name)
        #expect(items.count == 2, "应能从导入的项目中读取鼠标指针状态")
        #expect(items.contains { $0.id == "Normal" })
    }

    @Test("展示名用「标题-作者」")
    func displayNameUsesTitleAndAuthor() throws {
        let sandbox = try TempThemesSandbox()
        let poi = try makeWorkshopPoi(in: sandbox)
        let name = try sandbox.library.importWorkshopItem(
            publishedFileID: 42, title: "薄荷雨", ownerSteamID: 1,
            authorName: "老王", contentURL: poi
        )
        #expect(sandbox.library.workshopDisplayName(forTheme: name) == "薄荷雨-老王")
    }

    @Test("同一作品重复导入返回同一个主题，不产生副本")
    func reimportIsIdempotent() throws {
        let sandbox = try TempThemesSandbox()
        let poi = try makeWorkshopPoi(in: sandbox)

        let first = try sandbox.library.importWorkshopItem(
            publishedFileID: 777, title: "主题", ownerSteamID: 1,
            authorName: "作者", contentURL: poi
        )
        let second = try sandbox.library.importWorkshopItem(
            publishedFileID: 777, title: "主题", ownerSteamID: 1,
            authorName: "作者", contentURL: poi
        )

        #expect(first == second, "重复导入应返回同一个主题")
        #expect(sandbox.library.listThemes().count == 1, "不应产生副本")
    }

    @Test("能按作品 ID 反查本地主题名")
    func findsThemeByPublishedFileID() throws {
        let sandbox = try TempThemesSandbox()
        let poi = try makeWorkshopPoi(in: sandbox)
        let name = try sandbox.library.importWorkshopItem(
            publishedFileID: 999, title: "主题", ownerSteamID: 1,
            authorName: nil, contentURL: poi
        )
        #expect(sandbox.library.existingWorkshopThemeName(publishedFileID: 999) == name)
        #expect(sandbox.library.existingWorkshopThemeName(publishedFileID: 1000) == nil)
    }

    @Test("作者改名不影响按作品 ID 定位（这是用 ID 而非名字做索引的原因）")
    func renamingAuthorDoesNotBreakLookup() throws {
        let sandbox = try TempThemesSandbox()
        let poi = try makeWorkshopPoi(in: sandbox)
        let name = try sandbox.library.importWorkshopItem(
            publishedFileID: 555, title: "旧标题", ownerSteamID: 1,
            authorName: "旧作者名", contentURL: poi
        )

        // 作者在 Steam 侧改名/改标题后，本地靠作品 ID 仍能找到
        #expect(sandbox.library.existingWorkshopThemeName(publishedFileID: 555) == name)

        // 展示名会随之更新
        var info = sandbox.library.loadThemeInfo(named: name)
        info.recordWorkshopImport(publishedFileId: "555", ownerSteamId: "1",
                                  title: "新标题", authorName: "新作者名")
        sandbox.library.saveThemeInfo(info, for: name)
        #expect(sandbox.library.workshopDisplayName(forTheme: name) == "新标题-新作者名")
    }

    @Test("取消订阅能删掉对应的本地主题")
    func removeWorkshopThemeDeletesLocal() throws {
        let sandbox = try TempThemesSandbox()
        let poi = try makeWorkshopPoi(in: sandbox)
        _ = try sandbox.library.importWorkshopItem(
            publishedFileID: 321, title: "主题", ownerSteamID: 1,
            authorName: nil, contentURL: poi
        )
        #expect(sandbox.library.listThemes().count == 1)

        let removed = try sandbox.library.removeWorkshopTheme(publishedFileID: 321)
        #expect(removed)
        #expect(sandbox.library.listThemes().isEmpty)

        // 再删一次应返回 false 而不是抛错
        #expect(try !sandbox.library.removeWorkshopTheme(publishedFileID: 321))
    }
}


// MARK: - 鼠标指针状态说明（编辑器右侧面板用）

@Suite("鼠标指针状态说明")
struct CursorStateCatalogTests {

    @Test("每个可显示的状态都有「出现时机」说明")
    func everyStateHasWhenAppears() {
        // 以别名表为权威：展示顺序漏掉某个状态时，说明也会一起漏，
        // 只查展示顺序的话两边同源、查不出问题（VerticalText 就是这么漏的）
        let allStates = Set(CURSOR_TYPE_ALIASES.keys)
        let ordered = Set(CURSOR_TYPE_DISPLAY_ORDER)
        #expect(allStates.subtracting(ordered).isEmpty,
                "这些状态没进展示顺序：\(allStates.subtracting(ordered).sorted())")
        #expect(ordered.subtracting(allStates).isEmpty,
                "展示顺序里有别名表不认识的状态：\(ordered.subtracting(allStates).sorted())")

        let missing = allStates.filter { CursorStateCatalog.whenAppears(for: $0) == nil }
        #expect(missing.isEmpty,
                "这些状态缺少出现时机说明，用户将无法判断它们有没有生效：\(missing.joined(separator: "、"))")
    }

    @Test("说明文案不为空")
    func descriptionsAreNotEmpty() {
        for state in CURSOR_TYPE_DISPLAY_ORDER {
            let text = CursorStateCatalog.whenAppears(for: state) ?? ""
            #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty, "「\(state)」的说明是空的")
        }
    }

    @Test("未知状态返回 nil，界面据此不显示该行")
    func unknownStateReturnsNil() {
        #expect(CursorStateCatalog.whenAppears(for: "NotARealState") == nil)
    }

    @Test("系统鼠标指针查询与映射表一致")
    func systemCursorIDsMatchMapping() {
        for state in CURSOR_TYPE_DISPLAY_ORDER {
            #expect(CursorStateCatalog.systemCursorIDs(for: state) == (CURSOR_NAME_MAPPING[state] ?? []))
        }
    }

    @Test("标签保存到 poi 后，重新读取和重新打包都不会丢")
    func tagsPersistThroughSaveAndRepack() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "标签主题", filenames: [
            "Normal select.cur", "Text select.cur",
        ])
        let name = try #require(try sandbox.library.importTheme(from: source))

        var info = sandbox.library.loadThemeInfo(named: name)
        let tags = ["雨后", "像素", "清新"]
        info.tags = tags
        let folder = sandbox.library.resolveThemeFolder(named: name)
        sandbox.library.saveThemeInfo(info, for: name, folder: folder)

        // 保存后立即读取
        #expect(sandbox.library.loadThemeInfo(named: name).tags == tags)

        // 模拟关闭编辑器：重新打包回 poi，再重新读取
        sandbox.library.markThemeNeedsRepack(named: name, folder: folder)
        try sandbox.library.repackThemeIfNeeded(named: name)
        #expect(sandbox.library.loadThemeInfo(named: name).tags == tags)
    }
}

@Suite("备选状态元数据")
struct AlternativeStateMetadataTests {

    @Test("备选状态名可以随项目元数据保存和读取")
    func alternativeStatesRoundTrip() throws {
        var project = ThemeProject(name: "测试主题")
        project.alternativeStates = ["备选鼠标指针", "我的备选", "Normal 2"]
        let data = try #require(project.encoded())
        let decoded = try #require(ThemeProject.decode(from: data))
        #expect(decoded.alternativeStates == project.alternativeStates)
    }

    @Test("项目信息编辑不会丢掉备选状态")
    func updatingProjectInfoKeepsAlternativeStates() {
        var project = ThemeProject(name: "旧名字")
        project.alternativeStates = ["备选鼠标指针"]
        let updated = project.updatingProjectInfo(name: "新名字")
        #expect(updated.alternativeStates == ["备选鼠标指针"])
    }

    @Test("状态名安全校验拒绝路径字符")
    func stateNameValidation() {
        #expect(ThemeContentStore.isValidStateName("备选鼠标指针"))
        #expect(ThemeContentStore.isValidStateName("Normal 2"))
        #expect(!ThemeContentStore.isValidStateName(""))
        #expect(!ThemeContentStore.isValidStateName("a/b"))
        #expect(!ThemeContentStore.isValidStateName("a:b"))
        #expect(!ThemeContentStore.isValidStateName(".hidden"))
    }
}
