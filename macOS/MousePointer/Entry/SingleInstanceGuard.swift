//
//  SingleInstanceGuard.swift
//  MousePointer
//
//  macOS 应用单实例。Steam 会直接启动 .app 内的可执行文件，绕过 LaunchServices 的单实例约束；
//  尤其是登录启动已在菜单栏常驻时再点 Steam 的「开始游戏」，会拉起第二个进程并出现双窗口。
//  这里用进程级文件锁保证只有一个实例；第二个实例通知已有实例显示主窗口后立即退出。
//

import Foundation
import AppKit
import Darwin

nonisolated let showMainWindowFromAnotherInstanceNotification =
    Notification.Name("com.mousepointer.show-main-window")

@MainActor
final class SingleInstanceGuard {
    static let shared = SingleInstanceGuard()
    private var lockFileDescriptor: Int32 = -1
    private var observer: NSObjectProtocol?

    private init() {}

    /// 返回 true 表示当前进程是主实例；false 时已通知已有实例，调用方应立即退出。
    func acquireOrForwardToExistingInstance() -> Bool {
        guard !acquireFileLock() else { return true }
        forwardToExistingInstance()
        return false
    }

    /// 注册分布式通知：第二个实例要求当前实例把主窗口带出来（包括从菜单栏隐藏状态恢复）。
    func startObservingShowRequests() {
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: showMainWindowFromAnotherInstanceNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                AppDelegate.showMainWindow()
            }
        }
    }

    private func acquireFileLock() -> Bool {
        let fm = FileManager.default
        guard let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return true // 无法定位目录时宁可让 App 启动，不阻塞使用
        }
        let dir = support.appendingPathComponent("MousePointer", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let path = dir.appendingPathComponent("single-instance.lock").path
        let fd = open(path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return true }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        lockFileDescriptor = fd
        _ = ftruncate(fd, 0)
        _ = "\(getpid())\n".withCString { write(fd, $0, strlen($0)) }
        return true
    }

    private func forwardToExistingInstance() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.yukihakarigoto.MousePointer"
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != getpid() }
        for app in others {
            app.activate(options: [.activateAllWindows])
        }
        DistributedNotificationCenter.default().postNotificationName(
            showMainWindowFromAnotherInstanceNotification,
            object: bundleID,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}
