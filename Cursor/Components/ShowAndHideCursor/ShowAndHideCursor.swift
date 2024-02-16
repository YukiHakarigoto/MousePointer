//
//  ShowAndHideCursor.swift
//  Cursor
//
//  Created by YukiHakarigoto on 1/1/24.
//

import AppKit

class ShowAndHideCursor {
    
    static let shared = ShowAndHideCursor()
    
    private var task: DispatchWorkItem?
    
    func start() {
        
        NSCursor.hide()
        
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
    }
    
}
