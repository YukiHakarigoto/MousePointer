//
//  MenuBarView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 7/2/24.
//

import SwiftUI

struct MenuBarView: View {
    @EnvironmentObject private var appDelegate: AppDelegate
    @StateObject private var storage = Storage.shared
    
    var body: some View {

//        LightSwitchButton
        
        Divider()
        
        SettingButton
        
        Divider()
        
//                AboutButton
        
        QuitAppButton
    }
}

#Preview {
    MenuBarView()
}

// MARK: Components
extension MenuBarView {
    
//    private var LightSwitchButton : some View {
//        Button {
//            storage.lightSwitch.toggle()
//            appDelegate.clearStripLight()
//            appDelegate.createStripLight()
//        } label: {
//            if storage.lightSwitch {
//                Text("Turn Off Lighting")
//            } else {
//                Text("Turn On Lighting")
////                Text("Turn On \(Text("Lighting"))")
////                Text("\(Text("Turn On")) \(Text("Lighting"))")
//            }
//        }
//    }
    
    private var SettingButton : some View {
        Group {
            if #available(macOS 14.0, *) {
                SettingsLink {
                    Text("Settings\(String("..."))")
                }
                .keyboardShortcut(",")
            } else {
                Button(action: {
                    NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
                }, label: {
                    Text("Settings\(String("..."))")
                })
                .keyboardShortcut(",")
            }
        }
    }
    
    private var AboutButton : some View {
        Button(action: {
            // SettingsLink套Button无效果
            //                    globalStore.settingsPanel = SettingsPanel.about
            // 原生关于页面
            NSApp.orderFrontStandardAboutPanel()
        }, label: {
            Text("About \(appNameLocalized)")
        })
    }
    
    private var QuitAppButton : some View {
        Button(action: {
            NSApplication.shared.terminate(nil)
        }, label: {
            Text("Quit \(appNameLocalized)")
        })
        .keyboardShortcut("q")
    }
    
}

// MARK: Functions
extension MenuBarView {
}
