//
//  AppDelegate.swift
//  Cursor
//
//  Created by YukiHakarigoto on 1/2/24.
//

import Foundation
import SwiftUI
import AppKit
import Cocoa
import ApplicationServices

class AppDelegate: NSObject, NSApplicationDelegate, ObservableObject {
    static private(set) var shared: AppDelegate! = nil
    
    let storage = Storage.shared
    
    func hideAllMouse() {
        hideCursor()
        
//        let screens:[NSScreen] = NSScreen.screens
//        for screen in screens {
//            print("screen: \(screen.deviceDescription)")
//            print("screen: \(screen.localizedName)")
//            print("screen: \(screen.description)")
//            print("screen: \(screen)")
//            print("CGMainDisplayID(): \(CGMainDisplayID())")
//            
//            if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
//                    let screenNumberValue = screenNumber.uint32Value
//                    print("Screen Number: \(screenNumberValue)")
//                }
//            
//        }
        
//        NSCursor.hide()
//        
//        CGDisplayHideCursor(CGMainDisplayID())
        
//        func updateCursor() {
//                let propertyString = CFStringCreateWithCString(kCFAllocatorDefault, "SetsCursorInBackground", 0)
//                CGSSetConnectionProperty(_CGSDefaultConnection(), _CGSDefaultConnection(), propertyString, kCFBooleanTrue)
//                NSCursor.crosshair.push()
//            }
        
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


