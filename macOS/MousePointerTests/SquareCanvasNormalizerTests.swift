//
//  SquareCanvasNormalizerTests.swift
//  MousePointerTests
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("导入图片补全正方形")
struct SquareCanvasNormalizerTests {

    private func makeImage(width: Int, height: Int, color: NSColor = .systemRed) -> NSImage {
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
        color.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        NSGraphicsContext.restoreGraphicsState()
        return image
    }

    @Test("非正方形图片补成正方形并返回热点偏移")
    func padsNonSquareFrame() throws {
        let result = try #require(SquareCanvasNormalizer.normalize(frames: [makeImage(width: 40, height: 20)]))
        #expect(result.didPad)
        #expect(result.side == 40)
        #expect(result.offsetX == 0)
        #expect(result.offsetY == 10)

        let size = SpriteSheetSlicer.pixelSize(of: result.frames[0])
        #expect(size.width == 40)
        #expect(size.height == 40)
    }

    @Test("正方形帧原样返回，不重绘")
    func squareFramesStayUntouched() throws {
        let original = makeImage(width: 32, height: 32)
        let result = try #require(SquareCanvasNormalizer.normalize(frames: [original]))
        #expect(!result.didPad)
        #expect(result.side == 32)
        #expect(result.offsetX == 0)
        #expect(result.offsetY == 0)
        #expect(result.frames.count == 1)
    }

    @Test("不同尺寸的动画帧统一到同一个正方形边长")
    func normalizesAnimationToCommonSide() throws {
        let result = try #require(SquareCanvasNormalizer.normalize(frames: [
            makeImage(width: 20, height: 40),
            makeImage(width: 40, height: 20),
        ]))
        #expect(result.didPad)
        #expect(result.side == 40)
        #expect(result.frames.count == 2)
        for frame in result.frames {
            let size = SpriteSheetSlicer.pixelSize(of: frame)
            #expect(size.width == 40)
            #expect(size.height == 40)
        }
    }
}
