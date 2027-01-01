//
//  MousePointerError.swift
//  MousePointer
//
//  统一错误类型：让失败原因能一路冒泡到 UI 提示，而不是只写进日志。
//

import Foundation

nonisolated enum MousePointerError: LocalizedError {
    /// 主题不存在或已被移动/删除
    case themeNotFound(String)
    /// 主题内没有可用的 CUR/ANI 鼠标指针文件
    case noCursorFiles(String)
    /// 主题名无效
    case invalidThemeName
    /// 目标名称已被占用
    case nameAlreadyExists(String)
    /// 压缩包操作失败（ditto / zip）
    case archiveFailed(String)
    /// 导出失败
    case exportFailed(String)
    /// 工坊订阅的作品在界面上只读
    case themeReadOnly(String)

    var errorDescription: String? {
        switch self {
        case .themeNotFound(let name):
            return LF("找不到鼠标指针「%@」，可能已被移动或删除", name)
        case .noCursorFiles(let name):
            return LF("「%@」中没有找到鼠标指针文件", name)
        case .invalidThemeName:
            return L("名称无效，请勿使用「/」或以「.」开头")
        case .nameAlreadyExists(let name):
            return LF("名称「%@」已被占用", name)
        case .archiveFailed(let detail):
            return LF("压缩包操作失败：%@", detail)
        case .exportFailed(let detail):
            return LF("导出失败：%@", detail)
        case .themeReadOnly(let name):
            return LF("「%@」来自创意工坊订阅，不能直接修改。想改的话请先复制一份（仅原作者可复制）", name)
        }
    }
}
