//
//  ContentView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 1/1/24.
//

import SwiftUI
import AppKit

struct ContentView: View {
    
    // 展示当前光标外观
    
    @State var cursorImage: NSImage?
    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    
    @State var testCursorImage: NSImage?
    
    var body: some View {
        VStack {
            Image(systemName: "globe")
                .imageScale(.large)
                .foregroundStyle(.tint)
            Text("Hello, world!")
            
            Image(nsImage: cursorImage ?? NSImage(named: "TestCursor")!)
            
            Image(nsImage: testCursorImage ?? NSImage(named: "TestCursor")!)
        }
        .padding()
        .onReceive(timer) { _ in
            cursorImage = NSCursor.currentSystem?.image
//            print(cursorImage ?? "")
            //            print("timerFresh:\(timer)")
        }
        .onAppear {
          if let url = Bundle.main.url(forResource: "BUSY_L", withExtension: "cur"),
             let source = CGImageSourceCreateWithURL(url as CFURL, nil),
             let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            
            testCursorImage = NSImage(cgImage: cgImage, size: .zero)
          }
        }
    }
}

#Preview {
    ContentView()
}
