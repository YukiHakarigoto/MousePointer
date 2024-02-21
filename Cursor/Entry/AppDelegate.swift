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
    }
    
}
