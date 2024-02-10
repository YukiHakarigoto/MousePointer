//
//  FakeCursorView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 10/2/24.
//

import SwiftUI

struct FakeCursorView: View {
    let screen: NSScreen
    
    var body: some View {
        ZStack {
            Image(nsImage: NSImage(named: "TestCursor")!)
                .resizable()
                .frame(width: 500,height: 500)
        }
        .frame(width: screen.frame.width, height: screen.frame.height)
    }
}
//
//#Preview {
//    FakeCursorView()
//}
