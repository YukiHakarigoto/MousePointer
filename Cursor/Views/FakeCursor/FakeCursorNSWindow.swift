//
//  FakeCursorNSWindow.swift
//  Cursor
//
//  Created by YukiHakarigoto on 10/2/24.
//

import Foundation
import AppKit

class FakeCursorNSWindow: NSWindow {
    override var canBecomeKey: Bool {
        false
    }

    override var canBecomeMain: Bool {
        false
    }
}
