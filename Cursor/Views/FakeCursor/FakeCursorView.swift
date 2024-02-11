//
//  FakeCursorView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 10/2/24.
//

import SwiftUI

struct FakeCursorView: View {
    @StateObject private var globalStore = GlobalStore.shared
    
    let timer = Timer.publish(every: 0.001, on: .main, in: .common).autoconnect()
    //    @State private var timerFresh = 0
    
    var body: some View {
        ZStack {
            Image(nsImage: NSImage(named: "TestCursor")!)
                .resizable()
                .frame(width: 100,height: 100)
        }
        .onReceive(timer) { _ in
            //            timerFresh += 1
            //            print("timerFresh:\(timerFresh)")
            //            globalStore.fakeCursorWindow?.setFrameOrigin(NSEvent.mouseLocation)
            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y - 100))
            
//            // 后台对光标隐藏操作
//            CGSSetConnectionProperty(
//                _CGSDefaultConnection(),
//                _CGSDefaultConnection(),
//                "SetsCursorInBackground" as CFString,
//                kCFBooleanTrue
//            );
//            
//            NSCursor.hide()
            
        }
    }
}
//
//#Preview {
//    FakeCursorView()
//}
