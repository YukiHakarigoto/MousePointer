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
    
    func createFakeCursor() -> Void {
        let screens: [NSScreen] = NSScreen.screens
        
        for screen in screens {
            
            let fakeCursorNSWindowController = FakeCursorNSWindowController(screen: screen)
            
            // 窗口焦点
            fakeCursorNSWindowController.window?.orderFront(self) // 显示，避免被隐藏
            // 位置
            fakeCursorNSWindowController.window?.setFrameOrigin(NSEvent.mouseLocation)
            
            globalStore.fakeCursorWindow = fakeCursorNSWindowController.window
            
//            let window: NSWindow = NoneInteractNSWindow(contentRect: screen.frame, styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel, .hudWindow], backing: .buffered, defer: false, screen: screen)
//            // 嵌入 SwiftUI View
//            let contentView = NSHostingView(rootView: FakeCursorView())
//            window.contentView = contentView
//            // 窗口焦点
//            window.orderFront(self) // 显示，避免被隐藏
//            // 位置
//            window.setFrameOrigin(NSEvent.mouseLocation)
//            
//            globalStore.fakeCursorWindow = window
        }
    }
    
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        
//        hideCursor()
        
        createFakeCursor()
    }
    
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        AppDelegate.shared = self
//        NSApp.setActivationPolicy(.prohibited)
        
//        hideCursor()
        
        createFakeCursor()
    }
    
}
