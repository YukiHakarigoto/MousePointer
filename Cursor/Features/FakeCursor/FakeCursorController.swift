//
//  FakeCursorController.swift
//  Cursor
//
//  Created by YukiHakarigoto on 11/2/24.
//

import Foundation
import AppKit

class FakeCursorController: ObservableObject {
    let storage = Storage.shared
    let globalStore = GlobalStore.shared
    
    func createFakeCursor() -> Void {
        
        guard storage.cursorSwitch else { return }
        
        guard let screen = NSScreen.main else {
            fatalError("unable to locate main screen")
        }
        
        // 确保只有一个 Cursor
        clearFakeCursor()
        
        let fakeCursorNSWindowController = FakeCursorNSWindowController(screen: screen)
        
        // 窗口焦点
        fakeCursorNSWindowController.window?.orderFront(self) // 显示，避免被隐藏
        // 位置
        fakeCursorNSWindowController.window?.setFrameOrigin(NSEvent.mouseLocation)
        
        globalStore.fakeCursorWindow = fakeCursorNSWindowController.window
        
    }
    
    func clearFakeCursor() {
        globalStore.fakeCursorWindow?.close()
        globalStore.fakeCursorWindow = nil
    }
    
}
