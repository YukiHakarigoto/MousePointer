//
//  CursorDropImportTests.swift
//  MousePointerTests
//
//  拖放导入：.cur / .ani / 普通图片 统一读成帧序列。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("拖放导入")
struct CursorDropImportTests {

    /// 独立的临时目录，避免碰到用户真实数据
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointerDropTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("拖入变速 ANI 后预览按逐帧时长循环")
    func unevenAnimation() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Busy.ani")
        var ani = makeAniData(frameCount: 2)
        ani.append(Data("rate".utf8))
        ani.appendLEUInt32(8)
        ani.appendLEUInt32(3)
        ani.appendLEUInt32(12)
        var size = Data()
        size.appendLEUInt32(UInt32(ani.count - 8))
        ani.replaceSubrange(4..<8, with: size)
        try ani.write(to: url)
        let result = try CursorDropImporter.load(from: [url])
        #expect(result.frameDelaysMs == [50, 200])
        let timing = CursorPlaybackTiming(count: 2, fps: 8, delays: result.frameDelaysMs)
        #expect(timing.index(seconds: 0.049) == 0)
        #expect(timing.index(seconds: 0.05) == 1)
        #expect(timing.index(seconds: 0.249) == 1)
        #expect(timing.index(seconds: 0.25) == 0)
    }

    @Test("拖入 .cur：一帧，并带上文件热点")
    func importsCurFile() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Normal.cur")
        try makeCurData(hotspotX: 5, hotspotY: 7).write(to: url)

        let result = try CursorDropImporter.load(from: [url])

        #expect(result.frames.count == 1)
        #expect(result.hotspotX == 5)
        #expect(result.hotspotY == 7)
        #expect(result.fps == nil)
    }

    @Test("拖入 .ani：拆成多帧，并带上文件热点与帧率")
    func importsAniFile() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Busy.ani")
        // jifRate 6 → 100ms/帧 → 10fps
        try makeAniData(frameCount: 3, jifRate: 6).write(to: url)

        let result = try CursorDropImporter.load(from: [url])

        #expect(result.frames.count == 3)
        #expect(result.hotspotX == 5)
        #expect(result.hotspotY == 7)
        if let fps = result.fps {
            #expect(abs(fps - 10.0) < 0.01)
        } else {
            Issue.record("ANI 应带出帧率")
        }
    }

    @Test("拖入普通图片：一帧，不带热点与帧率")
    func importsPlainImage() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("frame.png")

        let image = NSImage(size: NSSize(width: 32, height: 32))
        image.lockFocus()
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 32, height: 32).fill()
        image.unlockFocus()
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            Issue.record("无法生成测试 PNG")
            return
        }
        try png.write(to: url)

        let result = try CursorDropImporter.load(from: [url])

        #expect(result.frames.count == 1)
        #expect(result.hotspotX == nil)
        #expect(result.fps == nil)
    }

    @Test("损坏的 .cur 会抛错，不会静默吞掉")
    func rejectsBrokenCursorFile() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Broken.cur")
        try Data(repeating: 0, count: 10).write(to: url)

        #expect(throws: (any Error).self) {
            _ = try CursorDropImporter.load(from: [url])
        }
    }

    @Test("扩展名识别大小写不敏感")
    func recognizesExtensionCaseInsensitively() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let cur = dir.appendingPathComponent("Normal.CUR")
        let ani = dir.appendingPathComponent("Busy.Ani")
        try makeCurData().write(to: cur)
        try makeAniData(frameCount: 2).write(to: ani)

        #expect(CursorDropImporter.isCursorFileURL(cur))
        #expect(CursorDropImporter.isCursorFileURL(ani))
        #expect(!CursorDropImporter.isCursorFileURL(dir.appendingPathComponent("a.png")))
    }

    @Test("普通图片入口不再静默拆精灵图")
    func doesNotSilentlySplitSheet() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("sheet.png")

        // 竖直 8 帧条状图：旧版本会被 CursorDropImporter 直接拆成 8 帧
        let width = 32, height = 256
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                   pixelsWide: width,
                                   pixelsHigh: height,
                                   bitsPerSample: 8,
                                   samplesPerPixel: 4,
                                   hasAlpha: true,
                                   isPlanar: false,
                                   colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0,
                                   bitsPerPixel: 0)!
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemPink.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        guard let tiff = image.tiffRepresentation,
              let encoded = NSBitmapImageRep(data: tiff),
              let png = encoded.representation(using: .png, properties: [:]) else {
            Issue.record("无法生成测试 PNG")
            return
        }
        try png.write(to: url)

        let result = try CursorDropImporter.load(from: [url])
        #expect(result.frames.count == 1, "精灵图应由编辑器弹窗确认，不再静默拆分")
    }

    @Test("非正方形普通图片导入后会补成正方形")
    func padsNonSquareImage() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("wide.png")

        let width = 40, height = 20
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                   pixelsWide: width,
                                   pixelsHigh: height,
                                   bitsPerSample: 8,
                                   samplesPerPixel: 4,
                                   hasAlpha: true,
                                   isPlanar: false,
                                   colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0,
                                   bitsPerPixel: 0)!
        let image = NSImage(size: NSSize(width: width, height: height))
        image.addRepresentation(rep)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemGreen.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        guard let tiff = image.tiffRepresentation,
              let encoded = NSBitmapImageRep(data: tiff),
              let png = encoded.representation(using: .png, properties: [:]) else {
            Issue.record("无法生成测试 PNG")
            return
        }
        try png.write(to: url)

        let result = try CursorDropImporter.load(from: [url])
        #expect(result.frames.count == 1)
        let size = SpriteSheetSlicer.pixelSize(of: result.frames[0])
        #expect(size.width == 40)
        #expect(size.height == 40)
        #expect(result.notice == LF("已补全透明像素至正方形（%lld×%lld）", Int64(40), Int64(40)))
    }
}
