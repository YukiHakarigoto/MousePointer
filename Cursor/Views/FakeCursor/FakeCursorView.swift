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
    //    let timer = Timer.publish(every: 0.01, on: .main, in: .common).autoconnect()
    // CPU 15%~
    //    let timer = Timer.publish(every: 0.001, on: .main, in: .common).autoconnect()
    // FPS60
    //    let timer = Timer.publish(every: 0.017, on: .main, in: .common).autoconnect()
    // FPS120
    let timer = Timer.publish(every: 0.008, on: .main, in: .common).autoconnect()
    
    var body: some View {
        ZStack {
            //            Image(nsImage: NSImage(named: "TestCursor")!)
            //                .resizable()
            //                .frame(width: 30,height: 30)
        }
        .onReceive(timer) { _ in
            
            // 前台app名称
            //            print(frontmostApplication())
            //            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y - 30))
            
            // 设置为系统光标位置
            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x - 30/2, y: NSEvent.mouseLocation.y - 30/2))
            
            // 直接设置系统光标图片
            //            let image = NSImage(named: "TestCursor")
            //            let cursor = NSCursor(image: image!, hotSpot: .zero)
            //            cursor.set()
            
        }
        .onAppear {
            // Add the event tap to our runloop
            CFRunLoopAddSource(
                CFRunLoopGetCurrent(),
                CFMachPortCreateRunLoopSource(kCFAllocatorDefault, eventTap, 0),
                .commonModes
            )
            
            let periodSeconds = 1.0
            // Add a timer for periodic checking
            CFRunLoopAddTimer(CFRunLoopGetCurrent(), CFRunLoopTimerCreateWithHandler(
                kCFAllocatorDefault,
                CFAbsoluteTimeGetCurrent() + periodSeconds, periodSeconds, 0, 0,
                { timer in
                    guard eventTargetPid != dockPid else {
                        print("Dock")
                        return
                    }
                    
                    print("Not dock")
                    // Do things. This code will not run if the dock is getting events, which seems to always be the case if mission control or command switcher are active
                }), .commonModes)
            
            CFRunLoopRun()
            
        }
    }
}
//
//#Preview {
//    FakeCursorView()
//}

func frontmostApplication() -> String {
    if let w = NSWorkspace.shared.frontmostApplication?.localizedName {
        return w
    }
    return "*Error*"
}

import Foundation
import AppKit

let dockPid = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier

var eventTargetPid: Int32?

let eventTap = CGEvent.tapCreate(
    tap: .cgAnnotatedSessionEventTap,
    place: .headInsertEventTap,
    options: .listenOnly,
    eventsOfInterest: CGEventMask(
        (1 << CGEventType.mouseMoved.rawValue)
        | (1 << CGEventType.keyDown.rawValue)
    ),
    callback: { (tapProxy, type, event, _:UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? in
        // Now, each time the mouse moves this var will receive the event's target pid
        eventTargetPid = Int32(event.getIntegerValueField(.eventTargetUnixProcessID))
        return nil
    },
    userInfo: nil
)!

