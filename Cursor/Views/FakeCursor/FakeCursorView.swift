//
//  FakeCursorView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 10/2/24.
//

import SwiftUI

struct FakeCursorView: View {
    @StateObject private var globalStore = GlobalStore.shared
    
    // CPU 5%~
    let timer = Timer.publish(every: 0.01, on: .main, in: .common).autoconnect()
    // CPU 15%~
//    let timer = Timer.publish(every: 0.001, on: .main, in: .common).autoconnect()
    
    var body: some View {
        ZStack {
            Image(nsImage: NSImage(named: "TestCursor")!)
                .resizable()
                .frame(width: 50,height: 50)
        }
        .onReceive(timer) { _ in
            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y - 50))
            
            hideCursor()
        }
    }
}
//
//#Preview {
//    FakeCursorView()
//}
