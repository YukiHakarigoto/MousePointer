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
    
    @StateObject private var storage = Storage()
    @StateObject private var cursorFeaturePrintStore = CursorFeaturePrintStore()
    
    // 全局只创建一个
    let globalStore = GlobalStore.shared
    
    var body: some Scene {
        
                WindowGroup {
                    ContentView()
                }
        
        MenuBarExtra {
            MenuBarView()
                .environmentObject(globalStore)
        } label: {
            Image(systemName: "cursorarrow.square.fill")
        }
        
        Settings {
            SettingsView()
                .environmentObject(globalStore)
        }
        .windowToolbarStyle(.unified(showsTitle: true))
        .defaultSize(width: 720, height: 520)
        .defaultPosition(.center)
        
    }
    
}
