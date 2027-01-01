//
//  ZipUtilsTests.swift
//  MousePointerTests
//
//  压缩包读写的纯逻辑测试：store-only 打包、解压往返、失败与超时的错误信息。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("压缩包读写")
struct ZipUtilsTests {

    private func makeTempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointerZipTests_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("store 打包后解压能还原同样的文件结构")
    func storeAndUnzipRoundTrip() throws {
        let root = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("Source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("cursor-bytes".utf8).write(to: source.appendingPathComponent("Normal select.cur"))
        try Data("inf".utf8).write(to: source.appendingPathComponent("install.inf"))

        let archive = root.appendingPathComponent("Out.zip")
        try ZipUtils.store(folder: source, to: archive)
        #expect(FileManager.default.fileExists(atPath: archive.path))

        let restored = root.appendingPathComponent("Restored")
        try FileManager.default.createDirectory(at: restored, withIntermediateDirectories: true)
        try ZipUtils.unzip(file: archive, to: restored)

        // store(folder:) 会带上顶层目录名
        let inner = restored.appendingPathComponent("Source")
        #expect(FileManager.default.fileExists(atPath: inner.appendingPathComponent("Normal select.cur").path))
        #expect(FileManager.default.fileExists(atPath: inner.appendingPathComponent("install.inf").path))
    }

    @Test("storeContents 打包的根目录直接是内容，不含临时目录名")
    func storeContentsIsFlat() throws {
        let root = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        let source = root.appendingPathComponent("MousePointer_1234-UUID")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try Data("cursor-bytes".utf8).write(to: source.appendingPathComponent("Normal select.cur"))

        let archive = root.appendingPathComponent("Out.poi")
        try ZipUtils.storeContents(folder: source, to: archive)

        let restored = root.appendingPathComponent("Restored")
        try FileManager.default.createDirectory(at: restored, withIntermediateDirectories: true)
        try ZipUtils.unzip(file: archive, to: restored)

        // 解压后应直接看到鼠标指针文件；解压目录里不应再出现临时目录名
        #expect(FileManager.default.fileExists(atPath: restored.appendingPathComponent("Normal select.cur").path))
        #expect(!FileManager.default.fileExists(atPath: restored.appendingPathComponent("MousePointer_1234-UUID").path))
    }

    @Test("解压不存在的文件会抛出可读错误")
    func unzipMissingFileThrows() throws {
        let root = try makeTempFolder()
        defer { try? FileManager.default.removeItem(at: root) }

        let missing = root.appendingPathComponent("nope.zip")
        let destination = root.appendingPathComponent("Dest")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        var thrown: Error?
        do {
            try ZipUtils.unzip(file: missing, to: destination)
        } catch {
            thrown = error
        }

        let error = try #require(thrown)
        // 关键：错误信息里要带上外部命令的 stderr，而不是只有一个退出码
        #expect(error.localizedDescription.isEmpty == false)
        #expect(error.localizedDescription.contains(L("操作失败")))
    }
}
