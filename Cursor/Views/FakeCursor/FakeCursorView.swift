//
//  FakeCursorView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 10/2/24.
//

import SwiftUI

struct FakeCursorView: View {
    @StateObject private var storage = Storage.shared
    @StateObject private var globalStore = GlobalStore.shared
    
    // CPU 5%~
    //    let timer = Timer.publish(every: 0.01, on: .main, in: .common).autoconnect()
    // CPU 15%~
    //    let timer = Timer.publish(every: 0.001, on: .main, in: .common).autoconnect()
    // FPS60
    //    let timer = Timer.publish(every: 0.017, on: .main, in: .common).autoconnect()
    // FPS120
    let timer = Timer.publish(every: 0.008, on: .main, in: .common).autoconnect()
    
    @State private var previousSize = NSCursor.currentSystem?.image.size
    
    var body: some View {
        ZStack {
            Image(nsImage: NSImage(named: "TestCursor")!)
                .resizable()
                .frame(width: 30,height: 30)
        }
        .onReceive(timer) { _ in
            
//             设置为系统光标位置
            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y - 30))
//            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x - 30/2, y: NSEvent.mouseLocation.y - 30/2))
            
            // 直接设置系统光标图片
            //            let image = NSImage(named: "TestCursor")
            //            let cursor = NSCursor(image: image!, hotSpot: .zero)
            //            cursor.set()
            
//            let CursorCurrentSystemImageSize = NSCursor.currentSystem?.image.size
//            print("---")
//            print(CursorCurrentSystemImageSize)
            
            let currentSize = NSCursor.currentSystem?.image.size
              
              if previousSize != currentSize {
                print("Cursor size changed: \(currentSize)")
                previousSize = currentSize
              }
            
        }
    }
}


//#Preview {
//    FakeCursorView()
//}
