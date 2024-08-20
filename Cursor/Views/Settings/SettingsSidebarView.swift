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
//            Section {
//                Pro
//            }
            
            Section {
//                TestNav
                GeneralNav
                CursorNav
                ClickNav
                MotionNav
                PetNav
                AutoNav
                CreateNav
                WorkshopNav
                ExperimentNav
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
    
    private var CursorNav : some View {
        if #available(macOS 14.0, *) {
            NavigationLink(value: SettingsPanel.cursor) {
                SettingListLabelComponent(title: .localized("Cursor"), leftIconSymbol: "cursorarrow", leftIconSize: 7, leftIconBackGroundColor: Color(hex: "#76D6FF"))
            }
        } else {
            NavigationLink(value: SettingsPanel.cursor) {
                SettingListLabelComponent(title: .localized("Cursor"), leftIconSymbol: "cursorarrow", leftIconSize: 7, leftIconBackGroundColor: Color(hex: "#76D6FF"))
            }
        }
    }
    
    private var ClickNav: some View {
        NavigationLink(value: SettingsPanel.general) {
            SettingListLabelComponent(title: .localized("Click"), leftIconSymbol: "cursorarrow.click.2", leftIconSize: 13, leftIconBackGroundColor: .yellow)
        }
    }
    
    private var MotionNav: some View {
        NavigationLink(value: SettingsPanel.general) {
            SettingListLabelComponent(title: .localized("Motion"), leftIconSymbol: "cursorarrow.motionlines", leftIconSize: 12, leftIconBackGroundColor: .orange)
        }
    }
    
    private var PetNav: some View {
        NavigationLink(value: SettingsPanel.general) {
            SettingListLabelComponent(title: .localized("Pet"), leftIconSymbol: "cat.fill", leftIconSize: 12, leftIconBackGroundColor: .green)
        }
    }
    
    private var AutoNav: some View {
        NavigationLink(value: SettingsPanel.general) {
            SettingListLabelComponent(title: .localized("Auto"), leftIconSymbol: "computermouse.fill", leftIconSize: 8, leftIconBackGroundColor: .blue)
        }
    }
    
    private var CreateNav: some View {
        NavigationLink(value: SettingsPanel.general) {
            SettingListLabelComponent(title: .localized("Creating Cursor"), leftIconSymbol: "paintbrush.fill", leftIconSize: 12, leftIconBackGroundColor: .pink)
        }
    }
    
    private var WorkshopNav: some View {
        NavigationLink(value: SettingsPanel.general) {
            SettingListLabelComponent(title: .localized("Workshop"), leftIconSymbol: "sparkles.rectangle.stack.fill", leftIconSize: 14, leftIconBackGroundColor: .purple)
        }
    }
    
    private var ExperimentNav: some View {
        NavigationLink(value: SettingsPanel.experiment) {
            SettingListLabelComponent(title: .localized("Experiment"), leftIconSymbol: "atom", leftIconSize: 14, leftIconBackGroundColor: .indigo)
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
