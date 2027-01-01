//
//  PoiV2Tests.swift
//  MousePointerTests
//
//  v2 数据源：精灵图编解码、状态读写、哈希、分片规划、元数据兼容。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("poi v2 数据源")
struct PoiV2Tests {

    // MARK: 工具

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoiV2Tests_\(UUID().uuidString)", isDirectory: true)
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
        let cg = ctx.makeImage()!
        return NSImage(cgImage: cg, size: NSSize(width: side, height: side))
    }

    /// 取图像中心像素的 RGBA（0~255）
    private func centerPixel(of image: NSImage) -> (Int, Int, Int, Int)? {
        guard let cg = PoiV2ImageCodec.pixelImage(from: image) else { return nil }
        let w = cg.width, h = cg.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: &data, width: w, height: h,
                                  bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let index = ((h / 2) * w + (w / 2)) * 4
        return (Int(data[index]), Int(data[index + 1]), Int(data[index + 2]), Int(data[index + 3]))
    }

    private func writeProjectJSON(_ project: ThemeProject, to folder: URL) throws {
        let data = try #require(project.encoded())
        try data.write(to: PoiV2Paths.projectFile(in: folder))
    }

    // MARK: 精灵图编解码

    @Test("垂直精灵图能够无损切回帧，顺序与颜色保持不变")
    func spriteSheetRoundTrip() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let red = makeFrame(side: 4, color: .red)
        let green = makeFrame(side: 4, color: .green)
        let blue = makeFrame(side: 4, color: .blue)
        let sheet = try PoiV2ImageCodec.makeVerticalSheet(frames: [red, green, blue])
        #expect(sheet.frameCount == 3)
        #expect(sheet.frameWidth == 4)
        #expect(sheet.frameHeight == 4)

        let url = dir.appendingPathComponent("sheet.png")
        try PoiV2ImageCodec.writePNG(sheet.image, to: url)
        let data = try Data(contentsOf: url)
        let frames = try PoiV2ImageCodec.sliceFrames(pngData: data, layout: .vertical,
                                                     rows: 3, columns: 1,
                                                     frameWidth: 4, frameHeight: 4)
        #expect(frames.count == 3)
        let p0 = centerPixel(of: frames[0])
        let p1 = centerPixel(of: frames[1])
        let p2 = centerPixel(of: frames[2])
        #expect(p0 != nil && p0!.0 > 200 && p0!.1 < 60 && p0!.2 < 60)   // 红
        #expect(p1 != nil && p1!.1 > 100 && p1!.0 < 60)                  // 绿
        #expect(p2 != nil && p2!.2 > 200 && p2!.0 < 60)                  // 蓝
    }

    @Test("帧尺寸不一致会被拒绝")
    func rejectsMismatchedFrames() {
        let a = makeFrame(side: 4, color: .red)
        let b = makeFrame(side: 5, color: .blue)
        #expect(throws: PoiV2Error.self) {
            _ = try PoiV2ImageCodec.makeVerticalSheet(frames: [a, b])
        }
    }

    // MARK: 状态读写

    @Test("写入状态后能读回帧、热点、延时与来源路径")
    func writesAndReadsState() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeProjectJSON(ThemeProject(name: "测试", schemaVersion: 2, states: ["Normal"]), to: dir)

        let item = CursorDisplayItem(
            id: "Normal",
            name: "正常选择",
            frames: [makeFrame(side: 4, color: .red), makeFrame(side: 4, color: .blue)],
            frameCount: 2,
            frameDurationMs: 75,
            fps: 1000.0 / 75.0,
            cursorSize: "4x4",
            hotspotX: 1,
            hotspotY: 2,
            isAnimated: true,
            image: nil,
            sourceURL: nil,
            frameDelaysMs: [100, 50]
        )
        let jsonURL = try PoiV2Store.writeState(item, folder: dir)
        #expect(FileManager.default.fileExists(atPath: jsonURL.path))
        #expect(PoiV2Store.isV2Project(folder: dir))
        #expect(FileManager.default.fileExists(atPath: PoiV2Paths.spriteSheet(in: dir, file: "Normal.png").path))

        let states = PoiV2Store.readStates(folder: dir)
        #expect(states.count == 1)
        let read = try #require(states.first)
        #expect(read.id == "Normal")
        #expect(read.frames.count == 2)
        #expect(read.hotspotX == 1)
        #expect(read.hotspotY == 2)
        #expect(read.frameDelaysMs == [100, 50])
        #expect(read.sourceURL?.resolvingSymlinksInPath() == jsonURL.resolvingSymlinksInPath())
    }

    @Test("替换失败和同前缀状态不会破坏已有素材")
    func failedReplacementKeepsSource() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeProjectJSON(ThemeProject(name: "测试", schemaVersion: 2), to: dir)
        let red = makeFrame(side: 4, color: .red)
        let blue = makeFrame(side: 8, color: .blue)
        try ThemeContentStore.setContent([red], forState: "A-2", in: dir)
        try ThemeContentStore.setContent([blue], forState: "A", in: dir)
        let before = PoiV2Store.sourceHash(folder: dir)
        #expect(throws: PoiV2Error.frameSizeMismatch) {
            _ = try ThemeContentStore.setContent([red, blue], forState: "A", in: dir)
        }
        #expect(PoiV2Store.sourceHash(folder: dir) == before)
        #expect(try PoiV2Store.readState(folder: dir, state: "A").frames.count == 1)
        #expect(try PoiV2Store.readState(folder: dir, state: "A-2").frames.count == 1)
    }

    @Test("元数据提交失败时恢复已替换的图片")
    func rollbackWhenMetadataCannotCommit() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeProjectJSON(ThemeProject(name: "测试", schemaVersion: 2), to: dir)
        let url = try ThemeContentStore.setContent([makeFrame(side: 4, color: .red)], forState: "Normal", in: dir)
        let png = PoiV2Paths.spriteSheet(in: dir, file: "Normal.png")
        let before = try Data(contentsOf: png)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        let replacement = makeFrame(side: 4, color: .blue)
        #expect(throws: PoiV2Error.self) {
            _ = try ThemeContentStore.setContent([replacement], forState: "Normal", in: dir)
        }
        #expect(try Data(contentsOf: png) == before)
    }

    @Test("仅修改热点时保留逐帧时间、扩展字段与原图")
    func parameterUpdatePreservesData() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeProjectJSON(ThemeProject(name: "忙碌", schemaVersion: 2), to: dir)
        let frame = makeFrame(side: 4, color: .green)
        let url = try ThemeContentStore.setContent([frame, frame], forState: "Busy", in: dir, frameDelaysMs: [50, 200])
        let png = PoiV2Paths.spriteSheet(in: dir, file: "Busy.png")
        let original = try Data(contentsOf: png)
        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["future"] = "keep"
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let item = CursorDisplayItem(id: "Busy", name: "忙碌", frames: [frame, frame], frameCount: 2,
                                     frameDurationMs: 125, fps: 8, cursorSize: "4x4", hotspotX: 2, hotspotY: 3,
                                     isAnimated: true, image: nil, sourceURL: url, frameDelaysMs: [50, 200])
        try PoiV2Store.updateParameters(item, folder: dir)
        let read = try PoiV2Store.readState(folder: dir, state: "Busy")
        #expect(read.hotspotX == 2 && read.hotspotY == 3)
        #expect(read.frameDelaysMs == [50, 200])
        #expect(try Data(contentsOf: png) == original)
        #expect(try String(contentsOf: url, encoding: .utf8).contains("keep"))
    }

    @Test("拒绝异常精灵图尺寸和非法行数")
    func invalidSheetSize() throws {
        let frame = makeFrame(side: 4, color: .red)
        let tiff = try #require(frame.tiffRepresentation)
        let png = try #require(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]))
        #expect(throws: PoiV2Error.frameSizeMismatch) {
            _ = try PoiV2ImageCodec.sliceFrames(pngData: png, layout: .vertical, rows: Int.max,
                                                columns: 1, frameWidth: 4, frameHeight: 4)
        }
    }

    @Test("删除状态会同时删掉元数据与精灵图")
    func removesState() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeProjectJSON(ThemeProject(name: "测试", schemaVersion: 2), to: dir)
        let item = CursorDisplayItem(
            id: "Text", name: "文本选择",
            frames: [makeFrame(side: 4, color: .green)],
            frameCount: 1, frameDurationMs: nil, fps: nil,
            cursorSize: "4x4", hotspotX: 0, hotspotY: 0,
            isAnimated: false, image: nil, sourceURL: nil)
        try PoiV2Store.writeState(item, folder: dir)
        #expect(!PoiV2Store.stateNames(folder: dir).isEmpty)

        try PoiV2Store.removeState("Text", folder: dir)
        #expect(PoiV2Store.stateNames(folder: dir).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: PoiV2Paths.spriteSheet(in: dir, file: "Text.png").path))
    }

    @Test("数据源哈希随内容变化")
    func hashChangesWithContent() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try writeProjectJSON(ThemeProject(name: "测试", schemaVersion: 2), to: dir)
        let base = CursorDisplayItem(id: "Normal", name: "正常选择",
                                     frames: [makeFrame(side: 4, color: .red)],
                                     frameCount: 1, frameDurationMs: nil, fps: nil,
                                     cursorSize: "4x4", hotspotX: 0, hotspotY: 0,
                                     isAnimated: false, image: nil, sourceURL: nil)
        try PoiV2Store.writeState(base, folder: dir)
        let first = PoiV2Store.sourceHash(folder: dir)
        #expect(!first.isEmpty)

        var changed = base
        changed.frameDelaysMs = [50]
        try PoiV2Store.writeState(changed, folder: dir)
        #expect(PoiV2Store.sourceHash(folder: dir) != first)
    }

    // MARK: 分片规划

    @Test("普通尺寸只用一张精灵图")
    func plansSingleSheet() {
        let ranges = PoiV2Store.plannedSheetRanges(frameCount: 24, frameWidth: 64, frameHeight: 64)
        #expect(ranges.count == 1)
        #expect(ranges.first == 0..<24)
    }

    @Test("超高精灵图会按帧分片且覆盖完整帧序")
    func plansSplitSheets() {
        let ranges = PoiV2Store.plannedSheetRanges(frameCount: 600, frameWidth: 32, frameHeight: 32)
        #expect(ranges.count > 1)
        #expect(ranges.first?.lowerBound == 0)
        #expect(ranges.last?.upperBound == 600)
        for index in 1..<ranges.count {
            #expect(ranges[index].lowerBound == ranges[index - 1].upperBound)
        }
        for range in ranges {
            #expect(range.count * 32 <= PoiV2Store.maxSheetSide)
        }
    }

    // MARK: 元数据兼容

    @Test("旧项目没有 v2 字段时按 v1 处理")
    func legacyProjectDefaults() throws {
        let json = #"{"name":"旧项目","version":"1.0","tags":["可爱"]}"#
        let data = try #require(json.data(using: .utf8))
        let project = try #require(ThemeProject.decode(from: data))
        #expect(project.schemaVersion == 1)
        #expect(project.states.isEmpty)
        #expect(project.derived == nil)
    }

    @Test("v2 字段能编码/解码往返")
    func v2FieldsRoundTrip() throws {
        let project = ThemeProject(name: "新项目",
                                   schemaVersion: 2,
                                   states: ["Normal", "Text"],
                                   derived: PoiV2Derived(sourceHash: "abc",
                                                         converterVersion: 1,
                                                         generatedAt: "2026-10-31T00:00:00Z",
                                                         windows: PoiV2DerivedTarget(sizes: [32, 48, 64], generatedAt: nil),
                                                         linux: PoiV2DerivedTarget(sizes: [24, 32, 48, 64, 96], generatedAt: nil)))
        let data = try #require(project.encoded())
        let decoded = try #require(ThemeProject.decode(from: data))
        #expect(decoded.schemaVersion == 2)
        #expect(decoded.states == ["Normal", "Text"])
        #expect(decoded.derived?.converterVersion == 1)
        #expect(decoded.derived?.windows?.sizes == [32, 48, 64])
    }
}
