//
//  FeaturePrintObservationForImage.swift
//  Cursor
//
//  Created by YukiHakarigoto on 17/2/24.
//

import Foundation
import Vision
import SwiftUI

// 图片得出特征值
func featureprintObservationForImage(image: CGImage) -> VNFeaturePrintObservation? {
    let requestHandler = VNImageRequestHandler(cgImage: image, options: [:])
    let request = VNGenerateImageFeaturePrintRequest()
    do {
        try requestHandler.perform([request])
        return request.results?.first as? VNFeaturePrintObservation
    } catch {
        print("Vision error: \(error)")
        return nil
    }
}

//// NSImage 转换为 CGFloat
//func NSImageToCGImage(image: NSImage?) -> CGImage? {
//    guard let image = NSImage(named: "Icon") else { return nil }
//    
//    let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
//    return cgImage
//}
