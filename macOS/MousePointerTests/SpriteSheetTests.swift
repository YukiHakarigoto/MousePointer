//
//  SpriteSheetTests.swift
//  MousePointerTests
//
//  精灵图识别与拆帧。
//
//  用户选一张图时，它可能是"把等大的帧首尾相接排成一条"的精灵图
//  （参考项目里的 ANI 就是 8 帧 32×32 → 整图 32×256）。
//  识别错了会带来两个后果：该拆的没拆（用户得到一张大图）、
//  不该拆的拆了（把用户的整图切坏），所以两种方向都要守住。
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("精灵图识别与拆帧")
struct SpriteSheetTests {

    private func makeImage(width: Int, height: Int) -> NSImage {
        let image = NSImage(size: NSSize(width: width, height: height))
        image.lockFocus()
        NSColor.systemPurple.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        image.unlockFocus()
        return image
    }

    // MARK: - 判据

    @Test("纵向精灵图：高是宽的整数倍")
    func detectsVerticalSheet() {
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 32, height: 256) == 8)
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 32, height: 64) == 2)
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 48, height: 144) == 3)
    }

    @Test("横向精灵图：宽是高的整数倍")
    func detectsHorizontalSheet() {
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 256, height: 32) == 8)
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 120, height: 40) == 3)
    }

    @Test("正方形图不算精灵图（否则会把正常素材切坏）")
    func squareIsNotSheet() {
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 32, height: 32) == nil)
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 256, height: 256) == nil)
    }

    @Test("非整数倍比的图不算精灵图")
    func nonMultipleIsNotSheet() {
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 30, height: 32) == nil)
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 32, height: 48) == nil)
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 100, height: 150) == nil)
    }

    @Test("退化输入不应崩，也不应判成精灵图")
    func handlesDegenerateInput() {
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 0, height: 32) == nil)
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: 32, height: 0) == nil)
        #expect(CursorThemeBuilder.spriteSheetFrameCount(width: -8, height: 32) == nil)
    }

    // MARK: - 拆帧

    /// 取像素尺寸。注意不能用写死的数值断言：
    /// NSImage(size:) + lockFocus 生成的位图会跟随屏幕缩放（2x 屏就是两倍像素），
    /// 所以断言只能建立在"与源图的相对关系"上。
    private func pixels(_ image: NSImage) -> (w: Int, h: Int) {
        let rep = image.representations.first
        return (rep?.pixelsWide ?? Int(image.size.width),
                rep?.pixelsHigh ?? Int(image.size.height))
    }

    @Test("纵向拆帧：帧数正确，每帧像素 = 原宽 × 原高/帧数")
    func splitsVertical() {
        let sheet = makeImage(width: 32, height: 256)
        let (sw, sh) = pixels(sheet)
        let count = 8
        let frames = CursorThemeBuilder.splitSpriteSheet(sheet, into: count, vertical: true)

        #expect(frames.count == count)
        for frame in frames {
            let p = pixels(frame)
            #expect(p.w == sw, "帧宽应等于原宽：\(p.w) vs \(sw)")
            #expect(p.h == sh / count, "帧高应为原高的 1/\(count)：\(p.h) vs \(sh / count)")
        }
    }

    @Test("横向拆帧：帧数正确，每帧像素 = 原宽/帧数 × 原高")
    func splitsHorizontal() {
        let sheet = makeImage(width: 256, height: 32)
        let (sw, sh) = pixels(sheet)
        let count = 8
        let frames = CursorThemeBuilder.splitSpriteSheet(sheet, into: count, vertical: false)

        #expect(frames.count == count)
        for frame in frames {
            let p = pixels(frame)
            #expect(p.w == sw / count, "帧宽应为原宽的 1/\(count)：\(p.w) vs \(sw / count)")
            #expect(p.h == sh, "帧高应等于原高：\(p.h) vs \(sh)")
        }
    }

    @Test("每帧内容位置不同（确实切开了，而不是重复同一块）")
    func framesAreDistinct() throws {
        // 造一张纵向渐变图：每帧颜色不同，切开后各帧应互不相同
        let width = 16, height = 64, count = 4
        let sheet = NSImage(size: NSSize(width: width, height: height))
        sheet.lockFocus()
        for index in 0..<count {
            // AppKit 原点在左下：第 0 帧在最上方
            let y = CGFloat(height - (index + 1) * (height / count))
            NSColor(calibratedRed: CGFloat(index) / CGFloat(count), green: 0.2, blue: 0.8, alpha: 1).setFill()
            NSRect(x: 0, y: y, width: CGFloat(width), height: CGFloat(height / count)).fill()
        }
        sheet.unlockFocus()

        let frames = CursorThemeBuilder.splitSpriteSheet(sheet, into: count, vertical: true)
        #expect(frames.count == count)

        var averages: [Double] = []
        for frame in frames {
            let cg = try #require(makeStandaloneCGImage(from: frame))
            let bytes = try #require(getRGBABytes(from: cg))
            let red = stride(from: 0, to: bytes.count, by: 4).reduce(0) { $0 + Int(bytes[$1]) }
            averages.append(Double(red) / Double(bytes.count / 4))
        }
        // 各帧平均红色分量应递增，说明取到的是不同的帧
        for i in 1..<averages.count {
            #expect(averages[i] > averages[i - 1],
                    "第 \\(i) 帧应比前一帧更红，实际 \\(averages)")
        }
    }

    @Test("spriteSheetFrames 对非精灵图返回 nil（保持普通单图）")
    func returnsNilForNormalImage() {
        #expect(CursorThemeBuilder.spriteSheetFrames(from: makeImage(width: 32, height: 32)) == nil)
        #expect(CursorThemeBuilder.spriteSheetFrames(from: makeImage(width: 30, height: 32)) == nil)
    }

    @Test("spriteSheetFrames 对精灵图返回拆好的帧")
    func returnsFramesForSheet() throws {
        let frames = try #require(
            CursorThemeBuilder.spriteSheetFrames(from: makeImage(width: 32, height: 256)))
        #expect(frames.count == 8)
    }
}
