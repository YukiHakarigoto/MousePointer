//
//  SquareCanvasNormalizer.swift
//  MousePointer
//
//  导入图片时把非正方形帧补透明边到正方形。
//
//  为什么不在读取时做：已有的旧主题保持原样，只处理新导入的图片。
//  为什么不缩放：鼠标指针是像素画，缩放会糊；补透明边能保持原始像素和热点相对位置。
//

import Foundation
import AppKit
import CoreGraphics

/// 补边结果。offsetX/Y 是原图内容相对正方形画布左上角的偏移，
/// 热点需要加上同样的偏移。
nonisolated struct SquareFrameSet {
    let frames: [NSImage]
    let side: Int
    let offsetX: Int
    let offsetY: Int
    let didPad: Bool
}

nonisolated enum SquareCanvasNormalizer {
    /// 把帧序列统一成同一尺寸的正方形画布。
    ///
    /// - 全部已经是同尺寸正方形：原样返回，不重绘；
    /// - 否则取所有帧的最大边作为边长，每帧**不缩放**，居中放到透明正方形里。
    static func normalize(frames: [NSImage]) -> SquareFrameSet? {
        guard !frames.isEmpty else { return nil }

        let sizes: [(width: Int, height: Int)] = frames.map { image in
            guard let cg = PoiV2ImageCodec.pixelImage(from: image) else {
                return (0, 0)
            }
            return (cg.width, cg.height)
        }
        guard sizes.allSatisfy({ $0.width > 0 && $0.height > 0 }) else { return nil }

        let first = sizes[0]
        let alreadySquare = sizes.allSatisfy {
            $0.width == first.width && $0.height == first.height && $0.width == $0.height
        }
        if alreadySquare {
            return SquareFrameSet(frames: frames,
                                  side: first.width,
                                  offsetX: 0,
                                  offsetY: 0,
                                  didPad: false)
        }

        let side = sizes.reduce(1) { max($0, max($1.width, $1.height)) }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

        var output: [NSImage] = []
        output.reserveCapacity(frames.count)

        for (index, image) in frames.enumerated() {
            guard let cg = PoiV2ImageCodec.pixelImage(from: image) else { return nil }
            let width = sizes[index].width
            let height = sizes[index].height
            let offsetX = (side - width) / 2
            let offsetY = (side - height) / 2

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
            context.interpolationQuality = .none
            context.draw(cg, in: CGRect(x: offsetX, y: offsetY, width: width, height: height))
            guard let normalizedCG = context.makeImage() else { return nil }
            output.append(NSImage(cgImage: normalizedCG,
                                  size: NSSize(width: side, height: side)))
        }

        return SquareFrameSet(frames: output,
                              side: side,
                              offsetX: (side - first.width) / 2,
                              offsetY: (side - first.height) / 2,
                              didPad: true)
    }
}
