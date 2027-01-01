//
//  AppLaunchMode.swift
//  MousePointer
//
//  判断本次进程是否由「登录时启动」拉起，用于登录启动时只进入菜单栏、不打开主窗口。
//

import Foundation
import AppKit
import Darwin

enum AppLaunchMode {
    // AppleEvent 常量在 Swift 里没有直接暴露（kAELaunchedAsLogInItem / kAEPropData）。
    private static let coreEventClass: UInt32 = 0x61657674        // 'aevt'
    private static let openApplicationEvent: UInt32 = 0x6F617070 // 'oapp'
    private static let propDataKeyword: UInt32 = 0x70726474      // 'prdt'
    private static let launchedAsLogInItemCode: UInt32 = 0x6C676974 // 'lgit'

    /// - Parameters:
    ///   - appleEvent: 可注入，方便单元测试；正常运行时用当前 AppleEvent。
    ///   - parentPID: 可注入；正常运行时用 getppid()。
    ///
    /// SMAppService.mainApp 在登录时由 launchd 直接拉起，**不一定发送 kAEOpenApplication AppleEvent**。
    /// 此时 currentAppleEvent 为 nil、父进程是 launchd (PID 1)；从访达 / Dock / Steam 启动通常有
    /// AppleEvent（或父进程不是 launchd）。直接终端运行二进制时父进程是 shell，也不会误判。
    static func isLoginItemLaunch(
        appleEvent: NSAppleEventDescriptor? = NSAppleEventManager.shared().currentAppleEvent,
        parentPID: pid_t = getppid()
    ) -> Bool {
        if let appleEvent {
            guard appleEvent.eventClass == coreEventClass,
                  appleEvent.eventID == openApplicationEvent,
                  let prop = appleEvent.paramDescriptor(forKeyword: propDataKeyword) else { return false }
            return prop.enumCodeValue == launchedAsLogInItemCode
        }
        return parentPID == 1
    }

    /// 本次启动是否应只进入菜单栏（隐藏主窗口）。
    /// 前台重启（例如切换语言后点「立即重启」）必须优先于登录启动判定：
    /// `open -n` 产生的新进程同样可能「没有 AppleEvent + 父进程是 launchd」。
    static func shouldStartHidden(
        launchedAsLoginItem: Bool,
        steamRelaunch: Bool,
        foregroundRelaunch: Bool,
        menuBarEnabled: Bool
    ) -> Bool {
        guard !foregroundRelaunch else { return false }
        return (launchedAsLoginItem || steamRelaunch) && menuBarEnabled
    }
}
