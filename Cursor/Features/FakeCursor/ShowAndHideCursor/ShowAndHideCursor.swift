//
//  ShowAndHideCursor.swift
//  Cursor
//
//  Created by YukiHakarigoto on 1/1/24.
//

import AppKit

class ShowAndHideCursor {
    
    let storage = Storage.shared
    
    static let shared = ShowAndHideCursor()
    
    private var task: DispatchWorkItem?
    
    func start() {
        
        NSCursor.hide()
        NSCursor.hide()
        NSCursor.hide()
        NSCursor.hide()
        
        print("hidding")
        
        task = DispatchWorkItem { [weak self] in
            // task loop logic
            self?.start()
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task!)
    }
    
    func stop() {
        task?.cancel()
        task = nil
        
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.pop()
        NSCursor.current.set()
            
        // 重复执行隐藏系统光标
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            NSCursor.unhide()
            NSCursor.unhide()
            NSCursor.unhide()
            NSCursor.unhide()
            NSCursor.unhide()
            NSCursor.pop()
            NSCursor.current.set()
        }
            
        
        print("stop hide")
    }
    
}
