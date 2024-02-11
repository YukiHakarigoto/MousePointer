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
        
        guard let screen = NSScreen.main else {
            fatalError("unable to locate main screen")
        }
        
        globalStore.fakeCursorWindow?.close()
        globalStore.fakeCursorWindow = nil
        
        let fakeCursorNSWindowController = FakeCursorNSWindowController(screen: screen)
        
        // 窗口焦点
        fakeCursorNSWindowController.window?.orderFront(self) // 显示，避免被隐藏
        // 位置
        fakeCursorNSWindowController.window?.setFrameOrigin(NSEvent.mouseLocation)
        
        globalStore.fakeCursorWindow = fakeCursorNSWindowController.window
        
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
