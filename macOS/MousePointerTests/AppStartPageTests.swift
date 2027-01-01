//
//  AppStartPageTests.swift
//  MousePointerTests
//

import Testing
import Foundation
@testable import MousePointer

@Suite("启动页")
struct AppStartPageTests {

    @Test("默认进入库，映射到正确的侧边栏页面")
    func defaultIsLibrary() {
        let previous = UserDefaults.standard.string(forKey: appStartPageKey)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: appStartPageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: appStartPageKey)
            }
        }
        UserDefaults.standard.removeObject(forKey: appStartPageKey)

        #expect(AppStartPage.current == .library)
        #expect(AppStartPage.library.tab == .library)
        #expect(AppStartPage.explore.tab == .home)
        #expect(AppStartPage.workshop.tab == .workshop)
    }

    @Test("可以保存启动页选择")
    func persistsSelection() {
        let previous = UserDefaults.standard.string(forKey: appStartPageKey)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: appStartPageKey)
            } else {
                UserDefaults.standard.removeObject(forKey: appStartPageKey)
            }
        }

        for page in AppStartPage.allCases {
            UserDefaults.standard.set(page.rawValue, forKey: appStartPageKey)
            #expect(AppStartPage.current == page)
        }
    }
}
