//
//  AppLaunchModeTests.swift
//  MousePointerTests
//

import Testing
import AppKit
@testable import MousePointer

@MainActor
@Suite("登录启动判定")
struct AppLaunchModeTests {
    private let coreEventClass: UInt32 = 0x61657674
    private let openApplication: UInt32 = 0x6F617070
    private let propData: UInt32 = 0x70726474
    private let loginItemCode: UInt32 = 0x6C676974

    private func openEvent(prop: UInt32? = nil) -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(
            eventClass: coreEventClass,
            eventID: openApplication,
            targetDescriptor: nil,
            returnID: 0,
            transactionID: 0
        )
        if let prop {
            event.setParam(NSAppleEventDescriptor(enumCode: prop), forKeyword: propData)
        }
        return event
    }

    @Test("AppleEvent 带 lgit 标记时识别为登录启动")
    func appleEventLoginFlag() {
        #expect(AppLaunchMode.isLoginItemLaunch(appleEvent: openEvent(prop: loginItemCode), parentPID: 500))
    }

    @Test("普通 OpenApplication 事件不当作登录启动")
    func normalOpenEvent() {
        #expect(!AppLaunchMode.isLoginItemLaunch(appleEvent: openEvent(), parentPID: 1))
        #expect(!AppLaunchMode.isLoginItemLaunch(appleEvent: openEvent(prop: 0x6F746865), parentPID: 1))
    }

    @Test("SMAppService 无 AppleEvent 且父进程为 launchd 时识别为登录启动")
    func launchdWithoutEvent() {
        #expect(AppLaunchMode.isLoginItemLaunch(appleEvent: nil, parentPID: 1))
        #expect(!AppLaunchMode.isLoginItemLaunch(appleEvent: nil, parentPID: 1234))
    }

    @Test("前台重启优先于登录启动判定，主窗口必须显示")
    func foregroundRelaunchNeverHides() {
        // 切换语言后的 open -n 重启：系统可能报 loginItem=true，但带前台标记时不能隐藏。
        #expect(!AppLaunchMode.shouldStartHidden(
            launchedAsLoginItem: true, steamRelaunch: false,
            foregroundRelaunch: true, menuBarEnabled: true))
        #expect(!AppLaunchMode.shouldStartHidden(
            launchedAsLoginItem: true, steamRelaunch: true,
            foregroundRelaunch: true, menuBarEnabled: true))
    }

    @Test("普通登录启动仍然隐藏主窗口")
    func loginItemStillHides() {
        #expect(AppLaunchMode.shouldStartHidden(
            launchedAsLoginItem: true, steamRelaunch: false,
            foregroundRelaunch: false, menuBarEnabled: true))
        #expect(AppLaunchMode.shouldStartHidden(
            launchedAsLoginItem: false, steamRelaunch: true,
            foregroundRelaunch: false, menuBarEnabled: true))
        #expect(!AppLaunchMode.shouldStartHidden(
            launchedAsLoginItem: true, steamRelaunch: false,
            foregroundRelaunch: false, menuBarEnabled: false))
        #expect(!AppLaunchMode.shouldStartHidden(
            launchedAsLoginItem: false, steamRelaunch: false,
            foregroundRelaunch: false, menuBarEnabled: true))
    }

    @Test("不同事件类或事件 ID 不识别")
    func otherEvents() {
        let event = NSAppleEventDescriptor(
            eventClass: 0x6D736733,
            eventID: 0x6F617070,
            targetDescriptor: nil,
            returnID: 0,
            transactionID: 0
        )
        event.setParam(NSAppleEventDescriptor(enumCode: loginItemCode), forKeyword: propData)
        #expect(!AppLaunchMode.isLoginItemLaunch(appleEvent: event, parentPID: 1))
    }
}
