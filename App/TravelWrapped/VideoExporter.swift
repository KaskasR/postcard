import AVFoundation
import SceneKit
import UIKit
import Metal

/// Renders the story offline, frame by frame, into a 9:16 H.264 video. Everything stays on device.
final class VideoExporter {
    enum ExportError: Error { case noMetal, writerFailed(String) }

    let size: CGSize
    let fps: Int32

    init(size: CGSize = CGSize(width: 1080, height: 1920), fps: Int32 = 30) {
        self.size = size; self.fps = fps
    }

    func export(story: Story, progress: @escaping (Double) -> Void) async throws -> URL {
        guard let device = MTLCreateSystemDefaultDevice() else { throw ExportError.noMetal }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("travel-\(story.year)-\(UUID().uuidString.prefix(6)).mp4")

        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 12_000_000],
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

        // A separate scene from the on-screen preview, so the two never fight over nodes.
        let animator = GlobeAnimator(story: story)
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = animator.scene
        renderer.pointOfView = animator.cameraNode

        let total = Int(story.duration * Double(fps))
        for i in 0..<total {
            let t = Double(i) / Double(fps)
            animator.apply(t: t)
            let globe = renderer.snapshot(atTime: t, with: size, antialiasingMode: .multisampling4X)
            let frame = HUD.composite(globe: globe, frame: story.frame(at: t), story: story, t: t, size: size)

            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            guard let pool = adaptor.pixelBufferPool, let buffer = Self.pixelBuffer(from: frame, pool: pool) else { continue }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: fps))
            if i % 10 == 0 { progress(Double(i) / Double(total)) }
        }
        input.markAsFinished()
        await writer.finishWriting()
        if writer.status != .completed { throw ExportError.writerFailed(writer.error?.localizedDescription ?? "finish") }
        progress(1)
        return url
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

/// Text overlay burned into the video: place label, running km counter, closing stats card.
enum HUD {
    static func composite(globe: UIImage, frame f: Story.Frame, story: Story, t: Double, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            globe.draw(in: CGRect(origin: .zero, size: size))
            let s = size.width / 1080

            if f.isOutro {
                let fade = CGFloat(min(max((t - (story.duration - story.outro)) / 0.6, 0), 1))
                UIColor(white: 0, alpha: 0.55 * fade).setFill()
                UIBezierPath(rect: CGRect(origin: .zero, size: size)).fill()
                var y = size.height * 0.30
                draw(f.title, size: 84 * s, weight: .heavy, y: y, width: size.width, alpha: fade)
                y += 150 * s
                for line in story.statLines {
                    draw(line, size: 58 * s, weight: .semibold, y: y, width: size.width, alpha: fade)
                    y += 92 * s
                }
                return
            }
            if !f.title.isEmpty {
                pill(f.title, size: 76 * s, centerY: size.height * 0.86, width: size.width)
            }
            if f.km > 0 {
                draw("+\(f.km.formatted()) km", size: 50 * s, weight: .bold, y: size.height * 0.08, width: size.width, alpha: 0.95)
            }
        }
    }

    private static func attrs(_ size: CGFloat, _ weight: UIFont.Weight, alpha: CGFloat) -> [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle(); p.alignment = .center
        let shadow = NSShadow(); shadow.shadowColor = UIColor(white: 0, alpha: 0.6); shadow.shadowBlurRadius = size * 0.15
        return [.font: UIFont.systemFont(ofSize: size, weight: weight), .foregroundColor: UIColor(white: 1, alpha: alpha),
                .paragraphStyle: p, .shadow: shadow]
    }

    private static func draw(_ text: String, size: CGFloat, weight: UIFont.Weight, y: CGFloat, width: CGFloat, alpha: CGFloat) {
        (text as NSString).draw(in: CGRect(x: 0, y: y, width: width, height: size * 1.4), withAttributes: attrs(size, weight, alpha: alpha))
    }

    private static func pill(_ text: String, size: CGFloat, centerY: CGFloat, width: CGFloat) {
        let a = attrs(size, .bold, alpha: 1)
        let textSize = (text as NSString).size(withAttributes: a)
        let rect = CGRect(x: (width - textSize.width) / 2 - size * 0.5, y: centerY - textSize.height / 2 - size * 0.2,
                          width: textSize.width + size, height: textSize.height + size * 0.4)
        UIColor(white: 0.05, alpha: 0.55).setFill()
        UIBezierPath(roundedRect: rect, cornerRadius: size * 0.3).fill()
        (text as NSString).draw(in: CGRect(x: 0, y: centerY - textSize.height / 2, width: width, height: textSize.height), withAttributes: a)
    }
}

/// Debug helper: renders sample stills and the full demo video to a folder, then quits.
/// Run the Mac Catalyst build with `-renderFrames /some/dir`.
enum FrameDump {
    @MainActor
    static func run(to dir: URL) async {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let story = Story(timeline: DemoData.timeline(year: 2026), year: 2026)
        let size = CGSize(width: 540, height: 960)
        let animator = GlobeAnimator(story: story)
        let renderer = SCNRenderer(device: MTLCreateSystemDefaultDevice(), options: nil)
        renderer.scene = animator.scene
        renderer.pointOfView = animator.cameraNode
        var log = "duration \(story.duration)s, legs:\n"
        for leg in story.legs {
            log += "  \(leg.fromLabel) -> \(leg.toLabel) \(leg.transport.rawValue) \(Int(leg.distanceKm)) km @\(String(format: "%.1f", leg.start))s\n"
        }
        let times: [Double] = [0.7] + story.legs.flatMap { [$0.start + $0.duration * 0.5, $0.start + $0.duration] } + [story.duration - 1]
        for (n, t) in times.enumerated() {
            animator.apply(t: t)
            let globe = renderer.snapshot(atTime: t, with: size, antialiasingMode: .multisampling4X)
            let img = HUD.composite(globe: globe, frame: story.frame(at: t), story: story, t: t, size: size)
            try? img.pngData()?.write(to: dir.appendingPathComponent(String(format: "frame-%02d-t%05.1f.png", n, t)))
        }
        if ProcessInfo.processInfo.arguments.contains("-video") {
            do {
                let url = try await VideoExporter().export(story: story) { _ in }
                let dest = dir.appendingPathComponent("demo.mp4")
                try? FileManager.default.removeItem(at: dest)
                try FileManager.default.moveItem(at: url, to: dest)
                log += "video ok\n"
            } catch { log += "video failed: \(error)\n" }
        }
        try? log.write(to: dir.appendingPathComponent("log.txt"), atomically: true, encoding: .utf8)
        exit(0)
    }
}
