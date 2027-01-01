//
//  CrossPlatformFingerprintTests.swift
//  MousePointerTests
//
//  共享黄金向量见 Shared/Format/Fingerprints-v1.md。
//  Windows 同名测试必须产生完全一致的常量。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("跨平台内容/派生指纹 v1")
struct CrossPlatformFingerprintTests {
    private final class ResourceAnchor: NSObject {}

    private func writeFixture(to root: URL) throws -> [String: Any] {
        let url = try #require(Bundle(for: ResourceAnchor.self).url(forResource: "Fingerprint-v1", withExtension: "json"))
        let fixture = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let data = root.appendingPathComponent("MousePointer", isDirectory: true)
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)

        func bytes(_ key: String) throws -> Data {
            let encoded = try #require(fixture[key] as? String)
            return try #require(Data(base64Encoded: encoded))
        }
        let project = try #require(fixture["project"])
        try JSONSerialization.data(withJSONObject: project).write(to: root.appendingPathComponent("MousePointer.json"))
        try bytes("customCoverBase64").write(to: root.appendingPathComponent("custom-cover.bin"))
        for (key, name) in [("normal", "Normal"), ("text", "Text")] {
            let state = try #require(fixture[key])
            try JSONSerialization.data(withJSONObject: state).write(to: data.appendingPathComponent(name + ".json"))
            try bytes(key + "Base64").write(to: data.appendingPathComponent(name + ".png"))
        }
        return fixture
    }

    @Test("共享黄金向量：内容指纹与派生指纹")
    func goldenFingerprints() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let expected = try writeFixture(to: root)
        let content = try #require(expected["contentFingerprint"] as? String)
        let derived = try #require(expected["derivationFingerprint"] as? String)
        #expect(try PoiV2Store.contentFingerprint(folder: root) == content)
        #expect(try PoiV2Store.derivationHash(folder: root) == derived)
    }

    @Test("文件顺序与 JSON 排版不影响指纹")
    func formattingIndependent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try writeFixture(to: root)
        let before = try PoiV2Store.derivationHash(folder: root)
        let normalURL = root.appendingPathComponent("MousePointer/Normal.json")
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: normalURL))
        var pretty = JSONSerialization.WritingOptions.prettyPrinted
        pretty.insert(.sortedKeys)
        try JSONSerialization.data(withJSONObject: obj, options: pretty).write(to: normalURL)
        #expect(try PoiV2Store.derivationHash(folder: root) == before)
    }
}
