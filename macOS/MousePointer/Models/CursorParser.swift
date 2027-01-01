//
//  CursorParser.swift
//  MousePointer
//
//  原生 Swift 解析 Windows CUR/ANI 鼠标指针文件
//

import Foundation
import AppKit

// MARK: - 解析上限

/// 单边尺寸上限。正常系统鼠标指针远小于该值，限制在像素解码前生效。
nonisolated private let maxCursorDimension = 2048

/// 工坊中的 ANI 属于不可信输入：帧数封顶，避免超长 `fram` 列表占满内存。
/// 鼠标指针动画通常只有几十帧，512 已留出充足余量。
nonisolated private let maxAnimationFrames = 512

/// `rate` 与 `anih` 都没有给出有效帧率时使用的间隔（20 fps）。
nonisolated private let defaultAniFrameDurationMs = 50.0

nonisolated private let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

// MARK: - 二进制辅助

nonisolated private func readFourCC(_ data: Data, at offset: Int) -> String {
    guard offset >= 0, offset + 4 <= data.count else { return "" }
    return String(data: data[offset..<(offset + 4)], encoding: .ascii) ?? ""
}

/// PNG 的宽高字段是网络字节序（大端）。
nonisolated private func readBigEndianUInt32(_ data: Data, at offset: Int) -> Int {
    guard offset >= 0, offset + 4 <= data.count else { return 0 }
    return (Int(data[offset]) << 24)
        | (Int(data[offset + 1]) << 16)
        | (Int(data[offset + 2]) << 8)
        | Int(data[offset + 3])
}

/// 热点解析后夹到图像范围内，避免越界坐标进入编辑器绘制与系统注册。
nonisolated private func clampedHotspot(_ value: Int, within side: Int) -> Int {
    guard side > 0 else { return 0 }
    return min(max(value, 0), side - 1)
}

// MARK: - CUR 目录项

nonisolated private struct CursorDimensions: Hashable {
    let width: Int
    let height: Int
    var area: Int { width * height }
}

nonisolated private struct CurImageEntry {
    var dimensions: CursorDimensions { CursorDimensions(width: width, height: height) }
    let width: Int
    let height: Int
    let hotspotX: Int
    let hotspotY: Int
    let imageRange: Range<Int>
    let directoryOffset: Int
}

/// 读取 ICONDIRENTRY 指向的图像。宽高字节为 0 时按规范表示 256。
nonisolated private func readCurImageEntry(from data: Data, index: Int) -> CurImageEntry? {
    guard index >= 0 else { return nil }
    let entryOffset = 6 + index * 16
    guard entryOffset >= 6, entryOffset + 16 <= data.count else { return nil }

    let rawWidth = Int(data[entryOffset])
    let rawHeight = Int(data[entryOffset + 1])
    let width = rawWidth == 0 ? 256 : rawWidth
    let height = rawHeight == 0 ? 256 : rawHeight
    let hotspotX = Int(data.readLEUInt16(at: entryOffset + 4))
    let hotspotY = Int(data.readLEUInt16(at: entryOffset + 6))
    let byteCount = Int(data.readLEUInt32(at: entryOffset + 8))
    let imageOffset = Int(data.readLEUInt32(at: entryOffset + 12))

    guard byteCount > 0,
          imageOffset >= 6 + 16 * Int(data.readLEUInt16(at: 4)), imageOffset <= data.count,
          byteCount <= data.count - imageOffset else {
        return nil
    }
    return CurImageEntry(
        width: width,
        height: height,
        hotspotX: hotspotX,
        hotspotY: hotspotY,
        imageRange: imageOffset..<(imageOffset + byteCount),
        directoryOffset: entryOffset
    )
}

nonisolated private struct CursorDirectory {
    let data: Data
    let entries: [CurImageEntry]

    init(_ data: Data) {
        self.data = data
        let count = Int(data.readLEUInt16(at: 4))
        guard 6 + 16 * count <= data.count else { entries = []; return }
        entries = (0..<count).compactMap { readCurImageEntry(from: data, index: $0) }
            .sorted { ($0.dimensions.area, $0.width) > ($1.dimensions.area, $1.width) }
    }

    typealias Frame = (entry: CurImageEntry, image: NSImage)

    func decode(_ dimensions: CursorDimensions? = nil) -> Frame? {
        for entry in entries where dimensions == nil || entry.dimensions == dimensions {
            let bytes = data.subdata(in: entry.imageRange)
            guard let image = try? decodeBmpCursorData(bytes, width: entry.width, height: entry.height),
                  image.size.width == CGFloat(entry.width), image.size.height == CGFloat(entry.height) else { continue }
            return (entry, image)
        }
        return nil
    }

    // 先求交集再解码。某帧的高分档损坏时，整组退到下一档，避免动画中途换尺寸。
    static func animation(_ icons: [CursorDirectory]) -> [Frame?] {
        guard let first = icons.first else { return [] }
        var common = Set(first.entries.map(\.dimensions))
        for icon in icons.dropFirst() { common.formIntersection(icon.entries.map(\.dimensions)) }
        for entry in first.entries where common.remove(entry.dimensions) != nil {
            var frames: [Frame?] = []
            for icon in icons {
                guard let frame = icon.decode(entry.dimensions) else { break }
                frames.append(frame)
            }
            if frames.count == icons.count { return frames }
        }
        // 不规则旧文件可能没有共同档位，保留能读出的帧及其原始序号。
        return icons.map { $0.decode() }
    }
}

// MARK: - CUR 解析

nonisolated func parseCurFile(url: URL, name: String) throws -> ParsedCursor {
    let data = try Data(contentsOf: url)
    return try parseCurData(data, url: url, name: name)
}

nonisolated func parseCurData(_ data: Data, url: URL?, name: String) throws -> ParsedCursor {
    guard data.count >= 22 else { throw ParserError.invalidFormat("CUR 文件太短") }
    guard let (entry, image) = CursorDirectory(data).decode() else {
        throw ParserError.invalidFormat("CUR 文件中没有有效图像")
    }
    return ParsedCursor(
        name: name,
        image: image,
        frameCount: 1,
        cursorSize: "\(entry.width)x\(entry.height)",
        hotspotX: clampedHotspot(entry.hotspotX, within: entry.width),
        hotspotY: clampedHotspot(entry.hotspotY, within: entry.height),
        fileType: "CUR",
        frameDurationMs: nil,
        fps: nil
    )
}

// MARK: - ANI 解析

nonisolated func parseAniFile(url: URL, name: String) throws -> ParsedCursor {
    let data = try Data(contentsOf: url)
    return try parseAniData(data, url: url, name: name)
}

/// ANI 是 RIFF(ACON) 容器：
/// - `anih` 给出默认帧率等元数据；
/// - `rate` 给出逐帧 jiffies；
/// - `seq ` 给出播放顺序；
/// - `LIST fram` 内的 `icon` 是完整 CUR 数据。
///
/// 帧率优先级为 `rate` > `anih` > 50 ms；帧顺序优先 `seq`，
/// 缺失或索引无效时回退为 `icon` 出现顺序。
nonisolated func parseAniData(_ data: Data, url: URL?, name: String) throws -> ParsedCursor {
    guard data.count >= 12,
          readFourCC(data, at: 0) == "RIFF",
          readFourCC(data, at: 8) == "ACON" else {
        throw ParserError.invalidFormat("不是有效的 ANI 文件")
    }

    var anihDurationMs: Double?
    var rates: [Int] = []
    var sequence: [Int] = []
    var iconRanges: [Range<Int>] = []

    var pos = 12
    while pos + 8 <= data.count {
        let chunkID = readFourCC(data, at: pos)
        let chunkSize = Int(data.readLEUInt32(at: pos + 4))
        let payloadStart = pos + 8
        guard payloadStart + chunkSize <= data.count else { break }

        switch chunkID {
        case "anih":
            // ANIH 偏移 28 为 iDispRate（jiffies，1/60 秒）。
            if chunkSize >= 32 {
                let jiffies = Int(data.readLEUInt32(at: payloadStart + 28))
                if jiffies > 0 {
                    anihDurationMs = Double(jiffies) * (1000.0 / 60.0)
                }
            }

        case "rate":
            // rate 对应播放步骤；seq 可以重复使用同一张图片。
            rates = (0..<min(chunkSize / 4, maxAnimationFrames)).map {
                Int(data.readLEUInt32(at: payloadStart + $0 * 4))
            }

        case "seq ":
            let stepCount = min(chunkSize / 4, maxAnimationFrames)
            if stepCount > 0 {
                var steps: [Int] = []
                steps.reserveCapacity(stepCount)
                for step in 0..<stepCount {
                    steps.append(Int(data.readLEUInt32(at: payloadStart + step * 4)))
                }
                sequence = steps
            }

        case "LIST":
            if chunkSize >= 4, readFourCC(data, at: payloadStart) == "fram" {
                collectAniIcons(
                    in: data,
                    listContentStart: payloadStart + 4,
                    listContentEnd: payloadStart + chunkSize,
                    into: &iconRanges
                )
            }

        default:
            break
        }

        pos = payloadStart + chunkSize + (chunkSize % 2)
    }

    guard !iconRanges.isEmpty else {
        throw ParserError.invalidFormat("ANI 文件中未找到帧数据")
    }

    // 逐帧解码。帧数以实际解出的 icon 为准，不按 anih.nFrames 预分配：
    // 损坏文件里的计数字段可能远大于真实数据。
    let decodedFrames = CursorDirectory.animation(iconRanges.map { CursorDirectory(data.subdata(in: $0)) })

    // seq 中的索引必须全部有效且指向已解出的帧，否则整段回退到 icon 顺序。
    let frameIndices: [Int]
    let rateIndices: [Int]
    if !sequence.isEmpty,
       sequence.allSatisfy({ $0 >= 0 && $0 < decodedFrames.count && decodedFrames[$0] != nil }) {
        frameIndices = sequence
        rateIndices = Array(sequence.indices)
    } else {
        frameIndices = decodedFrames.indices.filter { decodedFrames[$0] != nil }
        rateIndices = frameIndices
    }

    var frames: [NSImage] = []
    frames.reserveCapacity(frameIndices.count)
    var firstEntry: CurImageEntry?
    for index in frameIndices {
        guard let decoded = decodedFrames[index] else { continue }
        if firstEntry == nil { firstEntry = decoded.entry }
        frames.append(decoded.image)
    }

    guard let firstEntry, !frames.isEmpty else {
        throw ParserError.invalidFormat("ANI 文件中所有帧解码失败")
    }

    let spritesheet = createSpritesheet(
        frames: frames,
        width: firstEntry.width,
        height: firstEntry.height
    )
    let delays = rateIndices.map { step -> Double in
        guard rates.indices.contains(step), rates[step] > 0 else {
            return anihDurationMs ?? defaultAniFrameDurationMs
        }
        return Double(rates[step]) * (1000.0 / 60.0)
    }
    let frameDuration = delays.reduce(0, +) / Double(delays.count)
    let fps = round(1000.0 / frameDuration * 100.0) / 100.0
    return ParsedCursor(
        name: name,
        image: spritesheet,
        frameCount: frames.count,
        cursorSize: "\(firstEntry.width)x\(firstEntry.height)",
        hotspotX: clampedHotspot(firstEntry.hotspotX, within: firstEntry.width),
        hotspotY: clampedHotspot(firstEntry.hotspotY, within: firstEntry.height),
        fileType: "ANI",
        frameDurationMs: frameDuration,
        fps: fps,
        frameDelaysMs: delays
    )
}

/// 收集 `LIST fram` 内的 icon 数据区间。RIFF 子块同样按 2 字节边界补齐。
nonisolated private func collectAniIcons(
    in data: Data,
    listContentStart: Int,
    listContentEnd: Int,
    into icons: inout [Range<Int>]
) {
    var cursor = listContentStart
    while cursor + 8 <= listContentEnd {
        let chunkID = readFourCC(data, at: cursor)
        let chunkSize = Int(data.readLEUInt32(at: cursor + 4))
        let payloadStart = cursor + 8
        guard chunkSize <= listContentEnd - payloadStart else { break }

        if chunkID == "icon" {
            if icons.count >= maxAnimationFrames { break }
            icons.append(payloadStart..<(payloadStart + chunkSize))
        }
        cursor = payloadStart + chunkSize + (chunkSize % 2)
    }
}

// MARK: - 位图鼠标指针数据解码

/// 解码一个 CUR 图像段。参数宽高来自 ICONDIRENTRY，仅作目录元数据；
/// 实际像素尺寸以 DIB 头或 PNG IHDR 为准，两者都会在解码前校验上限。
nonisolated func decodeBmpCursorData(_ data: Data, width: Int, height: Int) throws -> NSImage {
    if isPNG(data) {
        return try decodePNGCursorData(data)
    }
    return try decodeDIBCursorData(data)
}

nonisolated private func isPNG(_ data: Data) -> Bool {
    guard data.count >= pngSignature.count else { return false }
    for index in pngSignature.indices where data[index] != pngSignature[index] {
        return false
    }
    return true
}

/// Vista 之后的 CUR/ANI 图像段可以直接是 PNG。先校验 IHDR 中的尺寸，
/// 再做实际解码，避免压缩数据在解码后才撑出巨型位图。
nonisolated private func decodePNGCursorData(_ data: Data) throws -> NSImage {
    guard data.count >= 24, readFourCC(data, at: 12) == "IHDR" else {
        throw ParserError.invalidFormat("PNG 头无效")
    }
    let width = readBigEndianUInt32(data, at: 16)
    let height = readBigEndianUInt32(data, at: 20)
    guard width > 0, height > 0,
          width <= maxCursorDimension, height <= maxCursorDimension else {
        throw ParserError.invalidFormat("PNG 尺寸无效")
    }
    guard let rep = NSBitmapImageRep(data: data),
          let cgImage = rep.cgImage,
          cgImage.width > 0, cgImage.height > 0,
          cgImage.width <= maxCursorDimension, cgImage.height <= maxCursorDimension else {
        throw ParserError.invalidFormat("无法解码 PNG 鼠标指针")
    }
    return NSImage(
        cgImage: cgImage,
        size: NSSize(width: cgImage.width, height: cgImage.height)
    )
}

/// CUR 的 DIB 段由 BITMAPINFOHEADER、可选调色板、XOR 像素、AND 掩码组成。
/// `biHeight` 是实际高度的两倍；XOR 与 AND 的行都按 4 字节对齐，行序自下而上。
nonisolated private func decodeDIBCursorData(_ data: Data) throws -> NSImage {
    guard data.count >= 40 else { throw ParserError.invalidFormat("BMP 数据太短") }
    let headerSize = Int(data.readLEUInt32(at: 0))
    guard headerSize >= 40 else { throw ParserError.invalidFormat("BMP 头无效") }

    let width = Int(data.readInt32(at: 4))
    let rawHeight = Int(data.readInt32(at: 8))
    let bitCount = Int(data.readLEUInt16(at: 14))
    guard width > 0, rawHeight > 0, rawHeight % 2 == 0,
          width <= maxCursorDimension, rawHeight <= maxCursorDimension * 2 else {
        throw ParserError.invalidFormat("BMP 尺寸无效")
    }
    let height = rawHeight / 2
    guard height <= maxCursorDimension else {
        throw ParserError.invalidFormat("BMP 尺寸超出限制")
    }
    guard [1, 4, 8, 24, 32].contains(bitCount) else {
        throw ParserError.invalidFormat("不支持的 BMP 位深: \(bitCount)")
    }

    // 1/4/8bpp 使用 BGRA 调色板，alpha 固定为不透明。
    var palette: [(r: UInt8, g: UInt8, b: UInt8)] = []
    if bitCount <= 8 {
        let entryCount = 1 << bitCount
        for index in 0..<entryCount {
            let offset = headerSize + index * 4
            guard offset + 4 <= data.count else { break }
            palette.append((r: data[offset + 2], g: data[offset + 1], b: data[offset]))
        }
    }

    // 行宽按 4 字节对齐；统一公式覆盖 1/4/8/24/32bpp。
    let xorRowSize = ((width * bitCount + 31) / 32) * 4
    let andRowSize = ((width + 31) / 32) * 4
    let xorDataOffset = headerSize + palette.count * 4
    guard xorDataOffset <= data.count,
          xorRowSize * height <= data.count - xorDataOffset else {
        throw ParserError.invalidFormat("BMP 像素数据不完整")
    }
    let andDataOffset = xorDataOffset + xorRowSize * height
    guard andRowSize * height <= data.count - andDataOffset else {
        throw ParserError.invalidFormat("BMP 像素数据不完整")
    }

    // 32bpp 的 alpha 是否有效按整帧判断：存在非 0 alpha 时保留 alpha 值；
    // 全 0 时视为旧式 32bpp，alpha 先按不透明处理，再由 AND 掩码决定透明。
    var hasAlpha = false
    if bitCount == 32 {
        for row in 0..<height {
            let rowStart = xorDataOffset + row * xorRowSize
            for column in 0..<width where data[rowStart + column * 4 + 3] != 0 {
                hasAlpha = true
                break
            }
            if hasAlpha { break }
        }
    }

    var rgba = [UInt8](repeating: 0, count: width * height * 4)
    for sourceRow in 0..<height {
        let outputRow = height - 1 - sourceRow
        let xorRow = xorDataOffset + sourceRow * xorRowSize
        let andRow = andDataOffset + sourceRow * andRowSize

        for column in 0..<width {
            var red: UInt8 = 0
            var green: UInt8 = 0
            var blue: UInt8 = 0
            var alpha: UInt8 = 255

            switch bitCount {
            case 32:
                let offset = xorRow + column * 4
                blue = data[offset]
                green = data[offset + 1]
                red = data[offset + 2]
                alpha = hasAlpha ? data[offset + 3] : 255

            case 24:
                let offset = xorRow + column * 3
                blue = data[offset]
                green = data[offset + 1]
                red = data[offset + 2]

            case 8:
                let index = Int(data[xorRow + column])
                if index < palette.count {
                    red = palette[index].r
                    green = palette[index].g
                    blue = palette[index].b
                }

            case 4:
                let packed = data[xorRow + column / 2]
                let index = Int((column & 1) == 0 ? (packed >> 4) & 0x0F : packed & 0x0F)
                if index < palette.count {
                    red = palette[index].r
                    green = palette[index].g
                    blue = palette[index].b
                }

            case 1:
                let packed = data[xorRow + column / 8]
                let index = Int((packed >> (7 - column % 8)) & 1)
                if index < palette.count {
                    red = palette[index].r
                    green = palette[index].g
                    blue = palette[index].b
                }

            default:
                break
            }

            // 有效的 32 位 alpha 优先。旧式全零 alpha 与低位深位图仍依赖 AND 掩码。
            let maskByte = data[andRow + column / 8]
            if !hasAlpha && (maskByte >> (7 - column % 8)) & 1 == 1 {
                alpha = 0
            }

            let pixel = (outputRow * width + column) * 4
            rgba[pixel] = red
            rgba[pixel + 1] = green
            rgba[pixel + 2] = blue
            rgba[pixel + 3] = alpha
        }
    }

    return try rgbaToNSImage(rgba: rgba, width: width, height: height)
}

// MARK: - 精灵图

nonisolated func createSpritesheet(frames: [NSImage], width: Int, height: Int) -> NSImage {
    guard let first = frames.first else {
        return NSImage(size: NSSize(width: max(width, 1), height: max(height, 1)))
    }
    guard frames.count > 1 else { return first }

    let totalHeight = height * frames.count
    guard width > 0, height > 0, totalHeight > 0,
          let cgContext = CGContext(
            data: nil, width: width, height: totalHeight, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
          ) else {
        return first
    }

    for (index, frame) in frames.enumerated() {
        guard let cgImage = frame.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            continue
        }
        cgContext.draw(
            cgImage,
            in: CGRect(
                x: 0,
                y: totalHeight - (index + 1) * height,
                width: width,
                height: height
            )
        )
    }

    guard let combined = cgContext.makeImage() else { return first }
    return NSImage(cgImage: combined, size: NSSize(width: width, height: totalHeight))
}

// MARK: - NSImage / CGImage 工具

nonisolated func makeStandaloneCGImage(from nsImage: NSImage) -> CGImage? {
    guard let cgImage = nsImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
        return nil
    }
    return NSBitmapImageRep(cgImage: cgImage).cgImage
}

nonisolated func rgbaToNSImage(rgba: [UInt8], width: Int, height: Int) throws -> NSImage {
    guard width > 0, height > 0, rgba.count == width * height * 4 else {
        throw ParserError.invalidFormat("像素数据尺寸无效")
    }
    var pixels = rgba
    guard let cgProvider = CGDataProvider(data: NSData(bytes: &pixels, length: pixels.count)),
          let cgImage = CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
            provider: cgProvider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
          ) else {
        throw ParserError.invalidFormat("无法创建 CGImage")
    }
    return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
}

// MARK: - CUR / ANI → Data

nonisolated func imageToCur(image: NSImage, hotspotX: Int, hotspotY: Int) throws -> Data {
    try WindowsCursorEncoder.singleImageFile(image: image, hotspotX: hotspotX, hotspotY: hotspotY)
}

nonisolated func imagesToAni(frames: [NSImage], hotspotX: Int, hotspotY: Int, frameRate: Int) throws -> Data {
    var listContent = Data("fram".utf8)
    for frame in frames {
        let cursorData = try imageToCur(image: frame, hotspotX: hotspotX, hotspotY: hotspotY)
        listContent.append(Data("icon".utf8))
        listContent.appendLEUInt32(UInt32(cursorData.count))
        listContent.append(cursorData)
    }

    var anihData = Data()
    anihData.appendLEUInt32(36)
    anihData.appendLEUInt32(UInt32(frames.count))
    anihData.appendLEUInt32(UInt32(frames.count))
    anihData.appendLEUInt32(0)
    anihData.appendLEUInt32(0)
    anihData.appendLEUInt32(0)
    anihData.appendLEUInt32(0)
    anihData.appendLEUInt32(UInt32(frameRate))
    anihData.appendLEUInt32(1)

    var anihChunk = Data("anih".utf8)
    anihChunk.appendLEUInt32(UInt32(anihData.count))
    anihChunk.append(anihData)

    var listChunk = Data("LIST".utf8)
    listChunk.appendLEUInt32(UInt32(listContent.count))
    listChunk.append(listContent)

    var riffHeader = Data("RIFF".utf8)
    riffHeader.appendLEUInt32(UInt32(4 + anihChunk.count + listChunk.count))
    riffHeader.append(Data("ACON".utf8))
    return riffHeader + anihChunk + listChunk
}

nonisolated func getRGBABytes(from cgImage: CGImage) -> [UInt8]? {
    let width = cgImage.width
    let height = cgImage.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    guard let context = CGContext(
        data: &bytes, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
    ) else {
        return nil
    }
    context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
    return bytes
}

// MARK: - 无损修补 CUR/ANI 元数据

/// 修改 CUR 中所有图像的 hotspot，不重编码像素数据。
/// 文件结构非法时返回 nil，由调用方回退到重编码方案。
nonisolated func patchCurHotspot(data: Data, hotspotX: Int, hotspotY: Int,
                                  sourceSize: CGSize? = nil) -> Data? {
    let directory = CursorDirectory(data)
    guard let largest = directory.entries.first,
          directory.entries.count == Int(data.readLEUInt16(at: 4)) else { return nil }
    let width = sourceSize.map { Int($0.width) } ?? largest.width
    let height = sourceSize.map { Int($0.height) } ?? largest.height
    var patched = data
    let sourceX = clampedHotspot(hotspotX, within: width)
    let sourceY = clampedHotspot(hotspotY, within: height)
    for entry in directory.entries {
        let x = WindowsCursorEncoder.scaledHotspot(sourceX, canvasSide: width, side: entry.width)
        let y = WindowsCursorEncoder.scaledHotspot(sourceY, canvasSide: height, side: entry.height)
        patched.setLEUInt16(UInt16(x), at: entry.directoryOffset + 4)
        patched.setLEUInt16(UInt16(y), at: entry.directoryOffset + 6)
    }
    return patched
}

/// 修改 ANI 中每个 icon 帧的 hotspot 与 anih/rate 的帧率，不重编码像素数据。
/// 只有同时找到 fram LIST 和 anih chunk 才认为可无损修补，否则返回 nil。
nonisolated func patchAniMetadata(data: Data, hotspotX: Int, hotspotY: Int, jifRate: Int,
                                   sourceSize: CGSize? = nil) -> Data? {
    guard data.count >= 12,
          readFourCC(data, at: 0) == "RIFF",
          readFourCC(data, at: 8) == "ACON" else {
        return nil
    }

    var patched = data
    var foundFrameList = false
    var foundAnih = false
    let safeJifRate = UInt32(clamping: max(1, jifRate))

    var pos = 12
    while pos + 8 <= data.count {
        let chunkID = readFourCC(data, at: pos)
        let chunkSize = Int(data.readLEUInt32(at: pos + 4))
        let chunkDataStart = pos + 8
        guard chunkDataStart + chunkSize <= data.count else { return nil }

        switch chunkID {
        case "anih":
            guard chunkSize >= 32 else { return nil }
            patched.setLEUInt32(safeJifRate, at: chunkDataStart + 28)
            foundAnih = true

        case "rate":
            // rate chunk 存在时会覆盖 anih 的统一帧率，把所有条目一并改掉。
            guard chunkSize >= 4 else { return nil }
            var rateOffset = chunkDataStart
            let rateEnd = chunkDataStart + chunkSize
            while rateOffset + 4 <= rateEnd {
                patched.setLEUInt32(safeJifRate, at: rateOffset)
                rateOffset += 4
            }

        case "LIST":
            guard chunkSize >= 4 else { return nil }
            guard readFourCC(data, at: chunkDataStart) == "fram" else { break }
            foundFrameList = true
            var subPos = chunkDataStart + 4
            let listEnd = chunkDataStart + chunkSize
            while subPos + 8 <= listEnd {
                let subID = readFourCC(data, at: subPos)
                let subSize = Int(data.readLEUInt32(at: subPos + 4))
                guard subSize <= listEnd - (subPos + 8) else { break }
                if subID == "icon" {
                    let range = (subPos + 8)..<(subPos + 8 + subSize)
                    guard let icon = patchCurHotspot(data: data.subdata(in: range), hotspotX: hotspotX,
                                                      hotspotY: hotspotY, sourceSize: sourceSize) else { return nil }
                    patched.replaceSubrange(range, with: icon)
                }
                subPos += 8 + subSize + (subSize % 2)
            }

        default:
            break
        }

        pos = chunkDataStart + chunkSize + (chunkSize % 2)
    }

    guard foundFrameList, foundAnih else { return nil }
    return patched
}

// MARK: - Errors

nonisolated enum ParserError: LocalizedError {
    case invalidFormat(String)
    var errorDescription: String? {
        switch self {
        case .invalidFormat(let msg): return LF("格式无效: %@", msg)
        }
    }
}
