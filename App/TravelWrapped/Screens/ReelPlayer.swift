import SwiftUI
import SceneKit
import Photos
import TripCore

/// Playback clock shared by the SceneKit render loop and the SwiftUI overlay.
@Observable
final class PlaybackClock: @unchecked Sendable {
    private(set) var isPlaying = true
    private var anchorDate = Date()
    private var anchorT: Double = 0
    let duration: Double

    init(duration: Double) { self.duration = duration }

    func t(at now: Date = Date()) -> Double {
        guard isPlaying else { return anchorT }
        return min(anchorT + now.timeIntervalSince(anchorDate), duration)
    }

    func play() {
        if t() >= duration { anchorT = 0 }
        anchorDate = Date(); isPlaying = true
    }
    func pause() { anchorT = t(); isPlaying = false }
    func seek(_ t: Double) { anchorT = min(max(t, 0), duration); anchorDate = Date() }
    func restart() { anchorT = 0; anchorDate = Date(); isPlaying = true }
}

struct ReelPlayerView: View {
    let story: Story
    @Environment(\.dismiss) private var dismiss
    @AppStorage(GlobeStyle.storageKey) private var styleRaw = GlobeStyle.satellite.rawValue
    @State private var clock: PlaybackClock
    @State private var photos: [String: UIImage] = [:]
    @State private var exportProgress: Double?
    @State private var exportedURL: URL?
    @State private var exportError: String?
    @State private var savedToPhotos = false
    @State private var scrubbing = false
    @State private var exportTask: Task<Void, Never>?

    init(story: Story) {
        self.story = story
        _clock = State(initialValue: PlaybackClock(duration: story.duration))
    }

    private var style: GlobeStyle { GlobeStyle(rawValue: styleRaw) ?? .satellite }

    var body: some View {
        ZStack {
            PCBackground()
            VStack(spacing: 14) {
                topBar
                // The video itself, at its real 9:16 shape: what you see is what you export.
                GeometryReader { geo in
                    let w = min(geo.size.width, geo.size.height * 9 / 16)
                    ZStack {
                        GlobePreview(story: story, style: style, clock: clock)
                            .id(style)
                        TimelineView(.animation(paused: !clock.isPlaying)) { ctx in
                            ReelHUD(frame: story.frame(at: clock.t(at: ctx.date)), story: story, photos: photos)
                        }
                    }
                    .frame(width: w, height: w * 16 / 9)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 1))
                    .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onTapGesture { clock.isPlaying ? clock.pause() : clock.play() }
                }
                bottomBar
            }
            if let p = exportProgress { exportOverlay(p) }
        }
        .task { photos = await Self.loadPhotos(story); clock.restart() }
        .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    static func loadPhotos(_ story: Story) async -> [String: UIImage] {
        var out: [String: UIImage] = [:]
        for id in Set(story.legs.compactMap(\.heroPhotoID)) {
            if let img = await PhotoLoader.shared.image(id: id, size: CGSize(width: 600, height: 600)) { out[id] = img }
        }
        return out
    }

    private var topBar: some View {
        HStack {
            CircleIconButton(systemName: "xmark") { exportTask?.cancel(); dismiss() }
            Spacer()
            Text(story.title).font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
            Spacer()
            Menu {
                Picker("Map", selection: $styleRaw) {
                    ForEach(GlobeStyle.allCases) { s in Text(s.title).tag(s.rawValue) }
                }
            } label: {
                Image(systemName: "globe.europe.africa.fill")
                    .font(.system(size: 16, weight: .bold))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.pcInk.opacity(0.55)))
                    .overlay(Circle().stroke(Color.white.opacity(0.14), lineWidth: 1))
            }
            .foregroundStyle(.white)
            .accessibilityLabel("Map style")
        }
        .padding(.horizontal, 18).padding(.top, 4)
    }

    private var bottomBar: some View {
        VStack(spacing: 14) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !clock.isPlaying || scrubbing)) { ctx in
                let t = clock.t(at: ctx.date)
                HStack(spacing: 10) {
                    Text(Self.time(t)).font(.caption.monospacedDigit()).foregroundStyle(Color.pcSecondary)
                    Slider(value: Binding(get: { clock.t() }, set: { clock.seek($0) }), in: 0...story.duration) { editing in
                        scrubbing = editing
                        if editing { clock.pause() }
                    }
                    .tint(.pcLilac)
                    Text(Self.time(story.duration)).font(.caption.monospacedDigit()).foregroundStyle(Color.pcSecondary)
                }
            }
            HStack(spacing: 12) {
                CircleIconButton(systemName: "backward.end.fill", size: 48) { clock.restart() }
                    .accessibilityLabel("Restart")
                CircleIconButton(systemName: clock.isPlaying ? "pause.fill" : "play.fill", size: 56, filled: true) {
                    clock.isPlaying ? clock.pause() : clock.play()
                }
                if let url = exportedURL {
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(PCAccentButtonStyle())
                    Button { saveToPhotos(url) } label: {
                        Image(systemName: savedToPhotos ? "checkmark" : "square.and.arrow.down")
                            .font(.system(size: 18, weight: .bold)).frame(width: 48, height: 48)
                    }
                    .buttonStyle(.plain).foregroundStyle(.white)
                    .background(Circle().fill(Color.pcInk.opacity(0.55)))
                    .disabled(savedToPhotos)
                } else {
                    Button { export() } label: { Label("Export video", systemImage: "film.stack") }
                        .buttonStyle(PCAccentButtonStyle())
                }
            }
        }
        .padding(.horizontal, 18).padding(.bottom, 4)
    }

    private func exportOverlay(_ p: Double) -> some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.pcRaised, lineWidth: 8).frame(width: 110, height: 110)
                    Circle().trim(from: 0, to: p).stroke(.pcAccent, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                        .rotationEffect(.degrees(-90)).frame(width: 110, height: 110)
                    Text("\(Int(p * 100))%").font(.pcDisplay(24)).monospacedDigit()
                }
                Text("Making your video…").font(.system(.headline, design: .rounded))
                Text("1080 × 1920 · stays on your phone").font(.footnote).foregroundStyle(Color.pcSecondary)
                Button("Cancel") { exportTask?.cancel(); exportProgress = nil }.buttonStyle(PCSecondaryButtonStyle())
            }
            .padding(28).pcGlass(radius: 30)
        }
    }

    static func time(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }

    private func export() {
        exportProgress = 0
        clock.pause()
        let story = self.story, style = self.style
        exportTask = Task.detached(priority: .userInitiated) {
            do {
                let url = try await VideoExporter().export(story: story, style: style) { p in
                    Task { @MainActor in if exportProgress != nil { exportProgress = p } }
                }
                await MainActor.run { exportedURL = url; exportProgress = nil }
            } catch is CancellationError {
                await MainActor.run { exportProgress = nil }
            } catch {
                await MainActor.run { exportError = error.localizedDescription; exportProgress = nil }
            }
        }
    }

    private func saveToPhotos(_ url: URL) {
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else { return }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }) { ok, _ in Task { @MainActor in savedToPhotos = ok } }
        }
    }
}

/// Live SceneKit view driven by the same `GlobeAnimator.apply(t:)` the exporter uses.
struct GlobePreview: UIViewRepresentable {
    let story: Story
    let style: GlobeStyle
    let clock: PlaybackClock

    final class Coordinator: NSObject, SCNSceneRendererDelegate {
        let animator: GlobeAnimator
        let clock: PlaybackClock
        init(animator: GlobeAnimator, clock: PlaybackClock) { self.animator = animator; self.clock = clock }
        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            animator.apply(t: clock.t())
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(animator: GlobeAnimator(story: story, style: style), clock: clock) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.animator.scene
        view.pointOfView = context.coordinator.animator.cameraNode
        view.delegate = context.coordinator
        view.rendersContinuously = true
        view.isPlaying = true
        view.preferredFramesPerSecond = 60
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .black
        context.coordinator.animator.apply(t: clock.t())
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}
}
