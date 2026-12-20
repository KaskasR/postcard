import UIKit
import Photos
import SwiftUI

/// Loads photos straight from the user's library by asset id. Nothing is copied or
/// re-downloaded into the app: PhotoKit serves cached thumbnails, and full-size images
/// are fetched only when one is opened (from iCloud if the device keeps optimised storage).
/// Demo-mode ids ("demo…") get generated postcard-style placeholders instead.
final class PhotoLoader: @unchecked Sendable {
    static let shared = PhotoLoader()
    private let manager = PHCachingImageManager()
    private let memory = NSCache<NSString, UIImage>()

    init() { memory.countLimit = 400 }

    func image(id: String, size: CGSize, contentMode: PHImageContentMode = .aspectFill, network: Bool = true) async -> UIImage? {
        let key = "\(id)@\(Int(size.width))x\(Int(size.height))" as NSString
        if let hit = memory.object(forKey: key) { return hit }
        let img: UIImage?
        if id.hasPrefix("demo") {
            img = DemoPhotos.image(for: id, size: size)
        } else {
            img = await fetch(id: id, size: size, contentMode: contentMode, network: network)
        }
        if let img { memory.setObject(img, forKey: key) }
        return img
    }

    private func fetch(id: String, size: CGSize, contentMode: PHImageContentMode, network: Bool) async -> UIImage? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .fast
        opts.isNetworkAccessAllowed = network
        if let img = await request(asset, size: size, contentMode: contentMode, options: opts) { return img }
        // The full photo couldn't be read or downloaded (a damaged file, or iCloud can't fetch
        // it because the phone is out of space): the small thumbnail on the phone still works.
        let fallback = PHImageRequestOptions()
        fallback.deliveryMode = .fastFormat
        fallback.resizeMode = .fast
        fallback.isNetworkAccessAllowed = false
        return await request(asset, size: size, contentMode: contentMode, options: fallback)
    }

    private func request(_ asset: PHAsset, size: CGSize, contentMode: PHImageContentMode,
                         options: PHImageRequestOptions) async -> UIImage? {
        await withCheckedContinuation { cont in
            manager.requestImage(for: asset, targetSize: size, contentMode: contentMode, options: options) { img, _ in
                cont.resume(returning: img)
            }
        }
    }

    /// Blocking variant for the video exporter (runs off the main thread).
    func imageSync(id: String, size: CGSize) -> UIImage? {
        if id.hasPrefix("demo") { return DemoPhotos.image(for: id, size: size) }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let opts = PHImageRequestOptions()
        opts.isSynchronous = true
        opts.deliveryMode = .highQualityFormat
        opts.isNetworkAccessAllowed = true
        var result: UIImage?
        manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: opts) { img, _ in result = img }
        if result == nil {
            opts.deliveryMode = .fastFormat
            opts.isNetworkAccessAllowed = false
            manager.requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: opts) { img, _ in result = img }
        }
        return result
    }

    func date(id: String) -> Date? {
        if id.hasPrefix("demo") { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject?.creationDate
    }
}

/// Generated stand-ins for demo photos: soft gradient "postcards" with the place name.
enum DemoPhotos {
    /// Demo ids look like "demo<N>|<City>".
    static func image(for id: String, size: CGSize) -> UIImage {
        let parts = id.split(separator: "|")
        let city = parts.count > 1 ? String(parts[1]) : "Somewhere"
        var rng = SplitMix(seed: UInt64(abs(id.hashValue % 100_000)) &+ UInt64(city.unicodeScalars.reduce(0) { $0 + Int($1.value) }))
        let palettes: [(UInt32, UInt32)] = [(0xF6A6C1, 0x8E6FD8), (0xFFC98B, 0xE5617D), (0x8FD3F4, 0x5A6FD8),
                                            (0xB8E986, 0x3FA28C), (0xFFE29A, 0xF08A5D), (0xC9A8FF, 0x5A3A66)]
        let seedIndex = abs(city.hashValue) % palettes.count
        let (a, b) = palettes[(seedIndex + Int(rng.unit() * 2)) % palettes.count]
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [UIColor(hex: a).cgColor, UIColor(hex: b).cgColor] as CFArray, locations: [0, 1])!
            cg.drawLinearGradient(g, start: .zero, end: CGPoint(x: size.width * 0.3, y: size.height), options: [])
            // Sun and hills.
            UIColor(white: 1, alpha: 0.85).setFill()
            let r = size.width * CGFloat(0.09 + rng.unit() * 0.06)
            cg.fillEllipse(in: CGRect(x: size.width * CGFloat(0.55 + rng.unit() * 0.2), y: size.height * 0.18, width: r * 2, height: r * 2))
            UIColor(white: 0, alpha: 0.18).setFill()
            let hills = UIBezierPath()
            hills.move(to: CGPoint(x: 0, y: size.height))
            for k in 0...6 {
                let x = size.width * CGFloat(k) / 6
                hills.addLine(to: CGPoint(x: x, y: size.height * CGFloat(0.62 + rng.unit() * 0.14)))
            }
            hills.addLine(to: CGPoint(x: size.width, y: size.height)); hills.close(); hills.fill()
            // Label thumbnails only: big images get titles drawn over them by the app.
            guard max(size.width, size.height) <= 400 else { return }
            let p = NSMutableParagraphStyle(); p.alignment = .center
            let font = UIFont.systemFont(ofSize: size.width * 0.11, weight: .heavy)
            (city as NSString).draw(in: CGRect(x: 0, y: size.height * 0.72, width: size.width, height: size.width * 0.16),
                                    withAttributes: [.font: font, .foregroundColor: UIColor.white, .paragraphStyle: p])
        }
    }
}

/// SwiftUI view for a library photo by id.
struct LibraryPhoto: View {
    let id: String?
    var size: CGSize = CGSize(width: 300, height: 300)
    var contentMode: ContentMode = .fill
    @State private var image: UIImage?

    var body: some View {
        // The base colour decides the size; the photo is an overlay so a portrait or
        // panorama never grows the cell it sits in.
        Color.pcRaised
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                }
            }
            .clipped()
            .contentShape(Rectangle())
        .task(id: id) {
            guard let id else { return }
            let scale = UIScreen.main.scale
            let img = await PhotoLoader.shared.image(id: id, size: CGSize(width: size.width * scale, height: size.height * scale),
                                                     contentMode: contentMode == .fill ? .aspectFill : .aspectFit)
            withAnimation(.easeOut(duration: 0.2)) { image = img }
        }
    }
}
