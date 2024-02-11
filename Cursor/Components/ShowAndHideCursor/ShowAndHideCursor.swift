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
            
            NSCursor.hide()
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
