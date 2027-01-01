//
//  SteamTypes.swift
//  MousePointer
//
//  Steam 接入的公共类型。
//  约定见《Steam 创意工坊指南》：没有 Steam 时必须完全不影响 App 使用。
//

import Foundation

// MARK: - 不可用原因

nonisolated enum SteamUnavailableReason: Equatable {
    /// 找不到 libsteam_api.dylib
    case runtimeLibraryMissing
    /// 库加载失败
    case runtimeLibraryLoadFailed(String)
    /// 缺少必需的导出符号
    case missingSymbols([String])
    /// Steam 客户端没运行
    case steamNotRunning
    /// 该账号没有此应用
    case appNotOwned
    /// 其它初始化失败
    case initializationFailed(String)
    /// 还没开始初始化
    case notInitialized

    var message: String {
        switch self {
        case .runtimeLibraryMissing:
            return L("找不到 Steam 运行时库，将使用非 Steam 版本。")
        case .runtimeLibraryLoadFailed(let detail):
            return LF("Steam 运行时库加载失败：%@", detail)
        case .missingSymbols(let names):
            return LF("Steam 运行时库缺少必要接口：%@", names.joined(separator: "、"))
        case .steamNotRunning:
            return L("Steam 客户端没有运行，请先启动 Steam 并登录。")
        case .appNotOwned:
            return L("当前 Steam 账号没有此应用。请确认已获得开发者压缩包或测试 Key。")
        case .initializationFailed(let detail):
            return LF("Steam 初始化失败：%@", detail)
        case .notInitialized:
            return L("尚未初始化 Steam。")
        }
    }
}

// MARK: - 状态快照

/// 供界面展示的 Steam 状态快照
nonisolated struct SteamStatus: Equatable {
    var runtimeLibraryPath: String?
    var isRuntimeLoaded = false
    var isInitialized = false
    var unavailableReason: SteamUnavailableReason = .notInitialized

    /// 当前登录的 Steam 用户
    var steamID: UInt64 = 0
    var steamName: String = ""
    /// 当前账号是否拥有本应用
    var ownsApp = false
    /// Steam 界面（Overlay）是否开启
    var isOverlayEnabled = false

    var isAvailable: Bool { isInitialized }

    var steamIDText: String {
        steamID == 0 ? L("（未登录）") : String(steamID)
    }
}
