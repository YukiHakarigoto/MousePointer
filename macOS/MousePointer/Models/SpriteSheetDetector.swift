//
//  SpriteSheetDetector.swift
//  MousePointer
//
//  精灵图识别与二维切帧。
//
//  精灵图没有格式标记，只能根据「内容是否按固定间距重复」来猜。
//  检测结果只用于打开切图编辑器并预填参数，最终仍由用户确认。
//

import Foundation
import AppKit
import CoreGraphics

/// 帧在精灵图中的读取顺序
nonisolated enum SpriteSheetFrameOrder: String, CaseIterable, Identifiable, Sendable {
    case rowMajor
    case columnMajor

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rowMajor:    return L("按行（从左到右，从上到下）")
        case .columnMajor: return L("按列（从上到下，从左到右）")
        }
    }
}

/// 一张精灵图的切分布局。尺寸使用图片的**像素**坐标。
nonisolated struct SpriteSheetLayout: Equatable, Sendable {
    var columns: Int
    var rows: Int
    var cellWidth: CGFloat
    var cellHeight: CGFloat
    var originX: CGFloat
    var originY: CGFloat
    var order: SpriteSheetFrameOrder

    init(columns: Int,
         rows: Int,
         cellWidth: CGFloat,
         cellHeight: CGFloat,
         originX: CGFloat = 0,
         originY: CGFloat = 0,
         order: SpriteSheetFrameOrder = .rowMajor) {
        self.columns = max(1, columns)
        self.rows = max(1, rows)
        self.cellWidth = max(1, cellWidth)
        self.cellHeight = max(1, cellHeight)
        self.originX = max(0, originX)
        self.originY = max(0, originY)
        self.order = order
    }

    var frameCount: Int { columns * rows }
}

/// 检测到的一个候选布局。confidence 只用于决定是否自动弹编辑器，
/// 不会直接替用户切图。
nonisolated struct SpriteSheetCandidate: Sendable {
    var layout: SpriteSheetLayout
    var confidence: Double
}

// MARK: - 切图

nonisolated enum SpriteSheetSlicer {
    /// 按布局切出帧。尽量保留原始像素尺寸与透明边距，不做自动裁切。
    static func frames(from image: NSImage, layout: SpriteSheetLayout) -> [NSImage] {
        guard layout.columns > 0, layout.rows > 0,
              let cg = pixelImage(from: image) else { return [] }

        let cellW = max(1, Int(layout.cellWidth.rounded()))
        let cellH = max(1, Int(layout.cellHeight.rounded()))
        let originX = Int(layout.originX.rounded())
        let originY = Int(layout.originY.rounded())

        func slice(row: Int, column: Int) -> NSImage? {
            let x = originX + column * cellW
            let y = originY + row * cellH
            guard x >= 0, y >= 0,
                  x + cellW <= cg.width, y + cellH <= cg.height else { return nil }
            guard let cropped = cg.cropping(to: CGRect(x: x, y: y, width: cellW, height: cellH)) else {
                return nil
            }
            return NSImage(cgImage: cropped, size: NSSize(width: cellW, height: cellH))
        }

        var result: [NSImage] = []
        result.reserveCapacity(layout.frameCount)
        switch layout.order {
        case .rowMajor:
            for row in 0..<layout.rows {
                for column in 0..<layout.columns {
                    if let frame = slice(row: row, column: column) { result.append(frame) }
                }
            }
        case .columnMajor:
            for column in 0..<layout.columns {
                for row in 0..<layout.rows {
                    if let frame = slice(row: row, column: column) { result.append(frame) }
                }
            }
        }
        return result
    }

    static func pixelSize(of image: NSImage) -> CGSize {
        guard let cg = pixelImage(from: image) else { return image.size }
        return CGSize(width: cg.width, height: cg.height)
    }

    private static func pixelImage(from image: NSImage) -> CGImage? {
        if let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first,
           let cg = rep.cgImage {
            return cg
        }
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}

// MARK: - 检测

nonisolated enum SpriteSheetDetector {

    /// 检测精灵图候选。没有足够把握时返回 nil，按普通图片处理。
    static func detect(image: NSImage) -> SpriteSheetCandidate? {
        guard let cg = pixelImage(from: image) else { return nil }
        let pixelWidth = cg.width
        let pixelHeight = cg.height
        guard pixelWidth >= 16, pixelHeight >= 16 else { return nil }

        // 识别不需要原图全部像素；缩到 768 长边既省内存，又能保留周期特征。
        let sampleScale = min(1.0, 768.0 / Double(max(pixelWidth, pixelHeight)))
        let sampleW = max(1, Int((Double(pixelWidth) * sampleScale).rounded()))
        let sampleH = max(1, Int((Double(pixelHeight) * sampleScale).rounded()))
        guard let mask = makeMask(cg: cg, width: sampleW, height: sampleH) else { return nil }
        guard mask.mean > 0.01 else { return nil }

        var best: (score: Double, period: Double, cols: Int, rows: Int, layout: SpriteSheetLayout)?

        let maxRows = min(12, sampleH / 8)
        let maxCols = min(24, sampleW / 8)
        guard maxRows >= 1, maxCols >= 1 else { return nil }

        for rows in 1...maxRows {
            guard sampleH % rows == 0 else { continue }
            let cellH = sampleH / rows
            guard cellH >= 8, Double(cellH) / Double(sampleW) > 0.02 else { continue }

            for cols in 1...maxCols {
                guard sampleW % cols == 0 else { continue }
                let cellW = sampleW / cols
                guard cellW >= 8 else { continue }
                let frameCount = cols * rows
                guard frameCount >= 2, frameCount <= 64 else { continue }
                let cellAspect = Double(cellW) / Double(cellH)
                guard cellAspect >= 0.18, cellAspect <= 5.5 else { continue }

                let periodX = cols > 1 ? correlation(mask.columnProfile, lag: cellW) : 1
                let periodY = rows > 1 ? correlation(mask.rowProfile, lag: cellH) : 1
                if cols > 1, periodX < 0.35 { continue }
                if rows > 1, periodY < 0.35 { continue }
                let period = (periodX + periodY) / 2

                guard let metrics = cellMetrics(mask: mask,
                                                columns: cols,
                                                rows: rows,
                                                cellW: cellW,
                                                cellH: cellH) else { continue }

                let aspectScore = max(0, 1 - abs(log(cellAspect)) / log(5.5))
                // 帧数给较高权重：4×4 这类「把两帧合成一格」的候选周期分数也不低，
                // 只有偏向更多、更细的等比格子，才能选中真正的 8×4。
                let countScore = min(1.0, Double(frameCount) / 32)
                let boundaryScore = 1 - min(1, metrics.boundaryDensity * 2.2)
                let consistency = 1 - min(1, metrics.variation)
                let score = 0.48 * period
                    + 0.20 * consistency
                    + 0.12 * boundaryScore
                    + 0.05 * aspectScore
                    + 0.15 * countScore

                if score > (best?.score ?? 0) {
                    let layout = SpriteSheetLayout(
                        columns: cols,
                        rows: rows,
                        cellWidth: CGFloat(pixelWidth) / CGFloat(cols),
                        cellHeight: CGFloat(pixelHeight) / CGFloat(rows),
                        order: .rowMajor
                    )
                    best = (score, period, cols, rows, layout)
                }
            }
        }

        guard let best, best.score >= 0.62, best.period >= 0.42 else { return nil }
        return SpriteSheetCandidate(layout: best.layout, confidence: min(1, best.score))
    }

    // MARK: 内容蒙版

    private struct Mask {
        let width: Int
        let height: Int
        let values: [UInt8]
        let columnProfile: [Double]
        let rowProfile: [Double]
        let mean: Double
    }

    private static func makeMask(cg: CGImage, width: Int, height: Int) -> Mask? {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: &pixels,
                                      width: width,
                                      height: height,
                                      bitsPerComponent: 8,
                                      bytesPerRow: width * 4,
                                      space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return nil
        }
        context.interpolationQuality = .low
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        var transparentPixels = 0
        for index in stride(from: 3, to: pixels.count, by: 4) {
            if pixels[index] < 245 { transparentPixels += 1 }
        }
        let useAlpha = transparentPixels > (width * height) / 100

        // 不透明图（JPG/白底 PNG）用四角的中位色当背景色。
        var background: (Double, Double, Double) = (255, 255, 255)
        if !useAlpha {
            let corners = [
                (0, 0),
                (width - 1, 0),
                (0, height - 1),
                (width - 1, height - 1),
            ]
            var reds: [Double] = [], greens: [Double] = [], blues: [Double] = []
            for (x, y) in corners {
                let i = (y * width + x) * 4
                reds.append(Double(pixels[i]))
                greens.append(Double(pixels[i + 1]))
                blues.append(Double(pixels[i + 2]))
            }
            reds.sort(); greens.sort(); blues.sort()
            background = ((reds[1] + reds[2]) / 2,
                          (greens[1] + greens[2]) / 2,
                          (blues[1] + blues[2]) / 2)
        }

        var values = [UInt8](repeating: 0, count: width * height)
        var columnSums = [Double](repeating: 0, count: width)
        var rowSums = [Double](repeating: 0, count: height)
        var total = 0
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let isForeground: Bool
                if useAlpha {
                    isForeground = pixels[i + 3] > 16
                } else {
                    let dr = Double(pixels[i]) - background.0
                    let dg = Double(pixels[i + 1]) - background.1
                    let db = Double(pixels[i + 2]) - background.2
                    isForeground = dr * dr + dg * dg + db * db > 24 * 24
                }
                if isForeground {
                    values[y * width + x] = 1
                    columnSums[x] += 1
                    rowSums[y] += 1
                    total += 1
                }
            }
        }

        let columnProfile = columnSums.map { $0 / Double(height) }
        let rowProfile = rowSums.map { $0 / Double(width) }
        return Mask(width: width,
                    height: height,
                    values: values,
                    columnProfile: columnProfile,
                    rowProfile: rowProfile,
                    mean: Double(total) / Double(width * height))
    }

    private static func correlation(_ profile: [Double], lag: Int) -> Double {
        guard lag > 0, lag < profile.count else { return 0 }
        let count = profile.count - lag
        guard count > 2 else { return 0 }

        var meanA = 0.0, meanB = 0.0
        for i in 0..<count {
            meanA += profile[i]
            meanB += profile[i + lag]
        }
        meanA /= Double(count)
        meanB /= Double(count)

        var covariance = 0.0
        var varianceA = 0.0
        var varianceB = 0.0
        for i in 0..<count {
            let a = profile[i] - meanA
            let b = profile[i + lag] - meanB
            covariance += a * b
            varianceA += a * a
            varianceB += b * b
        }
        let denominator = sqrt(varianceA * varianceB)
        guard denominator > 0.000_001 else { return 0 }
        return covariance / denominator
    }

    private struct CellMetrics {
        /// 每一格内容的 occupancy / bounding box 相对变化，越低越像同一个角色的帧
        let variation: Double
        /// 内部网格线上有多少内容；越低越像有留白的精灵图
        let boundaryDensity: Double
    }

    private static func cellMetrics(mask: Mask,
                                    columns: Int,
                                    rows: Int,
                                    cellW: Int,
                                    cellH: Int) -> CellMetrics? {
        var occupancy: [Double] = []
        var widths: [Double] = []
        var heights: [Double] = []
        var centersX: [Double] = []
        var centersY: [Double] = []
        var emptyCells = 0

        for row in 0..<rows {
            for column in 0..<columns {
                let x0 = column * cellW
                let y0 = row * cellH
                let x1 = min(mask.width, x0 + cellW)
                let y1 = min(mask.height, y0 + cellH)
                guard x1 > x0, y1 > y0 else { return nil }

                var count = 0
                var minX = cellW, minY = cellH, maxX = -1, maxY = -1
                for y in y0..<y1 {
                    for x in x0..<x1 where mask.values[y * mask.width + x] != 0 {
                        count += 1
                        let localX = x - x0
                        let localY = y - y0
                        minX = min(minX, localX)
                        minY = min(minY, localY)
                        maxX = max(maxX, localX)
                        maxY = max(maxY, localY)
                    }
                }

                let area = Double((x1 - x0) * (y1 - y0))
                occupancy.append(Double(count) / area)
                if maxX < minX || maxY < minY {
                    emptyCells += 1
                    widths.append(0)
                    heights.append(0)
                    centersX.append(0.5)
                    centersY.append(0.5)
                    continue
                }
                let contentW = Double(maxX - minX + 1) / Double(cellW)
                let contentH = Double(maxY - minY + 1) / Double(cellH)
                widths.append(contentW)
                heights.append(contentH)
                centersX.append(Double(minX + maxX) / 2 / Double(cellW))
                centersY.append(Double(minY + maxY) / 2 / Double(cellH))
            }
        }

        guard emptyCells <= max(1, columns * rows / 3) else { return nil }
        guard occupancy.reduce(0, +) > 0.02 else { return nil }

        let variation = 0.42 * coefficientOfVariation(occupancy)
            + 0.20 * coefficientOfVariation(widths)
            + 0.20 * coefficientOfVariation(heights)
            + 0.09 * coefficientOfVariation(centersX)
            + 0.09 * coefficientOfVariation(centersY)

        var boundaryValues: [Double] = []
        if columns > 1 {
            for column in 1..<columns {
                let x = column * cellW
                guard x > 0, x < mask.width else { continue }
                let lo = max(0, x - 1)
                let hi = min(mask.width, x + 2)
                var count = 0
                for y in 0..<mask.height {
                    for xx in lo..<hi where mask.values[y * mask.width + xx] != 0 { count += 1 }
                }
                boundaryValues.append(Double(count) / Double(mask.height * (hi - lo)))
            }
        }
        if rows > 1 {
            for row in 1..<rows {
                let y = row * cellH
                guard y > 0, y < mask.height else { continue }
                let lo = max(0, y - 1)
                let hi = min(mask.height, y + 2)
                var count = 0
                for yy in lo..<hi {
                    for x in 0..<mask.width where mask.values[yy * mask.width + x] != 0 { count += 1 }
                }
                boundaryValues.append(Double(count) / Double(mask.width * (hi - lo)))
            }
        }
        let boundaryDensity = boundaryValues.isEmpty ? 0 : boundaryValues.reduce(0, +) / Double(boundaryValues.count)

        return CellMetrics(variation: variation, boundaryDensity: boundaryDensity)
    }

    private static func coefficientOfVariation(_ values: [Double]) -> Double {
        let nonZero = values.filter { $0 > 0.000_001 }
        guard !nonZero.isEmpty else { return 1 }
        let mean = nonZero.reduce(0, +) / Double(nonZero.count)
        guard mean > 0.000_001 else { return 1 }
        let variance = nonZero.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(nonZero.count)
        return sqrt(variance) / mean
    }

    private static func pixelImage(from image: NSImage) -> CGImage? {
        if let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first,
           let cg = rep.cgImage {
            return cg
        }
        var rect = CGRect(origin: .zero, size: image.size)
        return image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }
}
