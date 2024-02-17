//
//  FeaturePrintObservationForImage.swift
//  Cursor
//
//  Created by YukiHakarigoto on 17/2/24.
//

import Foundation
import Vision
import SwiftUI

func featureprintObservationForImage(image: Image) -> VNFeaturePrintObservation? {
    let requestHandler = VNImageRequestHandler(cgImage: image as! CGImage, options: [:])
    let request = VNGenerateImageFeaturePrintRequest()
    do {
        try requestHandler.perform([request])
        return request.results?.first as? VNFeaturePrintObservation
    } catch {
        print("Vision error: \(error)")
        return nil
    }
}
