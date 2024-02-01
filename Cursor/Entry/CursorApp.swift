//
//  CursorApp.swift
//  Cursor
//
//  Created by YukiHakarigoto on 1/1/24.
//

import SwiftUI

@main
struct CursorApp: App {
    
    // 注入 AppDelegate
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    
    var body: some Scene {
        
//        WindowGroup {
//            ContentView()
//        }
        
        Settings {
            ContentView()
        }
        
    }
    
}
