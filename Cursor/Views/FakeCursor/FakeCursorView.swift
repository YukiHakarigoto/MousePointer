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
                .frame(width: 100,height: 100)
        }
    }
}
//
//#Preview {
//    FakeCursorView()
//}
