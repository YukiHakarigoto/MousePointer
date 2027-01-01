//
//  CursorTestFixtures.swift
//  MousePointerTests
//
//  测试数据构造：能通过解析器校验的真实 CUR / ANI 字节。
//

import Foundation
import AppKit
@testable import MousePointer

/// 构造一个最小可用的 32x32 32bpp CUR 文件
func makeCurData(width: Int = 32, height: Int = 32, hotspotX: Int = 5, hotspotY: Int = 7) -> Data {
    var data = Data()
    data.appendLEUInt16(0)          // reserved
    data.appendLEUInt16(2)          // type = cursor
    data.appendLEUInt16(1)          // image count

    let bmpHeader = makeBmpHeader(width: width, height: height)
    let xorRowSize = ((width * 4 + 3) / 4) * 4
    let andRowSize = ((width + 31) / 32) * 4
    let pixelBytes = xorRowSize * height
    let maskBytes = andRowSize * height
    let imageSize = bmpHeader.count + pixelBytes + maskBytes

    data.appendByte(UInt8(width))
    data.appendByte(UInt8(height))
    data.appendByte(0)
    data.appendByte(0)
    data.appendLEUInt16(UInt16(hotspotX))
    data.appendLEUInt16(UInt16(hotspotY))
    data.appendLEUInt32(UInt32(imageSize))
    data.appendLEUInt32(22)          // 图像数据偏移

    data.append(bmpHeader)
    data.append(Data(repeating: 0x80, count: pixelBytes))
    data.append(Data(repeating: 0, count: maskBytes))
    return data
}

/// BITMAPINFOHEADER，biHeight 为双倍高度（XOR + AND 掩码）
func makeBmpHeader(width: Int, height: Int) -> Data {
    var header = Data()
    header.appendLEUInt32(40)
    header.appendLEInt32(Int32(width))
    header.appendLEInt32(Int32(height * 2))
    header.appendLEUInt16(1)         // planes
    header.appendLEUInt16(32)        // bpp
    header.appendLEUInt32(0)         // compression
    header.appendLEUInt32(0)         // image size
    header.appendLEInt32(0)          // x ppm
    header.appendLEInt32(0)          // y ppm
    header.appendLEUInt32(0)         // colors used
    header.appendLEUInt32(0)         // important colors
    return header
}

/// 构造一个 2 帧、32x32 的 ANI 文件
func makeAniData(frameCount: Int = 2, jifRate: Int = 6) -> Data {
    var listContent = Data("fram".utf8)
    for _ in 0..<frameCount {
        let cursor = makeCurData()
        var iconChunk = Data("icon".utf8)
        iconChunk.appendLEUInt32(UInt32(cursor.count))
        iconChunk.append(cursor)
        listContent.append(iconChunk)
    }

    var anihData = Data()
    anihData.appendLEUInt32(36)
    anihData.appendLEUInt32(UInt32(frameCount))
    anihData.appendLEUInt32(UInt32(frameCount))
    anihData.appendLEUInt32(0)
    anihData.appendLEUInt32(0)
    anihData.appendLEUInt32(0)
    anihData.appendLEUInt32(0)
    anihData.appendLEUInt32(UInt32(jifRate))
    anihData.appendLEUInt32(1)

    var anihChunk = Data("anih".utf8)
    anihChunk.appendLEUInt32(UInt32(anihData.count))
    anihChunk.append(anihData)

    var listChunk = Data("LIST".utf8)
    listChunk.appendLEUInt32(UInt32(listContent.count))
    listChunk.append(listContent)

    var riff = Data("RIFF".utf8)
    riff.appendLEUInt32(UInt32(4 + anihChunk.count + listChunk.count))
    riff.append(Data("ACON".utf8))
    return riff + anihChunk + listChunk
}

// MARK: - 临时沙盒

/// 独立沙盒：在系统临时目录里建一个「假 Application Support」，
/// 让 CursorLibraryService 的 themesDirectory 落在这里，绝不碰用户真实数据。
final class TempThemesSandbox {
    /// 库根目录（模拟 Application Support/MousePointer/CursorThemes）
    let root: URL
    /// 放导入源文件的目录，刻意放在库目录之外，避免被当成主题
    private let workDir: URL
    let library: CursorLibraryService

    init() throws {
        let base = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointerThemeTests_\(UUID().uuidString)")
        root = base.appendingPathComponent("CursorThemes")
        workDir = base.appendingPathComponent("_work")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)

        library = CursorLibraryService(themesDirectoryOverride: root)
    }

    /// 造一个待导入的源文件夹；文件名 → 内容（Data）或 .cur/.ani 默认字节
    func makeSourceFolder(named name: String, files: [String: Data]) throws -> URL {
        // 必须用 directoryHint 标记为目录：导入流程靠 URL.hasDirectoryPath 区分文件夹与压缩包
        let folder = workDir.appending(path: name, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (filename, content) in files {
            try content.write(to: folder.appendingPathComponent(filename))
        }
        return folder
    }

    /// 造一个内容为真实 CUR/ANI 字节的源文件夹
    func makeCursorSourceFolder(named name: String, filenames: [String]) throws -> URL {
        var files: [String: Data] = [:]
        for filename in filenames {
            files[filename] = filename.lowercased().hasSuffix(".ani") ? makeAniData() : makeCurData()
        }
        return try makeSourceFolder(named: name, files: files)
    }

    /// 导入后主题所在的文件夹
    func themeFolder(_ name: String) -> URL {
        root.appendingPathComponent(name)
    }

    deinit {
        try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
    }
}
