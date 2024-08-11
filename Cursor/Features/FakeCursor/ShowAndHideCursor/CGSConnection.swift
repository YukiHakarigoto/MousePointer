//
//  CGSConnection.swift
//  Cursor
//
//  Created by YukiHakarigoto on 16/2/24.
//

import Foundation

func CursorSetsCursorInBackground() {
    // 对光标的操作，后台时也生效
    CGSSetConnectionProperty(
        _CGSDefaultConnection(),
        _CGSDefaultConnection(),
        "SetsCursorInBackground" as CFString,
        kCFBooleanTrue
    );
}
