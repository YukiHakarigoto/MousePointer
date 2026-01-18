//
//  SettingsView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 7/2/24.
//

import SwiftUI
import YukiPackage

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.controlActiveState) private var controlActiveState
    
    @EnvironmentObject private var globalStore : GlobalStore
    @StateObject private var storage = Storage.shared
    
    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.doubleColumn)) {
            SettingsSidebarView()
                .navigationSplitViewColumnWidth(220)
        } detail: {
            Group {
                if let settingsPanel = globalStore.settingsPanel {
                    switch settingsPanel {
                    case .test:
//                        TestView()
                        EmptyView()
                    case .about:
                        AboutView(
                            specialThanks: [
                                ("@Lakr233","https://twitter.com/Lakr233/status/1701625216248791059")
                            ],
                            openSourceLibraries: [
                                "https://github.com/Lakr233/ColorfulX",
                                "https://github.com/simibac/ConfettiSwiftUI",
                                "https://github.com/sindresorhus/LaunchAtLogin",
                                "https://github.com/sindresorhus/KeyboardShortcuts",
                                "https://github.com/orchetect/SettingsAccess",
                            ])
                    case .general:
                        EmptyView()
                    case .cursor:
                        SettingsCursorView()
                    case .experiment:
                        EmptyView()
                    }
                } else {
//                    SettingsLightView()
//                    EmptyView()
                    SettingsCursorView()
                }
            }
            .frame(width: 500)
            .scrollContentBackground(.hidden)
//            .background(.ultraThinMaterial)
        }
        .navigationSplitViewStyle(.balanced)
        .frame(width: 720, height: 520)
        .background(macVisualEffectView().ignoresSafeArea())
        .toolbarBackground(.ultraThinMaterial)
        // 处理设置界面顶部样式问题
        .task {
            let window = NSApp.windows.first { $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" }!
            window.toolbarStyle = .unified
            window.level = .floating
            window.backgroundColor = .clear
            
            let sidebaritem = "com.apple.SwiftUI.navigationSplitView.toggleSidebar"
            let index = window.toolbar?.items.firstIndex { $0.itemIdentifier.rawValue == sidebaritem }
            if let index {
                window.toolbar?.removeItem(at: index)
            }
        }
        .task(id: globalStore.settingsPanel, priority: .userInitiated) {
            let window = NSApp.windows.first { $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" }!
            let sidebaritem = "com.apple.SwiftUI.navigationSplitView.toggleSidebar"
            let index = window.toolbar?.items.firstIndex { $0.itemIdentifier.rawValue == sidebaritem }
            if let index {
                window.toolbar?.removeItem(at: index)
            }
        }
        // 打开设置面板时，不让 ColorPicker 出错。关闭设置面板时，恢复后台无感知的app
        .onAppear {
            //            print("onAppear: .accessory")
            NSApp.setActivationPolicy(.accessory)
        }
        .task(id: controlActiveState, priority: .userInitiated, {
            switch controlActiveState {
            case .key, .active:
                NSApp.setActivationPolicy(.accessory)
            case .inactive:
                NSApp.setActivationPolicy(.prohibited)
            @unknown default:
                break
            }
        })
    }
}
