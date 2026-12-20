import AVFoundation
import SceneKit
import SwiftUI
import UIKit
import Metal
import TripCore

/// Renders the story offline, frame by frame, into a 9:16 H.264 video. Everything stays on device.
final class VideoExporter: @unchecked Sendable {
    enum ExportError: LocalizedError {
        case noMetal, writerFailed(String)
        var errorDescription: String? {
            switch self {
            case .noMetal: return "This device can't render 3D graphics."
            case .writerFailed(let s): return "Couldn't write the video (\(s))."
            }
        }
    }

    let size: CGSize
    let fps: Int32

    init(size: CGSize = CGSize(width: 1080, height: 1920), fps: Int32 = 30) {
        self.size = size; self.fps = fps
    }

    /// Hero photos for every stop, loaded once before rendering.
    static func loadPhotos(for story: Story, size: CGFloat = 600) -> [String: UIImage] {
        var out: [String: UIImage] = [:]
        for id in Set(story.legs.compactMap(\.heroPhotoID)) {
            if let img = PhotoLoader.shared.imageSync(id: id, size: CGSize(width: size, height: size)) { out[id] = img }
        }
        return out
    }

    func export(story: Story, style: GlobeStyle, patches: [MapPatches.Image] = [],
                progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let device = MTLCreateSystemDefaultDevice() else { throw ExportError.noMetal }
        let slug = story.title.lowercased().replacingOccurrences(of: " ", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("postcard-\(slug)-\(UUID().uuidString.prefix(4)).mp4")

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 14_000_000,
                                              AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: Int(size.width),
            kCVPixelBufferHeightKey as String: Int(size.height),
        ])
        writer.add(input)
        guard writer.startWriting() else { throw ExportError.writerFailed(writer.error?.localizedDescription ?? "start") }
        writer.startSession(atSourceTime: .zero)

        let photos = Self.loadPhotos(for: story)
        // A separate scene from the on-screen preview, so the two never fight over nodes.
        let director = ReelDirector(story: story)
        let animator = GlobeAnimator(director: director, style: style)
        animator.addPatches(patches.map { MapPatch($0, emissive: style.isEmissive) })
        let credit = patches.isEmpty ? nil : Self.mapsCredit
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = animator.scene
        renderer.pointOfView = animator.cameraNode

        let total = Int(story.duration * Double(fps))
        for i in 0..<total {
            try Task.checkCancellation()
            let t = Double(i) / Double(fps)
            animator.apply(t: t)
            let globe = renderer.snapshot(atTime: t, with: size, antialiasingMode: .multisampling4X)
            let hud = await Self.renderHUD(t: t, director: director, photos: photos, size: size, credit: credit)
            let frame = Self.composite(globe: globe, hud: hud, size: size)

            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            guard let pool = adaptor.pixelBufferPool, let buffer = Self.pixelBuffer(from: frame, pool: pool) else { continue }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
            if i % 5 == 0 { progress(Double(i) / Double(total)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw ExportError.writerFailed(writer.error?.localizedDescription ?? "finish") }
        progress(1)
        return url
    }

    static let mapsCredit = "Close-up maps © Apple"

    @MainActor
    static func renderHUD(t: Double, director: ReelDirector, photos: [String: UIImage], size: CGSize, credit: String? = nil) -> UIImage? {
        // Lay out on a 360-wide canvas and scale up, so text sizes match the preview.
        let canvas = CGSize(width: 360, height: 360 * size.height / size.width)
        let renderer = ImageRenderer(content: ReelHUD(t: t, director: director, photos: photos, credit: credit)
            .frame(width: canvas.width, height: canvas.height)
            .environment(\.colorScheme, .dark))
        renderer.scale = size.width / canvas.width
        renderer.isOpaque = false
        return renderer.uiImage
    }

    static func composite(globe: UIImage, hud: UIImage?, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            globe.draw(in: CGRect(origin: .zero, size: size))
            hud?.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    private static func pixelBuffer(from image: UIImage, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer, let cg = image.cgImage else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return buffer
    }
}

/// Debug helper: renders sample stills (and optionally the demo video) to a folder, then
/// quits. Run with `-renderFrames /some/dir [-style night] [-video] [-dense]`.
enum FrameDump {
    @MainActor
    static func run(to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-vehicles") { renderVehicles(to: dir, args: args); exit(0) }
        var style = GlobeStyle.satellite
        if let i = args.firstIndex(of: "-style"), i + 1 < args.count, let s = GlobeStyle(rawValue: args[i + 1]) { style = s }
        let timeline = DemoData.timeline(year: 2026)
        let routes = await AppModel.loadRoutes(for: timeline)
        var options = ReelOptions()
        if let i = args.firstIndex(of: "-pace"), i + 1 < args.count, let p = ReelOptions.Pace(rawValue: args[i + 1]) { options.pace = p }
        if let i = args.firstIndex(of: "-vehicleSet"), i + 1 < args.count, let v = VehicleSet(rawValue: args[i + 1]) { options.vehicles = v }
        if let i = args.firstIndex(of: "-palette"), i + 1 < args.count, let v = RoutePalette(rawValue: args[i + 1]) { options.palette = v }
        if args.contains("-noTrails") { options.separateTrails = false }
        var story = Story(timeline: timeline, title: "2026 in travel", routes: routes, options: options)
        if let i = args.firstIndex(of: "-legs"), i + 1 < args.count {
            // e.g. -legs 4-7: only those legs (to look at one trip closely)
            let parts = args[i + 1].split(separator: "-").compactMap { Int($0) }
            if parts.count == 2 {
                let ids = Set(story.legs[parts[0]...min(parts[1], story.legs.count - 1)].map(\.id))
                story = Story(timeline: timeline, title: "Trip", legIDs: ids, routes: routes, options: options)
            }
        }
        let size = CGSize(width: 540, height: 960)
        let director = ReelDirector(story: story)
        let animator = GlobeAnimator(director: director, style: style)
        let patches = args.contains("-noPatches") ? [] : await MapPatches.fetch(for: story, style: style)
        animator.addPatches(patches.map { MapPatch($0, emissive: style.isEmissive) })
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = animator.scene
        renderer.pointOfView = animator.cameraNode
        let photos = VideoExporter.loadPhotos(for: story)
        var log = "duration \(story.duration)s, style \(style.rawValue), routes \(routes.count), patches \(patches.count), legs:\n"
        for leg in story.legs {
            log += "  \(leg.fromLabel) -> \(leg.toLabel) \(leg.transport.rawValue) \(Int(leg.distanceKm)) km @\(String(format: "%.1f", leg.start))s route=\(leg.route?.count ?? 0)\n"
        }
        var times: [Double] = [0.9] + story.legs.flatMap { [$0.start + $0.duration * 0.5, $0.start + $0.duration + 0.3] } + [story.duration - 1]
        if let i = args.firstIndex(of: "-times"), i + 1 < args.count {
            times = args[i + 1].split(separator: ",").compactMap { Double($0) }
        }
        if args.contains("-dense") { times = stride(from: 0.0, to: story.duration, by: 0.1).map { $0 } }
        for (n, t) in times.enumerated() {
            animator.apply(t: t)
            let globe = renderer.snapshot(atTime: t, with: size, antialiasingMode: .multisampling4X)
            let hud = VideoExporter.renderHUD(t: t, director: director, photos: photos, size: size,
                                              credit: patches.isEmpty ? nil : VideoExporter.mapsCredit)
            let img = VideoExporter.composite(globe: globe, hud: hud, size: size)
            try? img.jpegData(compressionQuality: 0.85)?.write(to: dir.appendingPathComponent(String(format: "frame-%03d-t%05.1f.jpg", n, t)))
        }
        if args.contains("-video") {
            do {
                let url = try await VideoExporter().export(story: story, style: style, patches: patches) { _ in }
                let dest = dir.appendingPathComponent("demo.mp4")
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: url, to: dest)
                log += "video ok\n"
            } catch { log += "video failed: \(error)\n" }
        }
        try? log.write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }

    /// Renders every vehicle of each set (or `-set name`) from a 3/4 showcase angle and
    /// from the reel's own top-down angle over a map, as `veh-<set>-<transport>-<view>.png`.
    @MainActor
    static func renderVehicles(to dir: URL, args: [String]) {
        var sets = VehicleSet.allCases
        if let i = args.firstIndex(of: "-set"), i + 1 < args.count, let s = VehicleSet(rawValue: args[i + 1]) { sets = [s] }
        let palette = RoutePalette.postcard
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        for set in sets {
            for t in Transport.allCases {
                for view in ["hero", "reel"] {
                    let scene = SCNScene()
                    scene.background.contents = Theme.ink
                    let v = Vehicles.make(t, set: set, accent: palette.accent(for: t))
                    scene.rootNode.addChildNode(v)
                    if view == "reel" {
                        // Map underneath, like the video at a close zoom.
                        let ground = SCNNode(geometry: SCNPlane(width: 6, height: 6))
                        let m = SCNMaterial(); m.lightingModel = .lambert
                        m.diffuse.contents = GlobeStyle.satellite.texture()
                        m.diffuse.contentsTransform = SCNMatrix4MakeScale(0.18, 0.36, 1)
                        ground.geometry?.firstMaterial = m
                        ground.eulerAngles.x = -.pi / 2
                        scene.rootNode.addChildNode(ground)
                        if t == .flight { v.simdPosition.y = 0.35 }   // planes fly above the map
                    }
                    let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera?.fieldOfView = 30
                    cam.camera?.zNear = 0.01
                    cam.simdPosition = view == "hero" ? simd_float3(1.55, 1.0, -1.75) : simd_float3(0.0, 2.6, 1.35)
                    cam.simdLook(at: simd_float3(0, 0.12, 0), up: simd_float3(0, 1, 0), localFront: simd_float3(0, 0, -1))
                    scene.rootNode.addChildNode(cam)
                    GlobeKit.addLights(to: scene, cameraNode: cam, style: .satellite)
                    renderer.scene = scene
                    renderer.pointOfView = cam
                    let img = renderer.snapshot(atTime: 0, with: CGSize(width: 360, height: 360), antialiasingMode: .multisampling4X)
                    try? img.pngData()?.write(to: dir.appendingPathComponent("veh-\(set.rawValue)-\(t.rawValue)-\(view).png"))
                }
            }
        }
    }
}
