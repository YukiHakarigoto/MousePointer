//
//  LinuxXcursorExporterTests.swift
//  MousePointerTests
//
//  Linux 派生物：Xcursor 二进制结构、主题目录结构、热点/延时换算、确定性。
//
//  测试里的 Xcursor 解析器与帧构造都是**独立实现**的，
//  不复用被测的编码代码，避免"拿自己的输出验证自己的逻辑"。
//

import Testing
import Foundation
import AppKit
import CoreGraphics
@testable import MousePointer

// MARK: - 测试辅助：帧构造

private enum LinuxXcursorTestError: Error {
    case failed(String)
}

/// 用 CGContext 画一帧。CGContext 用户坐标原点在左下角（y 越大越靠上）。
private func makeLinuxFrame(width: Int,
                            height: Int,
                            drawing: (CGContext) -> Void) throws -> NSImage {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    guard let context = CGContext(data: nil,
                                  width: width,
                                  height: height,
                                  bitsPerComponent: 8,
                                  bytesPerRow: width * 4,
                                  space: colorSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw LinuxXcursorTestError.failed("无法创建 \(width)×\(height) 的 CGContext")
    }
    context.clear(CGRect(x: 0, y: 0, width: width, height: height))
    drawing(context)
    guard let cgImage = context.makeImage() else {
        throw LinuxXcursorTestError.failed("CGContext.makeImage 失败")
    }
    return NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
}

/// 纯色方帧
private func makeLinuxSolidFrame(side: Int,
                                 red: CGFloat,
                                 green: CGFloat,
                                 blue: CGFloat,
                                 alpha: CGFloat = 1) throws -> NSImage {
    try makeLinuxFrame(width: side, height: side) { context in
        context.setFillColor(CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    }
}

/// 左上角一块颜色、其余为背景色。用来验证像素的"首行为顶部"方向。
private func makeLinuxCornerFrame(side: Int,
                                  cornerSide: Int,
                                  background: (red: CGFloat, green: CGFloat, blue: CGFloat),
                                  corner: (red: CGFloat, green: CGFloat, blue: CGFloat)) throws -> NSImage {
    try makeLinuxFrame(width: side, height: side) { context in
        context.setFillColor(CGColor(srgbRed: background.red,
                                     green: background.green,
                                     blue: background.blue,
                                     alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.setFillColor(CGColor(srgbRed: corner.red,
                                     green: corner.green,
                                     blue: corner.blue,
                                     alpha: 1))
        // 用户坐标 y 越大越靠上 → 左上角是 y 从 height-cornerSide 到 height
        context.fill(CGRect(x: 0, y: side - cornerSide, width: cornerSide, height: cornerSide))
    }
}

private func makeLinuxTempDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("LinuxXcursorExporterTests_\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func makeLinuxItem(id: String,
                           frames: [NSImage],
                           fps: Double? = nil,
                           frameDelaysMs: [Double]? = nil,
                           frameDurationMs: Double? = nil,
                           hotspotX: Int = 0,
                           hotspotY: Int = 0) -> CursorDisplayItem {
    CursorDisplayItem(id: id,
                      name: id,
                      frames: frames,
                      frameCount: frames.count,
                      frameDurationMs: frameDurationMs,
                      fps: fps,
                      cursorSize: "\(frames.count)",
                      hotspotX: hotspotX,
                      hotspotY: hotspotY,
                      isAnimated: frames.count > 1,
                      image: frames.first,
                      sourceURL: nil,
                      frameDelaysMs: frameDelaysMs)
}

// MARK: - 测试辅助：Xcursor 解析（独立实现）

private struct LinuxXcursorTOCEntry {
    let type: UInt32
    let subtype: UInt32
    let position: UInt32
}

private struct LinuxXcursorImage {
    let headerSize: UInt32
    let type: UInt32
    let subtype: UInt32
    let version: UInt32
    let width: Int
    let height: Int
    let xhot: Int
    let yhot: Int
    let delay: UInt32
    let position: Int
    /// BGRA，A 预乘，首行是图像顶部
    let pixels: [UInt8]
}

private struct LinuxXcursorLayout {
    let headerSize: UInt32
    let version: UInt32
    let toc: [LinuxXcursorTOCEntry]
    let images: [LinuxXcursorImage]
}

private func parseLinuxXcursor(_ data: Data) throws -> LinuxXcursorLayout {
    let bytes = [UInt8](data)
    guard bytes.count >= 16 else {
        throw LinuxXcursorTestError.failed("Xcursor 文件不足 16 字节：\(bytes.count)")
    }
    guard bytes[0] == 0x58, bytes[1] == 0x63, bytes[2] == 0x75, bytes[3] == 0x72 else {
        throw LinuxXcursorTestError.failed("magic 不是 Xcur")
    }

    func readUInt32(_ offset: Int) throws -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else {
            throw LinuxXcursorTestError.failed("读取越界：\(offset)（总长 \(bytes.count)）")
        }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }

    let headerSize = try readUInt32(4)
    let version = try readUInt32(8)
    let tocCount = Int(try readUInt32(12))
    guard tocCount >= 0, tocCount <= 1_000_000 else {
        throw LinuxXcursorTestError.failed("TOC 数量异常：\(tocCount)")
    }

    var toc: [LinuxXcursorTOCEntry] = []
    toc.reserveCapacity(tocCount)
    for index in 0..<tocCount {
        let offset = 16 + index * 12
        toc.append(LinuxXcursorTOCEntry(type: try readUInt32(offset),
                                        subtype: try readUInt32(offset + 4),
                                        position: try readUInt32(offset + 8)))
    }

    var images: [LinuxXcursorImage] = []
    images.reserveCapacity(tocCount)
    for entry in toc {
        let offset = Int(entry.position)
        let imageHeaderSize = try readUInt32(offset)
        let type = try readUInt32(offset + 4)
        let subtype = try readUInt32(offset + 8)
        let imageVersion = try readUInt32(offset + 12)
        let width = Int(try readUInt32(offset + 16))
        let height = Int(try readUInt32(offset + 20))
        let xhot = Int(try readUInt32(offset + 24))
        let yhot = Int(try readUInt32(offset + 28))
        let delay = try readUInt32(offset + 32)
        let pixelStart = offset + 36
        let pixelBytes = width * height * 4
        guard width > 0, height > 0, pixelStart >= 0, pixelStart + pixelBytes <= bytes.count else {
            throw LinuxXcursorTestError.failed("image chunk 像素越界：\(width)×\(height) @ \(pixelStart)")
        }
        images.append(LinuxXcursorImage(headerSize: imageHeaderSize,
                                        type: type,
                                        subtype: subtype,
                                        version: imageVersion,
                                        width: width,
                                        height: height,
                                        xhot: xhot,
                                        yhot: yhot,
                                        delay: delay,
                                        position: offset,
                                        pixels: Array(bytes[pixelStart..<(pixelStart + pixelBytes)])))
    }

    return LinuxXcursorLayout(headerSize: headerSize, version: version, toc: toc, images: images)
}

/// 取像素（x=0,y=0 是图像左上角）
private func linuxBGRA(_ image: LinuxXcursorImage, x: Int, y: Int) -> (b: Int, g: Int, r: Int, a: Int) {
    let offset = (y * image.width + x) * 4
    return (Int(image.pixels[offset]),
            Int(image.pixels[offset + 1]),
            Int(image.pixels[offset + 2]),
            Int(image.pixels[offset + 3]))
}

private func isLinuxColor(_ image: LinuxXcursorImage,
                          x: Int,
                          y: Int,
                          red: Int,
                          green: Int,
                          blue: Int,
                          alpha: Int = 255,
                          tolerance: Int = 1) -> Bool {
    let pixel = linuxBGRA(image, x: x, y: y)
    return abs(pixel.r - red) <= tolerance
        && abs(pixel.g - green) <= tolerance
        && abs(pixel.b - blue) <= tolerance
        && abs(pixel.a - alpha) <= tolerance
}

/// 递归读取一个导出目录：相对路径 → 文件字节
private func snapshotLinuxExport(in root: URL) throws -> [String: Data] {
    let fileManager = FileManager.default
    guard let enumerator = fileManager.enumerator(at: root,
                                                  includingPropertiesForKeys: [.isRegularFileKey]) else {
        return [:]
    }
    var snapshot: [String: Data] = [:]
    let rootPath = root.standardizedFileURL.path
    for case let url as URL in enumerator {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey])
        guard values.isRegularFile == true else { continue }
        var relativePath = url.standardizedFileURL.path
        if relativePath.hasPrefix(rootPath + "/") {
            relativePath = String(relativePath.dropFirst(rootPath.count + 1))
        }
        snapshot[relativePath] = try Data(contentsOf: url)
    }
    return snapshot
}

/// 在独立进程里跑 install.sh（XDG_DATA_HOME 指向临时目录，不碰真实家目录）
private func runLinuxInstallScript(_ scriptURL: URL, xdgDataHome: URL) throws -> Int32 {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [scriptURL.path]
    var environment = ProcessInfo.processInfo.environment
    environment["XDG_DATA_HOME"] = xdgDataHome.path
    process.environment = environment
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    process.waitUntilExit()
    return process.terminationStatus
}

// MARK: - 测试

@Suite("Linux Xcursor 导出器")
struct LinuxXcursorExporterTests {

    // MARK: 二进制结构

    @Test("xcursorData：文件头、TOC 与 image chunk 字段符合 Xcursor 格式")
    func xcursorBinaryStructure() throws {
        let frame0 = try makeLinuxCornerFrame(side: 24,
                                              cornerSide: 4,
                                              background: (1, 0, 0),
                                              corner: (0, 0, 1))
        let frame1 = try makeLinuxSolidFrame(side: 24, red: 0, green: 1, blue: 0)
        let data = try LinuxCursorExporter.xcursorData(frames: [frame0, frame1],
                                                       nominalSize: 24,
                                                       hotspotX: 5,
                                                       hotspotY: 7,
                                                       delaysMs: [100, 250])
        let parsed = try parseLinuxXcursor(data)

        // 文件头 16B
        #expect(parsed.headerSize == 16)
        #expect(parsed.version == 0x0001_0000)
        #expect(parsed.toc.count == 2)

        // TOC 每项 12B：chunk 类型 + nominal + 绝对偏移
        let expectedTOCStart = 16 + 2 * 12
        #expect(parsed.toc[0].type == 0xFFFD_0002)
        #expect(parsed.toc[1].type == 0xFFFD_0002)
        #expect(parsed.toc[0].subtype == 24)
        #expect(parsed.toc[1].subtype == 24)
        #expect(parsed.toc[0].position == UInt32(expectedTOCStart))
        // 第二个 chunk 紧接在第一个 image chunk 之后：36B 头 + 24*24*4 像素
        #expect(parsed.toc[1].position == UInt32(expectedTOCStart + 36 + 24 * 24 * 4))
        #expect(parsed.images.count == 2)
        for (index, image) in parsed.images.enumerated() {
            #expect(image.position == Int(parsed.toc[index].position))
            #expect(image.headerSize == 36)
            #expect(image.type == 0xFFFD_0002)
            #expect(image.subtype == 24)
            #expect(image.version == 1)
            #expect(image.width == 24)
            #expect(image.height == 24)
            #expect(image.xhot == 5)
            #expect(image.yhot == 7)
        }
        #expect(parsed.images[0].delay == 100)
        #expect(parsed.images[1].delay == 250)

        // 像素方向：首行是图像顶部；左上角是蓝色块，其余为红底
        #expect(isLinuxColor(parsed.images[0], x: 0, y: 0, red: 0, green: 0, blue: 255),
                "左上角应为蓝色块")
        #expect(isLinuxColor(parsed.images[0], x: 23, y: 0, red: 255, green: 0, blue: 0),
                "右上角应为红色背景")
        #expect(isLinuxColor(parsed.images[0], x: 0, y: 23, red: 255, green: 0, blue: 0),
                "左下角应为红色背景（不是蓝色块，说明首行确实是顶部）")
        // 第二帧纯绿
        #expect(isLinuxColor(parsed.images[1], x: 12, y: 12, red: 0, green: 255, blue: 0),
                "第二帧应为纯绿")
    }

    @Test("Xcursor 像素为 BGRA 小端且 alpha 预乘")
    func pixelChannelOrderAndPremultipliedAlpha() throws {
        // 三个纯色帧分别验证 B/G/R 通道顺序（若写成 RGBA，红蓝会对调）
        let red = try makeLinuxSolidFrame(side: 8, red: 1, green: 0, blue: 0)
        let green = try makeLinuxSolidFrame(side: 8, red: 0, green: 1, blue: 0)
        let blue = try makeLinuxSolidFrame(side: 8, red: 0, green: 0, blue: 1)
        let data = try LinuxCursorExporter.xcursorData(frames: [red, green, blue],
                                                       nominalSize: 8,
                                                       hotspotX: 0,
                                                       hotspotY: 0,
                                                       delaysMs: [40, 40, 40])
        let parsed = try parseLinuxXcursor(data)
        #expect(parsed.images.count == 3)

        let redPixel = linuxBGRA(parsed.images[0], x: 4, y: 4)
        #expect(redPixel.b <= 1 && redPixel.g <= 1 && redPixel.r >= 254 && redPixel.a >= 254,
                "红色应为 BGRA=(0,0,255,255)，实际 \(redPixel)")
        let greenPixel = linuxBGRA(parsed.images[1], x: 4, y: 4)
        #expect(greenPixel.b <= 1 && greenPixel.g >= 254 && greenPixel.r <= 1 && greenPixel.a >= 254,
                "绿色应为 BGRA=(0,255,0,255)，实际 \(greenPixel)")
        let bluePixel = linuxBGRA(parsed.images[2], x: 4, y: 4)
        #expect(bluePixel.b >= 254 && bluePixel.g <= 1 && bluePixel.r <= 1 && bluePixel.a >= 254,
                "蓝色应为 BGRA=(255,0,0,255)，实际 \(bluePixel)")

        // 50% alpha 的红色：预乘后 R≈A≈128；未预乘的话 R 会是 255
        let halfRed = try makeLinuxSolidFrame(side: 8, red: 1, green: 0, blue: 0, alpha: 0.5)
        let halfData = try LinuxCursorExporter.xcursorData(frames: [halfRed],
                                                           nominalSize: 8,
                                                           hotspotX: 0,
                                                           hotspotY: 0,
                                                           delaysMs: [40])
        let halfParsed = try parseLinuxXcursor(halfData)
        let halfPixel = linuxBGRA(halfParsed.images[0], x: 4, y: 4)
        #expect(abs(halfPixel.a - 128) <= 4,
                "半透明帧的 alpha 应约为 128，实际 \(halfPixel)")
        #expect(abs(halfPixel.r - 128) <= 6,
                "预乘后红通道应约为 alpha（未预乘会是 255），实际 \(halfPixel)")
        #expect(halfPixel.g <= 2 && halfPixel.b <= 2,
                "红色帧不应有绿/蓝通道，实际 \(halfPixel)")
    }

    @Test("热点按画布→nominal 比例缩放并夹取")
    func hotspotScalingAndClamping() throws {
        let canvas48 = try makeLinuxSolidFrame(side: 48, red: 1, green: 0, blue: 0)

        // 48 → 24：比例 0.5
        var parsed = try parseLinuxXcursor(
            try LinuxCursorExporter.xcursorData(frames: [canvas48],
                                                nominalSize: 24,
                                                hotspotX: 10,
                                                hotspotY: 30,
                                                delaysMs: [50])
        )
        #expect(parsed.images[0].width == 24)
        #expect(parsed.images[0].xhot == 5)
        #expect(parsed.images[0].yhot == 15)

        // 四舍五入（.rounded() 远离零）：2.5 → 3、3.5 → 4
        parsed = try parseLinuxXcursor(
            try LinuxCursorExporter.xcursorData(frames: [canvas48],
                                                nominalSize: 24,
                                                hotspotX: 5,
                                                hotspotY: 7,
                                                delaysMs: [50])
        )
        #expect(parsed.images[0].xhot == 3)
        #expect(parsed.images[0].yhot == 4)

        // 越界：夹到 0...nominal-1
        parsed = try parseLinuxXcursor(
            try LinuxCursorExporter.xcursorData(frames: [canvas48],
                                                nominalSize: 24,
                                                hotspotX: 1000,
                                                hotspotY: -50,
                                                delaysMs: [50])
        )
        #expect(parsed.images[0].xhot == 23)
        #expect(parsed.images[0].yhot == 0)

        // 上采样 8 → 24：热点同步放大 3 倍
        let canvas8 = try makeLinuxSolidFrame(side: 8, red: 0, green: 1, blue: 0)
        parsed = try parseLinuxXcursor(
            try LinuxCursorExporter.xcursorData(frames: [canvas8],
                                                nominalSize: 24,
                                                hotspotX: 6,
                                                hotspotY: 2,
                                                delaysMs: [50])
        )
        #expect(parsed.images[0].xhot == 18)
        #expect(parsed.images[0].yhot == 6)
    }

    // MARK: 延时

    @Test("延时回退：frameDelaysMs → 1000/fps → 100ms")
    func delayFallbacks() throws {
        let frames = try (0..<3).map { _ in
            try makeLinuxSolidFrame(side: 8, red: 1, green: 0, blue: 0)
        }

        // 1) 逐帧延时优先于 fps
        let perFrame = makeLinuxItem(id: "Normal", frames: frames, fps: 20, frameDelaysMs: [40, 60, 80])
        #expect(LinuxCursorExporter.delaysMs(for: perFrame) == [40, 60, 80])

        // 2) 无逐帧延时 → 1000/fps
        let fpsOnly = makeLinuxItem(id: "Normal", frames: frames, fps: 20)
        #expect(LinuxCursorExporter.delaysMs(for: fpsOnly) == [50, 50, 50])
        let fpsEight = makeLinuxItem(id: "Normal", frames: frames, fps: 8)
        #expect(LinuxCursorExporter.delaysMs(for: fpsEight) == [125, 125, 125])

        // 3) 两者都没有 → 100ms
        let neither = makeLinuxItem(id: "Normal", frames: frames)
        #expect(LinuxCursorExporter.delaysMs(for: neither) == [100, 100, 100])

        // 空数组视为没有
        let emptyDelays = makeLinuxItem(id: "Normal", frames: frames, fps: 8, frameDelaysMs: [])
        #expect(LinuxCursorExporter.delaysMs(for: emptyDelays) == [125, 125, 125])

        // 非法 fps（0 / NaN）回退到 100ms
        let zeroFPS = makeLinuxItem(id: "Normal", frames: frames, fps: 0)
        #expect(LinuxCursorExporter.delaysMs(for: zeroFPS) == [100, 100, 100])
        let nanFPS = makeLinuxItem(id: "Normal", frames: frames, fps: Double.nan)
        #expect(LinuxCursorExporter.delaysMs(for: nanFPS) == [100, 100, 100])

        // 逐帧延时短于帧数：用最后一个值补齐
        let shortDelays = makeLinuxItem(id: "Normal", frames: frames, frameDelaysMs: [30])
        #expect(LinuxCursorExporter.delaysMs(for: shortDelays) == [30, 30, 30])

        // 没有帧：空数组
        #expect(LinuxCursorExporter.delaysMs(for: makeLinuxItem(id: "Normal", frames: [])).isEmpty)
    }

    @Test("Xcursor 延时按毫秒取整、最小 1ms")
    func delayRoundingAndMinimum() throws {
        let frames = try (0..<3).map { _ in
            try makeLinuxSolidFrame(side: 8, red: 0, green: 0, blue: 1)
        }
        let data = try LinuxCursorExporter.xcursorData(frames: frames,
                                                       nominalSize: 8,
                                                       hotspotX: 0,
                                                       hotspotY: 0,
                                                       delaysMs: [16.4, 16.6, 0.2])
        let parsed = try parseLinuxXcursor(data)
        #expect(parsed.images.map { Int($0.delay) } == [16, 17, 1])

        let negative = try LinuxCursorExporter.xcursorData(frames: [frames[0]],
                                                           nominalSize: 8,
                                                           hotspotX: 0,
                                                           hotspotY: 0,
                                                           delaysMs: [-5])
        let negativeParsed = try parseLinuxXcursor(negative)
        #expect(negativeParsed.images[0].delay == 1)

        // 非法值兜底
        #expect(LinuxCursorExporter.delayMilliseconds(Double.nan) == 1)
        #expect(LinuxCursorExporter.delayMilliseconds(0) == 1)
        #expect(LinuxCursorExporter.delayMilliseconds(16.6) == 17)
    }

    // MARK: 角色映射

    @Test("状态 → Xcursor 角色映射覆盖设计文档 §9")
    func roleMapping() throws {
        // 主名 + 关键别名（与《设计-poi-v2格式》§9 的表逐条对照）
        let expected: [String: (primary: String, aliases: [String])] = [
            "Normal":       ("left_ptr", ["default", "arrow", "top_left_arrow"]),
            "Text":         ("xterm", ["text", "ibeam"]),
            "Busy":         ("watch", ["wait"]),
            "Precision":    ("cross", ["crosshair"]),
            "Alternate":    ("up_arrow", ["center_ptr"]),
            "Diagonal1":    ("nwse-resize", ["top_left_corner", "fd_double_arrow"]),
            "Diagonal2":    ("nesw-resize", ["top_right_corner", "bd_double_arrow"]),
            "Horizontal":   ("ew-resize", ["sb_h_double_arrow", "h_double_arrow"]),
            "Vertical":     ("ns-resize", ["sb_v_double_arrow", "v_double_arrow"]),
            "Move":         ("fleur", ["move", "size_all"]),
            "Unavailable":  ("not-allowed", ["crossed_circle", "no-drop"]),
            "Link":         ("hand2", ["pointer", "hand"]),
            "Working":      ("progress", ["left_ptr_watch", "half-busy"]),
            "Help":         ("question_arrow", ["help", "whats_this"]),
            "Location":     ("pin", ["location"]),
            "Person":       ("person", []),
            "Handwriting":  ("pencil", ["draft", "pen"]),
            "ZoomIn":       ("zoom-in", []),
            "ZoomOut":      ("zoom-out", []),
            "Copy":         ("copy", []),
            "Grab":         ("openhand", ["grab"]),
            "Grabbing":     ("closedhand", ["grabbing"]),
            "Cell":         ("cell", ["plus", "cross_reverse"]),
            "VerticalText": ("vertical-text", []),
        ]
        #expect(expected.count == 24)

        for (state, expectedRole) in expected {
            let role = try #require(LinuxCursorTheme.role(forState: state), "缺少状态「\(state)」的映射")
            #expect(role.primary == expectedRole.primary, "「\(state)」主名不对")
            #expect(role.aliases == expectedRole.aliases, "「\(state)」别名不对")
        }

        // 无映射的状态
        #expect(LinuxCursorTheme.role(forState: "不存在的状态") == nil)

        // 重复序号 / 旧别名也能映射回规范角色
        #expect(LinuxCursorTheme.role(forState: "Normal 2")?.primary == "left_ptr")
        #expect(LinuxCursorTheme.role(forState: "Normal select")?.primary == "left_ptr")
        #expect(LinuxCursorTheme.role(forState: "IBeam")?.primary == "xterm")
        #expect(LinuxCursorTheme.role(forState: "SizeAll")?.primary == "fleur")
        #expect(LinuxCursorTheme.role(forState: "AppStarting")?.primary == "progress")
    }

    @Test("nominal 尺寸档只生成 GNOME 默认的 24")
    func nominalSizes() {
        #expect(LinuxCursorTheme.nominalSizes == [24])
        #expect(LinuxCursorExporter.nominalSizes == [24])
    }

    // MARK: 目录名清洗

    @Test("主题目录名清洗去掉 / : 控制字符与首尾空白、点号")
    func themeDirectoryNameSanitizing() {
        #expect(LinuxCursorTheme.sanitizedThemeDirectoryName("  My: Theme/Test.  ") == "My ThemeTest")
        #expect(LinuxCursorTheme.sanitizedThemeDirectoryName("Bad\nName\tX") == "BadNameX")
        #expect(LinuxCursorTheme.sanitizedThemeDirectoryName("...hidden...") == "hidden")
        #expect(LinuxCursorTheme.sanitizedThemeDirectoryName("正常主题") == "正常主题")
        #expect(LinuxCursorTheme.sanitizedThemeDirectoryName("///:::") == LinuxCursorTheme.fallbackThemeDirectoryName)
        #expect(LinuxCursorTheme.sanitizedThemeDirectoryName("") == LinuxCursorTheme.fallbackThemeDirectoryName)
        #expect(LinuxCursorTheme.sanitizedThemeDirectoryName(". . .") == LinuxCursorTheme.fallbackThemeDirectoryName)
    }

    // MARK: 导出目录结构

    @Test("export：目录结构、别名硬拷贝、index.theme 与安装脚本")
    func exportDirectoryStructure() throws {
        let base = try makeLinuxTempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let exportRoot = base.appendingPathComponent("Linux", isDirectory: true)

        let normalFrame0 = try makeLinuxCornerFrame(side: 16,
                                                    cornerSide: 4,
                                                    background: (1, 0, 0),
                                                    corner: (0, 0, 1))
        let normalFrame1 = try makeLinuxSolidFrame(side: 16, red: 0, green: 1, blue: 0)
        let states = [
            makeLinuxItem(id: "Normal",
                          frames: [normalFrame0, normalFrame1],
                          hotspotX: 4,
                          hotspotY: 8),
            makeLinuxItem(id: "Text",
                          frames: [try makeLinuxSolidFrame(side: 16, red: 0, green: 0, blue: 1)]),
            makeLinuxItem(id: "ZoomIn",
                          frames: [try makeLinuxSolidFrame(side: 16, red: 1, green: 1, blue: 0)]),
            // 没有 Xcursor 角色的状态应被跳过
            makeLinuxItem(id: "没有映射的状态",
                          frames: [try makeLinuxSolidFrame(side: 16, red: 0, green: 0, blue: 0)]),
        ]

        let themeName = "测试/主题: v1"
        let sanitized = "测试主题 v1"
        let summary = try LinuxCursorExporter.export(states: states, themeName: themeName, to: exportRoot)
        let themeDirectory = exportRoot.appendingPathComponent(sanitized, isDirectory: true)
        let cursorsDirectory = themeDirectory.appendingPathComponent("cursors", isDirectory: true)

        #expect(summary.themeDirectory.standardizedFileURL == themeDirectory.standardizedFileURL)
        #expect(summary.cursorCount == 3, "只有 3 个状态有角色映射")

        // 根目录：安装说明 + 安装脚本 + 主题目录
        let fileManager = FileManager.default
        #expect(fileManager.fileExists(atPath: exportRoot.appendingPathComponent("install.sh").path))
        #expect(fileManager.fileExists(atPath: exportRoot.appendingPathComponent("安装说明.txt").path))
        #expect(fileManager.fileExists(atPath: themeDirectory.appendingPathComponent("index.theme").path))

        // cursors/：主名 + 关键别名（硬拷贝）
        let expectedNames = ["left_ptr", "default", "arrow", "top_left_arrow",
                             "xterm", "text", "ibeam",
                             "zoom-in"].sorted()
        let writtenNames = try fileManager.contentsOfDirectory(atPath: cursorsDirectory.path).sorted()
        #expect(writtenNames == expectedNames, "cursors/ 内容不对：\(writtenNames)")

        let leftPtrData = try Data(contentsOf: cursorsDirectory.appendingPathComponent("left_ptr"))
        #expect(!leftPtrData.isEmpty)
        for alias in ["default", "arrow", "top_left_arrow"] {
            let aliasData = try Data(contentsOf: cursorsDirectory.appendingPathComponent(alias))
            #expect(aliasData == leftPtrData, "\(alias) 应与 left_ptr 逐字节一致")
        }
        let xtermData = try Data(contentsOf: cursorsDirectory.appendingPathComponent("xterm"))
        for alias in ["text", "ibeam"] {
            let aliasData = try Data(contentsOf: cursorsDirectory.appendingPathComponent(alias))
            #expect(aliasData == xtermData, "\(alias) 应与 xterm 逐字节一致")
        }
        let zoomInData = try Data(contentsOf: cursorsDirectory.appendingPathComponent("zoom-in"))
        #expect(!zoomInData.isEmpty)

        // index.theme：固定格式，Name 保留原主题名
        let indexTheme = try String(contentsOf: themeDirectory.appendingPathComponent("index.theme"),
                                    encoding: .utf8)
        #expect(indexTheme == "[Icon Theme]\nName=\(themeName)\nComment=MousePointer cursor theme\nInherits=Adwaita\n",
                "index.theme 内容不对：\(indexTheme)")

        // install.sh：用 dirname 定位自身、复制到 XDG 图标目录、xdg-open
        let scriptURL = exportRoot.appendingPathComponent("install.sh")
        let script = try String(contentsOf: scriptURL, encoding: .utf8)
        #expect(script.hasPrefix("#!/bin/sh"))
        #expect(script.contains("dirname"))
        #expect(script.contains("${XDG_DATA_HOME:-$HOME/.local/share}/icons"))
        #expect(script.contains("cp -R"))
        #expect(script.contains("xdg-open"))
        #expect(script.contains(sanitized))
        #expect(!script.contains(base.path), "install.sh 不应写死生成者机器上的路径")
        let attributes = try fileManager.attributesOfItem(atPath: scriptURL.path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect((permissions & 0o111) != 0, "install.sh 应带可执行位")

        // 安装说明.txt：目标路径 + GNOME/KDE 入口
        let instructions = try String(contentsOf: exportRoot.appendingPathComponent("安装说明.txt"),
                                      encoding: .utf8)
        #expect(instructions.contains("~/.local/share/icons"))
        #expect(instructions.contains("XDG_DATA_HOME"))
        #expect(instructions.contains("bash install.sh"))
        #expect(instructions.contains("GNOME"))
        #expect(instructions.contains("KDE"))
        #expect(instructions.contains(sanitized))
        #expect(!instructions.contains(base.path))

        // Summary.totalBytes 统计所有鼠标指针文件（含硬拷贝别名）的真实占用
        let cursorBytes = try expectedNames.reduce(0) { sum, name in
            let url = cursorsDirectory.appendingPathComponent(name)
            let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey])
            #expect(values.isSymbolicLink != true)
            return sum + (values.fileSize ?? 0)
        }
        #expect(summary.totalBytes == cursorBytes)

        // 解析 left_ptr：2 条 TOC（1 档 × 2 帧）
        let parsed = try parseLinuxXcursor(leftPtrData)
        #expect(parsed.images.map { Int($0.subtype) } == [24, 24])
        #expect(parsed.toc[0].position == UInt32(16 + 2 * 12))
        for image in parsed.images {
            #expect(image.width == Int(image.subtype))
            #expect(image.height == Int(image.subtype))
            // 画布 16、热点 (4,8) → nominal 24 下热点为 (6, 12)
            #expect(image.xhot == Int(image.subtype) / 4, "nominal \(image.subtype) 的 xhot 不对")
            #expect(image.yhot == Int(image.subtype) / 2, "nominal \(image.subtype) 的 yhot 不对")
            #expect(image.delay == 100, "没有逐帧延时也没有 fps 时应写 100ms")
        }
        // 第一帧（nominal 24）左上角是蓝块，第二帧纯绿
        #expect(isLinuxColor(parsed.images[0], x: 0, y: 0, red: 0, green: 0, blue: 255),
                "Normal 第一帧左上角应为蓝色")
        #expect(isLinuxColor(parsed.images[1], x: 12, y: 12, red: 0, green: 255, blue: 0),
                "Normal 第二帧应为纯绿")

        // 单帧状态只有 1 条 TOC
        let parsedSingle = try parseLinuxXcursor(xtermData)
        #expect(parsedSingle.images.map { Int($0.subtype) } == [24])
    }

    @Test("export 会清掉同名主题里上一次导出的旧角色文件")
    func exportReplacesStaleCursorFiles() throws {
        let base = try makeLinuxTempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }

        let frame = try makeLinuxSolidFrame(side: 16, red: 1, green: 0, blue: 0)
        _ = try LinuxCursorExporter.export(
            states: [makeLinuxItem(id: "Normal", frames: [frame]),
                     makeLinuxItem(id: "Text", frames: [frame])],
            themeName: "Theme",
            to: base
        )
        let cursors = base.appendingPathComponent("Theme/cursors", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: cursors.appendingPathComponent("left_ptr").path))

        let summary = try LinuxCursorExporter.export(
            states: [makeLinuxItem(id: "ZoomIn", frames: [frame])],
            themeName: "Theme",
            to: base
        )
        #expect(summary.cursorCount == 1)
        let remaining = try FileManager.default.contentsOfDirectory(atPath: cursors.path).sorted()
        #expect(remaining == ["zoom-in"], "旧角色文件应被清掉，实际 \(remaining)")
    }

    @Test("export 确定性：同样输入的两次导出逐字节一致")
    func exportIsDeterministic() throws {
        let base = try makeLinuxTempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }

        let frame0 = try makeLinuxCornerFrame(side: 24,
                                              cornerSide: 6,
                                              background: (0, 1, 0),
                                              corner: (1, 0, 1))
        let frame1 = try makeLinuxSolidFrame(side: 24, red: 0, green: 0, blue: 1)
        let states = [
            makeLinuxItem(id: "Normal", frames: [frame0, frame1], hotspotX: 6, hotspotY: 18),
            makeLinuxItem(id: "Busy", frames: [frame1], fps: 12),
            makeLinuxItem(id: "Copy", frames: [frame0], frameDelaysMs: [33]),
            makeLinuxItem(id: "VerticalText", frames: [frame0]),
        ]

        let rootA = base.appendingPathComponent("A/Linux", isDirectory: true)
        let rootB = base.appendingPathComponent("B/Linux", isDirectory: true)
        let themeName = "确定 主题"

        let summaryA = try LinuxCursorExporter.export(states: states, themeName: themeName, to: rootA)
        let summaryB = try LinuxCursorExporter.export(states: states, themeName: themeName, to: rootB)
        // themeDirectory 在两个导出根下必然不同，比较其余字段与目录名
        #expect(summaryA.cursorCount == summaryB.cursorCount)
        #expect(summaryA.totalBytes == summaryB.totalBytes)
        #expect(summaryA.themeDirectory.lastPathComponent == summaryB.themeDirectory.lastPathComponent)

        let snapshotA = try snapshotLinuxExport(in: rootA)
        let snapshotB = try snapshotLinuxExport(in: rootB)
        #expect(snapshotA.keys.sorted() == snapshotB.keys.sorted(), "两次导出的文件列表不一致")
        for key in snapshotA.keys.sorted() {
            #expect(snapshotA[key] == snapshotB[key], "文件 \(key) 两次导出字节不一致")
        }

        // 重复导出到同一目录：字节仍一致（覆盖写 + 清理旧文件不会引入差异）
        let again = try LinuxCursorExporter.export(states: states, themeName: themeName, to: rootA)
        #expect(again == summaryA)
        let snapshotAgain = try snapshotLinuxExport(in: rootA)
        for key in snapshotA.keys.sorted() {
            #expect(snapshotAgain[key] == snapshotA[key], "重复导出后 \(key) 字节变了")
        }

        // 状态传入顺序不影响结果（内部按展示顺序排序）
        let rootC = base.appendingPathComponent("C/Linux", isDirectory: true)
        let reversed = Array(states.reversed())
        let summaryC = try LinuxCursorExporter.export(states: reversed, themeName: themeName, to: rootC)
        #expect(summaryC.cursorCount == summaryA.cursorCount)
        #expect(summaryC.totalBytes == summaryA.totalBytes)
        let snapshotC = try snapshotLinuxExport(in: rootC)
        #expect(snapshotC.keys.sorted() == snapshotA.keys.sorted())
        for key in snapshotA.keys.sorted() {
            #expect(snapshotC[key] == snapshotA[key], "换顺序后 \(key) 字节变了")
        }
    }

    @Test("没有可映射状态时仍产出主题骨架")
    func exportWithOnlyUnmappedStates() throws {
        let base = try makeLinuxTempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }
        let frame = try makeLinuxSolidFrame(side: 16, red: 1, green: 0, blue: 0)
        let summary = try LinuxCursorExporter.export(
            states: [makeLinuxItem(id: "没有映射的状态", frames: [frame])],
            themeName: "空主题",
            to: base
        )
        #expect(summary.cursorCount == 0)
        #expect(summary.totalBytes == 0)

        let fileManager = FileManager.default
        let themeDirectory = base.appendingPathComponent("空主题", isDirectory: true)
        #expect(fileManager.fileExists(atPath: themeDirectory.appendingPathComponent("index.theme").path))
        let files = try fileManager.contentsOfDirectory(
            atPath: themeDirectory.appendingPathComponent("cursors").path
        )
        #expect(files.isEmpty)
    }

    @Test("非法输入抛出明确错误")
    func invalidInputThrows() throws {
        let frame8 = try makeLinuxSolidFrame(side: 8, red: 1, green: 0, blue: 0)
        let frame16 = try makeLinuxSolidFrame(side: 16, red: 0, green: 1, blue: 0)

        #expect(throws: LinuxXcursorExportError.emptyFrames) {
            _ = try LinuxCursorExporter.xcursorData(frames: [],
                                                    nominalSize: 24,
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    delaysMs: [])
        }
        #expect(throws: LinuxXcursorExportError.invalidNominalSize(0)) {
            _ = try LinuxCursorExporter.xcursorData(frames: [frame8],
                                                    nominalSize: 0,
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    delaysMs: [10])
        }
        #expect(throws: LinuxXcursorExportError.frameSizeMismatch) {
            _ = try LinuxCursorExporter.xcursorData(frames: [frame8, frame16],
                                                    nominalSize: 8,
                                                    hotspotX: 0,
                                                    hotspotY: 0,
                                                    delaysMs: [10, 10])
        }
    }

    // MARK: 安装脚本

    @Test("install.sh 能把主题复制到 XDG_DATA_HOME/icons")
    func installScriptCopiesTheme() throws {
        let base = try makeLinuxTempDirectory()
        defer { try? FileManager.default.removeItem(at: base) }

        let exportRoot = base.appendingPathComponent("Linux", isDirectory: true)
        let frame = try makeLinuxSolidFrame(side: 16, red: 1, green: 0, blue: 0)
        let themeName = "安装 测试"
        let summary = try LinuxCursorExporter.export(
            states: [makeLinuxItem(id: "Normal", frames: [frame])],
            themeName: themeName,
            to: exportRoot
        )

        let xdgDataHome = base.appendingPathComponent("xdg-data", isDirectory: true)
        try FileManager.default.createDirectory(at: xdgDataHome, withIntermediateDirectories: true)

        let status = try runLinuxInstallScript(exportRoot.appendingPathComponent("install.sh"),
                                               xdgDataHome: xdgDataHome)
        #expect(status == 0, "install.sh 退出码应为 0，实际 \(status)")

        let installed = xdgDataHome.appendingPathComponent("icons/\(themeName)", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: installed.appendingPathComponent("index.theme").path))
        #expect(FileManager.default.fileExists(atPath: installed.appendingPathComponent("cursors/left_ptr").path))
        #expect(summary.themeDirectory.standardizedFileURL
                == exportRoot.appendingPathComponent(themeName, isDirectory: true).standardizedFileURL)
    }
}
