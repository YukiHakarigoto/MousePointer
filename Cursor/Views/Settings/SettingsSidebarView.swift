//
//  SettingsSidebarView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 7/2/24.
//

import SwiftUI
import YukiPackage

struct SettingsSidebarView: View {
    @EnvironmentObject
    private var globalStore : GlobalStore
    
    var body: some View {
        List(selection: $globalStore.settingsPanel) {
            Section {
                Pro
            }
            
            Section {
//                TestNav
                GeneralNav
                LightingNav
                ScreenCornersNav
            }
            
            SettingsSidebarListSectionEssentials(urlString: "https://apps.apple.com/us/app/id6473619527")
            
            Section {
                AboutNav
                SettingsSidebarListSocialMedias()
            }
        }
#if os(macOS)
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
#else
        .listStyle(.insetGrouped)
#endif
        .navigationTitle("Settings")
        .scrollContentBackground(.hidden)
        .background(.ultraThinMaterial)
        .frame(width: 220)
    }
}

#Preview {
    SettingsSidebarView()
}

// MARK: Components
extension SettingsSidebarView {
    
    private var Pro : some View {
        ProLabelButton {
            globalStore.presentingProSheet = true
        }
        .sheet(isPresented: $globalStore.presentingProSheet) {
//            ProView()
        }
    }
    
    private var TestNav : some View {
        NavigationLink(value: SettingsPanel.test) {
            TestLabel()
        }
    }
    
    private var GeneralNav : some View {
        NavigationLink(value: SettingsPanel.general) {
            GeneralLabel()
        }
    }
    
    private var LightingNav : some View {
        if #available(macOS 14.0, *) {
            NavigationLink(value: SettingsPanel.light) {
                SettingListLabelComponent(title: .localized("Lighting"), leftIconSymbol: "lightbulb.max.fill", leftIconSize: 14, leftIconColor: Color(hex: "#76D6FF"))
            }
        } else {
            NavigationLink(value: SettingsPanel.light) {
                SettingListLabelComponent(title: .localized("Lighting"), leftIconSymbol: "lightbulb.fill", leftIconSize: 8, leftIconColor: Color(hex: "#76D6FF"))
            }
        }
    }
    
    private var PatternNav : some View {
        NavigationLink(value: SettingsPanel.general) {
            SettingListLabelComponent(title: .localized("Pattern"), leftIconSymbol: "rhombus.fill", leftIconSize: 10, leftIconColor: .indigo)
        }
    }
    
    private var ScreenCornersNav : some View {
        if #available(macOS 14.0, *) {
            NavigationLink(value: SettingsPanel.corner) {
                SettingListLabelComponent(title: .localized("Screen Corners"), leftIconSymbol: "button.roundedtop.horizontal.fill", leftIconSize: 12, leftIconColor: Color(hex: "#FF7E79"))
            }
        } else {
            NavigationLink(value: SettingsPanel.corner) {
                SettingListLabelComponent(title: .localized("Screen Corners"), leftIconSymbol: "rectangle.roundedtop.fill", leftIconSize: 12, leftIconColor: Color(hex: "#FF7E79"))
            }
        }
    }
    
    private var AboutNav : some View {
        NavigationLink(value: SettingsPanel.about) {
            AboutLabel()
        }
    }
    
}

// MARK: Functions
extension SettingsSidebarView {
    
}
