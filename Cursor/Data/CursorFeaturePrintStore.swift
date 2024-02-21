//
//  CursorFeaturePrintStore.swift
//  Cursor
//
//  Created by YukiHakarigoto on 21/2/24.
//

import Foundation
import Vision
import AppKit

class CursorFeaturePrintStore : ObservableObject {
    
    static let shared = CursorFeaturePrintStore()
    
    // 光标类型列表
    @Published var listValues: [CursorTypeSample] = []
    
    @Published var cursorTypeSampleData: [CursorTypeSample] = [
        CursorTypeSample(id: 0, type: .Arrow, imageName: "CursorType-Arrow"),
        CursorTypeSample(id: 1, type: .Pinwheel, imageName: "CursorType-Pinwheel"),
        CursorTypeSample(id: 2, type: .IBeam, imageName: "CursorType-IBeam"),
        CursorTypeSample(id: 3, type: .PointingHand, imageName: "CursorType-PointingHand"),
        CursorTypeSample(id: 4, type: .OpenHand, imageName: "CursorType-OpenHand"),
        CursorTypeSample(id: 5, type: .ClosedHand, imageName: "CursorType-ClosedHand"),
        CursorTypeSample(id: 6, type: .Crosshair, imageName: "CursorType-Crosshair"),
    ]
    
    func initCursorTypeSampleData() {
        for i in cursorTypeSampleData.indices {
            let observation = featureprintObservationForImage(image: NSImage(named: cursorTypeSampleData[i].imageName)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
            
            cursorTypeSampleData[i].featurePrintObservation = observation
            print(observation)
        }
        print(cursorTypeSampleData)
    }
    
}

struct CursorTypeSample : Identifiable{
    public let id: Int
    public let type: CursorType
    public var imageName : String
    public var featurePrintObservation : VNFeaturePrintObservation?
}

enum CursorType : String {
    case Arrow
    case Pinwheel
    case IBeam
    case PointingHand
    case OpenHand
    case ClosedHand
    case Crosshair
    case ScreenshotSelectionCrosshair
    case WindowAndMenuScreenshotCamera
    case MoveUpOrDown
    case MoveLeftOrRight
    case MoveUp
    case MoveDown
    case MoveLeft
    case MoveRight
}
