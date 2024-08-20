//
//  FakeCursorNSWindowController.swift
//  Cursor
//
//  Created by YukiHakarigoto on 10/2/24.
//

import AppKit
import Foundation
import SwiftUI

class FakeCursorNSWindowController: NSWindowController {
    
    override init(window: NSWindow?) {
        super.init(window: window)
        contentViewController = FakeCursorNSHostingView()
    }
    
    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }
    
    convenience init(screen: NSScreen) {
        let window = NoneInteractNSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel, .hudWindow],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        self.init(window: window)
        
        //  window.level = .screenSaver + 2
    }
}

class FakeCursorNSHostingView: NSViewController {
    override func loadView() {
        view = NSHostingView(rootView: FakeCursorView())
    }
}
