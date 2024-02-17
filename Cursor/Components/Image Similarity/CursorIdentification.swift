//
//  CursorIdentification.swift
//  Cursor
//
//  Created by YukiHakarigoto on 17/2/24.
//

import Foundation
import Vision
import SwiftUI
import AppKit

struct ModelData : Identifiable{
    public let id: Int
    public var imageName : String
    public var distance : String = "NA"
}


var sourceImage = "cursor_source"

var modelData = [
    ModelData(id: 0, imageName: "cursor_1"),
    ModelData(id: 1, imageName: "cursor_2"),
    ModelData(id: 2, imageName: "cursor_3"),
    ModelData(id: 3, imageName: "cursor_4"),
    ModelData(id: 4, imageName: "cursor_5"),
    ModelData(id: 5, imageName: "cursor_6"),
    ModelData(id: 6, imageName: "cursor_7"),
]

func processImages()
{
    
    guard modelData.count > 0 else{
        return
    }
    
    var observation : VNFeaturePrintObservation?
    var sourceObservation : VNFeaturePrintObservation?
    
    sourceObservation = featureprintObservationForImage(image: Image(nsImage: NSImage(named: sourceImage)!))
    
    var tempData = modelData
    
    tempData = modelData.enumerated().map { (i,m) in
        var model = m
        if let uiimage = NSImage(named: model.imageName) {
            observation = featureprintObservationForImage(image: Image(nsImage: uiimage))
            
            do{
                var distance = Float(0)
                if let sourceObservation = sourceObservation{
                    try observation?.computeDistance(&distance, to: sourceObservation)
                    model.distance = "\(distance)"
                }
            }catch{
                print("errror occurred..")
            }
            
        }
        
        return model
    }
    
    modelData = tempData.sorted(by: {Float($0.distance)! < Float($1.distance)!})
}

