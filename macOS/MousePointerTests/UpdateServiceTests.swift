//
//  UpdateServiceTests.swift
//  MousePointerTests
//
//  更新检查：版本比较、GitHub Release 解析、安装包选择。
//

import Testing
import Foundation
@testable import MousePointer

@Suite("更新检查")
struct UpdateServiceTests {

    @Test("语义化版本比较")
    func versionComparison() {
        #expect(UpdateVersion.isNewer("1.2.0", than: "1.1.9"))
        #expect(UpdateVersion.isNewer("1.0.1", than: "1.0.0"))
        #expect(UpdateVersion.isNewer("1.0.0", than: "1.0.0-beta"))
        #expect(UpdateVersion.isNewer("1.0.0-beta.2", than: "1.0.0-beta.1"))
        #expect(!UpdateVersion.isNewer("1.0.0-beta", than: "1.0.0"))
        #expect(!UpdateVersion.isNewer("1.0.0", than: "1.0.0"))
        #expect(!UpdateVersion.isNewer("1.0", than: "1.0.0"))
        #expect(!UpdateVersion.isNewer("1.0.0", than: "1.0.1"))
        #expect(UpdateVersion.isNewer("2.0", than: "1.99.99"))
    }

    @Test("tag 归一化")
    func versionNormalization() {
        #expect(UpdateVersion.normalized(" v1.2.3 ") == "1.2.3")
        #expect(UpdateVersion.normalized("V2.0.0") == "2.0.0")
        #expect(UpdateVersion.normalized("1.2.3+42") == "1.2.3")
        #expect(UpdateVersion.normalized("1.2.3-beta+42") == "1.2.3-beta")
    }

    @Test("解析 GitHub Release 并选择 macOS zip")
    func decodesReleasePayload() throws {
        let json = """
        {
          "tag_name": "v1.4.0",
          "name": "MousePointer 1.4.0",
          "body": "更新内容",
          "html_url": "https://github.com/example/MousePointer/releases/tag/v1.4.0",
          "published_at": "2026-11-01T12:00:00Z",
          "assets": [
            { "name": "MousePointer-1.4.0.dmg", "browser_download_url": "https://example.com/a.dmg", "size": 1000 },
            { "name": "MousePointer-1.4.0.zip", "browser_download_url": "https://example.com/mac.zip", "size": 2000 },
            { "name": "MousePointer-1.4.0-macOS.zip", "browser_download_url": "https://example.com/mac-macOS.zip", "size": 3000 }
          ]
        }
        """.data(using: .utf8)!

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(GitHubReleasePayload.self, from: json)
        let update = payload.appUpdate

        #expect(update.version == "1.4.0")
        #expect(update.title == "MousePointer 1.4.0")
        #expect(update.downloadURL?.lastPathComponent == "mac-macOS.zip")
        #expect(update.assetName == "MousePointer-1.4.0-macOS.zip")
        #expect(update.publishedAt != nil)
    }

    @Test("没有 zip 时不自动下载")
    func noZipMeansNoDownload() {
        let assets = [
            GitHubAsset(name: "MousePointer.dmg",
                        browserDownloadURL: URL(string: "https://example.com/a.dmg")!,
                        size: 1)
        ]
        #expect(GitHubReleasePayload.preferredZipAsset(from: assets) == nil)
    }

    @Test("多个 zip 时优先名字带 mac 的")
    func prefersMacZip() {
        let assets = [
            GitHubAsset(name: "MousePointer.zip",
                        browserDownloadURL: URL(string: "https://example.com/generic.zip")!,
                        size: 1),
            GitHubAsset(name: "MousePointer-macOS.zip",
                        browserDownloadURL: URL(string: "https://example.com/mac.zip")!,
                        size: 2)
        ]
        #expect(GitHubReleasePayload.preferredZipAsset(from: assets)?.name == "MousePointer-macOS.zip")
    }

    @Test("只有 Windows 包或通用压缩包时不自动安装")
    func neverInstallsOtherPlatforms() {
        for name in ["MousePointer-1.0.0-Windows-x64.zip", "Source.zip", "MousePointer.zip", "Other-macOS.zip"] {
            let asset = GitHubAsset(name: name, browserDownloadURL: URL(string: "https://example.com/file.zip")!, size: 1)
            #expect(GitHubReleasePayload.preferredZipAsset(from: [asset]) == nil)
        }
    }

    @Test("未签名的文件不能用作更新包")
    func rejectsInvalidSignature() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data("unsigned".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(!UpdateInstaller.matchesInstalledSignature(current: Bundle.main.bundleURL, candidate: file))
    }

    @Test("使用模拟 GitHub API 检查双平台更新")
    func checksLatestReleaseOffline() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockReleaseProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let update = try await GitHubUpdateClient.latestRelease(session: session)
        #expect(update.version == "1.2.0")
        #expect(update.assetName == "MousePointer-1.2.0-macOS.zip")
    }
}

private final class MockReleaseProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url,
              url.absoluteString == "https://api.github.com/repos/\(UpdateConfiguration.repository)/releases/latest",
              request.value(forHTTPHeaderField: "Accept") == "application/vnd.github+json" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let body = """
        {"tag_name":"v1.2.0","assets":[
          {"name":"MousePointer-1.2.0-Windows-x64.zip","browser_download_url":"https://example.com/win.zip"},
          {"name":"MousePointer-1.2.0-macOS.zip","browser_download_url":"https://example.com/mac.zip"}
        ]}
        """
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("更新安装事务")
struct UpdateExchangeTests {
    @Test("交换成功后新旧内容完整，失败时旧版仍在原位")
    func atomicExchange() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let app = root.appendingPathComponent("鼠标指针.app")
        let staged = root.appendingPathComponent("Staged.app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        try Data([1]).write(to: app.appendingPathComponent("old"))
        #expect(throws: UpdateError.self) {
            try UpdateInstaller.exchangeApplications(current: app, staged: staged)
        }
        #expect(try Data(contentsOf: app.appendingPathComponent("old")) == Data([1]))
        try fm.createDirectory(at: staged, withIntermediateDirectories: false)
        try Data([2]).write(to: staged.appendingPathComponent("new"))
        try UpdateInstaller.exchangeApplications(current: app, staged: staged)
        #expect(try Data(contentsOf: app.appendingPathComponent("new")) == Data([2]))
        #expect(try Data(contentsOf: staged.appendingPathComponent("old")) == Data([1]))
        #expect(!fm.fileExists(atPath: app.appendingPathComponent("old").path))
    }

    @Test("更新压缩包损坏时保留正在使用的版本")
    func corruptArchive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let app = root.appendingPathComponent("Original.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        let zip = root.appendingPathComponent("broken.zip")
        try Data([0]).write(to: zip)
        let original = app.appendingPathComponent("original")
        try Data([42]).write(to: original)
        #expect(throws: (any Error).self) {
            _ = try UpdateInstaller.install(zipURL: zip, currentAppURL: app, expectedBundleID: nil, currentVersion: "1.0")
        }
        #expect(try Data(contentsOf: original) == Data([42]))
    }
}
