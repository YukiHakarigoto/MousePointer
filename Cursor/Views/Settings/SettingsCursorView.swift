//
//  SettingsCursorView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 11/2/24.
//

import SwiftUI
import YukiPackage

struct SettingsCursorView: View {
    @StateObject private var storage = Storage.shared
    @EnvironmentObject private var globalStore : GlobalStore
    
    var body: some View {
        NavigationStack {
            ScrollView {
                ZStack {
                    Form {
                        Section {
                            CursorSwitch
                        }
                    }
#if os(macOS)
                    .formStyle(.grouped)
                    .scrollContentBackground(.hidden)
#endif
                }
            }
        }
        .navigationTitle("Cursor")
#if !os(macOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
    }
}

//#Preview {
//    SettingsCursorView()
//}

// MARK: Components
extension SettingsCursorView {
    
    private var CursorSwitch : some View {
        
        Toggle(isOn: $storage.cursorSwitch) {
            SettingListLabelComponent(macOSBig: true, title: .localized("Cursor"), subTitleV: .localized("Ever-looping strip lights surrounds your screen"), leftIconSymbol: "cursorarrow", leftIconSize: 9, leftIconBackGroundColor: Color(hex: "#76D6FF"))
        }
        .controlSize(.large)
        //        .task(id: storage.cursorSwitch, priority: .userInitiated, {
        //            let fakeCursorController = FakeCursorController()
        //            fakeCursorController.clearFakeCursor()
        //            fakeCursorController.createFakeCursor()
        //
        //            ShowAndHideCursor.shared.stop()
        //            if storage.cursorSwitch {
        //                print("storage.cursorSwitch true")
        //                ShowAndHideCursor.shared.start()
        //            }
        //
        //        })
        
        .onChange(of: storage.cursorSwitch, initial: false) { oldValue, newValue in
            let fakeCursorController = FakeCursorController()
            fakeCursorController.clearFakeCursor()
            fakeCursorController.createFakeCursor()
            
            if newValue {
                ShowAndHideCursor.shared.start()
            } else {
                ShowAndHideCursor.shared.stop()
            }
        }
        
    }
    
}
