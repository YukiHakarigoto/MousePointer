//
//  FakeCursorView.swift
//  Cursor
//
//  Created by YukiHakarigoto on 10/2/24.
//

import SwiftUI
import Foundation
import ImageIO

struct FakeCursorView: View {
    @StateObject private var storage = Storage.shared
    @StateObject private var globalStore = GlobalStore.shared
    @StateObject private var cursorFeaturePrintStore = CursorFeaturePrintStore.shared
    
    // 皮肤刷新到鼠标位置间隔时间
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
        // 根据识别的系统光标类型，展示对应自定义光标类型
        ZStack {
            //            Image(nsImage: NSImage(named: "TestCursor")!)
            
            //            Image("TestCursor")
            //                .resizable()
            //                .frame(width: 30,height: 30)
            
            switch cursorFeaturePrintStore.currentCursorType {
            case .Disappear:
                Image("TestCursor-Disappear")
                    .resizable()
                    .frame(width: 30,height: 30)
            case .Arrow:
                Image("TestCursor-Arrow")
                    .resizable()
                    .frame(width: 30,height: 30)
                    .offset(x: 15, y: 15)
            case .Pinwheel:
                Image("TestCursor-Pinwheel")
                    .resizable()
                    .frame(width: 30,height: 30)
            case .IBeam:
                Image("TestCursor-IBeam")
                    .resizable()
                    .frame(width: 30,height: 30)
                    .offset(x: 15, y: 0)
            case .PointingHand:
                Image("TestCursor-PointingHand")
                    .resizable()
                    .frame(width: 30,height: 30)
                    .offset(x: 15, y: 0)
            case .Crosshair:
                Image("TestCursor-ScreenshotSelectionCrosshair")
                    .resizable()
                    .frame(width: 30,height: 30)
            case .WindowAndMenuScreenshotCamera:
                EmptyView()
            default :
                Image("TestCursor-NotAllowed")
                    .resizable()
                    .frame(width: 30,height: 30)
            }
            
            Rectangle()
                .frame(width: 200, height: 200)
                .opacity(0)
            
        }
        .onAppear {
            //            if let image = NSImage(named: "TestCursor"){
            //                let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            //                let observation = featureprintObservationForImage(image: cgImage!)
            //                print(observation)
            //            }
            
            //            let observation = featureprintObservationForImage(image: NSImage(named: "TestCursor")!.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
            //            print(observation)
            
            //            let observation = featureprintObservationForImage(image: NSImageToCGImage(image: NSImage(named: "TestCursor")))
            //            print(observation)
            
        }
        .onReceive(timer) { _ in
            
            //             设置为系统光标位置
            //            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y - 30))
            
            // 测试视图影响系统光标状态的问题
            //            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x - 130, y: NSEvent.mouseLocation.y - 130))
            //            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x - 30/2, y: NSEvent.mouseLocation.y - 30/2))
            globalStore.fakeCursorWindow?.setFrameOrigin(CGPoint(x: NSEvent.mouseLocation.x - 200/2, y: NSEvent.mouseLocation.y - 200/2))
            
            // 直接设置系统光标图片
            //            let image = NSImage(named: "TestCursor")
            //            let cursor = NSCursor(image: image!, hotSpot: .zero)
            //            cursor.set()
            
            //            let CursorCurrentSystemImageSize = NSCursor.currentSystem?.image.size
            //            print("---")
            //            print(CursorCurrentSystemImageSize)
            
            let currentSize = NSCursor.currentSystem?.image.size
            
            if previousSize != currentSize {
                //                print("Cursor size changed: \(currentSize)")
                let currentType = cursorFeaturePrintStore.comparisonCursorImages(sourceImage: NSCursor.currentSystem?.image)
                cursorFeaturePrintStore.currentCursorType = currentType
                //                  print(currentType)
                
                previousSize = currentSize
            }
            
        }
    }
}


//#Preview {
//    FakeCursorView()
//}
