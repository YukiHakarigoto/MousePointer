//
//  AppLog.swift
//  MousePointer
//
//  统一日志：用 os.Logger 按子系统分类，替代散落的 print。
//  排查问题时在「控制台」里按 category 过滤即可（cursor / library / parser / zip / ui）。
//

import Foundation
import os

nonisolated enum AppLog {
    private static let subsystem = "com.mousepointer.app"

    /// 鼠标指针应用/备份/恢复（CGS 私有 API 链路）
    static let cursor = Logger(subsystem: subsystem, category: "cursor")
    /// 鼠标指针库：导入、导出、删除、主题解析
    static let library = Logger(subsystem: subsystem, category: "library")
    /// CUR/ANI/INF 解析与生成
    static let parser = Logger(subsystem: subsystem, category: "parser")
    /// zip/poi 解压与打包
    static let zip = Logger(subsystem: subsystem, category: "zip")
    /// 界面层
    static let ui = Logger(subsystem: subsystem, category: "ui")
    /// Steam 接入与创意工坊
    static let steam = Logger(subsystem: subsystem, category: "steam")

    static func error(_ logger: Logger, _ message: String, error: Error? = nil) {
        if let error {
            logger.error("\(message, privacy: .public): \(String(describing: error), privacy: .public)")
        } else {
            logger.error("\(message, privacy: .public)")
        }
    }
}
