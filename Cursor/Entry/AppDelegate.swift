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
    
    func hideAllMouse() {
        //      let displays = CGDisplayCopyAllDisplayModes(nil, nil)
        //
        //      for display in displays! {
        //        let displayID = CGDisplayIdentifier(display)
        //
        //        CGDisplayHideCursor(displayID)
        //      }
        
        CGDisplayHideCursor(CGMainDisplayID())
        
    }
    
    func applicationDidChangeScreenParameters(_ notification: Notification) {
        
        hideAllMouse()
        
    }
    
    func applicationDidFinishLaunching(_ aNotification: Notification) {
        AppDelegate.shared = self
        
//        NSApp.setActivationPolicy(.prohibited) // 有bug，打开设置会导致跨桌面失效；会导致颜色选择器需要按两次才能启动 // 这里启动是等到在设置打开时再额外处理
        
        hideAllMouse()
        
    }
    
}
