//
//  AppDelegate.swift
//  Cursor
//
//  Created by YukiHakarigoto on 1/2/24.
//

import Foundation
import SwiftUI
import AppKit

class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    static private(set) var shared: AppDelegate! = nil
    
    let storage = Storage.shared
    let globalStore = GlobalStore.shared
    let cursorFeaturePrintStore = CursorFeaturePrintStore.shared
    
    let fakeCursorController = FakeCursorController()
    
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        
        //        hideCursor()
        
        fakeCursorController.createFakeCursor()
    }
    
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        AppDelegate.shared = self
        
        //        NSApp.setActivationPolicy(.prohibited)
        
        cursorFeaturePrintStore.initCursorTypeSampleData()
        
        CursorSetsCursorInBackground()
        
//        if storage.cursorSwitch {
//            ShowAndHideCursor.shared.start()
//        } else {
//            ShowAndHideCursor.shared.stop()
//        }
        
        fakeCursorController.createFakeCursor()
        
        // 旧方式创建浮窗 NSWindow
//        let screens:[NSScreen] = NSScreen.screens
//        for screen in screens {
//            let window: NSWindow = RoundedCornerNSWindow(contentRect: screen.frame, styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel, .hudWindow], backing: .buffered, defer: false, screen: screen)
//            // 外观
//            window.standardWindowButton(.closeButton)?.isHidden = true
//            window.standardWindowButton(.miniaturizeButton)?.isHidden = true
//            window.standardWindowButton(.zoomButton)?.isHidden = true
//            window.titleVisibility = .hidden
//            window.titlebarAppearsTransparent = true
//            window.titlebarSeparatorStyle = .none
//            window.backgroundColor = .clear
//            window.hasShadow = false
//            window.isOpaque = false
//            window.isReleasedWhenClosed = false
//            window.alphaValue = 1
////            window.setFrameOrigin(screen.frame.origin)
//            // 嵌入 SwiftUI View
//            let contentView = NSHostingView(rootView: FakeCursorView())
//            window.contentView = contentView
//            // 行为
//            window.ignoresMouseEvents = true
//            window.collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces, .fullScreenAuxiliary]
//            window.sharingType = .none
//            // 窗口焦点
//            window.orderFront(self) // 显示，避免被隐藏
//            //            NSApp.setActivationPolicy(.prohibited)
//            //            NSApp.setActivationPolicy(.prohibited) // 有bug，打开设置会导致跨桌面失效；会导致颜色选择器需要按两次才能启动
//            //            window.orderFrontRegardless()
//            //            window.resignKey()
//            //            window.makeKeyAndOrderFront(nil)
//            //            NSApp.activate(ignoringOtherApps: true)
//            // 窗口层级
//            window.level = .screenSaver + 2
//            
//            globalStore.fakeCursorWindow = window
//        }
        
    }
    
}

// 旧方式创建浮窗 NSWindow
//class RoundedCornerNSWindow: NSWindow {
//    override var canBecomeMain: Bool {
//        return false
//    }
//    
//    override var canBecomeKey: Bool {
//        return false
//    }
//}
