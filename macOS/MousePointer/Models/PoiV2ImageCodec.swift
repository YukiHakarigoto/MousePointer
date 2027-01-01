//
//  PoiV2ImageCodec.swift
//  MousePointer
//
//  v2 master 的精灵图编解码：
//  - 帧序列 → 垂直/横向精灵图（无损 PNG）
//  - 精灵图 → 帧序列
//
//  全程按像素尺寸处理，不经过 NSImage 的逻辑尺寸，避免 Retina 下缩放错位。
//

import Foundation
import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

nonisolated enum PoiV2ImageCodec {

    // MARK: - 合成精灵图

    nonisolated struct VerticalSheet {
        let image: NSImage
        let frameWidth: Int
        let frameHeight: Int
        let frameCount: Int
    }

    /// 把帧序列拼成垂直精灵图（frame 0 在最上方）
    static func makeVerticalSheet(frames: [NSImage]) throws -> VerticalSheet {
        guard let first = frames.first else { throw PoiV2Error.emptyFrames }
        guard let firstCG = pixelImage(from: first) else { throw PoiV2Error.imageDecodingFailed }
        let width = firstCG.width
        let height = firstCG.height
        guard width > 0, height > 0 else { throw PoiV2Error.emptyFrames }

        var cgFrames: [CGImage] = []
        cgFrames.reserveCapacity(frames.count)
        for image in frames {
            guard let cg = pixelImage(from: image), cg.width == width, cg.height == height else {
                throw PoiV2Error.frameSizeMismatch
            }
            cgFrames.append(cg)
        }

        let sheetHeight = height * cgFrames.count
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil,
                                      width: width,
                                      height: sheetHeight,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw PoiV2Error.imageEncodingFailed
        }
        context.clear(CGRect(x: 0, y: 0, width: width, height: sheetHeight))
        context.interpolationQuality = .none
        // CGContext 原点在左下；内存第一行是图像顶部。
        // 第 i 帧放在顶部往下第 i 格 → 绘图坐标 y = sheetHeight - (i+1)*height
        for (index, cg) in cgFrames.enumerated() {
            let y = sheetHeight - (index + 1) * height
            context.draw(cg, in: CGRect(x: 0, y: y, width: width, height: height))
        }
        guard let sheetCG = context.makeImage() else { throw PoiV2Error.imageEncodingFailed }
        return VerticalSheet(image: NSImage(cgImage: sheetCG,
                                           size: NSSize(width: width, height: sheetHeight)),
                             frameWidth: width,
                             frameHeight: height,
                             frameCount: cgFrames.count)
    }

    // MARK: - 切分精灵图

    /// 从 PNG 数据恢复帧序列
    static func sliceFrames(pngData: Data,
                            layout: PoiV2Layout,
                            rows: Int,
                            columns: Int,
                            frameWidth: Int,
                            frameHeight: Int) throws -> [NSImage] {
        guard let source = CGImageSourceCreateWithData(pngData as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw PoiV2Error.imageDecodingFailed
        }
        let totalWidth = cg.width
        let totalHeight = cg.height

        guard frameWidth > 0, frameHeight > 0, frameWidth <= totalWidth, frameHeight <= totalHeight,
              rows > 0, columns > 0, rows <= totalHeight / frameHeight, columns <= totalWidth / frameWidth
        else { throw PoiV2Error.frameSizeMismatch }
        switch layout {
        case .vertical:
            let safeRows = max(rows, 1)
            let count = safeRows
            var frames: [NSImage] = []
            frames.reserveCapacity(count)
            for index in 0..<count {
                let top = index * frameHeight
                guard top + frameHeight <= totalHeight else { break }
                let rect = CGRect(x: 0, y: top, width: frameWidth, height: frameHeight)
                guard let frameCG = cg.cropping(to: rect) else { continue }
                frames.append(NSImage(cgImage: frameCG,
                                      size: NSSize(width: frameWidth, height: frameHeight)))
            }
            guard !frames.isEmpty else { throw PoiV2Error.imageDecodingFailed }
            return frames
        case .horizontal:
            let safeColumns = max(columns, 1)
            var frames: [NSImage] = []
            for index in 0..<safeColumns {
                let left = index * frameWidth
                guard left + frameWidth <= totalWidth else { break }
                let rect = CGRect(x: left, y: 0, width: frameWidth, height: frameHeight)
                guard let frameCG = cg.cropping(to: rect) else { continue }
                frames.append(NSImage(cgImage: frameCG,
                                      size: NSSize(width: frameWidth, height: frameHeight)))
            }
            guard !frames.isEmpty else { throw PoiV2Error.imageDecodingFailed }
            return frames
        }
    }

    // MARK: - PNG 读写

    static func writePNG(_ image: NSImage, to url: URL) throws {
        guard let cg = pixelImage(from: image) else { throw PoiV2Error.imageEncodingFailed }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw PoiV2Error.imageEncodingFailed
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - 缩放（派生物生成用）

    /// 缩放到指定像素边长。
    /// - Parameter smooth: true = 面积平均（下采样，避免锯齿）；false = 最近邻（上采样，像素画）
    static func scaledImage(_ image: NSImage, side: Int, smooth: Bool) -> NSImage? {
        guard side > 0, let cg = pixelImage(from: image) else { return nil }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil,
                                      width: side,
                                      height: side,
                                      bitsPerComponent: 8,
                                      bytesPerRow: side * 4,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.clear(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = smooth ? .high : .none
        context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let output = context.makeImage() else { return nil }
        return NSImage(cgImage: output, size: NSSize(width: side, height: side))
    }

    // MARK: - 辅助

    /// 取图像的真实像素表示（优先取原始位图，避免 NSImage 逻辑尺寸干扰）
    static func pixelImage(from image: NSImage) -> CGImage? {
        if let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first,
           let cg = rep.cgImage {
            return cg
        }
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// 读取图片的像素尺寸
    static func pixelSize(of image: NSImage) -> CGSize {
        guard let cg = pixelImage(from: image) else { return image.size }
        return CGSize(width: cg.width, height: cg.height)
    }
}
