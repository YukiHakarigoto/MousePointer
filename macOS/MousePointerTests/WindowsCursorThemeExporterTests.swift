//
//  WindowsCursorThemeExporterTests.swift
//  MousePointerTests
//
//  Windows 多尺寸 CUR/ANI 导出：格式结构、现有解析器可读回性、目录结构与确定性。
//

import Testing
import Foundation
import AppKit
import CoreGraphics
@testable import MousePointer

// MARK: - 测试辅助：帧构造

private enum TestFixtureError: Error {
    case failed(String)
}

/// 用 CGContext 画一帧：像素尺寸固定为 side×side，内容由 drawing 决定。
private func makeTestFrame(side: Int, drawing: (CGContext) -> Void) throws -> NSImage {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(
        data: nil,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: side * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw TestFixtureError.failed("无法创建 \(side)×\(side) 的 CGContext")
    }
    context.clear(CGRect(x: 0, y: 0, width: side, height: side))
    drawing(context)
    guard let cgImage = context.makeImage() else {
        throw TestFixtureError.failed("CGContext.makeImage 失败")
    }
    return NSImage(cgImage: cgImage, size: NSSize(width: side, height: side))
}

private func makeSolidFrame(side: Int,
                            red: CGFloat,
                            green: CGFloat,
                            blue: CGFloat,
                            alpha: CGFloat = 1) throws -> NSImage {
    try makeTestFrame(side: side) { context in
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    }
}

/// 左半红、右半蓝：放大/缩小若发生重采样，边界两侧会出现混合色。
private func makeHalfFrame(side: Int) throws -> NSImage {
    try makeTestFrame(side: side) { context in
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side / 2, height: side))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: side / 2, y: 0, width: side - side / 2, height: side))
    }
}

/// 左半不透明红、右半完全透明：用来验证 AND 掩码。
private func makeTransparentRightHalfFrame(side: Int) throws -> NSImage {
    try makeTestFrame(side: side) { context in
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side / 2, height: side))
    }
}

/// 取图像里某个像素（y = 0 是第一行，即图像顶部）。
private func pixel(_ image: NSImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let bytes = getRGBABytes(from: cgImage) else {
        throw TestFixtureError.failed("无法读取像素数据")
    }
    let offset = (y * cgImage.width + x) * 4
    guard offset >= 0, offset + 3 < bytes.count else {
        throw TestFixtureError.failed("像素坐标越界")
    }
    return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
}

// MARK: - 测试辅助：CursorDisplayItem

private func makeDisplayItem(id: String,
                             side: Int,
                             frameCount: Int,
                             hotspotX: Int = 0,
                             hotspotY: Int = 0,
                             fps: Double? = nil,
                             frameDelaysMs: [Double]? = nil) throws -> CursorDisplayItem {
    var frames: [NSImage] = []
    for index in 0..<frameCount {
        let shade = CGFloat(index) / CGFloat(max(frameCount, 1))
        frames.append(try makeSolidFrame(side: side,
                                        red: 0.2 + shade * 0.6,
                                        green: 0.4,
                                        blue: 0.6))
    }
    return CursorDisplayItem(
        id: id,
        name: cursorDisplayName(for: baseCursorTypeName(id)),
        frames: frames,
        frameCount: frames.count,
        frameDurationMs: frameDelaysMs?.first,
        fps: fps,
        cursorSize: "\(side)x\(side)",
        hotspotX: hotspotX,
        hotspotY: hotspotY,
        isAnimated: frames.count > 1,
        image: frames.first,
        sourceURL: nil,
        frameDelaysMs: frameDelaysMs
    )
}

// MARK: - 测试辅助：临时目录

@discardableResult
private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("MousePointerWindowsExportTests_\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try body(directory)
    return directory
}

// MARK: - 测试辅助：独立解析 ICONDIR / DIB / RIFF

private struct TestIconEntry {
    let width: Int
    let height: Int
    let colorCount: Int
    let reserved: Int
    let hotspotX: Int
    let hotspotY: Int
    let byteCount: Int
    let offset: Int
}

private struct TestIconDirectory {
    let reserved: Int
    let type: Int
    let entries: [TestIconEntry]
}

/// 独立解析 CUR 的 ICONDIR 与目录项（不依赖被验证的实现）。
private func parseIconDirectory(_ data: Data) -> TestIconDirectory? {
    guard data.count >= 6 else { return nil }
    let reserved = Int(data.readLEUInt16(at: 0))
    let type = Int(data.readLEUInt16(at: 2))
    let count = Int(data.readLEUInt16(at: 4))
    guard count > 0, 6 + count * 16 <= data.count else { return nil }

    var entries: [TestIconEntry] = []
    entries.reserveCapacity(count)
    for index in 0..<count {
        let base = 6 + index * 16
        let rawWidth = Int(data[base])
        let rawHeight = Int(data[base + 1])
        let entry = TestIconEntry(
            width: rawWidth == 0 ? 256 : rawWidth,
            height: rawHeight == 0 ? 256 : rawHeight,
            colorCount: Int(data[base + 2]),
            reserved: Int(data[base + 3]),
            hotspotX: Int(data.readLEUInt16(at: base + 4)),
            hotspotY: Int(data.readLEUInt16(at: base + 6)),
            byteCount: Int(data.readLEUInt32(at: base + 8)),
            offset: Int(data.readLEUInt32(at: base + 12))
        )
        guard entry.byteCount > 0, entry.offset >= 0,
              entry.offset + entry.byteCount <= data.count else {
            return nil
        }
        entries.append(entry)
    }
    return TestIconDirectory(reserved: reserved, type: type, entries: entries)
}

private struct TestDibHeader {
    let headerSize: Int
    let width: Int
    let rawHeight: Int
    let planes: Int
    let bitCount: Int
    let compression: Int
}

private func parseDibHeader(_ data: Data) -> TestDibHeader? {
    guard data.count >= 40 else { return nil }
    return TestDibHeader(
        headerSize: Int(data.readLEUInt32(at: 0)),
        width: Int(data.readInt32(at: 4)),
        rawHeight: Int(data.readInt32(at: 8)),
        planes: Int(data.readLEUInt16(at: 12)),
        bitCount: Int(data.readLEUInt16(at: 14)),
        compression: Int(data.readLEUInt32(at: 16))
    )
}

private func testFourCC(_ data: Data, at offset: Int) -> String? {
    guard offset >= 0, offset + 4 <= data.count else { return nil }
    return String(data: data[offset..<(offset + 4)], encoding: .ascii)
}

private struct TestAniChunk {
    let id: String
    let payload: Data
}

private struct TestAniStructure {
    let riffSize: Int
    let chunks: [TestAniChunk]
    let icons: [Data]
}

/// 独立解析 ANI 的 RIFF 结构。
private func parseAniStructure(_ data: Data) -> TestAniStructure? {
    guard data.count >= 12,
          testFourCC(data, at: 0) == "RIFF",
          testFourCC(data, at: 8) == "ACON" else {
        return nil
    }
    let riffSize = Int(data.readLEUInt32(at: 4))

    var chunks: [TestAniChunk] = []
    var icons: [Data] = []
    var position = 12
    while position + 8 <= data.count {
        let chunkID = testFourCC(data, at: position) ?? ""
        let chunkSize = Int(data.readLEUInt32(at: position + 4))
        let payloadStart = position + 8
        guard chunkSize >= 0, payloadStart + chunkSize <= data.count else { return nil }
        chunks.append(TestAniChunk(id: chunkID,
                                   payload: data.subdata(in: payloadStart..<(payloadStart + chunkSize))))
        if chunkID == "LIST", testFourCC(data, at: payloadStart) == "fram" {
            let listEnd = payloadStart + chunkSize
            var iconPosition = payloadStart + 4
            while iconPosition + 8 <= listEnd {
                let iconID = testFourCC(data, at: iconPosition) ?? ""
                let iconSize = Int(data.readLEUInt32(at: iconPosition + 4))
                let iconStart = iconPosition + 8
                guard iconSize >= 0, iconStart + iconSize <= listEnd else { return nil }
                if iconID == "icon" {
                    icons.append(data.subdata(in: iconStart..<(iconStart + iconSize)))
                }
                iconPosition = iconStart + iconSize + (iconSize % 2)
            }
        }
        position = payloadStart + chunkSize + (chunkSize % 2)
    }
    return TestAniStructure(riffSize: riffSize, chunks: chunks, icons: icons)
}

private func readUTF8(_ url: URL) throws -> String {
    let data = try Data(contentsOf: url)
    guard let text = String(data: data, encoding: .utf8) else {
        throw TestFixtureError.failed("\(url.lastPathComponent) 不是 UTF-8 文本")
    }
    return text
}

private func readInfText(_ url: URL) throws -> String {
    let data = try Data(contentsOf: url)
    if data.count >= 2, data[0] == 0xFF, data[1] == 0xFE {
        guard let text = String(data: data.dropFirst(2), encoding: .utf16LittleEndian) else {
            throw TestFixtureError.failed("install.inf 的 UTF-16LE 内容无法解码")
        }
        return text
    }
    guard let text = String(data: data, encoding: .utf8) else {
        throw TestFixtureError.failed("install.inf 不是可识别的文本编码")
    }
    return text
}

// MARK: - 尺寸档规则

@Suite("Windows 多尺寸 CUR/ANI 导出")
struct WindowsCursorThemeExporterTests {

    // MARK: 尺寸档规则

    @Test("默认尺寸档为 32/48/64")
    func defaultSizes() {
        #expect(WindowsCursorThemeExporter.defaultSizes == [32, 48, 64])
    }

    @Test("只生成不超过画布边长的档位")
    func filtersSidesByCanvas() {
        #expect(WindowsCursorEncoder.resolvedSides(canvasSide: 64, sizes: [32, 48, 64]) == [32, 48, 64])
        #expect(WindowsCursorEncoder.resolvedSides(canvasSide: 40, sizes: [32, 48, 64]) == [32])
        #expect(WindowsCursorEncoder.resolvedSides(canvasSide: 64, sizes: [64, 32, 64]) == [64, 32])
    }

    @Test("画布比所有档位都小时退化为画布原尺寸一档")
    func fallsBackToCanvasSide() {
        #expect(WindowsCursorEncoder.resolvedSides(canvasSide: 24, sizes: [32, 48, 64]) == [24])
        #expect(WindowsCursorEncoder.resolvedSides(canvasSide: 16, sizes: []) == [16])
        #expect(WindowsCursorEncoder.resolvedSides(canvasSide: 16, sizes: [0, -8]) == [16])
    }

    @Test("超过 CUR 上限（256）的档位会被忽略")
    func dropsSidesOverFormatLimit() {
        #expect(WindowsCursorEncoder.resolvedSides(canvasSide: 512, sizes: [300, 256, 48]) == [256, 48])
        #expect(WindowsCursorEncoder.resolvedSides(canvasSide: 300, sizes: [512]) == [256])
    }

    @Test("多尺寸 CUR 的 ICONDIR 带上全部档位，DIB 头符合 32bpp + 双倍高度")
    func curDirectoryCarriesEverySide() throws {
        let frame = try makeSolidFrame(side: 64, red: 1, green: 0, blue: 0)
        let data = try WindowsCursorEncoder.curFile(image: frame,
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    sizes: [32, 48, 64])
        let directory = try #require(parseIconDirectory(data))
        #expect(directory.reserved == 0)
        #expect(directory.type == 2)
        #expect(directory.entries.map(\.width) == [32, 48, 64])
        #expect(directory.entries.map(\.height) == [32, 48, 64])
        #expect(directory.entries.allSatisfy { $0.colorCount == 0 && $0.reserved == 0 })

        // 图像段首尾相接：第一段紧跟目录项，最后一段正好到文件末尾。
        var expectedOffset = 6 + 16 * directory.entries.count
        for entry in directory.entries {
            #expect(entry.offset == expectedOffset)
            let segment = data.subdata(in: entry.offset..<(entry.offset + entry.byteCount))
            let dib = try #require(parseDibHeader(segment))
            #expect(dib.headerSize == 40)
            #expect(dib.width == entry.width)
            #expect(dib.rawHeight == entry.height * 2)
            #expect(dib.planes == 1)
            #expect(dib.bitCount == 32)
            #expect(dib.compression == 0)
            expectedOffset += entry.byteCount
        }
        #expect(expectedOffset == data.count)
    }

    @Test("扩展档位支持到 256：宽高字节写 0，解析器还原为 256")
    func supportsExtendedSidesUpTo256() throws {
        let frame = try makeSolidFrame(side: 256, red: 1, green: 0, blue: 0)
        let data = try WindowsCursorEncoder.curFile(image: frame,
                                                    hotspotX: 200,
                                                    hotspotY: 100,
                                                    sizes: [96, 128, 256])
        let directory = try #require(parseIconDirectory(data))
        #expect(directory.entries.map(\.width) == [96, 128, 256])
        #expect(directory.entries.map(\.height) == [96, 128, 256])
        // 256 档在目录项里必须写成 0 字节（1 字节字段放不下 256）
        #expect(Int(data[6 + 2 * 16]) == 0)
        #expect(Int(data[6 + 2 * 16 + 1]) == 0)

        // 256 档的 DIB 头仍然是真实尺寸
        let entry = directory.entries[2]
        let segment = data.subdata(in: entry.offset..<(entry.offset + entry.byteCount))
        let dib = try #require(parseDibHeader(segment))
        #expect(dib.width == 256)
        #expect(dib.rawHeight == 512)

        // 大档位 CUR 也能被现有解析器读回
        let parsed = try parseCurData(data, url: nil, name: "Normal")
        #expect(parsed.cursorSize == "256x256")
        #expect(parsed.hotspotX == 200)
        #expect(parsed.hotspotY == 100)
        #expect(parsed.frameCount == 1)
    }

    @Test("多尺寸保留半透明颜色，高分档损坏时回退到下一有效档")
    func alphaAndFallback() throws {
        let frame = try makeSolidFrame(side: 96, red: 1, green: 0, blue: 0, alpha: 0.25)
        var data = try WindowsCursorEncoder.curFile(image: frame, hotspotX: 24, hotspotY: 12, sizes: [32, 96, 64])
        let entries = try #require(parseIconDirectory(data)).entries
        let pixelStart = entries[1].offset + 40
        #expect(data[pixelStart + 2] == 255)
        #expect(abs(Int(data[pixelStart + 3]) - 64) <= 1)
        let parsed = try parseCurData(data, url: nil, name: "Normal")
        let sample = try pixel(parsed.image, x: 1, y: 1)
        #expect(abs(Int(sample.a) - 64) <= 1)
        #expect(parsed.cursorSize == "96x96")
        data.setLEUInt32(0, at: entries[1].offset)
        let fallback = try parseCurData(data, url: nil, name: "Normal")
        #expect(fallback.cursorSize == "64x64")
        #expect(fallback.hotspotX == 16 && fallback.hotspotY == 8)
    }

    @Test("一帧大档损坏时整组选择共同档位，保留变速并支持各档热点修补")
    func commonSizeAndTiming() throws {
        let frames = try makeTwoFrames()
        var data = try WindowsCursorEncoder.aniFile(frames: frames, hotspotX: 20, hotspotY: 12,
                                                    sizes: [32, 64, 48], delaysMs: [50, 200])
        let icons = try #require(parseAniStructure(data)).icons
        let second = try #require(data.range(of: icons[1]))
        let directory = try #require(parseIconDirectory(icons[1]))
        data.setLEUInt32(0, at: second.lowerBound + directory.entries[1].offset)
        let parsed = try parseAniData(data, url: nil, name: "Busy")
        #expect(parsed.cursorSize == "48x48")
        #expect(parsed.hotspotX == 15 && parsed.hotspotY == 9)
        #expect(parsed.frameDelaysMs == [50, 200])
        let split = splitFrames(from: parsed.image, frameCount: parsed.frameCount)
        let red = try pixel(split[0], x: 2, y: 2)
        let blue = try pixel(split[1], x: 2, y: 2)
        #expect(red.r > 200 && blue.b > 200)
        let patched = try #require(patchAniMetadata(data: data, hotspotX: 12, hotspotY: 6,
                                                   jifRate: 6, sourceSize: CGSize(width: 48, height: 48)))
        for icon in try #require(parseAniStructure(patched)).icons {
            let entries = try #require(parseIconDirectory(icon)).entries
            #expect(entries.map(\.hotspotX) == [8, 16, 12])
            #expect(entries.map(\.hotspotY) == [4, 8, 6])
        }
    }

    @Test("多档 ANI 按 seq 重复播放，rate 按播放步骤匹配")
    func repeatSequence() throws {
        var data = try WindowsCursorEncoder.aniFile(frames: makeTwoFrames(), hotspotX: 21, hotspotY: 15,
                                                    sizes: [32, 64], delaysMs: [100, 100])
        data.setLEUInt32(3, at: 20 + 8) // anih.nSteps
        data.setLEUInt32(3, at: 20 + 32) // AF_ICON | AF_SEQUENCE
        for (id, values) in [("seq ", [1, 0, 1]), ("rate", [3, 6, 12])] {
            data.append(Data(id.utf8))
            data.appendLEUInt32(12)
            for value in values { data.appendLEUInt32(UInt32(value)) }
        }
        data.setLEUInt32(UInt32(data.count - 8), at: 4)
        let parsed = try parseAniData(data, url: nil, name: "Busy")
        #expect(parsed.cursorSize == "64x64")
        #expect(parsed.hotspotX == 21 && parsed.hotspotY == 15)
        #expect(parsed.frameDelaysMs == [50, 100, 200])
        let colors = try splitFrames(from: parsed.image, frameCount: parsed.frameCount).map {
            try pixel($0, x: 1, y: 1).b
        }
        #expect(colors == [255, 0, 255])
    }

    @Test("独立 Windows 导出保留高清档、备用状态和动画，包内尺寸仍精简")
    func standaloneVariants() throws {
        let sandbox = try TempThemesSandbox()
        let frames = [try makeSolidFrame(side: 192, red: 1, green: 0, blue: 0),
                      try makeSolidFrame(side: 192, red: 0, green: 0, blue: 1)]
        let sizes = [64, 96, 128, 192]
        let ani = try WindowsCursorEncoder.aniFile(frames: frames, hotspotX: 21, hotspotY: 39,
                                                   sizes: sizes, delaysMs: [50, 200])
        let cur = try WindowsCursorEncoder.curFile(image: frames[0], hotspotX: 21, hotspotY: 39, sizes: sizes)
        let source = try sandbox.makeSourceFolder(named: "Variants", files: ["Wait.ani": ani, "Wait.cur": cur])
        let name = try #require(try sandbox.library.importTheme(from: source))
        let folder = sandbox.library.resolveThemeFolder(named: name)
        let inside = folder.appendingPathComponent("Windows/Busy.ani")
        let compact = try Data(contentsOf: inside)
        let compactFrames = try #require(parseAniStructure(compact)).icons
        #expect(parseIconDirectory(compactFrames[0])?.entries.map(\.width) == [32, 48, 64])
        let destination = sandbox.root.appendingPathComponent("export")
        try PoiV2Finalizer.exportWindows(folder: folder, themeName: name, to: destination)
        #expect(try Data(contentsOf: inside) == compact)
        let main = try Data(contentsOf: destination.appendingPathComponent("Busy.ani"))
        let alt = try Data(contentsOf: destination.appendingPathComponent("Busy 2.cur"))
        let expected = [32, 48, 64, 96, 128, 192]
        #expect(parseIconDirectory(alt)?.entries.map(\.width) == expected)
        for icon in try #require(parseAniStructure(main)).icons {
            #expect(parseIconDirectory(icon)?.entries.map(\.width) == expected)
        }
        let parsed = try parseAniData(main, url: nil, name: "Busy")
        #expect(parsed.frameDelaysMs == [50, 200])
        #expect(parsed.hotspotX == 21 && parsed.hotspotY == 39)
    }

    // MARK: CUR 多尺寸编码

    @Test("生成的 CUR 能被现有 parseCurData 读回")
    func curReadsBackWithExistingParser() throws {
        let frame = try makeTransparentRightHalfFrame(side: 64)
        let data = try WindowsCursorEncoder.curFile(image: frame,
                                                    hotspotX: 10,
                                                    hotspotY: 20,
                                                    sizes: [32, 48, 64])
        let parsed = try parseCurData(data, url: nil, name: "Normal")
        #expect(parsed.frameCount == 1)
        #expect(parsed.isAnimated == false)
        // 解析器选取最大有效档及对应热点。
        #expect(parsed.cursorSize == "64x64")
        #expect(parsed.hotspotX == 10)
        #expect(parsed.hotspotY == 20)

        // 右半透明由 AND 掩码表达，解析后 alpha 必须为 0。
        let transparent = try pixel(parsed.image, x: 63, y: 5)
        #expect(transparent.a == 0)
        let opaque = try pixel(parsed.image, x: 5, y: 5)
        #expect(opaque.a == 255)
        #expect(opaque.r > 200)
    }

    @Test("热点按档位缩放，原尺寸档保持原值")
    func scalesHotspotPerSide() throws {
        let frame = try makeSolidFrame(side: 64, red: 0, green: 1, blue: 0)
        let data = try WindowsCursorEncoder.curFile(image: frame,
                                                    hotspotX: 10,
                                                    hotspotY: 20,
                                                    sizes: [32, 48, 64])
        let directory = try #require(parseIconDirectory(data))
        let hotspots = directory.entries.map { ($0.hotspotX, $0.hotspotY) }
        #expect(hotspots[0] == (5, 10))   // 32 档：10×32/64 = 5，20×32/64 = 10
        #expect(hotspots[1] == (8, 15))   // 48 档：7.5 → 8（四舍五入），15
        #expect(hotspots[2] == (10, 20))  // 64 档：原样
    }

    @Test("热点缩放后夹取到 [0, side-1]")
    func clampsHotspotToIconBounds() throws {
        let frame = try makeSolidFrame(side: 64, red: 0, green: 1, blue: 0)
        let data = try WindowsCursorEncoder.curFile(image: frame,
                                                    hotspotX: 63,
                                                    hotspotY: 63,
                                                    sizes: [32])
        let directory = try #require(parseIconDirectory(data))
        // 63×32/64 = 31.5 → 四舍五入 32，必须夹回 31。
        #expect(directory.entries[0].hotspotX == 31)
        #expect(directory.entries[0].hotspotY == 31)

        let parsed = try parseCurData(data, url: nil, name: "Normal")
        #expect(parsed.hotspotX == 31)
        #expect(parsed.hotspotY == 31)
    }

    @Test("画布小于所有档位时仍生成一档画布原尺寸")
    func smallCanvasStillProducesOneIcon() throws {
        let frame = try makeSolidFrame(side: 24, red: 1, green: 1, blue: 0)
        let data = try WindowsCursorEncoder.curFile(image: frame,
                                                    hotspotX: 3,
                                                    hotspotY: 7,
                                                    sizes: [32, 48, 64])
        let directory = try #require(parseIconDirectory(data))
        #expect(directory.entries.count == 1)
        #expect(directory.entries[0].width == 24)
        #expect(directory.entries[0].height == 24)
        #expect(directory.entries[0].hotspotX == 3)
        #expect(directory.entries[0].hotspotY == 7)
    }

    @Test("档位等于源像素时直接使用原帧，像素保持原样")
    func nativeSizeKeepsOriginalPixels() throws {
        // 左半红、右半蓝：若发生重采样，边界两侧会出现混合色。
        let frame = try makeHalfFrame(side: 32)
        let data = try WindowsCursorEncoder.curFile(image: frame,
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    sizes: [32])
        let directory = try #require(parseIconDirectory(data))
        let entry = directory.entries[0]
        let segment = data.subdata(in: entry.offset..<(entry.offset + entry.byteCount))
        let image = try decodeBmpCursorData(segment, width: entry.width, height: entry.height)

        let left = try pixel(image, x: 3, y: 3)
        #expect(left.a == 255)
        #expect(left.r == 255)
        #expect(left.g == 0)
        #expect(left.b == 0)

        let right = try pixel(image, x: 28, y: 3)
        #expect(right.a == 255)
        #expect(right.r == 0)
        #expect(right.b == 255)
    }


    // MARK: ANI 多尺寸编码

    private func makeTwoFrames() throws -> [NSImage] {
        [
            try makeSolidFrame(side: 64, red: 1, green: 0, blue: 0),
            try makeSolidFrame(side: 64, red: 0, green: 0, blue: 1),
        ]
    }

    @Test("生成的 ANI 能被现有 parseAniData 读回：帧数、尺寸、热点、帧间隔")
    func aniReadsBackWithExistingParser() throws {
        let data = try WindowsCursorEncoder.aniFile(frames: try makeTwoFrames(),
                                                    hotspotX: 10,
                                                    hotspotY: 20,
                                                    sizes: [32, 48, 64],
                                                    delaysMs: [100, 100])
        let parsed = try parseAniData(data, url: nil, name: "Busy")
        #expect(parsed.isAnimated)
        #expect(parsed.frameCount == 2)
        #expect(parsed.cursorSize == "64x64")
        #expect(parsed.hotspotX == 10)
        #expect(parsed.hotspotY == 20)

        let duration = try #require(parsed.frameDurationMs)
        #expect(abs(duration - 100.0) < 0.01)
        let fps = try #require(parsed.fps)
        #expect(abs(fps - 10.0) < 0.01)
    }

    @Test("每个 icon chunk 是含全部尺寸档的完整 CUR")
    func iconChunksAreCompleteMultiSizeCur() throws {
        let data = try WindowsCursorEncoder.aniFile(frames: try makeTwoFrames(),
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    sizes: [32, 64],
                                                    delaysMs: [100, 100])
        let ani = try #require(parseAniStructure(data))
        #expect(ani.riffSize == data.count - 8)
        #expect(ani.icons.count == 2)

        for icon in ani.icons {
            // icon chunk 内容必须以 ICONDIR 开头（现有 parseAniData 正是这样读的）
            let directory = try #require(parseIconDirectory(icon))
            #expect(directory.type == 2)
            #expect(directory.entries.map(\.width) == [32, 64])
            #expect(directory.entries.map(\.height) == [32, 64])

            // 目录项 + 图像段必须正好铺满整个 icon chunk。
            let firstOffset = 6 + 16 * directory.entries.count
            #expect(directory.entries.first?.offset == firstOffset)
            let last = directory.entries[directory.entries.count - 1]
            #expect(last.offset + last.byteCount == icon.count)
        }
    }

    @Test("anih 字段符合 ANI 规范（cbSize/nFrames/nSteps/iDispRate/fl）")
    func anihFields() throws {
        let data = try WindowsCursorEncoder.aniFile(frames: try makeTwoFrames(),
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    sizes: [32, 48],
                                                    delaysMs: [100, 100])
        let ani = try #require(parseAniStructure(data))
        let anih = try #require(ani.chunks.first(where: { $0.id == "anih" })?.payload)
        #expect(anih.count == 36)
        #expect(Int(anih.readLEUInt32(at: 0)) == 36)  // cbSize
        #expect(Int(anih.readLEUInt32(at: 4)) == 2)   // nFrames
        #expect(Int(anih.readLEUInt32(at: 8)) == 2)   // nSteps（没有 seq 时 = 帧数）
        #expect(Int(anih.readLEUInt32(at: 12)) == 0)  // iWidth：按 icon 自身尺寸
        #expect(Int(anih.readLEUInt32(at: 16)) == 0)  // iHeight
        #expect(Int(anih.readLEUInt32(at: 28)) == 6)  // iDispRate：100ms ≈ 6 jiffy
        #expect(Int(anih.readLEUInt32(at: 32)) == 1)  // fl = 1（ICON）
    }

    @Test("各帧间隔不同时写 rate chunk，读回每一步时长及平均帧间隔")
    func writesRateChunkForUnevenDelays() throws {
        let data = try WindowsCursorEncoder.aniFile(frames: try makeTwoFrames(),
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    sizes: [32],
                                                    delaysMs: [100, 200])
        let ani = try #require(parseAniStructure(data))
        let rate = try #require(ani.chunks.first(where: { $0.id == "rate" })?.payload)
        #expect(rate.count == 8)
        #expect(Int(rate.readLEUInt32(at: 0)) == 6)   // 100ms
        #expect(Int(rate.readLEUInt32(at: 4)) == 12)  // 200ms

        let parsed = try parseAniData(data, url: nil, name: "Busy")
        #expect(parsed.frameCount == 2)
        let duration = try #require(parsed.frameDurationMs)
        #expect(abs(duration - 150.0) < 0.01)
        #expect(parsed.frameDelaysMs == [100, 200])
    }

    @Test("各帧间隔相同时不写 rate chunk")
    func skipsRateChunkForEvenDelays() throws {
        let data = try WindowsCursorEncoder.aniFile(frames: try makeTwoFrames(),
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    sizes: [32],
                                                    delaysMs: [50, 50])
        let ani = try #require(parseAniStructure(data))
        #expect(ani.chunks.contains { $0.id == "rate" } == false)
        // 50ms → round(50/16.667) = 3 jiffy
        let anih = try #require(ani.chunks.first(where: { $0.id == "anih" })?.payload)
        #expect(Int(anih.readLEUInt32(at: 28)) == 3)
    }

    @Test("jiffy 换算：最小 1，四舍五入到 1/60 秒")
    func jiffyConversion() {
        #expect(WindowsCursorEncoder.jiffy(forMilliseconds: 100) == 6)
        #expect(WindowsCursorEncoder.jiffy(forMilliseconds: 200) == 12)
        #expect(WindowsCursorEncoder.jiffy(forMilliseconds: 33.4) == 2)
        #expect(WindowsCursorEncoder.jiffy(forMilliseconds: 16.667) == 1)
        #expect(WindowsCursorEncoder.jiffy(forMilliseconds: 8) == 1)
        #expect(WindowsCursorEncoder.jiffy(forMilliseconds: 0) == 1)
        #expect(WindowsCursorEncoder.jiffy(forMilliseconds: -5) == 1)
        #expect(WindowsCursorEncoder.jiffies(forDelaysMs: [100, 200]) == [6, 12])
    }

    @Test("帧延时数量与帧数不符时回退到 100ms")
    func mismatchedDelayCountFallsBack() throws {
        let data = try WindowsCursorEncoder.aniFile(frames: try makeTwoFrames(),
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    sizes: [32],
                                                    delaysMs: [100])
        let anih = try #require(parseAniStructure(data)?.chunks.first(where: { $0.id == "anih" })?.payload)
        #expect(Int(anih.readLEUInt32(at: 28)) == 6)
    }

    @Test("帧尺寸不一致或没有帧时抛出明确错误")
    func rejectsInvalidFrames() throws {
        let small = try makeSolidFrame(side: 32, red: 1, green: 0, blue: 0)
        let large = try makeSolidFrame(side: 64, red: 0, green: 0, blue: 1)
        #expect(throws: WindowsCursorEncoderError.frameSizeMismatch) {
            _ = try WindowsCursorEncoder.aniFile(frames: [small, large],
                                                 hotspotX: 0,
                                                 hotspotY: 0,
                                                 sizes: [32],
                                                 delaysMs: [100, 100])
        }
        #expect(throws: WindowsCursorEncoderError.emptyFrames) {
            _ = try WindowsCursorEncoder.aniFile(frames: [],
                                                 hotspotX: 0,
                                                 hotspotY: 0,
                                                 sizes: [32],
                                                 delaysMs: [])
        }
    }

    // MARK: 导出目录

    @Test("目录结构：每个状态一个文件 + install.inf + README.txt")
    func directoryStructure() throws {
        try withTemporaryDirectory { root in
            let exportDirectory = root.appendingPathComponent("Windows", isDirectory: true)
            let states = [
                try makeDisplayItem(id: "Normal", side: 64, frameCount: 1, hotspotX: 5, hotspotY: 7),
                try makeDisplayItem(id: "Busy", side: 64, frameCount: 3, hotspotX: 10, hotspotY: 20, fps: 10),
                try makeDisplayItem(id: "Text", side: 32, frameCount: 1),
            ]
            let summary = try WindowsCursorThemeExporter.export(states: states,
                                                                themeName: "测试主题",
                                                                to: exportDirectory)

            let files = Set(try FileManager.default.contentsOfDirectory(atPath: exportDirectory.path))
            #expect(files == ["Normal.cur", "Busy.ani", "Text.cur", "install.inf", "README.txt"])
            #expect(summary.directory == exportDirectory)
            #expect(summary.cursorFileCount == 3)

            var cursorBytes = 0
            for fileName in ["Normal.cur", "Busy.ani", "Text.cur"] {
                cursorBytes += try Data(contentsOf: exportDirectory.appendingPathComponent(fileName)).count
            }
            #expect(summary.totalBytes == cursorBytes)

            // 多尺寸档：64 画布 → 32/48/64；32 画布 → 只有 32 一档。
            let normalData = try Data(contentsOf: exportDirectory.appendingPathComponent("Normal.cur"))
            let normalDirectory = try #require(parseIconDirectory(normalData))
            #expect(normalDirectory.entries.map(\.width) == [32, 48, 64])

            let textData = try Data(contentsOf: exportDirectory.appendingPathComponent("Text.cur"))
            let textDirectory = try #require(parseIconDirectory(textData))
            #expect(textDirectory.entries.map(\.width) == [32])

            // 现有解析器能直接从磁盘读回（CUR 与 ANI 两种）。
            let parsedNormal = try parseCurFile(url: exportDirectory.appendingPathComponent("Normal.cur"),
                                                name: "Normal")
            #expect(parsedNormal.frameCount == 1)
            #expect(parsedNormal.isAnimated == false)
            #expect(parsedNormal.cursorSize == "64x64")
            #expect(normalDirectory.entries[0].hotspotX == 3)
            #expect(normalDirectory.entries[0].hotspotY == 4)
            #expect(parsedNormal.hotspotX == 5)
            #expect(parsedNormal.hotspotY == 7)
            // 64 档保留原始热点
            #expect(normalDirectory.entries[2].hotspotX == 5)
            #expect(normalDirectory.entries[2].hotspotY == 7)

            let parsedBusy = try parseAniFile(url: exportDirectory.appendingPathComponent("Busy.ani"),
                                              name: "Busy")
            #expect(parsedBusy.frameCount == 3)
            #expect(parsedBusy.isAnimated)
            #expect(parsedBusy.cursorSize == "64x64")
            #expect(parsedBusy.hotspotX == 10)
            #expect(parsedBusy.hotspotY == 20)
            let duration = try #require(parsedBusy.frameDurationMs)
            #expect(abs(duration - 100.0) < 0.01)

            // install.inf：现有解析器能读回「文件 → 规范状态」映射。
            let inf = try parseInfFile(exportDirectory.appendingPathComponent("install.inf"))
            #expect(inf["normal"] == "Normal")
            #expect(inf["busy"] == "Busy")
            #expect(inf["text"] == "Text")

            // install.inf 沿用现有生成器：UTF-16LE + BOM。
            let infData = try Data(contentsOf: exportDirectory.appendingPathComponent("install.inf"))
            #expect(Array(infData.prefix(2)) == [0xFF, 0xFE])

            // README.txt：两种安装方式都写了、能被 UTF-8 读出、带主题名。
            let readme = try readUTF8(exportDirectory.appendingPathComponent("README.txt"))
            #expect(readme.contains("右键 install.inf"))
            #expect(readme.contains("管理员"))
            #expect(readme.contains("辅助功能"))
            #expect(readme.contains("其他鼠标指针设置"))
            #expect(readme.contains("浏览"))
            #expect(readme.contains("测试主题"))
        }
    }

    @Test("单帧状态生成 .cur，多帧状态生成 .ani")
    func singleFrameUsesCurAndMultiFrameUsesAni() throws {
        try withTemporaryDirectory { root in
            let exportDirectory = root.appendingPathComponent("Windows", isDirectory: true)
            let states = [
                try makeDisplayItem(id: "Normal", side: 32, frameCount: 1),
                try makeDisplayItem(id: "Busy", side: 32, frameCount: 2, fps: 6),
                try makeDisplayItem(id: "Precision", side: 32, frameCount: 2, fps: 6),
            ]
            _ = try WindowsCursorThemeExporter.export(states: states,
                                                      themeName: "主题",
                                                      to: exportDirectory)
            let files = Set(try FileManager.default.contentsOfDirectory(atPath: exportDirectory.path))
            #expect(files.contains("Normal.cur"))
            #expect(files.contains("Busy.ani"))
            #expect(files.contains("Precision.ani"))
            #expect(files.contains("Normal.ani") == false)
            #expect(files.contains("Busy.cur") == false)

            // 帧数取真实帧数，不信任 isAnimated 标记。
            let parsed = try parseAniFile(url: exportDirectory.appendingPathComponent("Busy.ani"),
                                          name: "Busy")
            #expect(parsed.frameCount == 2)
        }
    }

    @Test("sizes 参数生效：只写指定档位")
    func respectsCustomSizes() throws {
        try withTemporaryDirectory { root in
            let exportDirectory = root.appendingPathComponent("Windows", isDirectory: true)
            let states = [
                try makeDisplayItem(id: "Normal", side: 64, frameCount: 1),
                try makeDisplayItem(id: "Text", side: 32, frameCount: 1),
            ]
            _ = try WindowsCursorThemeExporter.export(states: states,
                                                      themeName: "主题",
                                                      to: exportDirectory,
                                                      sizes: [48, 96])
            let normalData = try Data(contentsOf: exportDirectory.appendingPathComponent("Normal.cur"))
            let normalDirectory = try #require(parseIconDirectory(normalData))
            #expect(normalDirectory.entries.map(\.width) == [48])

            // 32 画布小于 48/96，退化为画布原尺寸一档。
            let textData = try Data(contentsOf: exportDirectory.appendingPathComponent("Text.cur"))
            let textDirectory = try #require(parseIconDirectory(textData))
            #expect(textDirectory.entries.map(\.width) == [32])
        }
    }

    @Test("frameDelaysMs 优先，其次 1000/fps，最后 100ms")
    func delayFallbacks() throws {
        let withDelays = try makeDisplayItem(id: "Busy", side: 32, frameCount: 2,
                                             fps: 20, frameDelaysMs: [100, 200])
        #expect(WindowsCursorThemeExporter.resolvedDelays(for: withDelays) == [100, 200])

        let withFPS = try makeDisplayItem(id: "Busy", side: 32, frameCount: 2, fps: 10)
        #expect(WindowsCursorThemeExporter.resolvedDelays(for: withFPS) == [100, 100])

        let withoutTiming = try makeDisplayItem(id: "Busy", side: 32, frameCount: 2)
        #expect(WindowsCursorThemeExporter.resolvedDelays(for: withoutTiming) == [100, 100])

        // 数组长度与帧数不符时视为没有，回退 fps。
        let mismatched = try makeDisplayItem(id: "Busy", side: 32, frameCount: 3,
                                             fps: 10, frameDelaysMs: [100])
        #expect(WindowsCursorThemeExporter.resolvedDelays(for: mismatched) == [100, 100, 100])

        // 逐帧延时真的写进 ANI（jiffy 换算后再解析回来）。
        try withTemporaryDirectory { root in
            let exportDirectory = root.appendingPathComponent("Windows", isDirectory: true)
            _ = try WindowsCursorThemeExporter.export(states: [withDelays],
                                                      themeName: "主题",
                                                      to: exportDirectory)
            let aniData = try Data(contentsOf: exportDirectory.appendingPathComponent("Busy.ani"))
            let ani = try #require(parseAniStructure(aniData))
            let rate = try #require(ani.chunks.first(where: { $0.id == "rate" })?.payload)
            #expect(Int(rate.readLEUInt32(at: 0)) == 6)
            #expect(Int(rate.readLEUInt32(at: 4)) == 12)
        }
    }

    @Test("两次导出字节完全一致（确定性）")
    func exportIsDeterministic() throws {
        try withTemporaryDirectory { root in
            let states = [
                try makeDisplayItem(id: "Text", side: 32, frameCount: 1),
                try makeDisplayItem(id: "Busy", side: 64, frameCount: 2, hotspotX: 3, hotspotY: 4,
                                    frameDelaysMs: [80, 120]),
                try makeDisplayItem(id: "Normal", side: 64, frameCount: 1, hotspotX: 10, hotspotY: 12),
            ]
            let directoryA = root.appendingPathComponent("A", isDirectory: true)
            let directoryB = root.appendingPathComponent("B", isDirectory: true)
            _ = try WindowsCursorThemeExporter.export(states: states, themeName: "主题", to: directoryA)
            _ = try WindowsCursorThemeExporter.export(states: states.reversed(), themeName: "主题", to: directoryB)

            let filesA = Set(try FileManager.default.contentsOfDirectory(atPath: directoryA.path))
            let filesB = Set(try FileManager.default.contentsOfDirectory(atPath: directoryB.path))
            #expect(filesA == filesB)
            for fileName in filesA {
                let dataA = try Data(contentsOf: directoryA.appendingPathComponent(fileName))
                let dataB = try Data(contentsOf: directoryB.appendingPathComponent(fileName))
                #expect(dataA == dataB, "\(fileName) 两次导出不一致")
            }
        }
    }

    @Test("重复状态的同名文件只保留规范名那个")
    func duplicateStatesKeepCanonicalFile() throws {
        try withTemporaryDirectory { root in
            let exportDirectory = root.appendingPathComponent("Windows", isDirectory: true)
            let states = [
                try makeDisplayItem(id: "Normal 2", side: 32, frameCount: 2, fps: 6),
                try makeDisplayItem(id: "Normal", side: 32, frameCount: 1),
            ]
            let summary = try WindowsCursorThemeExporter.export(states: states,
                                                                themeName: "主题",
                                                                to: exportDirectory)
            #expect(summary.cursorFileCount == 1)
            let files = Set(try FileManager.default.contentsOfDirectory(atPath: exportDirectory.path))
            #expect(files.contains("Normal.cur"))
            #expect(files.contains("Normal.ani") == false)
            #expect(files.contains("Normal 2.cur") == false)

            let parsed = try parseCurFile(url: exportDirectory.appendingPathComponent("Normal.cur"),
                                          name: "Normal")
            #expect(parsed.frameCount == 1)
        }
    }

    @Test("文件名与主题名做非法字符清洗")
    func sanitizesNames() {
        #expect(WindowsCursorThemeExporter.cursorFileName(forState: "Normal", isAnimated: false) == "Normal.cur")
        #expect(WindowsCursorThemeExporter.cursorFileName(forState: "Busy", isAnimated: true) == "Busy.ani")
        #expect(WindowsCursorThemeExporter.cursorFileName(forState: "Diagonal1", isAnimated: false) == "Diagonal 1.cur")
        #expect(WindowsCursorThemeExporter.cursorFileName(forState: "Normal 2", isAnimated: false) == "Normal.cur")
        #expect(WindowsCursorThemeExporter.cursorFileName(forState: "Bad/State:Name", isAnimated: false) == "Bad-State-Name.cur")
        #expect(WindowsCursorThemeExporter.cursorFileName(forState: "CON", isAnimated: false) == "CON_.cur")

        #expect(WindowsCursorThemeExporter.sanitizedFileComponent("  Bad*Name?  ") == "Bad-Name-")
        #expect(WindowsCursorThemeExporter.sanitizedFileComponent("a/b") == "a-b")
        #expect(WindowsCursorThemeExporter.sanitizedThemeName("") == "MousePointer")
        #expect(WindowsCursorThemeExporter.sanitizedThemeName("   ") == "MousePointer")

        let sanitizedTheme = WindowsCursorThemeExporter.sanitizedThemeName("Bad/Theme: \"X\"")
        #expect(!sanitizedTheme.contains("/"))
        #expect(!sanitizedTheme.contains(":"))
        #expect(!sanitizedTheme.contains("\""))
        #expect(!sanitizedTheme.isEmpty)
    }

    @Test("主题名清洗后写进 install.inf")
    func sanitizedThemeNameGoesIntoInf() throws {
        try withTemporaryDirectory { root in
            let exportDirectory = root.appendingPathComponent("Windows", isDirectory: true)
            let states = [try makeDisplayItem(id: "Normal", side: 32, frameCount: 1)]
            _ = try WindowsCursorThemeExporter.export(states: states,
                                                      themeName: "Bad/Theme",
                                                      to: exportDirectory)
            let infText = try readInfText(exportDirectory.appendingPathComponent("install.inf"))
            let expected = WindowsCursorThemeExporter.sanitizedThemeName("Bad/Theme")
            #expect(infText.contains("SCHEME_NAME     = \"\(expected)\""))
            #expect(infText.contains("CUR_DIR         = \"Cursors\\\\\(expected)\""))
            #expect(infText.contains("Bad/Theme") == false)
        }
    }

    @Test("状态没有帧时抛出明确错误")
    func emptyStateThrows() throws {
        try withTemporaryDirectory { root in
            let exportDirectory = root.appendingPathComponent("Windows", isDirectory: true)
            let broken = CursorDisplayItem(
                id: "Normal",
                name: "Normal select",
                frames: [],
                frameCount: 0,
                frameDurationMs: nil,
                fps: nil,
                cursorSize: "32x32",
                hotspotX: 0,
                hotspotY: 0,
                isAnimated: false,
                image: nil,
                sourceURL: nil
            )
            #expect(throws: WindowsCursorThemeExporterError.noFrames("Normal")) {
                _ = try WindowsCursorThemeExporter.export(states: [broken],
                                                          themeName: "主题",
                                                          to: exportDirectory)
            }
        }
    }
}
