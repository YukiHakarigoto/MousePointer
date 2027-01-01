//
//  CursorData.swift
//  MousePointer
//

import Foundation
import AppKit

// MARK: - 展示用模型

struct CursorDisplayItem: Identifiable {
    let id: String       // 鼠标指针名称 (e.g. "Normal", "Text")
    let name: String
    let frames: [NSImage]
    let frameCount: Int
    let frameDurationMs: Double?
    let fps: Double?
    let cursorSize: String
    let hotspotX: Int
    let hotspotY: Int
    let isAnimated: Bool
    let image: NSImage?  // 完整精灵图 / 单帧图
    let sourceURL: URL?  // 源文件路径，用于保存回磁盘
    /// 逐帧延时（毫秒）。nil 表示沿用统一 fps；v2 数据源会保留这个数组。
    var frameDelaysMs: [Double]? = nil
}

struct ParsedCursor {
    let name: String
    let image: NSImage
    let frameCount: Int
    let cursorSize: String
    let hotspotX: Int
    let hotspotY: Int
    let fileType: String
    let frameDurationMs: Double?
    let fps: Double?

    var frameDelaysMs: [Double]? = nil

    nonisolated var isAnimated: Bool { fileType == "ANI" }
}

// MARK: - 精灵图拆分工具

nonisolated func splitFrames(from image: NSImage, frameCount: Int) -> [NSImage] {
    guard frameCount > 1 else { return [image] }

    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        return [image]
    }

    let pixelScale = image.representations.first?.pixelsWide ?? Int(cgImage.width)
    let imageScale = CGFloat(pixelScale) / image.size.width
    let pixelHeight = CGFloat(cgImage.height)
    let pixelWidth = CGFloat(cgImage.width)
    let frameHeightPx = pixelHeight / CGFloat(frameCount)
    let frameWidthPt = pixelWidth / imageScale
    let frameHeightPt = frameHeightPx / imageScale

    var frames: [NSImage] = []
    for i in 0..<frameCount {
        // createSpritesheet 从顶部向下依次绘制 frame 0,1,2…，
        // CGImage 裁剪坐标 y=0 对应显示时的顶部，因此升序切即可保持原始顺序
        let y = CGFloat(i) * frameHeightPx
        let rect = CGRect(x: 0, y: y, width: pixelWidth, height: frameHeightPx)
        if let cropped = cgImage.cropping(to: rect) {
            frames.append(NSImage(cgImage: cropped, size: NSSize(width: frameWidthPt, height: frameHeightPt)))
        }
    }
    return frames.isEmpty ? [image] : frames
}
