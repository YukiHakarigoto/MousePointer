//
//  ThemeImportNormalizationTests.swift
//  MousePointerTests
//
//  导入统一转 poi，并把原始文件放进 original/ 作为备份。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("导入规范化")
struct ThemeImportNormalizationTests {

    /// 从 poi 里解出目录后检查某个相对路径是否存在
    private func unpackedPath(_ sandbox: TempThemesSandbox, theme name: String, path: String) throws -> URL {
        let folder = sandbox.library.resolveThemeFolder(named: name)
        return folder.appendingPathComponent(path)
    }

    @Test("文件夹导入后变成 poi，并保留原始文件夹压缩备份")
    func folderImportBecomesPoiWithBackup() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "我的主题", filenames: [
            "Normal select.cur",
            "Text select.cur",
        ])

        let name = try #require(try sandbox.library.importTheme(from: source))

        // 用户根里是 poi 文件
        #expect(sandbox.library.themeFormat(named: name) == .poi)
        #expect(FileManager.default.fileExists(
            atPath: sandbox.root.appendingPathComponent("\(name).poi").path))

        // original/ 里是原始文件夹的压缩备份（同名 .zip）
        let backup = try unpackedPath(sandbox, theme: name, path: "original/我的主题.zip")
        #expect(FileManager.default.fileExists(atPath: backup.path))

        // v2 数据源：MousePointer/ 下有状态 JSON 与精灵图
        #expect(FileManager.default.fileExists(
            atPath: try unpackedPath(sandbox, theme: name, path: "MousePointer/Normal.json").path))
        #expect(FileManager.default.fileExists(
            atPath: try unpackedPath(sandbox, theme: name, path: "MousePointer/Normal.png").path))
        // 旧格式文件不再留在根目录
        #expect(!FileManager.default.fileExists(
            atPath: try unpackedPath(sandbox, theme: name, path: "Normal select.cur").path))
        #expect(!FileManager.default.fileExists(
            atPath: try unpackedPath(sandbox, theme: name, path: "install.inf").path))

        // 源文件夹原样保留，没有被搬走
        #expect(FileManager.default.fileExists(
            atPath: source.appendingPathComponent("Normal select.cur").path))
    }

    @Test("zip 导入后变成 poi，original/ 里保留原始压缩包且大小写不变")
    func zipImportKeepsOriginalArchive() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "Foo", filenames: ["Normal select.cur"])
        try generateInf(cursors: ["Normal select.cur"], schemeName: "Foo", outputDir: source)
        let zipURL = sandbox.root.deletingLastPathComponent().appendingPathComponent("Foo.zip")
        try ZipUtils.storeContents(folder: source, to: zipURL)

        let name = try #require(try sandbox.library.importTheme(fromZip: zipURL))

        // 文件名大小写保持原样
        #expect(name == "Foo")
        #expect(sandbox.library.themeFormat(named: name) == .poi)

        let backup = try unpackedPath(sandbox, theme: name, path: "original/Foo.zip")
        #expect(FileManager.default.fileExists(atPath: backup.path))
        // 备份与原始压缩包字节一致
        #expect(try Data(contentsOf: backup) == (try Data(contentsOf: zipURL)))

        // 原始 zip 还在原处
        #expect(FileManager.default.fileExists(atPath: zipURL.path))
    }

    @Test("poi 导入直接作为项目，不嵌套、不加 original")
    func poiImportIsUsedDirectly() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "已经poi", filenames: ["Normal select.cur"])
        try generateInf(cursors: ["Normal select.cur"], schemeName: "已经poi", outputDir: source)
        let poiURL = sandbox.root.deletingLastPathComponent().appendingPathComponent("已经poi.poi")
        try ZipUtils.storeContents(folder: source, to: poiURL)

        let name = try #require(try sandbox.library.importTheme(fromPoi: poiURL))

        #expect(sandbox.library.themeFormat(named: name) == .poi)
        // 解出后直接是鼠标指针文件，没有 original/ 备份
        #expect(FileManager.default.fileExists(
            atPath: try unpackedPath(sandbox, theme: name, path: "Normal select.cur").path))
        #expect(!FileManager.default.fileExists(
            atPath: try unpackedPath(sandbox, theme: name, path: ThemeProject.originalDirectoryName).path))
    }

    @Test("original/ 不会被当成鼠标指针内容读取")
    func originalIsNotReadAsCursors() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "备份测试", filenames: ["Normal select.cur"])
        let name = try #require(try sandbox.library.importTheme(from: source))

        // original 里即使有 .cur（本用例是 zip，没有），状态数量也应只有真实内容
        let items = sandbox.library.loadThemeCursors(named: name)
        #expect(items.count == 1)
    }

    @Test("批量导入时逐个回调进度")
    func importReportsProgress() throws {
        let sandbox = try TempThemesSandbox()
        let first = try sandbox.makeCursorSourceFolder(named: "第一批", filenames: ["Normal select.cur"])
        let second = try sandbox.makeCursorSourceFolder(named: "第二批", filenames: ["Normal select.cur"])

        nonisolated final class Recorder: @unchecked Sendable {
            private let lock = NSLock()
            private var recorded: [(Int, Int, String)] = []
            var events: [(Int, Int, String)] { lock.withLock { recorded } }
            func record(_ event: (Int, Int, String)) { lock.withLock { recorded.append(event) } }
        }
        let recorder = Recorder()
        _ = sandbox.library.importThemes(from: [first, second]) { done, total, name in
            recorder.record((done, total, name))
        }

        #expect(!recorder.events.isEmpty)
        #expect(recorder.events.allSatisfy { $0.1 == 2 })
        // 已完成数递增
        let doneValues = recorder.events.map(\.0)
        #expect(doneValues == doneValues.sorted())
    }

    @Test("导入后根目录只剩 .poi 规范内容，来源里的其他文件留在 original/ 备份")
    func importKeepsRootClean() throws {
        let sandbox = try TempThemesSandbox()
        let source = try sandbox.makeCursorSourceFolder(named: "带杂项的主题", filenames: [
            "Normal select.cur",
            "Busy.ani",
        ])
        // 模拟真实鼠标指针项目里的附加内容：说明文本、安装截图、作者文件夹
        try Data("安装说明".utf8).write(to: source.appendingPathComponent("安装方法.txt"))
        try Data("作者信息".utf8).write(to: source.appendingPathComponent("作者 b站：某某.txt"))
        try Data([0x89, 0x50]).write(to: source.appendingPathComponent("安装方法.png"))
        let extraDir = source.appendingPathComponent("其他内容", isDirectory: true)
        try FileManager.default.createDirectory(at: extraDir, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: extraDir.appendingPathComponent("readme.md"))

        let name = try #require(try sandbox.library.importTheme(from: source))

        // 根目录只允许规范内容
        let folder = sandbox.library.resolveThemeFolder(named: name)
        let rootNames = Set(try FileManager.default.contentsOfDirectory(atPath: folder.path))
        let allowed: Set<String> = [
            ThemeProject.fileName,
            PoiV2.dataDirectoryName,
            PoiV2.windowsDirectoryName,
            PoiV2.linuxDirectoryName,
            PoiV2.previewCoverFileName,
            PoiV2.previewOverviewFileName,
            PoiV2.readmeFileName,
            PoiV2.readmeTextFileName,
            PoiV2.originalDirectoryName,
        ]
        #expect(rootNames.isSubset(of: allowed), "根目录混入了杂项：\(rootNames.subtracting(allowed))")
        #expect(!rootNames.contains("安装方法.txt"))
        #expect(!rootNames.contains("其他内容"))

        // 附加内容在 original 备份里仍然存在
        let backup = folder.appendingPathComponent("original/带杂项的主题.zip")
        #expect(FileManager.default.fileExists(atPath: backup.path))
        let unzipDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImportBackup_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: unzipDir) }
        try ZipUtils.unzip(file: backup, to: unzipDir)
        #expect(FileManager.default.fileExists(
            atPath: unzipDir.appendingPathComponent("安装方法.txt").path))
        #expect(FileManager.default.fileExists(
            atPath: unzipDir.appendingPathComponent("其他内容/readme.md").path))
    }
}
