//
//  GlobalStore.swift
//  Cursor
//
//  Created by YukiHakarigoto on 7/2/24.
//

import Foundation
import AppKit

class GlobalStore : ObservableObject {
    static let shared = GlobalStore()
    // 导航
    @Published var settingsPanel: SettingsPanel?
    
    // PayWall 展示
    @Published var presentingProSheet: Bool = false
    
    // 光标浮窗窗口
    @Published var fakeCursorWindow: NSWindow?
    
    // 光标类型列表
    @Published var listValues: [ModelData] = []
}
