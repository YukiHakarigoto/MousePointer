//
//  PoiV2FinalizerTests.swift
//  MousePointerTests
//
//  收尾流程：数据源 → Windows/、Linux/ 派生物 + 根元数据 derived + README。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("v2 收尾派生")
struct PoiV2FinalizerTests {

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoiV2FinalizerTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeFrame(side: Int, color: NSColor) -> NSImage {
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = CGContext(data: nil, width: side, height: side,
                            bitsPerComponent: 8, bytesPerRow: side * 4,
                            space: colorSpace,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        return NSImage(cgImage: ctx.makeImage()!, size: NSSize(width: side, height: side))
    }

    private func prepareTheme(folder: URL, name: String) throws {
        let project = ThemeProject(name: name, schemaVersion: PoiV2.schemaVersion)
        let data = try #require(project.encoded())
        try data.write(to: PoiV2Paths.projectFile(in: folder))
    }

    private func writeNormalState(folder: URL, frames: Int = 2) throws {
        let images = (0..<frames).map { index in
            makeFrame(side: 32, color: index % 2 == 0 ? .systemRed : .systemBlue)
        }
        let item = CursorDisplayItem(
            id: "Normal",
            name: "正常选择",
            frames: images,
            frameCount: images.count,
            frameDurationMs: 100,
            fps: 10,
            cursorSize: "32x32",
            hotspotX: 4,
            hotspotY: 5,
            isAnimated: images.count > 1,
            image: nil,
            sourceURL: nil
        )
        try PoiV2Store.writeState(item, folder: folder)
    }

    @Test("收尾生成 Windows/、Linux/、README 与 derived 信息")
    func generatesDerived() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try prepareTheme(folder: dir, name: "测试主题")
        try writeNormalState(folder: dir)

        let result = try PoiV2Finalizer.ensureDerived(folder: dir, themeName: "测试主题")
        #expect(result.regenerated)
        #expect(FileManager.default.fileExists(atPath: PoiV2Paths.windowsDirectory(in: dir).path))
        #expect(FileManager.default.fileExists(atPath: PoiV2Paths.linuxDirectory(in: dir).path))
        #expect(FileManager.default.fileExists(atPath: PoiV2Paths.readmeFile(in: dir).path))

        // README 来自「使用说明」模板（公共说明 + 平台指引）
        let readme = try String(contentsOf: PoiV2Paths.readmeFile(in: dir), encoding: .utf8)
        #expect(readme.contains("测试主题"))
        #expect(readme.contains("Windows"))
        #expect(readme.contains("Linux"))
        #expect(!readme.contains("{{"))

        // README.txt：同内容的纯文本版，不带 Markdown 符号
        let readmeText = try String(contentsOf: PoiV2Paths.readmeTextFile(in: dir), encoding: .utf8)
        #expect(readmeText.contains("测试主题"))
        #expect(!readmeText.contains("#"))
        #expect(!readmeText.contains("**"))
        #expect(!readmeText.contains("`"))
        // 测试数据是 2 帧 → 应生成 .ani
        #expect(FileManager.default.fileExists(
            atPath: PoiV2Paths.windowsDirectory(in: dir).appendingPathComponent("Normal.ani").path))
        #expect(FileManager.default.fileExists(
            atPath: PoiV2Paths.linuxDirectory(in: dir)
                .appendingPathComponent(PoiV2Readme.sanitizedThemeDirectoryName("测试主题"))
                .appendingPathComponent("index.theme").path))

        let projectData = try Data(contentsOf: PoiV2Paths.projectFile(in: dir))
        let project = try #require(ThemeProject.decode(from: projectData))
        #expect(project.schemaVersion == PoiV2.schemaVersion)
        #expect(project.states == ["Normal"])
        #expect(project.derived?.sourceHash == (try PoiV2Store.derivationHash(folder: dir)))
        #expect(project.derived?.converterVersion == PoiV2.converterVersion)
        #expect(project.derived?.fingerprintVersion == PoiV2.derivationFingerprintVersion)
        #expect(project.derived?.windows?.sizes == WindowsCursorThemeExporter.defaultSizes)
        #expect(project.derived?.linux?.sizes == LinuxCursorExporter.nominalSizes)
        #expect(project.derived?.previewsGeneratedAt != nil)

        // 有背景的封面 + 详情总览放在项目根目录（解压即见）
        #expect(FileManager.default.fileExists(
            atPath: PoiV2Paths.previewCoverFile(in: dir).path))
        #expect(FileManager.default.fileExists(
            atPath: PoiV2Paths.previewOverviewFile(in: dir).path))
        #expect(!FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("Previews").path))
    }

    @Test("数据源没变时跳过重建")
    func skipsWhenUpToDate() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try prepareTheme(folder: dir, name: "跳过主题")
        try writeNormalState(folder: dir, frames: 1)

        #expect(try PoiV2Finalizer.ensureDerived(folder: dir, themeName: "跳过主题").regenerated)
        #expect(try !PoiV2Finalizer.ensureDerived(folder: dir, themeName: "跳过主题").regenerated)
    }

    @Test("数据源变化后强制重建，旧派生物被整体替换")
    func rebuildsAfterChange() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try prepareTheme(folder: dir, name: "重建主题")
        try writeNormalState(folder: dir, frames: 1)
        #expect(try PoiV2Finalizer.ensureDerived(folder: dir, themeName: "重建主题").regenerated)

        // 在派生物里留一个垃圾文件：重建后应消失
        let junk = PoiV2Paths.windowsDirectory(in: dir).appendingPathComponent("junk.tmp")
        try Data("junk".utf8).write(to: junk)

        // 改动数据源
        let item = CursorDisplayItem(
            id: "Text", name: "文本选择",
            frames: [makeFrame(side: 32, color: .systemGreen)],
            frameCount: 1, frameDurationMs: 100, fps: 10,
            cursorSize: "32x32", hotspotX: 1, hotspotY: 1,
            isAnimated: false, image: nil, sourceURL: nil)
        try PoiV2Store.writeState(item, folder: dir)

        #expect(try PoiV2Finalizer.ensureDerived(folder: dir, themeName: "重建主题").regenerated)
        #expect(!FileManager.default.fileExists(atPath: junk.path))
        #expect(FileManager.default.fileExists(
            atPath: PoiV2Paths.windowsDirectory(in: dir).appendingPathComponent("Text.cur").path))
    }

    @Test("只改封面背景颜色也会触发重建")
    func rebuildsWhenPosterBackgroundChanges() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try prepareTheme(folder: dir, name: "背景主题")
        try writeNormalState(folder: dir, frames: 1)
        #expect(try PoiV2Finalizer.ensureDerived(folder: dir, themeName: "背景主题").regenerated)

        var project = ThemeProject(name: "背景主题", schemaVersion: PoiV2.schemaVersion)
        project.posterBackground = PosterBackground(hue: 200, saturation: 0.5, lightness: 0.4)
        try #require(project.encoded()).write(to: PoiV2Paths.projectFile(in: dir))

        #expect(try PoiV2Finalizer.ensureDerived(folder: dir, themeName: "背景主题").regenerated)
    }

    @Test("空主题也会生成目录、说明与 derived，状态为空")
    func handlesEmptyTheme() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try prepareTheme(folder: dir, name: "空主题")

        #expect(try PoiV2Finalizer.ensureDerived(folder: dir, themeName: "空主题").regenerated)
        #expect(FileManager.default.fileExists(atPath: PoiV2Paths.windowsDirectory(in: dir).path))
        #expect(FileManager.default.fileExists(atPath: PoiV2Paths.linuxDirectory(in: dir).path))

        let projectData = try Data(contentsOf: PoiV2Paths.projectFile(in: dir))
        let project = try #require(ThemeProject.decode(from: projectData))
        #expect(project.states.isEmpty)
        #expect(project.derived != nil)
    }

    @Test("新建 .poi → 编辑 → 收尾 → 回写，归档内是完整 v2 结构")
    func newProjectFlow() throws {
        let sandbox = try TempThemesSandbox()
        let poiURL = try CursorThemeBuilder.createBlankTheme(in: sandbox.root, name: "新建流程")
        #expect(poiURL.pathExtension == "poi")

        let folder = sandbox.library.resolveThemeFolder(named: "新建流程")
        try ThemeContentStore.setContent(
            [makeFrame(side: 32, color: .systemRed), makeFrame(side: 32, color: .systemBlue)],
            forState: "Normal",
            in: folder
        )
        sandbox.library.markWorkingFolderChanged(named: "新建流程", folder: folder)

        let result = try PoiV2Finalizer.ensureDerived(folder: folder, themeName: "新建流程")
        #expect(result.regenerated)
        try sandbox.library.repackThemeIfNeeded(named: "新建流程")

        // 重新解包检查归档内容
        sandbox.library.invalidateUnpackCache(named: "新建流程")
        let restored = sandbox.library.resolveThemeFolder(named: "新建流程")
        let contents = try FileManager.default.contentsOfDirectory(atPath: restored.path)
        #expect(contents.contains(PoiV2.dataDirectoryName))
        #expect(contents.contains(PoiV2.windowsDirectoryName))
        #expect(contents.contains(PoiV2.linuxDirectoryName))
        #expect(contents.contains(ThemeProject.fileName))
        #expect(contents.contains(PoiV2.readmeFileName))

        let items = sandbox.library.loadThemeCursors(named: "新建流程")
        #expect(items.map(\.id) == ["Normal"])
        #expect(items.first?.frames.count == 2)
    }

    @Test("旧项目含损坏状态时终止升级且原件不变")
    func legacyConversionFailure() throws {
        let folder = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: folder) }
        let good = folder.appendingPathComponent("Normal.cur")
        let broken = folder.appendingPathComponent("Busy.ani")
        try makeCurData().write(to: good)
        try Data([0, 1]).write(to: broken)
        #expect(throws: PoiV2Error.self) {
            _ = try PoiV2Migration.upgradeIfNeeded(folder: folder, themeName: "测试")
        }
        #expect(try Data(contentsOf: good) == makeCurData())
        #expect(try Data(contentsOf: broken) == Data([0, 1]))
        #expect(!PoiV2Store.isV2Project(folder: folder))
    }

    @Test("旧 v1 文件夹主题升级后清掉旧根文件，并可生成派生物")
    func migratesLegacyFolderTheme() throws {
        let sandbox = try TempThemesSandbox()
        let folder = sandbox.root.appendingPathComponent("旧主题", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let project = ThemeProject(name: "旧主题")
        try #require(project.encoded()).write(to: folder.appendingPathComponent(ThemeProject.fileName))
        try makeCurData(hotspotX: 5, hotspotY: 7)
            .write(to: folder.appendingPathComponent("Normal select.cur"))
        try generateInf(cursors: ["Normal select.cur"], schemeName: "旧主题", outputDir: folder)

        let result = try PoiV2Migration.upgradeIfNeeded(folder: folder, themeName: "旧主题")
        #expect(result.upgraded)
        #expect(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("MousePointer/Normal.json").path))
        #expect(!FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("Normal select.cur").path))
        #expect(!FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("install.inf").path))

        let derived = try PoiV2Finalizer.ensureDerived(folder: folder, themeName: "旧主题")
        #expect(derived.regenerated)
        #expect(FileManager.default.fileExists(
            atPath: folder.appendingPathComponent("Windows/Normal.cur").path))

        let items = sandbox.library.loadThemeCursors(named: "旧主题")
        #expect(items.map(\.id) == ["Normal"])
    }
}
