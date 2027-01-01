//
//  UpdateService.swift
//  MousePointer
//
//  GitHub Releases 更新检查与非 Steam 版自动更新。
//  - 更新源：GitHub Releases（仓库地址可在 Info.plist 的 GitHubRepository 修改）
//  - Steam 版不检查更新，由 Steam 客户端负责
//  - 开发页可模拟各种更新状态，不访问网络、不替换 App
//

import Foundation
import Darwin
import AppKit
import Combine
import Security

// MARK: - 设置项

nonisolated let autoCheckForUpdatesKey = "AutoCheckForUpdates"
nonisolated let autoCheckForUpdatesDefault = true
nonisolated let updateLastCheckedAtKey = "UpdateLastCheckedAt"
nonisolated let pendingUpdateInfoKey = "PendingUpdateInfo"

nonisolated enum UpdateConfiguration {
    /// GitHub 仓库，格式 "owner/repo"。
    /// 可用 Info.plist 的 GitHubRepository 覆盖，测试时也可用环境变量。
    static var repository: String {
        if let env = ProcessInfo.processInfo.environment["MOUSEPOINTER_GITHUB_REPOSITORY"],
           !env.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return env.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let value = Bundle.main.object(forInfoDictionaryKey: "GitHubRepository") as? String,
           !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return "YukiHakarigoto/MousePointer"
    }

    static var latestReleaseAPIURL: URL? {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")
    }

    static var releasesPageURL: URL? {
        URL(string: "https://github.com/\(repository)/releases")
    }
}

// MARK: - 版本比较

nonisolated enum UpdateVersion {
    static func normalized(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        // 去掉 build metadata
        if let plus = value.firstIndex(of: "+") {
            value = String(value[..<plus])
        }
        return value
    }

    /// candidate 是否比 current 新
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) > 0
    }

    static func isNewerOrEqual(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) >= 0
    }

    /// 语义化版本比较：1.2.0 > 1.1.9；正式版 > 同版本预发布
    static func compare(_ lhs: String, _ rhs: String) -> Int {
        let left = parse(lhs)
        let right = parse(rhs)

        let mainCount = max(left.main.count, right.main.count)
        for index in 0..<mainCount {
            let l = index < left.main.count ? left.main[index] : 0
            let r = index < right.main.count ? right.main[index] : 0
            if l != r { return l < r ? -1 : 1 }
        }

        switch (left.pre, right.pre) {
        case (nil, nil): return 0
        case (nil, .some): return 1          // 1.0.0 > 1.0.0-beta
        case (.some, nil): return -1
        case let (.some(l), .some(r)):
            let count = max(l.count, r.count)
            for index in 0..<count {
                if index >= l.count { return -1 }
                if index >= r.count { return 1 }
                let lv = l[index]
                let rv = r[index]
                switch (Int(lv), Int(rv)) {
                case let (.some(ln), .some(rn)):
                    if ln != rn { return ln < rn ? -1 : 1 }
                case (.some, nil):
                    return -1                // 数字标识小于字母标识
                case (nil, .some):
                    return 1
                case (nil, nil):
                    if lv != rv { return lv < rv ? -1 : 1 }
                }
            }
            return 0
        }
    }

    private static func parse(_ raw: String) -> (main: [Int], pre: [String]?) {
        let normalized = normalized(raw)
        let parts = normalized.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let mainPart = String(parts.first ?? "")
        let prePart = parts.count > 1 ? String(parts[1]) : nil

        let main = mainPart.split(separator: ".").map { component -> Int in
            let digits = component.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
        let pre = prePart?.split(separator: ".").map(String.init)
        return (main, pre)
    }
}

// MARK: - 更新数据

nonisolated struct AppUpdate: Codable, Identifiable, Hashable, Sendable {
    let version: String
    let tagName: String
    let title: String
    let notes: String
    let pageURL: URL?
    let downloadURL: URL?
    let assetName: String?
    let publishedAt: Date?

    var id: String { "\(tagName)-\(version)" }
}

nonisolated enum UpdatePhase: Equatable, Sendable {
    case idle
    case checking
    case upToDate(Date)
    case available(AppUpdate)
    case downloading(progress: Double?)
    case installing
    case installed(String)
    case failed(String)
}

nonisolated enum UpdateError: LocalizedError {
    case unsupportedBuild
    case missingDownloadURL
    case invalidResponse
    case httpStatus(Int)
    case noAppInArchive
    case bundleIdentifierMismatch
    case versionNotNewer
    case cannotWriteApplicationFolder(String)

    var errorDescription: String? {
        switch self {
        case .unsupportedBuild:
            return L("Steam 版由 Steam 客户端负责更新。")
        case .missingDownloadURL:
            return L("这个版本没有可自动安装的 zip 包，请前往发布页手动下载。")
        case .invalidResponse:
            return L("GitHub 返回了无法识别的内容。")
        case .httpStatus(let code):
            return LF("GitHub 请求失败（HTTP %d）。", code)
        case .noAppInArchive:
            return L("更新包里没有找到 MousePointer.app。")
        case .bundleIdentifierMismatch:
            return L("更新包的 App 标识不匹配，已取消安装。")
        case .versionNotNewer:
            return L("更新包版本不高于当前版本，已取消安装。")
        case .cannotWriteApplicationFolder(let path):
            return LF("没有权限写入 %@，请把 App 放到可写位置或手动更新。", path)
        }
    }
}

// MARK: - GitHub Release

nonisolated struct GitHubAsset: Decodable, Sendable {
    let name: String
    let browserDownloadURL: URL
    let size: Int?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}

nonisolated struct GitHubReleasePayload: Decodable, Sendable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL?
    let publishedAt: Date?
    let assets: [GitHubAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case publishedAt = "published_at"
        case assets
    }

    /// 两端共用同一个 Release。缺少 macOS 包时只提供发布页链接。
    static func preferredZipAsset(from assets: [GitHubAsset]) -> GitHubAsset? {
        assets.first {
            let name = $0.name.lowercased()
            return name.hasPrefix("mousepointer-") && name.hasSuffix("-macos.zip")
        }
    }

    var appUpdate: AppUpdate {
        let version = UpdateVersion.normalized(tagName)
        let zip = Self.preferredZipAsset(from: assets)
        let displayTitle = (name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? name!
            : "MousePointer \(version)"
        return AppUpdate(version: version,
                         tagName: tagName,
                         title: displayTitle,
                         notes: body ?? "",
                         pageURL: htmlURL ?? UpdateConfiguration.releasesPageURL,
                         downloadURL: zip?.browserDownloadURL,
                         assetName: zip?.name,
                         publishedAt: publishedAt)
    }
}

nonisolated enum GitHubUpdateClient {
    static func latestRelease(session: URLSession = .shared) async throws -> AppUpdate {
        guard let url = UpdateConfiguration.latestReleaseAPIURL else {
            throw UpdateError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MousePointer", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw UpdateError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            throw UpdateError.httpStatus(http.statusCode)
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload = try decoder.decode(GitHubReleasePayload.self, from: data)
        guard !payload.tagName.isEmpty else { throw UpdateError.invalidResponse }
        return payload.appUpdate
    }
}

// MARK: - 下载与安装

nonisolated enum UpdateInstaller {
    /// 更新包必须满足已安装应用的签名身份要求。临时签名的开发构建请手动更新。
    static func matchesInstalledSignature(current: URL, candidate: URL) -> Bool {
        var original: SecStaticCode?
        var replacement: SecStaticCode?
        var requirement: SecRequirement?
        let flags = SecCSFlags(rawValue: 0)
        guard SecStaticCodeCreateWithPath(current as CFURL, flags, &original) == errSecSuccess,
              let original,
              SecCodeCopyDesignatedRequirement(original, flags, &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(candidate as CFURL, flags, &replacement) == errSecSuccess,
              let replacement else { return false }
        return SecStaticCodeCheckValidity(replacement, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), requirement) == errSecSuccess
    }

    /// 下载 zip 到临时目录
    static func download(from url: URL) async throws -> URL {
        let (temporaryURL, response) = try await URLSession.shared.download(from: url)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw UpdateError.invalidResponse
        }
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("MousePointerUpdate-\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: temporaryURL, to: destination)
        return destination
    }

    /// 校验后原子交换两个 App。交换失败时原应用保持原位。
    static func install(zipURL: URL,
                        currentAppURL: URL,
                        expectedBundleID: String?,
                        currentVersion: String) throws -> URL {
        let fileManager = FileManager.default
        // Unpack on the destination volume. A partial extraction never touches the installed app.
        let workDirectory = try fileManager.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                appropriateFor: currentAppURL, create: true)
        defer { try? fileManager.removeItem(at: workDirectory) }

        let extractDirectory = workDirectory.appendingPathComponent("extract", isDirectory: true)
        try run("/usr/bin/ditto", ["-x", "-k", zipURL.path, extractDirectory.path])

        guard let newApp = findApplication(in: extractDirectory) else {
            throw UpdateError.noAppInArchive
        }

        let newBundle = Bundle(url: newApp)
        if let expectedBundleID, newBundle?.bundleIdentifier != expectedBundleID {
            throw UpdateError.bundleIdentifierMismatch
        }
        let newVersion = (newBundle?.infoDictionary?["CFBundleShortVersionString"] as? String) ?? ""
        guard !newVersion.isEmpty,
              UpdateVersion.isNewerOrEqual(newVersion, than: currentVersion) else {
            throw UpdateError.versionNotNewer
        }

        guard matchesInstalledSignature(current: currentAppURL, candidate: newApp) else {
            throw UpdateError.bundleIdentifierMismatch
        }

        try exchangeApplications(current: currentAppURL, staged: newApp)
        // The old bundle is now in the temporary directory. Only discard it after the swap.
        try? fileManager.trashItem(at: newApp, resultingItemURL: nil)
        return currentAppURL
    }

    static func exchangeApplications(current: URL, staged: URL) throws {
        // No copy-in-place fallback on file systems without atomic exchange support.
        guard renamex_np(current.path, staged.path, UInt32(RENAME_SWAP)) == 0 else {
            throw UpdateError.cannotWriteApplicationFolder(current.deletingLastPathComponent().path)
        }
    }

    private static func findApplication(in directory: URL) -> URL? {
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(at: directory,
                                                      includingPropertiesForKeys: [.isDirectoryKey],
                                                      options: [.skipsHiddenFiles]) else {
            return nil
        }
        for case let url as URL in enumerator {
            guard url.pathExtension.lowercased() == "app" else { continue }
            if url.lastPathComponent == "__MACOSX" { continue }
            return url
        }
        return nil
    }

    private static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError.cannotWriteApplicationFolder(executable)
        }
    }

    /// 打开新版本并退出当前进程
    static func relaunch(appURL: URL) {
        let configuration = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                // 菜单栏模式会拦截普通 terminate（只隐藏窗口），
                // 自动更新重启必须强制退出旧实例，否则新旧版本会同时存在。
                AppDelegate.shouldForceTerminate = true
                NSApp.terminate(nil)
            }
        }
    }
}

// MARK: - 更新服务

@MainActor
final class UpdateService: ObservableObject {
    static let shared = UpdateService()

    static var isSupportedInThisBuild: Bool {
        #if STEAM_BUILD
        return false
        #else
        return true
        #endif
    }

    @Published private(set) var phase: UpdatePhase = .idle
    @Published private(set) var latestUpdate: AppUpdate?
    @Published private(set) var isSimulating = false
    @Published private(set) var lastCheckedAt: Date?

    private var isChecking = false
    private var simulationTask: Task<Void, Never>?

    private let autoCheckInterval: TimeInterval = 6 * 60 * 60

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var autoCheckEnabled: Bool {
        get { (UserDefaults.standard.object(forKey: autoCheckForUpdatesKey) as? Bool) ?? autoCheckForUpdatesDefault }
        set { UserDefaults.standard.set(newValue, forKey: autoCheckForUpdatesKey) }
    }

    var isCheckingForUpdates: Bool {
        if case .checking = phase { return true }
        return false
    }

    var canInstallAutomatically: Bool {
        guard let update = latestUpdate else { return false }
        return update.downloadURL != nil
    }

    /// 用于设置页/开发页的一行状态文本
    var phaseDescription: String {
        switch phase {
        case .idle:
            return L(isSimulating ? "未检查（模拟已结束）" : "未检查")
        case .checking:
            return L("正在连接 GitHub…")
        case .upToDate:
            return LF("已是最新版本 v%@", currentVersion)
        case .available(let update):
            return LF("发现新版本 v%@", update.version)
        case .downloading(let progress):
            if let progress {
                return LF("正在下载更新 %d%%", Int(progress * 100))
            }
            return L("正在下载更新…")
        case .installing:
            return L("正在安装，完成后会自动重启")
        case .installed(let version):
            return isSimulating
                ? LF("模拟完成：已安装 v%@（不会重启）", version)
                : LF("已安装 v%@，正在重启…", version)
        case .failed(let message):
            return LF("更新失败：%@", message)
        }
    }

    init() {
        UserDefaults.standard.register(defaults: [autoCheckForUpdatesKey: autoCheckForUpdatesDefault])

        if let interval = UserDefaults.standard.object(forKey: updateLastCheckedAtKey) as? TimeInterval {
            lastCheckedAt = Date(timeIntervalSince1970: interval)
        }

        // 上次发现的更新还在，且版本确实比当前新 → 启动后直接提示
        if Self.isSupportedInThisBuild,
           let data = UserDefaults.standard.data(forKey: pendingUpdateInfoKey),
           let saved = try? JSONDecoder().decode(AppUpdate.self, from: data) {
            if UpdateVersion.isNewer(saved.version, than: currentVersion) {
                latestUpdate = saved
                phase = .available(saved)
            } else {
                clearPendingUpdate()
            }
        }
    }

    /// 启动时调用：满足自动检查设置、且距上次检查超过间隔才请求网络
    func autoCheckIfEnabled() async {
        guard Self.isSupportedInThisBuild, autoCheckEnabled else { return }
        if let lastCheckedAt, Date().timeIntervalSince(lastCheckedAt) < autoCheckInterval {
            return
        }
        // 已有提示且刚检查过，就不重复打扰
        if latestUpdate != nil, let lastCheckedAt,
           Date().timeIntervalSince(lastCheckedAt) < autoCheckInterval {
            return
        }
        await checkForUpdates(manual: false)
    }

    func checkForUpdates(manual: Bool) async {
        guard Self.isSupportedInThisBuild else {
            if manual {
                phase = .failed(UpdateError.unsupportedBuild.localizedDescription)
            }
            return
        }
        guard !isChecking else { return }
        isChecking = true
        clearSimulationInternal()
        phase = .checking

        do {
            let update = try await GitHubUpdateClient.latestRelease()
            lastCheckedAt = Date()
            UserDefaults.standard.set(lastCheckedAt!.timeIntervalSince1970, forKey: updateLastCheckedAtKey)

            if UpdateVersion.isNewer(update.version, than: currentVersion) {
                latestUpdate = update
                phase = .available(update)
                savePendingUpdate(update)
            } else {
                latestUpdate = nil
                clearPendingUpdate()
                phase = manual ? .upToDate(Date()) : .idle
            }
        } catch {
            if manual {
                phase = .failed(error.localizedDescription)
            } else if let latestUpdate {
                // 后台检查失败不抹掉上次发现的更新
                phase = .available(latestUpdate)
            } else {
                phase = .idle
            }
        }
        isChecking = false
    }

    func downloadAndInstall() async {
        guard Self.isSupportedInThisBuild else {
            phase = .failed(UpdateError.unsupportedBuild.localizedDescription)
            return
        }
        guard let update = latestUpdate else { return }
        if isSimulating {
            await simulateDownloadAndInstall()
            return
        }
        guard let downloadURL = update.downloadURL else {
            phase = .failed(UpdateError.missingDownloadURL.localizedDescription)
            return
        }

        phase = .downloading(progress: nil)
        do {
            let zipURL = try await UpdateInstaller.download(from: downloadURL)
            phase = .installing

            let currentAppURL = Bundle.main.bundleURL
            let currentVersion = self.currentVersion
            let expectedBundleID = Bundle.main.bundleIdentifier
            let installedAppURL = try await Task.detached(priority: .userInitiated) {
                try UpdateInstaller.install(zipURL: zipURL,
                                            currentAppURL: currentAppURL,
                                            expectedBundleID: expectedBundleID,
                                            currentVersion: currentVersion)
            }.value

            clearPendingUpdate()
            phase = .installed(update.version)
            UpdateInstaller.relaunch(appURL: installedAppURL)
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    // MARK: 开发页模拟

    func simulateUpdateAvailable(version: String = "9.9.9") {
        simulationTask?.cancel()
        isSimulating = true
        let update = AppUpdate(
            version: version,
            tagName: "v\(version)",
            title: "MousePointer \(version)（测试模拟）",
            notes: """
            # 这是更新测试模拟

            - 侧边栏「关于」上方会出现更新提示
            - 设置页底部会显示更新状态
            - 打开更新弹窗可查看发布说明
            - 点击「下载并安装」只模拟进度，不会真的替换 App
            """,
            pageURL: UpdateConfiguration.releasesPageURL,
            downloadURL: URL(string: "https://example.com/MousePointer-\(version).zip"),
            assetName: "MousePointer-\(version).zip",
            publishedAt: Date()
        )
        latestUpdate = update
        phase = .available(update)
    }

    func simulateUpToDate() {
        simulationTask?.cancel()
        isSimulating = true
        latestUpdate = nil
        phase = .upToDate(Date())
    }

    func simulateFailure(message: String = "测试模拟：无法连接到 GitHub") {
        simulationTask?.cancel()
        isSimulating = true
        latestUpdate = nil
        phase = .failed(message)
    }

    func simulateDownloadAndInstall() async {
        guard isSimulating, let update = latestUpdate else { return }
        simulationTask?.cancel()
        phase = .downloading(progress: 0)
        for step in 1...24 {
            try? await Task.sleep(for: .milliseconds(80))
            if Task.isCancelled { return }
            phase = .downloading(progress: Double(step) / 24.0)
        }
        phase = .installing
        try? await Task.sleep(for: .milliseconds(900))
        guard !Task.isCancelled else { return }
        phase = .installed(update.version)
    }

    func clearSimulation() {
        simulationTask?.cancel()
        simulationTask = nil
        isSimulating = false
        latestUpdate = nil
        phase = .idle
    }

    func clearFailure() {
        if case .failed = phase {
            phase = latestUpdate.map { .available($0) } ?? .idle
        }
    }

    // MARK: 持久化

    private func savePendingUpdate(_ update: AppUpdate) {
        guard !isSimulating else { return }
        if let data = try? JSONEncoder().encode(update) {
            UserDefaults.standard.set(data, forKey: pendingUpdateInfoKey)
        }
    }

    private func clearPendingUpdate() {
        UserDefaults.standard.removeObject(forKey: pendingUpdateInfoKey)
    }

    private func clearSimulationInternal() {
        guard isSimulating else { return }
        simulationTask?.cancel()
        simulationTask = nil
        isSimulating = false
    }
}
