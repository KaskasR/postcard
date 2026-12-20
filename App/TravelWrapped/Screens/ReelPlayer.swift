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
    private(set) var duration: Double

    init(duration: Double) { self.duration = duration }

    func t(at now: Date = Date()) -> Double {
        guard isPlaying else { return anchorT }
        return min(anchorT + now.timeIntervalSince(anchorDate), duration)
    }

    /// Playing, and not yet at the end (the clock stops itself at the last frame).
    func isRunning(at now: Date = Date()) -> Bool { isPlaying && t(at: now) < duration }

    func play() {
        if t() >= duration { anchorT = 0 }
        anchorDate = Date(); isPlaying = true
    }
    func pause() { anchorT = t(); isPlaying = false }
    func seek(_ t: Double) { anchorT = min(max(t, 0), duration); anchorDate = Date() }
    func restart() { anchorT = 0; anchorDate = Date(); isPlaying = true }

    /// New story length (pace changed): keep the same place in the video, proportionally.
    func setDuration(_ d: Double) {
        let fraction = duration > 0 ? t() / duration : 0
        duration = d
        anchorT = min(fraction * d, d)
        anchorDate = Date()
    }
}

struct ReelPlayerView: View {
    let source: ReelSource
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(GlobeStyle.storageKey) private var styleRaw = GlobeStyle.satellite.rawValue
    @State private var options = ReelOptions.current
    @State private var director: ReelDirector?
    @State private var clock = PlaybackClock(duration: 1)
    @State private var photos: [String: UIImage] = [:]
    @State private var patches: [MapPatches.Image] = []
    @State private var patchesStyle: GlobeStyle?
    @State private var patchesStory = UUID()
    @State private var sceneID = UUID()
    @State private var exportProgress: Double?
    @State private var exportStage = ""
    @State private var exportedURL: URL?
    @State private var exportError: String?
    @State private var savedToPhotos = false
    @State private var scrubbing = false
    @State private var exportTask: Task<Void, Never>?
    @State private var showCustomize = false
    @State private var showEditor = false
    @State private var showMusic = false
    @State private var music: MusicChoice?
    @State private var musicLoaded = false
    @State private var soundtrack: URL?
    @State private var soundtrackPlayer = SoundtrackPlayer()

    private var style: GlobeStyle { GlobeStyle(rawValue: styleRaw) ?? .satellite }

    var body: some View {
        ZStack {
            PCBackground()
            VStack(spacing: 12) {
                topBar
                // The video itself, at its real 9:16 shape: what you see is what you export.
                GeometryReader { geo in
                    let w = min(geo.size.width, geo.size.height * 9 / 16)
                    ZStack {
                        if let director {
                            GlobePreview(director: director, style: style, clock: clock, patches: patches)
                                .id(sceneID)
                            TimelineView(.animation(paused: !clock.isPlaying && !scrubbing)) { ctx in
                                ReelHUD(t: clock.t(at: ctx.date), director: director, photos: photos,
                                        credit: patches.isEmpty ? nil : VideoExporter.mapsCredit)
                            }
                        } else {
                            Color.pcInk
                            emptyState
                        }
                    }
                    .frame(width: w, height: w * 16 / 9)
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 1))
                    .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture { clock.isRunning() ? clock.pause() : clock.play() }
                }
                bottomBar
            }
            if let p = exportProgress { exportOverlay(p) }
        }
        .task {
            music = MusicStore.load(musicKey)
            musicLoaded = true
            rebuild(restart: true)
        }
        // The soundtrack is made for the video's exact length (speed changes remake it).
        .task(id: "\(music?.song.id ?? 0)-\(music?.start ?? 0)-\(Int((director?.story.duration ?? 0) * 10))") {
            guard musicLoaded else { return }
            soundtrack = nil
            soundtrackPlayer.load(nil)
            guard let music, let d = director?.story.duration else { return }
            if let url = try? await MusicService.soundtrack(music, length: d), !Task.isCancelled {
                soundtrack = url
                soundtrackPlayer.load(url)
            }
        }
        .task {
            // Music follows the video: play, pause, scrub and restart.
            while !Task.isCancelled {
                soundtrackPlayer.sync(t: clock.t(), playing: clock.isRunning() && !scrubbing)
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        // Song previews play in the picker: hold the video (and its music) meanwhile, then
        // start again from the top so the new song is heard from its chosen start.
        .onChange(of: showMusic) { _, open in
            if open { clock.pause() } else { clock.restart() }
        }
        .onChange(of: music) { _, new in
            MusicStore.save(new, musicKey)
            exportedURL = nil; savedToPhotos = false
        }
        .onDisappear { soundtrackPlayer.stop() }
        .onChange(of: options) { _, new in
            model.reelOptions = new
            rebuild()
        }
        .onChange(of: model.revision) { _, _ in rebuild() }
        .onChange(of: model.pickedPhotos) { _, _ in rebuild() }
        .onChange(of: styleRaw) { _, _ in exportedURL = nil; sceneID = UUID(); loadPatches() }
        .sheet(isPresented: $showCustomize) {
            ReelCustomizeView(options: $options, styleRaw: $styleRaw, source: source)
                .presentationDetents([.medium, .large])
                .presentationBackground(Color.pcInk.opacity(0.97))
                .presentationCornerRadius(30)
        }
        .sheet(isPresented: $showMusic) {
            MusicPickerView(choice: $music, length: director?.story.duration ?? 30)
                .presentationDetents([.large])
                .presentationCornerRadius(30)
        }
        .sheet(isPresented: $showEditor) {
            NavigationStack { TripEditorView(isSheet: true) }
                .presentationDetents([.large])
                .presentationCornerRadius(30)
        }
        .alert("Export failed", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
            Button("OK") { exportError = nil }
        } message: { Text(exportError ?? "") }
    }

    private var musicKey: String { MusicStore.key(scope: model.scopeKey, source: source) }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "airplane.departure").font(.system(size: 34)).foregroundStyle(Color.pcLilac)
            Text("No trips to show").font(.system(.headline, design: .rounded))
            Text("Restore a removed trip to bring it back.").font(.footnote).foregroundStyle(Color.pcSecondary)
        }
    }

    /// Rebuilds the video from the model and the current options, keeping your place.
    private func rebuild(restart: Bool = false) {
        guard let story = model.story(for: source, options: options), !story.legs.isEmpty else {
            director = nil; return
        }
        let d = ReelDirector(story: story)
        director = d
        exportedURL = nil; savedToPhotos = false
        if restart { clock = PlaybackClock(duration: story.duration); clock.restart() } else { clock.setDuration(story.duration) }
        sceneID = UUID()
        Task { photos = await Self.loadPhotos(story) }
        // The close-ups depend on the camera path (speed, trails), so re-plan them. Tiles
        // already fetched come straight from the cache.
        loadPatches()
    }

    private func loadPatches() {
        guard let story = director?.story else { return }
        let style = self.style
        // Never show another map style's close-ups while the new ones load.
        if patchesStyle != style { patches = [] }
        patchesStyle = style
        patchesStory = story.id
        Task {
            let imgs = await MapPatches.fetch(for: story, style: style)
            // Ignore a slow fetch for an older version of the video.
            if style == self.style, patchesStory == story.id { patches = imgs }
        }
    }

    static func loadPhotos(_ story: Story) async -> [String: UIImage] {
        var out: [String: UIImage] = [:]
        for id in Set(story.legs.compactMap(\.heroPhotoID) + [story.cover].compactMap { $0 }) {
            if let img = await PhotoLoader.shared.image(id: id, size: CGSize(width: 900, height: 900)) { out[id] = img }
        }
        return out
    }

    private var topBar: some View {
        HStack {
            CircleIconButton(systemName: "xmark") { exportTask?.cancel(); dismiss() }
                .accessibilityLabel("Close")
            Spacer()
            Text(director?.story.title ?? "").font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
                .contentTransition(.opacity)
            Spacer()
            CircleIconButton(systemName: "slider.horizontal.3") { showCustomize = true }
                .accessibilityLabel("Customise video")
        }
        .padding(.horizontal, 18).padding(.top, 4)
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            TimelineView(.animation(minimumInterval: 1 / 30, paused: !clock.isPlaying || scrubbing)) { ctx in
                let t = clock.t(at: ctx.date)
                HStack(spacing: 10) {
                    Text(Self.time(t)).font(.caption.monospacedDigit()).foregroundStyle(Color.pcSecondary)
                    Slider(value: Binding(get: { clock.t() }, set: { clock.seek($0) }), in: 0...max(clock.duration, 0.1)) { editing in
                        scrubbing = editing
                        if editing { clock.pause() }
                    }
                    .tint(.pcLilac)
                    Text(Self.time(clock.duration)).font(.caption.monospacedDigit()).foregroundStyle(Color.pcSecondary)
                        .contentTransition(.numericText())
                }
            }
            // Quick controls: speed, music, customise, edit trips.
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Speed", selection: $options.pace) {
                        ForEach(ReelOptions.Pace.allCases) { p in Label(p.title, systemImage: p.symbol).tag(p) }
                    }
                } label: {
                    QuickChip(title: options.pace.title, systemImage: options.pace.symbol)
                }
                .accessibilityLabel("Speed, \(options.pace.title)")
                Button { showMusic = true } label: {
                    QuickChip(title: music?.song.title ?? "Music", systemImage: music == nil ? "music.note" : "music.note.list",
                              highlighted: music != nil)
                        .frame(maxWidth: 170)
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(music.map { "Music: \($0.song.title) by \($0.song.artist)" } ?? "Add music")
                Button { showCustomize = true } label: { QuickChip(title: "Customise", systemImage: "paintpalette.fill") }
                    .buttonStyle(PressScaleStyle())
                Button { showEditor = true } label: { QuickChip(title: "Edit trips", systemImage: "pencil") }
                    .buttonStyle(PressScaleStyle())
            }
            .padding(.horizontal, 2)
            }
            .scrollClipDisabled()
            .sensoryFeedback(.selection, trigger: options.pace)
            HStack(spacing: 12) {
                CircleIconButton(systemName: "backward.end.fill", size: 48) { clock.restart() }
                    .accessibilityLabel("Restart")
                // At the end the button turns back into Play (and plays from the start).
                TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                    let running = clock.isRunning(at: ctx.date)
                    CircleIconButton(systemName: running ? "pause.fill" : "play.fill", size: 56, filled: true) {
                        clock.isRunning() ? clock.pause() : clock.play()
                    }
                    .accessibilityLabel(running ? "Pause" : "Play")
                }
                if let url = exportedURL {
                    ShareLink(item: url) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    .buttonStyle(PCAccentButtonStyle())
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                    Button { saveToPhotos(url) } label: {
                        Image(systemName: savedToPhotos ? "checkmark" : "square.and.arrow.down")
                            .font(.system(size: 18, weight: .bold)).frame(width: 48, height: 48)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain).foregroundStyle(savedToPhotos ? Color.pcLime : .white)
                    .background(Circle().fill(Color.pcInk.opacity(0.55)))
                    .disabled(savedToPhotos)
                    .accessibilityLabel(savedToPhotos ? "Saved to Photos" : "Save to Photos")
                    .sensoryFeedback(.success, trigger: savedToPhotos) { _, new in new }
                } else {
                    Button { export() } label: { Label("Export video", systemImage: "film.stack") }
                        .buttonStyle(PCAccentButtonStyle())
                        .disabled(director == nil)
                }
            }
            .animation(.snappy(duration: 0.3), value: exportedURL != nil)
            .sensoryFeedback(.success, trigger: exportedURL != nil) { _, new in new }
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
                        .animation(.linear(duration: 0.2), value: p)
                    Text("\(Int(p * 100))%").font(.pcDisplay(24)).monospacedDigit()
                        .contentTransition(.numericText(value: p))
                        .animation(.snappy, value: Int(p * 100))
                }
                Text(exportStage.isEmpty ? "Making your video…" : exportStage).font(.system(.headline, design: .rounded))
                Text("1080 × 1920 · made on your phone").font(.footnote).foregroundStyle(Color.pcSecondary)
                Button("Cancel") { exportTask?.cancel(); exportProgress = nil }.buttonStyle(PCSecondaryButtonStyle())
            }
            .padding(28).pcGlass(radius: 30)
        }
        .transition(.opacity)
    }

    static func time(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }

    private func export() {
        guard let story = director?.story else { return }
        withAnimation(.smooth(duration: 0.25)) { exportProgress = 0 }
        exportStage = story.legs.contains(where: { $0.transport != .flight }) ? "Getting close-up maps…" : ""
        clock.pause()
        let style = self.style
        let ready = patchesStyle == style ? patches : []
        let music = self.music, baked = self.soundtrack
        exportTask = Task.detached(priority: .userInitiated) {
            do {
                // Same close-up maps as the preview (fetched now if they weren't yet).
                let imgs = ready.isEmpty ? await MapPatches.fetch(for: story, style: style) : ready
                await MainActor.run { exportStage = "" }
                var url = try await VideoExporter().export(story: story, style: style, patches: imgs) { p in
                    Task { @MainActor in if exportProgress != nil { exportProgress = p * 0.97 } }
                }
                if let music {
                    await MainActor.run { exportStage = "Adding music…" }
                    let audio: URL
                    if let baked { audio = baked } else { audio = try await MusicService.soundtrack(music, length: story.duration) }
                    url = try await MusicService.addSoundtrack(audio, to: url)
                }
                await MainActor.run {
                    exportedURL = url
                    withAnimation(.smooth(duration: 0.25)) { exportProgress = nil }
                }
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
            }) { ok, _ in Task { @MainActor in withAnimation(.snappy) { savedToPhotos = ok } } }
        }
    }
}

/// Small glass pill used for the player's quick controls.
struct QuickChip: View {
    let title: String
    let systemImage: String
    var highlighted = false
    var body: some View {
        Label(title, systemImage: systemImage)
            .font(.system(.subheadline, design: .rounded, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(highlighted ? Color.pcInk : .white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Capsule().fill(highlighted ? Color.pcLime : Color.pcRaised))
            .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1))
            .contentTransition(.symbolEffect(.replace))
    }
}

/// Live SceneKit view driven by the same `GlobeAnimator.apply(t:)` the exporter uses.
struct GlobePreview: UIViewRepresentable {
    let director: ReelDirector
    let style: GlobeStyle
    let clock: PlaybackClock
    var patches: [MapPatches.Image] = []

    final class Coordinator: NSObject, SCNSceneRendererDelegate {
        let animator: GlobeAnimator
        let clock: PlaybackClock
        init(animator: GlobeAnimator, clock: PlaybackClock) { self.animator = animator; self.clock = clock }
        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            animator.apply(t: clock.t())
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(animator: GlobeAnimator(director: director, style: style), clock: clock) }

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
        context.coordinator.animator.setPatches(patches, emissive: style.isEmissive)
        context.coordinator.animator.apply(t: clock.t())
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.animator.setPatches(patches, emissive: style.isEmissive)
    }
}
