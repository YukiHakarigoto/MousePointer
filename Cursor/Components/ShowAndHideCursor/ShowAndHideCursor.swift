//
//  ShowAndHideCursor.swift
//  Cursor
//
//  Created by YukiHakarigoto on 1/1/24.
//

import AppKit

//func hideCursor() {
//    DispatchQueue.global().async {
//        while true {
//
//            // 后台对光标隐藏操作
//            CGSSetConnectionProperty(
//                _CGSDefaultConnection(),
//                _CGSDefaultConnection(),
//                "SetsCursorInBackground" as CFString,
//                kCFBooleanTrue
//            );
//
//            // 隐藏光标的方式
//
//            //            CGDisplayHideCursor(CGMainDisplayID())
//
//            NSCursor.hide()
//
//            // 始终循环执行，避免有显示
//            Thread.sleep(forTimeInterval: 0.001)
//        }
//    }
//}

func hideCursor() {
    DispatchQueue.global().async {
        // 后台对光标隐藏操作
        CGSSetConnectionProperty(
            _CGSDefaultConnection(),
            _CGSDefaultConnection(),
            "SetsCursorInBackground" as CFString,
            kCFBooleanTrue
        );
        
        // 隐藏光标的方式
        
        //            CGDisplayHideCursor(CGMainDisplayID())
        
        //            NSCursor.hide()
        
        // 修改光标图片
        //        let image = NSImage(named: "TestCursor")
        //        image!.size = NSSize(width: 30, height: 30)
        //        let cursor = NSCursor(image: image!, hotSpot: .zero)
        //        cursor.set()
        
        //        let Ccursor = NSCursor.current
        //        print(Ccursor.debugDescription) // 显示光标图片的名称（有bug，仅 arrow）
        //        print(Ccursor.image.description) // 光标图片参数
        
        // 通过设置”指针大小“来修改尺寸，也没有改变size的数值
        //        let Ccursor = NSCursor.currentSystem?.image
        //        print("---")
        //        print(Ccursor?.size)
        
    }
}

func showCursor() {
    DispatchQueue.global().async {
        // 后台对光标隐藏操作
        CGSSetConnectionProperty(
            _CGSDefaultConnection(),
            _CGSDefaultConnection(),
            "SetsCursorInBackground" as CFString,
            kCFBooleanTrue
        );
        
        NSCursor.unhide()
    }
}


class LoopTask {
    
    static let shared = LoopTask()
    
    private var task: DispatchWorkItem?
    
    func start() {
        
        CGSSetConnectionProperty(
            _CGSDefaultConnection(),
            _CGSDefaultConnection(),
            "SetsCursorInBackground" as CFString,
            kCFBooleanTrue
        );
        NSCursor.hide()
        
        task = DispatchWorkItem { [weak self] in
            // task loop logic
            self?.start()
        }
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task!)
    }
    
    func stop() {
        task?.cancel()
        task = nil
        
        CGSSetConnectionProperty(
            _CGSDefaultConnection(),
            _CGSDefaultConnection(),
            "SetsCursorInBackground" as CFString,
            kCFBooleanTrue
        );
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
        NSCursor.unhide()
    }
    
}
