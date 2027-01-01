//
//  ThemeLibraryRootTests.swift
//  MousePointerTests
//
//  两个库根：用户根与工坊根的列表、定位、只读约束与来源分类。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("库根与来源分类")
struct ThemeLibraryRootTests {

    /// 在沙盒里造一个工坊根主题
    private func makeWorkshopTheme(sandbox: TempThemesSandbox,
                                   name: String,
                                   publishedFileId: String,
                                   ownerSteamId: String) throws -> URL {
        let base = sandbox.root.deletingLastPathComponent()
        let workshopRoot = base.appendingPathComponent("WorkshopThemes", isDirectory: true)
        let folder = workshopRoot.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var info = ThemeProject(name: name)
        info.recordWorkshopImport(publishedFileId: publishedFileId,
                                  ownerSteamId: ownerSteamId,
                                  title: "线上标题",
                                  authorName: "作者")
        let data = try #require(info.encoded())
        try data.write(to: folder.appendingPathComponent(ThemeProject.fileName))
        return folder
    }

    @Test("列表同时包含用户根与工坊根的主题")
    func listsBothRoots() throws {
        let sandbox = try TempThemesSandbox()
        let userTheme = try sandbox.makeCursorSourceFolder(named: "本地主题", filenames: ["Normal select.cur"])
        _ = try sandbox.library.importTheme(from: userTheme, format: .folder)
        _ = try makeWorkshopTheme(sandbox: sandbox,
                                  name: "线上作品", publishedFileId: "42", ownerSteamId: "7")

        let names = sandbox.library.listThemes()
        #expect(names.contains("本地主题"))
        #expect(names.contains("线上作品"))
    }

    @Test("工坊根的主题被判定为只读，用户根不受限")
    func locatesWorkshopRoot() throws {
        let sandbox = try TempThemesSandbox()
        let userTheme = try sandbox.makeCursorSourceFolder(named: "本地主题", filenames: ["Normal select.cur"])
        _ = try sandbox.library.importTheme(from: userTheme, format: .folder)
        _ = try makeWorkshopTheme(sandbox: sandbox,
                                  name: "线上作品", publishedFileId: "42", ownerSteamId: "7")

        #expect(sandbox.library.themeLocation(named: "本地主题") == .user)
        #expect(sandbox.library.themeLocation(named: "线上作品") == .workshop)
        #expect(sandbox.library.isWorkshopTheme(named: "线上作品"))
        #expect(!sandbox.library.isWorkshopTheme(named: "本地主题"))
        #expect(sandbox.library.themeLocation(named: "不存在") == nil)
    }

    @Test("工坊根的主题不能重命名")
    func renameWorkshopThemeFails() throws {
        let sandbox = try TempThemesSandbox()
        _ = try makeWorkshopTheme(sandbox: sandbox,
                                  name: "线上作品", publishedFileId: "42", ownerSteamId: "7")

        #expect(throws: MousePointerError.self) {
            try sandbox.library.renameTheme(named: "线上作品", to: "新名字")
        }
        // 名字没有变
        #expect(sandbox.library.themeLocation(named: "线上作品") == .workshop)
    }

    @Test("复制工坊主题会清掉工坊关联，副本是可编辑的本地主题")
    func duplicateStripsWorkshopInfo() throws {
        let sandbox = try TempThemesSandbox()
        _ = try makeWorkshopTheme(sandbox: sandbox,
                                  name: "线上作品", publishedFileId: "42", ownerSteamId: "7")

        let copyName = try sandbox.library.duplicateTheme(named: "线上作品")
        #expect(sandbox.library.themeLocation(named: copyName) == .user)

        let info = sandbox.library.loadThemeInfo(named: copyName)
        #expect(info.workshop == nil, "副本不应继续指向原作者的作品")
    }

    // MARK: - 来源分类矩阵

    @Test("工坊根一律归为订阅")
    func originWorkshopRoot() {
        #expect(ThemeOriginClassifier.origin(location: .workshop,
                                             hasWorkshopInfo: true,
                                             ownerSteamID: 7,
                                             currentSteamID: 7) == .workshopSubscription)
        #expect(ThemeOriginClassifier.origin(location: .workshop,
                                             hasWorkshopInfo: false,
                                             ownerSteamID: nil,
                                             currentSteamID: nil) == .workshopSubscription)
    }

    @Test("用户根：没有工坊信息是本地主题")
    func originLocal() {
        #expect(ThemeOriginClassifier.origin(location: .user,
                                             hasWorkshopInfo: false,
                                             ownerSteamID: nil,
                                             currentSteamID: 7) == .local)
    }

    @Test("用户根：工坊信息作者是自己 → 我创作的")
    func originAuthoredByMe() {
        #expect(ThemeOriginClassifier.origin(location: .user,
                                             hasWorkshopInfo: true,
                                             ownerSteamID: 7,
                                             currentSteamID: 7) == .authoredByMe)
    }

    @Test("用户根：作者不是自己或未登录 → 可能来自创意工坊")
    func originPossiblyWorkshop() {
        #expect(ThemeOriginClassifier.origin(location: .user,
                                             hasWorkshopInfo: true,
                                             ownerSteamID: 8,
                                             currentSteamID: 7) == .possiblyWorkshop)
        #expect(ThemeOriginClassifier.origin(location: .user,
                                             hasWorkshopInfo: true,
                                             ownerSteamID: 8,
                                             currentSteamID: nil) == .possiblyWorkshop)
    }

    @Test("只读与复制许可")
    func readOnlyAndCopyPolicy() {
        #expect(ThemeOriginClassifier.isReadOnly(.workshopSubscription))
        #expect(!ThemeOriginClassifier.isReadOnly(.local))
        #expect(!ThemeOriginClassifier.isReadOnly(.authoredByMe))
        #expect(!ThemeOriginClassifier.isReadOnly(.possiblyWorkshop))

        // 工坊根：只有原作者能复制
        #expect(ThemeOriginClassifier.canCopy(origin: .workshopSubscription,
                                              ownerSteamID: 7, currentSteamID: 7))
        #expect(!ThemeOriginClassifier.canCopy(origin: .workshopSubscription,
                                               ownerSteamID: 8, currentSteamID: 7))
        #expect(!ThemeOriginClassifier.canCopy(origin: .workshopSubscription,
                                               ownerSteamID: 8, currentSteamID: nil))
        // 用户根：不限制
        #expect(ThemeOriginClassifier.canCopy(origin: .local,
                                              ownerSteamID: nil, currentSteamID: nil))
    }

    // MARK: - 工坊命名与自动改名

    @Test("工坊主题命名：标题-作者-ID，缺字段时逐级回退")
    func workshopThemeNaming() {
        #expect(CursorLibraryService.workshopThemeName(title: "像素猫", author: "小明", publishedFileID: 42)
                == "像素猫-小明-42")
        #expect(CursorLibraryService.workshopThemeName(title: "像素猫", author: nil, publishedFileID: 42)
                == "像素猫-42")
        #expect(CursorLibraryService.workshopThemeName(title: nil, author: "小明", publishedFileID: 42)
                == "工坊-42")
    }

    @Test("文件名清洗：去掉路径分隔符与首尾点号")
    func sanitizedFileStem() {
        #expect(CursorLibraryService.sanitizedFileStem("a/b:c") == "a-b-c")
        #expect(CursorLibraryService.sanitizedFileStem("  .隐藏.  ") == "隐藏")
        #expect(CursorLibraryService.sanitizedFileStem("正常名字") == "正常名字")
    }

    @Test("线上标题变化后，工坊主题目录名自动跟随")
    func syncRenamesWorkshopFolder() throws {
        let sandbox = try TempThemesSandbox()
        _ = try makeWorkshopTheme(sandbox: sandbox,
                                  name: "工坊 · 42", publishedFileId: "42", ownerSteamId: "7")

        let renamed = sandbox.library.syncWorkshopTheme(publishedFileID: 42,
                                                        title: "新标题",
                                                        authorName: "作者甲")
        #expect(renamed == "新标题-作者甲-42")
        #expect(sandbox.library.themeLocation(named: "新标题-作者甲-42") == .workshop)
        #expect(sandbox.library.themeLocation(named: "工坊 · 42") == nil)

        let info = sandbox.library.loadThemeInfo(named: "新标题-作者甲-42")
        #expect(info.name == "新标题-作者甲-42")
        #expect(info.workshop?.title == "新标题")
        #expect(info.workshop?.authorName == "作者甲")
    }

    @Test("同步不存在的作品不会创建主题")
    func syncWithoutLocalCopyIsNoop() throws {
        let sandbox = try TempThemesSandbox()
        let result = sandbox.library.syncWorkshopTheme(publishedFileID: 999,
                                                       title: "没有下载",
                                                       authorName: "谁")
        #expect(result == nil)
        #expect(sandbox.library.listThemes().isEmpty)
    }
}
