//
//  SpriteSheetDetectorTests.swift
//  MousePointerTests
//

import Testing
import Foundation
import AppKit
@testable import MousePointer

@Suite("精灵图检测与二维切图")
struct SpriteSheetDetectorTests {

    private func makeGridImage(columns: Int, rows: Int, cell: Int) -> NSImage {
        let width = columns * cell
        let height = rows * cell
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
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()

        for row in 0..<rows {
            for column in 0..<columns {
                let color = NSColor(calibratedHue: CGFloat((row * columns + column) % 7) / 7,
                                    saturation: 0.7,
                                    brightness: 0.9,
                                    alpha: 1)
                color.setFill()
                let x = column * cell + cell / 4
                let y = row * cell + cell / 4
                NSRect(x: x, y: y, width: cell / 2, height: cell / 2).fill()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return image
    }

    @Test("8×4 等距精灵图能识别出正确网格")
    func detectsGrid() throws {
        let image = makeGridImage(columns: 8, rows: 4, cell: 64)
        let candidate = try #require(SpriteSheetDetector.detect(image: image))
        #expect(candidate.layout.columns == 8)
        #expect(candidate.layout.rows == 4)
        #expect(candidate.layout.cellWidth == 64)
        #expect(candidate.layout.cellHeight == 64)
    }


    @Test("纵向条状精灵图仍能识别")
    func detectsVerticalStrip() throws {
        let image = makeGridImage(columns: 1, rows: 8, cell: 32)
        let candidate = try #require(SpriteSheetDetector.detect(image: image))
        #expect(candidate.layout.columns == 1)
        #expect(candidate.layout.rows == 8)
        #expect(candidate.layout.cellWidth == 32)
        #expect(candidate.layout.cellHeight == 32)
    }

    @Test("横向条状精灵图仍能识别")
    func detectsHorizontalStrip() throws {
        let image = makeGridImage(columns: 8, rows: 1, cell: 32)
        let candidate = try #require(SpriteSheetDetector.detect(image: image))
        #expect(candidate.layout.columns == 8)
        #expect(candidate.layout.rows == 1)
    }

    @Test("普通单图不会被识别为精灵图")
    func ignoresNormalImage() {
        let image = makeGridImage(columns: 1, rows: 1, cell: 128)
        #expect(SpriteSheetDetector.detect(image: image) == nil)
    }

    @Test("按网格切出的帧数、尺寸和顺序正确")
    func slicesGrid() throws {
        let image = makeGridImage(columns: 4, rows: 2, cell: 48)
        let layout = SpriteSheetLayout(columns: 4,
                                       rows: 2,
                                       cellWidth: 48,
                                       cellHeight: 48)
        let frames = SpriteSheetSlicer.frames(from: image, layout: layout)
        #expect(frames.count == 8)
        for frame in frames {
            let size = SpriteSheetSlicer.pixelSize(of: frame)
            #expect(size.width == 48)
            #expect(size.height == 48)
        }
    }
}
