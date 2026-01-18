//
//  Storage.swift
//  Cursor
//
//  Created by YukiHakarigoto on 1/2/24.
//

import Foundation
import SwiftUI

// App Storage 存储名
enum AppStorageName : String {
    case first_launch
    
    enum cursor: String {
        case cursor_switch
    }
}

class Storage: ObservableObject {
    static let shared = Storage()
    
    // 首次运行
    @AppStorage(AppStorageName.first_launch.rawValue) var firstLaunch: Bool = true
    
    // 通用设置
    
    // Cursor
    // 开关
    @AppStorage(AppStorageName.cursor.cursor_switch.rawValue) var cursorSwitch: Bool = true
    
}
