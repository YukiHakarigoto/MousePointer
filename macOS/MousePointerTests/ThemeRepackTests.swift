//
//  ThemeRepackTests.swift
//  MousePointerTests
//
//  zip/poi 主题的改动必须能回写归档。
//
//  背景：编辑器把鼠标指针写进「解压缓存目录」，归档（.zip/.poi）不会自己更新。
//  如果关闭窗口时没有重新打包，下次启动清理缓存后改动就丢了。
//  这里覆盖四条路径：正常标记、漏标记兜底、未修改不打包、失败可重试。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("主题重新打包")
struct ThemeRepackTests {

    @Test("变速 ANI 修改热点后重新打包，清缓存重开仍保留原始帧与导出时长")
    func variableTimingSurvivesRepack() throws {
        let sandbox = try TempThemesSandbox()
        let animation = try WindowsCursorEncoder.aniFile(
            frames: [makeImage(color: .red), makeImage(color: .blue)],
            hotspotX: 1, hotspotY: 2, sizes: [32], delaysMs: [50, 200])
        let source = try sandbox.makeSourceFolder(named: "变速测试", files: ["Busy.ani": animation])
        let library = sandbox.library
        let name = try #require(try library.importTheme(from: source))
        let folder = library.resolveThemeFolder(named: name)
        let state = try PoiV2Store.readState(folder: folder, state: "Busy")
        let original = try Data(contentsOf: PoiV2Paths.spriteSheet(in: folder, file: "Busy.png"))
        #expect(state.frameDelaysMs == [50, 200])
        let updated = CursorDisplayItem(
            id: state.id, name: state.name, frames: state.frames, frameCount: state.frameCount,
            frameDurationMs: state.frameDurationMs, fps: state.fps, cursorSize: state.cursorSize,
            hotspotX: 7, hotspotY: 8, isAnimated: true, image: state.image,
            sourceURL: state.sourceURL, frameDelaysMs: state.frameDelaysMs)
        try PoiV2Store.updateParameters(updated, folder: folder)
        try PoiV2Finalizer.ensureDerived(folder: folder, themeName: name, markChanged: false)
        library.markWorkingFolderChanged(named: name, folder: folder)
        try library.repackThemeIfNeeded(named: name)
        library.invalidateUnpackCache(named: name)
        let reopened = library.resolveThemeFolder(named: name)
        let read = try PoiV2Store.readState(folder: reopened, state: "Busy")
        #expect(read.hotspotX == 7 && read.hotspotY == 8)
        #expect(read.frameDelaysMs == [50, 200])
        #expect(try Data(contentsOf: PoiV2Paths.spriteSheet(in: reopened, file: "Busy.png")) == original)
        let exported = try parseAniFile(url: reopened.appendingPathComponent("Windows/Busy.ani"), name: "Busy")
        #expect(exported.frameDelaysMs == [50, 200])
    }

    /// 造一个平铺结构的 zip 主题（顶层直接是鼠标指针文件）
    private func makeZipTheme(sandbox: TempThemesSandbox,
                              name: String,
                              files: [String: Data]) throws -> URL {
        let staging = try sandbox.makeSourceFolder(
            named: "staging-\(UUID().uuidString)",
            files: files)
        let zipURL = sandbox.root.appendingPathComponent("\(name).zip")
        try ZipUtils.storeContents(folder: staging, to: zipURL)
        return zipURL
    }

    /// 读取压缩包里某个文件的字节
    private func readFromArchive(_ archive: URL, entry: String) throws -> Data {
        let temp = FileManager.default.temporaryDirectory
            .appending(path: "unzip-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        try ZipUtils.unzip(file: archive, to: temp)
        return try Data(contentsOf: temp.appendingPathComponent(entry))
    }

    @Test("编辑鼠标指针后标记重新打包，归档内容随之更新")
    func markedEditIsRepacked() throws {
        let sandbox = try TempThemesSandbox()
        let original = makeCurData(hotspotX: 5, hotspotY: 7)
        let archive = try makeZipTheme(sandbox: sandbox, name: "测试主题",
                                       files: ["Normal select.cur": original])
        #expect(sandbox.library.themeFormat(named: "测试主题") == .zip)

        // 模拟编辑器：解压 → 写入改动 → 标记
        let folder = sandbox.library.resolveThemeFolder(named: "测试主题")
        let edited = makeCurData(hotspotX: 21, hotspotY: 3)
        try edited.write(to: folder.appendingPathComponent("Normal select.cur"))
        sandbox.library.markWorkingFolderChanged(named: "测试主题", folder: folder)

        // 关闭窗口时打包
        try sandbox.library.repackThemeIfNeeded(named: "测试主题")

        // 归档里应该是改动后的内容
        #expect(try readFromArchive(archive, entry: "Normal select.cur") == edited)
    }

    @Test("没有显式标记、但工作目录较新时也会重新打包（兜底）")
    func newerFolderIsRepackedWithoutMarker() throws {
        let sandbox = try TempThemesSandbox()
        let original = makeCurData(hotspotX: 5, hotspotY: 7)
        let archive = try makeZipTheme(sandbox: sandbox, name: "兜底主题",
                                       files: ["Normal select.cur": original])

        let folder = sandbox.library.resolveThemeFolder(named: "兜底主题")
        let edited = makeCurData(hotspotX: 30, hotspotY: 2)
        try edited.write(to: folder.appendingPathComponent("Normal select.cur"))
        // 故意不调用 markWorkingFolderChanged

        try sandbox.library.repackThemeIfNeeded(named: "兜底主题")

        #expect(try readFromArchive(archive, entry: "Normal select.cur") == edited)
    }

    @Test("没改过的主题不会被重复打包")
    func unmodifiedThemeIsNotRepacked() throws {
        let sandbox = try TempThemesSandbox()
        let original = makeCurData()
        let archive = try makeZipTheme(sandbox: sandbox, name: "未改主题",
                                       files: ["Normal select.cur": original])
        let before = try FileManager.default
            .attributesOfItem(atPath: archive.path)[.modificationDate] as? Date

        // 只解压、不做任何改动
        _ = sandbox.library.resolveThemeFolder(named: "未改主题")
        try sandbox.library.repackThemeIfNeeded(named: "未改主题")

        let after = try FileManager.default
            .attributesOfItem(atPath: archive.path)[.modificationDate] as? Date
        #expect(before == after, "未修改的主题不应被重新打包")
        #expect(try readFromArchive(archive, entry: "Normal select.cur") == original)
    }

    @Test("打包失败时保留标记，修好后可以重试成功")
    func failureKeepsMarkerForRetry() throws {
        let sandbox = try TempThemesSandbox()
        let original = makeCurData()
        let archive = try makeZipTheme(sandbox: sandbox, name: "失败主题",
                                       files: ["Normal select.cur": original])
        let folder = sandbox.library.resolveThemeFolder(named: "失败主题")
        let edited = makeCurData(hotspotX: 11, hotspotY: 19)
        try edited.write(to: folder.appendingPathComponent("Normal select.cur"))

        // 指向一个不存在的目录，制造打包失败
        let missing = sandbox.root.appending(path: "不存在的目录", directoryHint: .isDirectory)
        sandbox.library.markWorkingFolderChanged(named: "失败主题", folder: missing)
        #expect(throws: (any Error).self) {
            try sandbox.library.repackThemeIfNeeded(named: "失败主题")
        }

        // 标记没有被吞掉：再调用仍会尝试（仍然失败）
        #expect(throws: (any Error).self) {
            try sandbox.library.repackThemeIfNeeded(named: "失败主题")
        }

        // 修好目录后重试成功
        sandbox.library.markWorkingFolderChanged(named: "失败主题", folder: folder)
        try sandbox.library.repackThemeIfNeeded(named: "失败主题")
        #expect(try readFromArchive(archive, entry: "Normal select.cur") == edited)
    }

    @Test("解压后文件时间对齐归档时间，未修改时不会误判为较新")
    func extractedFilesAreBackdated() throws {
        let sandbox = try TempThemesSandbox()
        let archive = try makeZipTheme(sandbox: sandbox, name: "时间主题",
                                       files: ["Normal select.cur": makeCurData()])
        let archiveDate = try FileManager.default
            .attributesOfItem(atPath: archive.path)[.modificationDate] as? Date

        let folder = sandbox.library.resolveThemeFolder(named: "时间主题")
        let items = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        #expect(!items.isEmpty)

        for item in items {
            let date = try item.resourceValues(
                forKeys: [.contentModificationDateKey]).contentModificationDate
            #expect(date != nil)
            if let date, let archiveDate {
                #expect(date <= archiveDate.addingTimeInterval(1),
                        "\(item.lastPathComponent) 的时间不应晚于归档")
            }
        }
    }

    /// 造一张不透明的小图（与编辑器导入图片时的输入一致）
    private func makeImage(side: Int = 32, color: NSColor = .systemPink) -> NSImage {
        let image = NSImage(size: NSSize(width: side, height: side))
        image.lockFocus()
        color.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        image.unlockFocus()
        return image
    }

    @Test("走编辑器的写图流程后，改动会进入归档")
    func builderContentEditIsRepacked() throws {
        let sandbox = try TempThemesSandbox()
        let original = makeCurData()
        let archive = try makeZipTheme(sandbox: sandbox, name: "写图主题",
                                       files: ["Normal select.cur": original])
        let folder = sandbox.library.resolveThemeFolder(named: "写图主题")

        // 编辑器给「Text」状态放图：写入工作目录
        try CursorThemeBuilder.setContent([makeImage(color: .systemBlue)],
                                          forState: "Text",
                                          in: folder)
        // 编辑器写盘后的标记动作
        sandbox.library.markWorkingFolderChanged(named: "写图主题", folder: folder)
        try sandbox.library.repackThemeIfNeeded(named: "写图主题")

        // 归档里应出现新写入的鼠标指针文件
        let temp = FileManager.default.temporaryDirectory
            .appending(path: "unzip-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        try ZipUtils.unzip(file: archive, to: temp)
        let names = try FileManager.default.contentsOfDirectory(atPath: temp.path)
        #expect(names.contains { $0.lowercased().hasSuffix(".cur") })
        #expect(!names.contains { $0.hasPrefix(".") })
    }

    // MARK: 崩溃 / 强退恢复

    @Test("崩溃后下次启动会把未回写的改动补进归档（磁盘标记）")
    func recoversPendingRepackOnLaunch() throws {
        let sandbox = try TempThemesSandbox()
        let original = makeCurData(hotspotX: 5, hotspotY: 7)
        let archive = try makeZipTheme(sandbox: sandbox, name: "崩溃恢复",
                                       files: ["Normal select.cur": original])

        let folder = sandbox.library.resolveThemeFolder(named: "崩溃恢复")
        let edited = makeCurData(hotspotX: 42, hotspotY: 9)
        try edited.write(to: folder.appendingPathComponent("Normal select.cur"))
        // 标记会同步写进磁盘；这里不再调用 repack，模拟编辑中崩溃/强退
        sandbox.library.markWorkingFolderChanged(named: "崩溃恢复", folder: folder)

        // 新实例 = 下次启动
        let fresh = CursorLibraryService(themesDirectoryOverride: sandbox.root)
        fresh.prepareOnLaunch()

        #expect(try readFromArchive(archive, entry: "Normal select.cur") == edited)
    }

    @Test("补回写成功后标记文件会被清掉")
    func clearsPendingMarkerAfterRecovery() throws {
        let sandbox = try TempThemesSandbox()
        _ = try makeZipTheme(sandbox: sandbox, name: "标记清理",
                             files: ["Normal select.cur": makeCurData()])
        let folder = sandbox.library.resolveThemeFolder(named: "标记清理")
        try makeCurData(hotspotX: 11, hotspotY: 12)
            .write(to: folder.appendingPathComponent("Normal select.cur"))
        sandbox.library.markWorkingFolderChanged(named: "标记清理", folder: folder)

        let marker = sandbox.root.deletingLastPathComponent()
            .appendingPathComponent("PendingThemeRepacks.json")
        #expect(FileManager.default.fileExists(atPath: marker.path))

        let fresh = CursorLibraryService(themesDirectoryOverride: sandbox.root)
        fresh.prepareOnLaunch()

        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test("标记对应的工作目录已不存在时，标记直接作废，不会每次启动都重试")
    func dropsMarkerWhenFolderIsGone() throws {
        let sandbox = try TempThemesSandbox()
        _ = try makeZipTheme(sandbox: sandbox, name: "目录已删",
                             files: ["Normal select.cur": makeCurData()])
        let folder = sandbox.library.resolveThemeFolder(named: "目录已删")
        sandbox.library.markWorkingFolderChanged(named: "目录已删", folder: folder)
        try FileManager.default.removeItem(at: folder)

        let fresh = CursorLibraryService(themesDirectoryOverride: sandbox.root)
        fresh.prepareOnLaunch()

        let marker = sandbox.root.deletingLastPathComponent()
            .appendingPathComponent("PendingThemeRepacks.json")
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }
}
