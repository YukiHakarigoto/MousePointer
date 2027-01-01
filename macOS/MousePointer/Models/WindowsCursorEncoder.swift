//
//  WindowsCursorEncoder.swift
//  MousePointer
//
//  Windows 多尺寸 CUR / ANI 编码器。
//
//  与 CursorParser.swift 里的 imageToCur / imagesToAni 对应，但一次写入多个尺寸档：
//  CUR 的每个 ICONDIRENTRY 是一档尺寸，ANI 的每个 icon chunk 是一份完整的多尺寸 CUR。
//  产物必须能被 parseCurData / parseAniData 原样读回，因此这里严格按解析器的读取方式构造：
//  - CUR：ICONDIR(6B) + N×ICONDIRENTRY(16B) + N×(BITMAPINFOHEADER + 32bpp BGRA + AND 掩码)
//  - ANI：RIFF(ACON) + anih(36B) + 可选 rate + LIST(fram) [icon × 帧数]
//  所有字节读写都用 CursorBinary.swift 的小端扩展，输出无时间戳，同样的输入两次编码字节一致。
//

import Foundation
import AppKit
import CoreGraphics

// MARK: - 编码错误

nonisolated enum WindowsCursorEncoderError: LocalizedError, Equatable {
    /// 没有任何可编码的帧
    case emptyFrames
    /// 同一状态各帧的像素尺寸不一致（Windows 鼠标指针要求每帧同尺寸）
    case frameSizeMismatch
    /// 没有可用的尺寸档
    case noUsableSize
    /// 无法取得某一帧的像素数据
    case imageEncodingFailed

    var errorDescription: String? {
        switch self {
        case .emptyFrames: return L("没有可编码的鼠标指针帧。")
        case .frameSizeMismatch: return L("同一个鼠标指针状态里的帧尺寸不一致。")
        case .noUsableSize: return L("没有可用的鼠标指针尺寸档。")
        case .imageEncodingFailed: return L("无法编码鼠标指针图像。")
        }
    }
}

// MARK: - 编码器

nonisolated enum WindowsCursorEncoder {

    // MARK: 格式常量

    /// CUR 目录项的宽高字段各占 1 字节，0 表示 256，因此单边最大只能到 256。
    static let maxIconSide = 256

    /// ANI 的时间单位是 jiffy（1/60 秒）。60fps 恰好是 1 jiffy，也是格式的下限。
    static let jiffiesPerSecond = 60.0

    /// 帧延时的兜底值：既没有显式逐帧延时也没有 fps 时按 100ms（10fps）处理。
    static let fallbackDelayMs = 100.0

    /// 1 jiffy 对应的毫秒数（1000/60 ≈ 16.667ms）。
    private static let millisecondsPerJiffy = 1000.0 / jiffiesPerSecond

    // MARK: 尺寸

    /// 取一张图的真实像素尺寸。
    ///
    /// 鼠标指针画布按正方形处理：非方形画布取较长边作为"画布边长"，
    /// 输出档位也统一为正方形（`PoiV2ImageCodec.scaledImage` 的输出就是正方形）。
    static func pixelSize(of image: NSImage) throws -> (width: Int, height: Int) {
        guard let cgImage = PoiV2ImageCodec.pixelImage(from: image) else {
            throw WindowsCursorEncoderError.imageEncodingFailed
        }
        guard cgImage.width > 0, cgImage.height > 0 else {
            throw WindowsCursorEncoderError.imageEncodingFailed
        }
        return (cgImage.width, cgImage.height)
    }

    /// 校验帧序列的像素尺寸并返回统一的画布尺寸。
    static func canvasPixelSize(of frames: [NSImage]) throws -> (width: Int, height: Int) {
        guard let first = frames.first else { throw WindowsCursorEncoderError.emptyFrames }
        let size = try pixelSize(of: first)
        for frame in frames.dropFirst() {
            let other = try pixelSize(of: frame)
            guard other.width == size.width, other.height == size.height else {
                throw WindowsCursorEncoderError.frameSizeMismatch
            }
        }
        return size
    }

    /// 把"画布边长 + 候选档位"换算成真正要写入的尺寸档。
    ///
    /// 规则（对应《设计-poi-v2格式》§6.3）：
    /// 1. 只保留 `1...256` 内、去重后的档位（CUR 的宽高字段放不下更大的值）；
    /// 2. 只生成不超过画布边长的档位（超过画布等于凭空放大，没有意义）；
    /// 3. 画布比所有档位都小时，退化为"画布原尺寸一档"，保证文件里至少有一档可用。
    static func resolvedSides(canvasSide: Int, sizes: [Int]) -> [Int] {
        var ordered: [Int] = []
        ordered.reserveCapacity(sizes.count)
        for size in sizes where size > 0 && size <= maxIconSide {
            if !ordered.contains(size) { ordered.append(size) }
        }

        guard canvasSide > 0 else { return ordered }
        let fitting = ordered.filter { $0 <= canvasSide }
        if !fitting.isEmpty { return fitting }
        return [min(canvasSide, maxIconSide)]
    }

    /// 按档位缩放一帧。
    ///
    /// - 尺寸等于原图像素边长时直接用原帧，避免多一次无意义的重新采样；
    /// - 下采样（档位比画布小）用平滑插值，上采样保持最近邻（像素画不糊）。
    private static func scaledFrame(_ frame: NSImage,
                                    side: Int,
                                    canvasSide: Int,
                                    canvasIsSquare: Bool) throws -> NSImage {
        if canvasIsSquare && side == canvasSide { return frame }
        guard let scaled = PoiV2ImageCodec.scaledImage(frame,
                                                       side: side,
                                                       smooth: side < canvasSide) else {
            throw WindowsCursorEncoderError.imageEncodingFailed
        }
        return scaled
    }

    // MARK: 热点

    /// 把画布坐标里的热点换算到某一档尺寸，并夹取到 `0...(side-1)`。
    ///
    /// 缩放用四舍五入（和 Windows 自己的热点换算一致），夹取是必须的：
    /// 例如 63 在 64 画布上换到 32 档会得到 31.5 → 32，必须压回 31，否则热点落在图像外。
    static func scaledHotspot(_ value: Int, canvasSide: Int, side: Int) -> Int {
        guard side > 0 else { return 0 }
        guard canvasSide > 0, side != canvasSide else {
            return clampHotspot(value, side: side)
        }
        let scaled = (Double(value) * Double(side) / Double(canvasSide)).rounded()
        return clampHotspot(Int(scaled), side: side)
    }

    private static func clampHotspot(_ value: Int, side: Int) -> Int {
        guard side > 0 else { return 0 }
        return min(max(value, 0), side - 1)
    }

    // MARK: 帧延时

    /// 毫秒 → jiffy。最小 1 jiffy（≈16.67ms，60fps），这是 ANI 格式的下限。
    static func jiffy(forMilliseconds milliseconds: Double) -> Int {
        guard milliseconds.isFinite, milliseconds > 0 else { return 1 }
        // 上限保护：异常大的延时（损坏数据）不能让 Int 转换 trap。
        let raw = min((milliseconds / millisecondsPerJiffy).rounded(), 60_000)
        return max(1, Int(raw))
    }

    /// 逐帧延时数组 → jiffy 数组。
    static func jiffies(forDelaysMs delays: [Double]) -> [Int] {
        delays.map { jiffy(forMilliseconds: $0) }
    }

    // MARK: CUR

    /// 编码单个静态鼠标指针的 CUR 文件（一个文件内含多档尺寸）。
    ///
    /// - Parameters:
    ///   - image: 源帧（任意像素尺寸，正方形画布）
    ///   - hotspotX/hotspotY: 源画布坐标里的热点
    ///   - sizes: 候选尺寸档；实际写入档位由 `resolvedSides` 决定
    static func curFile(image: NSImage,
                        hotspotX: Int,
                        hotspotY: Int,
                        sizes: [Int]) throws -> Data {
        let canvas = try canvasPixelSize(of: [image])
        let canvasSide = max(canvas.width, canvas.height)
        let sides = resolvedSides(canvasSide: canvasSide, sizes: sizes)
        guard !sides.isEmpty else { throw WindowsCursorEncoderError.noUsableSize }

        let canvasIsSquare = canvas.width == canvas.height
        var payloads: [IconPayload] = []
        payloads.reserveCapacity(sides.count)
        for side in sides {
            let scaled = try scaledFrame(image,
                                         side: side,
                                         canvasSide: canvasSide,
                                         canvasIsSquare: canvasIsSquare)
            let iconHotspotX = scaledHotspot(hotspotX, canvasSide: canvasSide, side: side)
            let iconHotspotY = scaledHotspot(hotspotY, canvasSide: canvasSide, side: side)
            payloads.append(try makeIconPayload(image: scaled,
                                                hotspotX: iconHotspotX,
                                                hotspotY: iconHotspotY))
        }
        return assembleCur(payloads: payloads)
    }

    // MARK: ANI

    /// 编码一个动态鼠标指针的 ANI 文件。
    ///
    /// 每个 icon chunk 的内容是**完整的多尺寸 CUR 文件字节**（含 ICONDIR），
    /// 与 `parseAniData` 的读取方式一致：它会对每个 icon 段调用 `readCurImageEntry`。
    ///
    /// - Parameters:
    ///   - frames: 帧序列（各帧像素尺寸必须一致）
    ///   - hotspotX/hotspotY: 源画布坐标里的热点
    ///   - sizes: 候选尺寸档
    ///   - delaysMs: 逐帧延时；数量与帧数不符时整体回退到 `fallbackDelayMs`
    static func aniFile(frames: [NSImage],
                        hotspotX: Int,
                        hotspotY: Int,
                        sizes: [Int],
                        delaysMs: [Double]) throws -> Data {
        let canvas = try canvasPixelSize(of: frames)
        let canvasSide = max(canvas.width, canvas.height)
        let sides = resolvedSides(canvasSide: canvasSide, sizes: sizes)
        guard !sides.isEmpty else { throw WindowsCursorEncoderError.noUsableSize }

        let canvasIsSquare = canvas.width == canvas.height
        let effectiveDelays = delaysMs.count == frames.count
            ? delaysMs
            : Array(repeating: fallbackDelayMs, count: frames.count)
        let jiffies = jiffies(forDelaysMs: effectiveDelays)

        // 每个尺寸档在每帧里的 icon 数据只算一次，避免重复重采样。
        // 外层按帧、内层按档：方便组装 icon chunk。
        var frameCursors: [Data] = []
        frameCursors.reserveCapacity(frames.count)
        for frame in frames {
            var payloads: [IconPayload] = []
            payloads.reserveCapacity(sides.count)
            for side in sides {
                let scaled = try scaledFrame(frame,
                                             side: side,
                                             canvasSide: canvasSide,
                                             canvasIsSquare: canvasIsSquare)
                let iconHotspotX = scaledHotspot(hotspotX, canvasSide: canvasSide, side: side)
                let iconHotspotY = scaledHotspot(hotspotY, canvasSide: canvasSide, side: side)
                payloads.append(try makeIconPayload(image: scaled,
                                                    hotspotX: iconHotspotX,
                                                    hotspotY: iconHotspotY))
            }
            frameCursors.append(assembleCur(payloads: payloads))
        }

        return assembleAni(frameCursors: frameCursors, jiffies: jiffies)
    }

    // MARK: - 内部：CUR 组装

    /// 一档尺寸编码完成后的图像段。
    private struct IconPayload {
        let width: Int
        let height: Int
        let hotspotX: Int
        let hotspotY: Int
        /// BITMAPINFOHEADER + XOR 位图 + AND 掩码
        let data: Data
    }

    static func singleImageFile(image: NSImage, hotspotX: Int, hotspotY: Int) throws -> Data {
        try assembleCur(payloads: [makeIconPayload(image: image, hotspotX: hotspotX, hotspotY: hotspotY)])
    }

    // Core Graphics 绘图上下文返回预乘颜色，Windows DIB 保存直通 BGRA。
    private static func straightColor(_ channel: UInt8, alpha: UInt8) -> UInt8 {
        guard alpha != 0 else { return 0 }
        if alpha == 255 { return channel }
        return UInt8(clamping: (Int(channel) * 255 + Int(alpha) / 2) / Int(alpha))
    }

    private static func makeIconPayload(image: NSImage,
                                        hotspotX: Int,
                                        hotspotY: Int) throws -> IconPayload {
        guard let cgImage = PoiV2ImageCodec.pixelImage(from: image),
              let rgba = getRGBABytes(from: cgImage) else {
            throw WindowsCursorEncoderError.imageEncodingFailed
        }
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0,
              width <= maxIconSide, height <= maxIconSide,
              rgba.count == width * height * 4 else {
            throw WindowsCursorEncoderError.imageEncodingFailed
        }

        // XOR 位图：每行 = 每像素 4 字节 BGRA，行宽按 4 字节对齐，行序自下而上。
        let xorRowSize = width * 4
        var xorData = Data(count: xorRowSize * height)
        // AND 掩码：1bpp，1 = 透明，行宽按 4 字节对齐，行序同样自下而上。
        let andRowSize = ((width + 31) / 32) * 4
        var andData = Data(count: andRowSize * height)

        for y in 0..<height {
            let bmpRow = height - 1 - y
            let sourceRow = y * width * 4
            let xorRow = bmpRow * xorRowSize
            let andRow = bmpRow * andRowSize
            for x in 0..<width {
                let source = sourceRow + x * 4
                let red = rgba[source]
                let green = rgba[source + 1]
                let blue = rgba[source + 2]
                let alpha = rgba[source + 3]

                let xorOffset = xorRow + x * 4
                xorData[xorOffset] = straightColor(blue, alpha: alpha)
                xorData[xorOffset + 1] = straightColor(green, alpha: alpha)
                xorData[xorOffset + 2] = straightColor(red, alpha: alpha)
                xorData[xorOffset + 3] = alpha
                if alpha == 0 {
                    andData[andRow + x / 8] |= UInt8(1 << (7 - (x % 8)))
                }
            }
        }

        // BITMAPINFOHEADER（40 字节）：biHeight 是实际高度的两倍
        // （上半是 XOR 位图，下半是 AND 掩码，行序都是自下而上）。
        var header = Data()
        header.appendLEUInt32(40)                  // biSize
        header.appendLEInt32(Int32(width))         // biWidth
        header.appendLEInt32(Int32(height * 2))    // biHeight（含掩码）
        header.appendLEUInt16(1)                   // biPlanes
        header.appendLEUInt16(32)                  // biBitCount
        header.appendLEUInt32(0)                   // biCompression = BI_RGB
        header.appendLEUInt32(0)                   // biSizeImage
        header.appendLEInt32(0)                    // biXPelsPerMeter
        header.appendLEInt32(0)                    // biYPelsPerMeter
        header.appendLEUInt32(0)                   // biClrUsed
        header.appendLEUInt32(0)                   // biClrImportant

        return IconPayload(
            width: width,
            height: height,
            hotspotX: clampHotspot(hotspotX, side: width),
            hotspotY: clampHotspot(hotspotY, side: height),
            data: header + xorData + andData
        )
    }

    /// 组装完整 CUR 文件：ICONDIR + 目录项数组 + 各档图像段。
    ///
    /// 目录项里的宽高字节 0 表示 256；图像偏移从文件头开始顺序累加。
    private static func assembleCur(payloads: [IconPayload]) -> Data {
        var iconDir = Data()
        iconDir.appendLEUInt16(0)                    // reserved
        iconDir.appendLEUInt16(2)                    // type = 2（鼠标指针）
        iconDir.appendLEUInt16(UInt16(payloads.count))  // image count

        var entries = Data()
        var images = Data()
        var offset = 6 + payloads.count * 16
        for payload in payloads {
            entries.appendByte(payload.width < 256 ? UInt8(payload.width) : 0)
            entries.appendByte(payload.height < 256 ? UInt8(payload.height) : 0)
            entries.appendByte(0)                    // colorCount（32bpp 不用调色板）
            entries.appendByte(0)                    // reserved
            entries.appendLEUInt16(UInt16(payload.hotspotX))
            entries.appendLEUInt16(UInt16(payload.hotspotY))
            entries.appendLEUInt32(UInt32(payload.data.count))
            entries.appendLEUInt32(UInt32(offset))

            images.append(payload.data)
            offset += payload.data.count
        }

        return iconDir + entries + images
    }

    // MARK: - 内部：ANI 组装

    /// 组装 ANI：RIFF(ACON) + anih + [rate] + LIST(fram)。
    ///
    /// - `anih` 的 iDispRate 取第一帧的 jiffy，作为默认帧间隔；
    /// - 只有各帧 jiffy 不一致时才写 `rate`，否则会与 anih 重复且增大文件；
    /// - `LIST fram` 里每帧一个 `icon` chunk，内容是完整的多尺寸 CUR 字节。
    private static func assembleAni(frameCursors: [Data], jiffies: [Int]) -> Data {
        let frameCount = frameCursors.count

        // anih：9 个 u32，共 36 字节
        var anihData = Data()
        anihData.appendLEUInt32(36)                          // cbSize
        anihData.appendLEUInt32(UInt32(frameCount))          // nFrames
        anihData.appendLEUInt32(UInt32(frameCount))          // nSteps：没有 seq 时步数 = 帧数
        anihData.appendLEUInt32(0)                           // iWidth：0 = 按 icon 自身尺寸
        anihData.appendLEUInt32(0)                           // iHeight
        anihData.appendLEUInt32(0)                           // iBitCount
        anihData.appendLEUInt32(0)                           // nPlanes
        anihData.appendLEUInt32(UInt32(jiffies.first ?? 1))  // iDispRate（默认帧间隔）
        anihData.appendLEUInt32(1)                           // bfAttributes = 1（ICON 格式）

        var chunks = Data()
        chunks.append(Data("anih".utf8))
        chunks.appendLEUInt32(UInt32(anihData.count))
        chunks.append(anihData)

        // 逐帧间隔不同才需要 rate chunk；相同时 anih 的 iDispRate 已经够用。
        if Set(jiffies).count > 1 {
            var rateData = Data()
            for jiffy in jiffies {
                rateData.appendLEUInt32(UInt32(max(1, jiffy)))
            }
            chunks.append(Data("rate".utf8))
            chunks.appendLEUInt32(UInt32(rateData.count))
            chunks.append(rateData)
        }

        var listContent = Data("fram".utf8)
        for cursorData in frameCursors {
            listContent.append(Data("icon".utf8))
            listContent.appendLEUInt32(UInt32(cursorData.count))
            listContent.append(cursorData)
            // RIFF 子块按 2 字节对齐（CUR 字节数必然是偶数，这里只是防御性补齐）
            if cursorData.count % 2 == 1 {
                listContent.appendByte(0)
            }
        }
        chunks.append(Data("LIST".utf8))
        chunks.appendLEUInt32(UInt32(listContent.count))
        chunks.append(listContent)

        var riff = Data("RIFF".utf8)
        riff.appendLEUInt32(UInt32(4 + chunks.count))  // 4 = "ACON"
        riff.append(Data("ACON".utf8))
        return riff + chunks
    }
}
