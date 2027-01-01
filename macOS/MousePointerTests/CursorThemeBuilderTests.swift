//
//  CursorThemeBuilderTests.swift
//  MousePointerTests
//
//  新建主题 / 给状态放内容 / 移除内容。
//  重点是**端到端**：写出的东西必须能被既有的加载路径原样读回来，
//  否则用户放完图片会看到"无法解析"或状态对不上。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("新建主题与状态内容")
struct CursorThemeBuilderTests {

    /// 每个用例一个独立临时目录，互不干扰
    private func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("CursorThemeBuilderTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 造一张不透明的小图，用来当"用户放进去的图片"
    private func makeImage(side: Int = 32, color: NSColor = .systemPink) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        image.unlockFocus()
        return image
    }

    /// 造一个 v1 格式的主题文件夹（根目录直接放 CUR/ANI）。
    /// 这些用例验证的是旧格式的写入/读取兼容逻辑，v2 用例见 PoiV2Tests。
    @discardableResult
    private func makeLegacyFolder(in dir: URL, named name: String) throws -> URL {
        let folder = dir.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = ThemeProject(name: name)
        let data = try #require(project.encoded())
        try data.write(to: folder.appendingPathComponent(ThemeProject.fileName))
        return folder
    }

    // MARK: - 新建主题

    @Test("新建主题会生成 v2 .poi 与元数据")
    func createsBlankTheme() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = try CursorThemeBuilder.createBlankTheme(
            in: dir, name: "我的主题", author: "作者", description: "说明")

        #expect(url.pathExtension == "poi")
        #expect(FileManager.default.fileExists(atPath: url.path))

        // 解包后根目录应有 MousePointer.json，且 schemaVersion = 2
        let unpacked = dir.appendingPathComponent("unpacked", isDirectory: true)
        try ZipUtils.unzip(file: url, to: unpacked)
        let infoURL = unpacked.appendingPathComponent(ThemeProject.fileName)
        let data = try Data(contentsOf: infoURL)
        let info = try #require(ThemeProject.decode(from: data))
        #expect(info.name == "我的主题")
        #expect(info.author == "作者")
        #expect(info.description == "说明")
        #expect(info.schemaVersion == PoiV2.schemaVersion)
        #expect(info.states.isEmpty)
    }

    @Test("空主题能被库服务读出 0 个状态（而不是报错）")
    func blankThemeLoadsEmpty() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try CursorThemeBuilder.createBlankTheme(in: dir, name: "空主题")
        let service = CursorLibraryService(themesDirectoryOverride: dir)
        #expect(service.loadThemeCursors(named: "空主题").isEmpty)
    }

    @Test("主题名重复、为空、含路径分隔符都应被拒绝")
    func rejectsInvalidThemeNames() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try CursorThemeBuilder.createBlankTheme(in: dir, name: "重名")
        #expect(throws: CursorThemeBuilderError.themeAlreadyExists("重名")) {
            try CursorThemeBuilder.createBlankTheme(in: dir, name: "重名")
        }
        #expect(throws: CursorThemeBuilderError.emptyThemeName) {
            try CursorThemeBuilder.createBlankTheme(in: dir, name: "   ")
        }
        #expect(throws: CursorThemeBuilderError.invalidThemeName("a/b")) {
            try CursorThemeBuilder.createBlankTheme(in: dir, name: "a/b")
        }
    }

    // MARK: - 给状态放内容

    @Test("放一张图 → 静态 CUR，能按规范状态名读回")
    func singleImageBecomesCur() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeLegacyFolder(in: dir, named: "单图")
        let folder = dir.appendingPathComponent("单图")

        let url = try CursorThemeBuilder.setContent([makeImage()], forState: "Normal", in: folder)
        #expect(url.pathExtension == "cur", "单张图应写成 CUR，实际 \(url.pathExtension)")

        let service = CursorLibraryService(themesDirectoryOverride: dir)
        let items = service.loadThemeCursors(named: "单图")
        #expect(items.count == 1)
        #expect(items.first?.id == "Normal")
        #expect(items.first?.isAnimated == false)
    }

    @Test("放多张图 → 动态 ANI，帧数正确")
    func multipleImagesBecomeAni() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeLegacyFolder(in: dir, named: "多图")
        let folder = dir.appendingPathComponent("多图")

        let images = [makeImage(color: .red), makeImage(color: .green), makeImage(color: .blue)]
        let url = try CursorThemeBuilder.setContent(images, forState: "Busy", in: folder)
        #expect(url.pathExtension == "ani", "多张图应写成 ANI，实际 \(url.pathExtension)")

        let service = CursorLibraryService(themesDirectoryOverride: dir)
        let items = service.loadThemeCursors(named: "多图")
        #expect(items.first?.id == "Busy")
        #expect(items.first?.isAnimated == true)
        #expect(items.first?.frameCount == 3)
    }

    @Test("换图时扩展名会跟着变，不留下旧文件")
    func switchingShapeReplacesOldFile() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeLegacyFolder(in: dir, named: "换图")
        let folder = dir.appendingPathComponent("换图")

        // 先静态，再动态
        try CursorThemeBuilder.setContent([makeImage()], forState: "Normal", in: folder)
        try CursorThemeBuilder.setContent([makeImage(), makeImage()], forState: "Normal", in: folder)

        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { ["cur", "ani"].contains(($0 as NSString).pathExtension.lowercased()) }
        #expect(files == ["Normal.ani"], "旧 CUR 应被清掉，实际 \(files)")

        // 再换回静态
        try CursorThemeBuilder.setContent([makeImage()], forState: "Normal", in: folder)
        let files2 = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { ["cur", "ani"].contains(($0 as NSString).pathExtension.lowercased()) }
        #expect(files2 == ["Normal.cur"], "旧 ANI 应被清掉，实际 \(files2)")

        let service = CursorLibraryService(themesDirectoryOverride: dir)
        #expect(service.loadThemeCursors(named: "换图").count == 1, "不应出现重复状态")
    }

    @Test("移除内容后状态从列表消失，文件也没了")
    func removingContentDeletesFile() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeLegacyFolder(in: dir, named: "移除")
        let folder = dir.appendingPathComponent("移除")
        try CursorThemeBuilder.setContent([makeImage()], forState: "Normal", in: folder)
        try CursorThemeBuilder.setContent([makeImage()], forState: "Text", in: folder)

        let removed = try CursorThemeBuilder.removeContent(forState: "Normal", in: folder)
        #expect(removed == true)

        let service = CursorLibraryService(themesDirectoryOverride: dir)
        let ids = service.loadThemeCursors(named: "移除").map(\.id)
        #expect(ids == ["Text"], "实际 \(ids)")

        // 再移除一次应返回 false（本来就没有）
        #expect(try CursorThemeBuilder.removeContent(forState: "Normal", in: folder) == false)
    }

    @Test("空图片列表与未知状态应被拒绝")
    func rejectsEmptyAndUnknown() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeLegacyFolder(in: dir, named: "边界")
        let folder = dir.appendingPathComponent("边界")

        #expect(throws: (any Error).self) {
            try CursorThemeBuilder.setContent([], forState: "Normal", in: folder)
        }
        #expect(throws: CursorThemeBuilderError.unknownState("NotARealState")) {
            try CursorThemeBuilder.setContent([makeImage()], forState: "NotARealState", in: folder)
        }
    }

    // MARK: - 命名约定与已有状态

    @Test("状态名 → 文件名走既有别名约定")
    func fileNameFollowsExistingConvention() {
        #expect(CursorThemeBuilder.fileName(forState: "Normal") == "Normal.cur")
        #expect(CursorThemeBuilder.fileName(forState: "Text") == "Text.cur")
        #expect(CursorThemeBuilder.fileName(forState: "Normal", isAnimated: true) == "Normal.ani")

        // 与既有主题里 "Normal Select.ani" 这类命名解析出同一个状态名
        #expect(cursorTypeName(for: "Normal", infMap: nil) == "Normal")
        #expect(cursorTypeName(for: "Normal Select", infMap: nil) == "Normal")
    }

    @Test("已有状态的反查要认得别名写法")
    func existingStatesRecognizesAliases() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeLegacyFolder(in: dir, named: "别名")
        let folder = dir.appendingPathComponent("别名")
        try CursorThemeBuilder.setContent([makeImage()], forState: "Normal", in: folder)

        // 模拟从别处导入的主题：文件名叫 "Normal Select.cur"
        try FileManager.default.removeItem(
            at: folder.appendingPathComponent("Normal.cur"))
        let data = try imageToCur(image: makeImage(), hotspotX: 0, hotspotY: 0)
        try data.write(to: folder.appendingPathComponent("Normal Select.cur"))

        let states = CursorThemeBuilder.existingStates(in: folder)
        #expect(states.contains("Normal"), "别名写法应被识别为 Normal，实际 \(states)")
    }

    // MARK: - 增量读取（编辑器放图后只读那一个文件）

    @Test("按状态名增量读取：只返回指定的那些状态")
    func readsOnlyRequestedStates() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeLegacyFolder(in: dir, named: "增量")
        let folder = dir.appendingPathComponent("增量")
        for state in ["Normal", "Text", "Busy"] {
            try CursorThemeBuilder.setContent([makeImage()], forState: state, in: folder)
        }

        let service = CursorLibraryService(themesDirectoryOverride: dir)
        let onlyText = service.readCursors(in: folder, forStates: ["Text"])
        #expect(onlyText.map(\.id) == ["Text"])
        #expect(service.readCursors(in: folder, forStates: nil).count == 3)
    }

    @Test("增量读取拿到的 id 与整体加载一致")
    func incrementalMatchesFullLoad() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeLegacyFolder(in: dir, named: "一致")
        let folder = dir.appendingPathComponent("一致")
        for state in ["Normal", "Move"] {
            try CursorThemeBuilder.setContent([makeImage()], forState: state, in: folder)
        }

        let service = CursorLibraryService(themesDirectoryOverride: dir)
        let full = Set(service.loadThemeCursors(named: "一致").map(\.id))
        let incremental = Set(service.readCursors(in: folder, forStates: ["Move"]).map(\.id))
        #expect(incremental == ["Move"])
        #expect(incremental.isSubset(of: full), "两条路径必须用同一套 id 规则")
    }

    // MARK: - 导入主题的命名风格（回归：别名文件名导致的删不掉 / 变重复）

    /// 造一个"导入来的"主题：文件用别名命名（"Normal Select.ani"），
    /// 这正是外部主题最常见的形态。
    private func makeImportedTheme(in dir: URL, name: String) throws -> URL {
        try makeLegacyFolder(in: dir, named: name)
        let folder = dir.appendingPathComponent(name)
        let data = try imagesToAni(frames: [makeImage(), makeImage()],
                                   hotspotX: 0, hotspotY: 0, frameRate: 6)
        try data.write(to: folder.appendingPathComponent("Normal Select.ani"))
        return folder
    }

    @Test("放图时不会因为旧文件叫别名而产生两个状态")
    func replacingAliasNamedFileDoesNotDuplicate() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let folder = try makeImportedTheme(in: dir, name: "别名主题")

        // 用户点「替换图片…」
        try CursorThemeBuilder.setContent([makeImage()], forState: "Normal", in: folder)

        let cursorFiles = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { ["cur", "ani"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted()
        #expect(cursorFiles == ["Normal.cur"],
                "旧别名文件应被清掉，否则加载后会变成两个状态。实际 \(cursorFiles)")

        let service = CursorLibraryService(themesDirectoryOverride: dir)
        let ids = service.loadThemeCursors(named: "别名主题").map(\.id)
        #expect(ids == ["Normal"], "只应有一个 Normal，实际 \(ids)")
    }

    @Test("移除内容时也能删掉别名命名的文件")
    func removingAliasNamedFileWorks() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        let folder = try makeImportedTheme(in: dir, name: "别名删除")

        let removed = try CursorThemeBuilder.removeContent(forState: "Normal", in: folder)
        #expect(removed == true, "应认出并删掉 Normal Select.ani")

        let service = CursorLibraryService(themesDirectoryOverride: dir)
        #expect(service.loadThemeCursors(named: "别名删除").isEmpty)
    }

    @Test("filesForState 认得别名、扩展名与规范名三种形态")
    func filesForStateMatchesAllShapes() throws {
        let dir = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }

        try makeLegacyFolder(in: dir, named: "形态")
        let folder = dir.appendingPathComponent("形态")
        let data = try imageToCur(image: makeImage(), hotspotX: 0, hotspotY: 0)
        for name in ["Normal Select.cur", "Normal.cur", "Text Select.cur"] {
            try data.write(to: folder.appendingPathComponent(name))
        }

        let found = CursorThemeBuilder.filesForState("Normal", in: folder)
            .map(\.lastPathComponent).sorted()
        #expect(found == ["Normal Select.cur", "Normal.cur"],
                "两种命名都应算作 Normal，实际 \(found)")

        // Text 不受影响
        #expect(CursorThemeBuilder.filesForState("Text", in: folder).map(\.lastPathComponent)
                == ["Text Select.cur"])
    }
}
