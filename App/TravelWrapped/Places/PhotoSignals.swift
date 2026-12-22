import Foundation
import Photos
import UIKit
import Vision
import TripCore

/// What the phone itself can tell about a photo, all on device: GPS accuracy, what the
/// scene looks like (food, bedroom, museum...) and any text on signs, menus and receipts,
/// Japanese included. Photos never leave the phone.
enum PhotoSignals {
    struct Result: Sendable {
        var accuracy: Double?
        var labels: [String: Double]
        var text: [String]
    }

    /// GPS accuracy for many photos at once (no image loading, fast).
    static func accuracies(ids: [String]) -> [String: Double] {
        let real = ids.filter { !$0.hasPrefix("demo") }
        guard !real.isEmpty else { return [:] }
        var out: [String: Double] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: real, options: nil).enumerateObjects { asset, _, _ in
            if let acc = asset.location?.horizontalAccuracy, acc > 0 { out[asset.localIdentifier] = acc }
        }
        return out
    }

    /// Scene labels and text for one photo. Runs off the main thread.
    static func analyze(id: String) async -> Result? {
        guard !id.hasPrefix("demo") else { return nil }
        return await Task.detached(priority: .utility) { () -> Result? in
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
                  let image = loadImage(asset), let cg = image.cgImage else { return nil }
            let classify = VNClassifyImageRequest()
            let text = VNRecognizeTextRequest()
            text.recognitionLevel = .accurate
            text.usesLanguageCorrection = true
            text.recognitionLanguages = ["ja-JP", "en-US", "zh-Hans", "ko-KR", "fr-FR", "it-IT", "es-ES", "de-DE"]
            let handler = VNImageRequestHandler(cgImage: cg, orientation: .init(image.imageOrientation), options: [:])
            try? handler.perform([classify, text])
            var labels: [String: Double] = [:]
            for o in (classify.results ?? []).prefix(15) where o.confidence > 0.25 {
                labels[o.identifier] = Double(o.confidence)
            }
            let lines = (text.results ?? []).compactMap { $0.topCandidates(1).first }
                .filter { $0.confidence > 0.3 }.map(\.string).prefix(30)
            return Result(accuracy: asset.location?.horizontalAccuracy, labels: labels, text: Array(lines))
        }.value
    }

    private static func loadImage(_ asset: PHAsset) -> UIImage? {
        let opts = PHImageRequestOptions()
        opts.isSynchronous = true
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = false   // on-device copy only; no iCloud downloads for this
        var out: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 1024, height: 1024),
                                              contentMode: .aspectFit, options: opts) { img, _ in out = img }
        return out
    }
}

private extension CGImagePropertyOrientation {
    init(_ o: UIImage.Orientation) {
        switch o {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
