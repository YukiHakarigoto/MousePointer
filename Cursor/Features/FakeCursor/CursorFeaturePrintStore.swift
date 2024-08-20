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
    
    // 当前光标类型
    @Published var currentCursorType: CursorType = .Arrow
    
    // 光标类型列表
    @Published var listValues: [CursorTypeSample] = []
    
    @Published var cursorTypeSampleData: [CursorTypeSample] = [
        CursorTypeSample(id: 0, type: .Disappear, imageName: "TestCursor-Disappear"),
        CursorTypeSample(id: 1, type: .Arrow, imageName: "CursorType-Arrow"),
        CursorTypeSample(id: 2, type: .Pinwheel, imageName: "CursorType-Pinwheel"),
        CursorTypeSample(id: 3, type: .IBeam, imageName: "CursorType-IBeam"),
        CursorTypeSample(id: 4, type: .PointingHand, imageName: "CursorType-PointingHand"),
        CursorTypeSample(id: 5, type: .OpenHand, imageName: "CursorType-OpenHand"),
        CursorTypeSample(id: 6, type: .ClosedHand, imageName: "CursorType-ClosedHand"),
        CursorTypeSample(id: 7, type: .Crosshair, imageName: "CursorType-Crosshair"),
        CursorTypeSample(id: 8, type: .Crosshair, imageName: "CursorType-WindowAndMenuScreenshotCamera"),
    ]
    
    func initCursorTypeSampleData() {
        for i in cursorTypeSampleData.indices {
//            let observation = featureprintObservationForImage(image: NSImage(named: cursorTypeSampleData[i].imageName)!.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
            
            let observation = featureprintObservationForImage(image: (NSImage(named: cursorTypeSampleData[i].imageName)?.cgImage(forProposedRect: nil, context: nil, hints: nil))!)
            
            cursorTypeSampleData[i].featurePrintObservation = observation
//            print(observation)
        }
//        print(cursorTypeSampleData)
    }

    func comparisonCursorImages(sourceImage: NSImage?) -> CursorType {
        guard let sourceImage = sourceImage else {
            print("没")
            return .Arrow }
        
        var sourceObservation : VNFeaturePrintObservation?
        sourceObservation = featureprintObservationForImage(image: sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil)!)
        
        var tempData = cursorTypeSampleData
        
        for i in tempData.indices {
            do{
                var distance = Float(0)
                if let sourceObservation = sourceObservation{
                    try tempData[i].featurePrintObservation?.computeDistance(&distance, to: sourceObservation)
                    tempData[i].distance = "\(distance)"
                }
            }catch{
                print("errror occurred..")
            }
        }
        
//        print(tempData)
//        print("---")
//        print(cursorTypeSampleData)
        
        // 返回 modelData.first?.imageName 的光标类型
        let temp = tempData.sorted(by: {Float($0.distance)! < Float($1.distance)!}).first
        
        return  temp?.type ?? .Arrow
    }

    
}

struct CursorTypeSample : Identifiable{
    public let id: Int
    public let type: CursorType
    public var imageName : String
    public var featurePrintObservation : VNFeaturePrintObservation?
    public var distance : String = "NA"
}

enum CursorType : String {
    case Disappear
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
