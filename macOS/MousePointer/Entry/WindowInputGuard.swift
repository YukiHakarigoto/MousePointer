//
//  WindowInputGuard.swift
//  MousePointer
//
//  macOS 27 的 AppKit 偶尔会在我们进程里留下一个透明、高层级的玻璃效果辅助窗口
//  （_NSGlassEffectWindow，常见于菜单/工具栏交互后）。窗口本身不可见，却会拦截
//  它覆盖范围内所有 App 的鼠标点击，导致「内容还在动但点不了/滚不动」。
//  这里只清理本进程中「可见、alpha≈0、层级高于普通窗口」的辅助窗口，不是隐藏用户界面。
//

import AppKit
import Foundation
import os

@MainActor
final class WindowInputGuard {
    static let shared = WindowInputGuard()
    private var timer: Timer?

    private init() {}

    func start() {
        guard timer == nil else { return }
        sweep()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sweep() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// 只处理同时满足「可见」「alpha 接近 0」「层级高于普通窗口」的窗口；
    /// 正常主窗口、弹窗、菜单窗口（alpha=1）和状态栏图标都不会被碰到。
    func sweep() {
        for window in NSApp.windows
        where window.isVisible && window.alphaValue <= 0.01
            && window.level.rawValue > NSWindow.Level.normal.rawValue {
            let name = String(describing: type(of: window))
            window.ignoresMouseEvents = true
            window.orderOut(nil)
            AppLog.ui.info("已清理透明遮挡窗口：\(name, privacy: .public) level=\(window.level.rawValue)")
        }
    }
}
