//
//  SteamService.swift
//  MousePointer
//
//  Steam 接入数据层。
//
//  关键设计（依据《Steam 创意工坊指南》，均已实测验证）：
//  1. 运行时动态加载 libsteam_api.dylib，绝不静态链接 —— 没有该库的机器照常运行。
//  2. 使用 SteamAPI_InitSafe 初始化。SteamAPI_InitFlat 在本机会 SIGSEGV（崩在 Steam 自己的
//     steamclient.dylib 内），与 App ID、是否打包成 .app 都无关，必须避开。
//  3. 初始化失败必须能给出可读原因，供界面展示。
//

import Foundation
import AppKit
import os

// MARK: - 函数指针类型

private typealias InitSafeFn    = @convention(c) () -> Int32
private typealias VoidFn        = @convention(c) () -> Void
private typealias GetIfaceFn    = @convention(c) () -> UnsafeMutableRawPointer?
private typealias BoolOnIfaceFn = @convention(c) (UnsafeMutableRawPointer?) -> Bool
private typealias BoolOnIfaceU32 = @convention(c) (UnsafeMutableRawPointer?, UInt32) -> Bool
private typealias BoolOnIface = @convention(c) (UnsafeMutableRawPointer?) -> Bool
private typealias UInt32OnIface = @convention(c) (UnsafeMutableRawPointer?) -> UInt32
private typealias UInt64OnIface = @convention(c) (UnsafeMutableRawPointer?) -> UInt64
private typealias TextOnIface   = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutablePointer<CChar>, Int32) -> Int32
/// ISteamFriends::GetFriendPersonaName 返回 const char*（不是写入缓冲区），签名与上面完全不同
private typealias PersonaOnIface = @convention(c) (UnsafeMutableRawPointer?, UInt64) -> UnsafePointer<CChar>?
/// SteamAPI_RestartAppIfNecessary(AppId_t) -> bool
private typealias RestartFn      = @convention(c) (UInt32) -> Bool
/// ISteamRemoteStorage::SetCloudEnabledForApp(bool)
private typealias SetCloudEnabledFn = @convention(c) (UnsafeMutableRawPointer?, Bool) -> Void

// MARK: - 接口快照

/// 已加载的 Steam 接口指针快照。
///
/// 供工坊数据层/上传层复用，避免各自重复 `dlopen`。
/// **注意生命周期**：`shutdown()` 会释放底层句柄，此时 `libraryHandle` 失效；
/// 使用前请确认 `SteamService` 仍处于已初始化状态。
nonisolated struct SteamInterfaces: @unchecked Sendable {
    let libraryHandle: UnsafeMutableRawPointer
    let ugc: UnsafeMutableRawPointer?
    let utils: UnsafeMutableRawPointer?
    let user: UnsafeMutableRawPointer?
    let apps: UnsafeMutableRawPointer?
    let friends: UnsafeMutableRawPointer?
    let remoteStorage: UnsafeMutableRawPointer?

    /// 从快照里按名字取函数指针
    func symbol<T>(_ name: String, as type: T.Type) -> T? {
        dlsym(libraryHandle, name).map { unsafeBitCast($0, to: T.self) }
    }
}

// MARK: - Service

nonisolated final class SteamService {

    static let shared = SteamService()

    /// App ID（Steamworks 后台取得）
    static let appID: UInt32 = 4855690
    /// macOS Depot
    static let macDepotID: UInt32 = 4855692

    /// 当前编译配置是否为 Steam 版
    static var isSteamBuild: Bool {
        #if STEAM_BUILD
        return true
        #else
        return false
        #endif
    }

    /// 是否通过本地调试方式启动（steam_appid.txt 直接把 App 交给 Steam API）。
    /// 这种启动方式 Steam 客户端不会真正启用 Auto-Cloud，云同步状态不可靠。
    static var isLocalDebugLaunch: Bool {
        if ProcessInfo.processInfo.environment["SteamClientLaunch"] == "1" {
            return false
        }
        if ProcessInfo.processInfo.environment["MOUSEPOINTER_LOCAL_STEAM"] == "1" { return true }
        guard let executable = Bundle.main.executableURL else { return false }
        let marker = executable.deletingLastPathComponent().appendingPathComponent("steam_appid.txt")
        return FileManager.default.fileExists(atPath: marker.path)
    }

    private let lock = NSLock()
    private var status = SteamStatus()
    /// 正在执行 SteamAPI_InitSafe 的初始化流程；避免并发重复初始化。
    private var isInitializing = false

    private var handle: UnsafeMutableRawPointer?
    private var ugc: UnsafeMutableRawPointer?
    private var utils: UnsafeMutableRawPointer?
    private var user: UnsafeMutableRawPointer?
    private var apps: UnsafeMutableRawPointer?
    private var friends: UnsafeMutableRawPointer?
    private var remoteStorage: UnsafeMutableRawPointer?

    // 常用符号
    private var getSteamID: UInt64OnIface?
    private var getPersonaName: PersonaOnIface?
    private var isOverlayEnabled: BoolOnIface?
    private var isSubscribedApp: BoolOnIfaceU32?
    private var runCallbacks: VoidFn?
    private var shutdownFn: VoidFn?

    /// 回调泵：Steam 的异步结果必须靠 RunCallbacks 驱动才会送达
    private var callbackTimer: DispatchSourceTimer?

    private init() {}

    /// 取接口指针快照；Steam 未就绪时返回 nil。
    func interfaces() -> SteamInterfaces? {
        lock.lock()
        defer { lock.unlock() }
        guard status.isInitialized, let handle else { return nil }
        return SteamInterfaces(libraryHandle: handle,
                               ugc: ugc, utils: utils,
                               user: user, apps: apps, friends: friends,
                               remoteStorage: remoteStorage)
    }

    // MARK: - Steam 云

    /// Steam 云状态：账号级开关 + 本 App 的开关
    nonisolated struct SteamCloudStatus: Sendable, Equatable {
        var accountEnabled: Bool
        var appEnabled: Bool
    }

    /// 读取 Steam 云状态；Steam 未就绪或缺少 RemoteStorage 接口时返回 nil。
    func steamCloudStatus() -> SteamCloudStatus? {
        guard let interfaces = interfaces(),
              let remoteStorage = interfaces.remoteStorage else { return nil }
        let accountEnabled = interfaces.symbol("SteamAPI_ISteamRemoteStorage_IsCloudEnabledForAccount",
                                               as: BoolOnIface.self)?(remoteStorage)
        let appEnabled = interfaces.symbol("SteamAPI_ISteamRemoteStorage_IsCloudEnabledForApp",
                                          as: BoolOnIface.self)?(remoteStorage)
        guard let accountEnabled, let appEnabled else { return nil }
        return SteamCloudStatus(accountEnabled: accountEnabled, appEnabled: appEnabled)
    }

    /// 开关本 App 的 Steam 云同步。返回是否成功调用 Steam API。
    @discardableResult
    func setSteamCloudEnabledForApp(_ enabled: Bool) -> Bool {
        guard let interfaces = interfaces(),
              let remoteStorage = interfaces.remoteStorage,
              let setEnabled = interfaces.symbol("SteamAPI_ISteamRemoteStorage_SetCloudEnabledForApp",
                                                 as: SetCloudEnabledFn.self) else {
            return false
        }
        setEnabled(remoteStorage, enabled)
        return true
    }

    /// 在锁内更新状态
    private func updateStatus(_ mutate: (inout SteamStatus) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        mutate(&status)
    }

    // MARK: - 回调泵

    /// Steam 的异步结果必须靠周期性调用 `RunCallbacks` 才会送达。
    /// 没有它，所有工坊调用都会永远处于"未完成"状态。
    private func startCallbackPump() {
        guard let runCallbacks else { return }
        callbackTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: .main)
        // 间隔 0.1 秒：够及时，开销可忽略
        timer.schedule(deadline: .now() + .milliseconds(100), repeating: .milliseconds(100))
        timer.setEventHandler { runCallbacks() }
        timer.resume()
        callbackTimer = timer
        AppLog.steam.info("已启动 Steam 回调泵")
    }

    // MARK: - 启动方式

    /// 检查是否需要交给 Steam 重新启动本进程。**必须在 `initialize()` 之前调用。**
    ///
    /// 依据头文件语义：
    /// - 从 Steam 客户端启动，或目录内存在 `steam_appid.txt` → 返回 false（继续运行）
    /// - 其它方式（访达 / Dock / 登录项）→ 返回 true，Steam 会重新拉起本 App
    ///
    /// 不做这件事的后果（实测）：从访达/Dock/登录项启动的发布版拿不到 AppID，
    /// `InitSafe` 返回 0，工坊不可用，而且会被误报成「你的账号没有此应用」。
    ///
    /// 只在 Steam 版构建里生效：官网版不嵌入运行时库，这里直接返回 false。
    func shouldRestartThroughSteam() -> Bool {
        #if !STEAM_BUILD
        return false
        #else
        // 复用已加载的句柄；没有就临时加载一次（此时尚未初始化，可安全调用）
        var handle = self.handle
        var loadedHere = false
        if handle == nil {
            guard let url = Self.locateRuntimeLibrary(),
                  let h = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else { return false }
            handle = h
            loadedHere = true
        }
        defer { if loadedHere, let handle { dlclose(handle) } }

        guard let handle,
              let restart = Self.symbol("SteamAPI_RestartAppIfNecessary", RestartFn.self, in: handle)
        else { return false }
        // 开发期放了 steam_appid.txt 时会返回 false，不会打断调试
        return restart(Self.appID)
        #endif
    }

    /// 按 SteamID 查询昵称（ISteamFriends::GetFriendPersonaName）。
    /// 用于给工坊作品的作者署名，取不到时返回 nil（不要用「Steam 用户 765…」占位）。
    func personaName(forSteamID steamID: UInt64) -> String? {
        guard steamID != 0, let friends, let getPersonaName else { return nil }
        guard let cString = getPersonaName(friends, steamID) else { return nil }
        let name = String(cString: cString)
        return name.isEmpty ? nil : name
    }

    // MARK: - 状态查询

    /// 最近一次探测结果
    func currentStatus() -> SteamStatus {
        lock.lock()
        defer { lock.unlock() }
        return status
    }

    /// 即时查询 Overlay 状态（界面刷新用）
    func isOverlayEnabledNow() -> Bool {
        lock.lock()
        let enabled = status.isOverlayEnabled
        let initialized = status.isInitialized
        let utils = self.utils
        let fn = self.isOverlayEnabled
        lock.unlock()

        guard initialized, let utils, let fn else { return enabled }
        return fn(utils)
    }

    /// 从已加载的库中取函数指针
    private static func symbol<T>(_ name: String, _ type: T.Type, in handle: UnsafeMutableRawPointer) -> T? {
        dlsym(handle, name).map { unsafeBitCast($0, to: T.self) }
    }

    // MARK: - 运行时库定位

    /// 按优先级查找 libsteam_api.dylib。
    /// 正式发布时它随 App 打包；开发期则回退到 Steam 客户端或本地 SDK。
    static func locateRuntimeLibrary() -> URL? {
        var candidates: [URL] = []

        // 1. App 包内（发布形态）
        if let frameworks = Bundle.main.privateFrameworksURL {
            candidates.append(frameworks.appendingPathComponent("libsteam_api.dylib"))
        }
        if let executableDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(executableDir.appendingPathComponent("libsteam_api.dylib"))
        }

        // 2. Steam 客户端自带
        let steamRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS")
        candidates.append(steamRoot.appendingPathComponent("libsteam_api.dylib"))

        // 3. 开发期便利路径：项目内的 Steamworks SDK
        candidates.append(URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Steamworks/sdk/redistributable_bin/osx/libsteam_api.dylib"))

        return candidates.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: - 初始化

    /// 初始化 Steam。可重复调用；失败不会抛出，只记录可读原因。
    ///
    /// 注意：**不要在整个初始化过程里持锁** —— `InitSafe` 会与 Steam 客户端通信，
    /// 持锁会让 `shutdown()`（在退出时由主线程调用）阻塞主线程。
    @discardableResult
    func initialize() -> SteamStatus {
        lock.lock()
        if status.isInitialized {
            let snapshot = status
            lock.unlock()
            return snapshot
        }
        if isInitializing {
            let snapshot = status
            lock.unlock()
            return snapshot
        }
        isInitializing = true
        let existingHandle = self.handle
        lock.unlock()
        defer {
            lock.lock()
            isInitializing = false
            lock.unlock()
        }

        // 1. 定位运行时库
        let handle: UnsafeMutableRawPointer
        if let existingHandle {
            handle = existingHandle
        } else {
            guard let libraryURL = Self.locateRuntimeLibrary() else {
                updateStatus { $0.unavailableReason = .runtimeLibraryMissing }
                AppLog.steam.info("未找到 Steam 运行时库，按非 Steam 版本运行")
                return currentStatus()
            }
            updateStatus { $0.runtimeLibraryPath = libraryURL.path }
            guard let loaded = dlopen(libraryURL.path, RTLD_NOW | RTLD_LOCAL) else {
                let detail = dlerror().map { String(cString: $0) } ?? L("未知错误")
                updateStatus { $0.unavailableReason = .runtimeLibraryLoadFailed(detail) }
                AppLog.error(AppLog.steam, "Steam 运行时库加载失败：\(detail)")
                return currentStatus()
            }
            self.handle = loaded
            handle = loaded
            updateStatus { $0.isRuntimeLoaded = true }
        }

        // 3. 必需符号自检
        // 用静态方法取符号，避免闭包捕获 self 造成「显式 self」报错
        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            Self.symbol(name, type, in: handle)
        }
        let required = [
            "SteamAPI_InitSafe", "SteamAPI_Shutdown",
            "SteamAPI_SteamUGC_v021", "SteamAPI_SteamUtils_v010", "SteamAPI_SteamUser_v023",
        ]
        let missing = required.filter { dlsym(handle, $0) == nil }
        guard missing.isEmpty else {
            updateStatus { $0.unavailableReason = .missingSymbols(missing) }
            AppLog.error(AppLog.steam, "Steam 运行时库缺少符号：\(missing.joined(separator: ", "))")
            return currentStatus()
        }

        // 4. 初始化（必须用 InitSafe，见文件头说明）
        guard let initSafe = symbol("SteamAPI_InitSafe", InitSafeFn.self), initSafe() != 0 else {
            // 依据实测：Steam 没运行与账号没有该应用是两种最常见的失败
            let steamRunning = NSWorkspace.shared.runningApplications
                .contains { $0.bundleIdentifier == "com.valvesoftware.steam" }
            let reason: SteamUnavailableReason = steamRunning ? .appNotOwned : .steamNotRunning
            updateStatus { $0.unavailableReason = reason }
            AppLog.steam.info("Steam 初始化未成功：\(reason.message, privacy: .public)")
            return currentStatus()
        }
        updateStatus {
            $0.isInitialized = true
            $0.unavailableReason = .notInitialized
        }

        // 5. 取接口
        self.ugc = symbol("SteamAPI_SteamUGC_v021", GetIfaceFn.self)?()
        self.utils = symbol("SteamAPI_SteamUtils_v010", GetIfaceFn.self)?()
        self.user = symbol("SteamAPI_SteamUser_v023", GetIfaceFn.self)?()
        // 注意：是 v009，不是 v008 —— 写错会导致 ownsApp 恒为 false
        self.apps = symbol("SteamAPI_SteamApps_v009", GetIfaceFn.self)?()
        self.friends = symbol("SteamAPI_SteamFriends_v018", GetIfaceFn.self)?()
        self.remoteStorage = symbol("SteamAPI_SteamRemoteStorage_v016", GetIfaceFn.self)?()

        // 6. 缓存常用调用
        self.getSteamID = symbol("SteamAPI_ISteamUser_GetSteamID", UInt64OnIface.self)
        // GetFriendPersonaName 属于 ISteamFriends，不属于 ISteamUser
        self.getPersonaName = symbol("SteamAPI_ISteamFriends_GetFriendPersonaName", PersonaOnIface.self)
        self.isOverlayEnabled = symbol("SteamAPI_ISteamUtils_IsOverlayEnabled", BoolOnIface.self)
        self.isSubscribedApp = symbol("SteamAPI_ISteamApps_BIsSubscribedApp", BoolOnIfaceU32.self)
        self.runCallbacks = symbol("SteamAPI_RunCallbacks", VoidFn.self)
        self.shutdownFn = symbol("SteamAPI_Shutdown", VoidFn.self)
        startCallbackPump()

        // 7. 收集信息
        var steamID: UInt64 = 0
        if let user, let getSteamID { steamID = getSteamID(user) }

        var persona = ""
        // 昵称来自 ISteamFriends，需要传 SteamID
        if let friends, let getPersonaName, steamID != 0,
           let cString = getPersonaName(friends, steamID) {
            persona = String(cString: cString)
        }

        var overlay = false
        if let utils, let isOverlayEnabled { overlay = isOverlayEnabled(utils) }

        var owns = false
        if let apps, let isSubscribedApp { owns = isSubscribedApp(apps, Self.appID) }

        let finalSteamID = steamID
        let finalPersona = persona
        let finalOverlay = overlay
        let finalOwns = owns
        updateStatus {
            $0.steamID = finalSteamID
            $0.steamName = finalPersona
            $0.isOverlayEnabled = finalOverlay
            $0.ownsApp = finalOwns
        }
        let status = currentStatus()

        let summary = "Steam 已就绪：SteamID=\(self.status.steamID) "
            + "拥有应用=\(self.status.ownsApp) Overlay=\(self.status.isOverlayEnabled)"
        AppLog.steam.info("\(summary, privacy: .public)")
        return status
    }

    /// 退出时调用。**不能长时间持锁** —— 它在主线程被调用。
    func shutdown() {
        callbackTimer?.cancel()
        callbackTimer = nil

        lock.lock()
        let initialized = status.isInitialized
        let shutdownFn = self.shutdownFn
        let handle = self.handle
        lock.unlock()

        if initialized { shutdownFn?() }

        lock.lock()
        status.isInitialized = false
        status.isRuntimeLoaded = false
        status.steamID = 0
        status.steamName = ""
        status.ownsApp = false
        status.isOverlayEnabled = false
        // 释放句柄，即使此前初始化失败但已经 dlopen 过也一并清理，避免泄漏。
        if let handle { dlclose(handle) }
        self.handle = nil
        self.ugc = nil; self.utils = nil; self.user = nil; self.apps = nil; self.friends = nil
        self.remoteStorage = nil
        self.getSteamID = nil; self.getPersonaName = nil; self.isOverlayEnabled = nil
        self.isSubscribedApp = nil; self.runCallbacks = nil; self.shutdownFn = nil
        lock.unlock()

        AppLog.steam.info("Steam 已关闭")
    }
}
