//
//  GlobalStore.swift
//  Cursor
//
//  Created by YukiHakarigoto on 7/2/24.
//

import Foundation

class GlobalStore : ObservableObject {
    static let shared = GlobalStore()
    // 导航
    @Published var settingsPanel : SettingsPanel?
    
    // PayWall 展示
    @Published var presentingProSheet: Bool = false
}
