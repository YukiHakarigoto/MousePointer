//
//  RegistrationCursorTests.swift
//  MousePointerTests
//
//  应用鼠标指针前的数据准备：v2 状态 → CGS 注册用的 ParsedCursor。
//  不真正注册系统鼠标指针，只验证纯逻辑（帧数上限抽帧、精灵图尺寸、热点）。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("鼠标指针注册数据准备")
struct RegistrationCursorTests {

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

    private func makeItem(frames: Int, hotspotX: Int = 4, hotspotY: Int = 6) -> CursorDisplayItem {
        let images = (0..<frames).map { index in
            makeFrame(side: 32, color: index % 2 == 0 ? .systemRed : .systemBlue)
        }
        return CursorDisplayItem(
            id: "Normal",
            name: "正常选择",
            frames: images,
            frameCount: images.count,
            frameDurationMs: 100,
            fps: 10,
            cursorSize: "32x32",
            hotspotX: hotspotX,
            hotspotY: hotspotY,
            isAnimated: images.count > 1,
            image: nil,
            sourceURL: nil
        )
    }

    @Test("普通帧数原样注册，尺寸与热点正确")
    func preparesNormalCursor() throws {
        let item = makeItem(frames: 3)
        let parsed = try SystemCursorInstaller.registrationCursor(from: item)

        #expect(parsed.frameCount == 3)
        #expect(parsed.cursorSize == "32x32")
        #expect(parsed.hotspotX == 4)
        #expect(parsed.hotspotY == 6)
        #expect(parsed.isAnimated)

        // CGS 需要整张纵向精灵图
        let size = PoiV2ImageCodec.pixelSize(of: parsed.image)
        #expect(Int(size.width) == 32)
        #expect(Int(size.height) == 32 * 3)
    }

    @Test("超过 24 帧时等距抽到 24 帧")
    func samplesOversizedAnimation() throws {
        let item = makeItem(frames: 30)
        let parsed = try SystemCursorInstaller.registrationCursor(from: item)
        #expect(parsed.frameCount == SystemCursorInstaller.maxRegistrationFrames)
        #expect(parsed.frameDurationMs == 125)
        #expect(parsed.fps == 8)
        let size = PoiV2ImageCodec.pixelSize(of: parsed.image)
        #expect(Int(size.height) == 32 * SystemCursorInstaller.maxRegistrationFrames)
    }

    @Test("等距抽帧保留首尾")
    func samplingKeepsEndpoints() {
        let frames = (0..<10).map { makeFrame(side: 8, color: $0 % 2 == 0 ? .red : .blue) }
        let single = SystemCursorInstaller.sampledFrames(frames, limit: 1)
        #expect(single.count == 1 && single.first === frames.first)
        let sampled = SystemCursorInstaller.sampledFrames(frames, limit: 4)
        #expect(sampled.count == 4)
        #expect(PoiV2ImageCodec.pixelSize(of: sampled.first!).width == 8)
        #expect(PoiV2ImageCodec.pixelSize(of: sampled.last!).width == 8)
    }

    @Test("备选状态不覆盖主状态")
    func prefersPrimary() {
        let main = makeItem(frames: 1)
        let alt = CursorDisplayItem(id: "Normal 2", name: "备选", frames: main.frames, frameCount: 1,
                                    frameDurationMs: nil, fps: nil, cursorSize: "32x32", hotspotX: 0,
                                    hotspotY: 0, isAnimated: false, image: nil, sourceURL: nil)
        let selected = SystemCursorInstaller.primaryStates([alt, main])
        #expect(selected.map(\.id) == ["Normal"])
    }

    @Test("单帧状态仍是静态鼠标指针")
    func singleFrameIsStatic() throws {
        let parsed = try SystemCursorInstaller.registrationCursor(from: makeItem(frames: 1))
        #expect(parsed.frameCount == 1)
        #expect(!parsed.isAnimated)
    }
}
