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
    
    var body: some View {
        VStack {
            Image(systemName: "globe")
                .imageScale(.large)
                .foregroundStyle(.tint)
            Text("Hello, world!")
            
            Image(nsImage: cursorImage ?? NSImage(named: "TestCursor")!)
        }
        .padding()
        .onReceive(timer) { _ in
            cursorImage = NSCursor.currentSystem?.image
            print(cursorImage ?? "")
            //            print("timerFresh:\(timer)")
        }
    }
}

#Preview {
    ContentView()
}
