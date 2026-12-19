import SwiftUI
import SceneKit
import Photos
import TripCore

@main
struct TravelWrappedApp: App {
    @State private var model = AppModel()
    var body: some Scene {
        WindowGroup {
            RootView().environment(model).preferredColorScheme(.dark)
                .task {
                    let args = ProcessInfo.processInfo.arguments
                    if let i = args.firstIndex(of: "-renderFrames"), i + 1 < args.count {
                        await FrameDump.run(to: URL(fileURLWithPath: args[i + 1]))
                    } else if args.contains("-demo") {
                        model.loadDemo()
                    }
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.phase {
        case .welcome: WelcomeView()
        case .scanning(let message):
            VStack(spacing: 16) { ProgressView(); Text(message).foregroundStyle(.secondary) }
        case .denied:
            Message(title: "No photo access", text: "Travel Wrapped needs to read where your photos were taken. Turn on access in Settings → Privacy → Photos.")
        case .limited:
            Message(title: "Full access needed", text: "With limited access the app only sees the few photos you picked, so it would miss most trips. Choose \"Allow Full Access\" in Settings → Privacy → Photos. Only locations and dates are read, on your phone.")
        case .empty:
            Message(title: "Not enough geotagged photos", text: "Turn on Location for the Camera app (Settings → Privacy → Location Services → Camera) and your next trips will show up.")
        case .review: ReviewView()
        case .wrapped: WrappedView()
        }
    }
}

struct Message: View {
    let title: String, text: String
    var body: some View {
        VStack(spacing: 12) {
            Text(title).font(.title2.bold())
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary)
        }.padding(32)
    }
}

struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var model = model
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "globe.americas.fill").font(.system(size: 80)).foregroundStyle(.blue)
            Text("Your year in travel").font(.largeTitle.bold())
            Text("We find your trips from where your photos were taken, and turn them into a globe video. Nothing leaves your phone.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).padding(.horizontal)
            Stepper("Year: \(String(model.year))", value: $model.year, in: 2010...Calendar.current.component(.year, from: Date()))
                .padding(.horizontal, 48)
            Spacer()
            Button { Task { await model.start() } } label: {
                Text("Find my trips").font(.headline).frame(maxWidth: .infinity).padding()
            }
            .buttonStyle(.borderedProminent).padding()
        }
    }
}

// MARK: - Review

struct ReviewView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("A few stops look unusual: maybe a photo someone sent you. Were you there?")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.reviewQueue) { visit in
                    ReviewCard(visit: visit)
                }
            }
            .navigationTitle("Check \(model.reviewQueue.count) stops")
            .toolbar { Button("Skip") { model.phase = .wrapped } }
        }
    }
}

struct ReviewCard: View {
    @Environment(AppModel.self) private var model
    let visit: Visit

    var body: some View {
        let tl = model.timeline
        let label = tl.map { $0.label(for: visit.placeID, homeCountryCode: $0.homeCountryCode) } ?? "?"
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Thumbnail(assetID: visit.photoIDs.first)
                VStack(alignment: .leading) {
                    Text("\(tl?.places[visit.placeID].name?.flag ?? "📍") \(label)").font(.headline)
                    Text(visit.start.formatted(date: .abbreviated, time: .omitted) + " · \(visit.photoIDs.count) photo\(visit.photoIDs.count == 1 ? "" : "s")")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ForEach(visit.reviewReasons, id: \.self) { Text("• \($0)").font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("I was there") { model.confirm(visit) }.buttonStyle(.borderedProminent)
                Button("Not me", role: .destructive) { model.reject(visit) }.buttonStyle(.bordered)
            }
        }
        .padding(.vertical, 4)
    }
}

struct Thumbnail: View {
    let assetID: String?
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() } else { Color.gray.opacity(0.3) }
        }
        .frame(width: 64, height: 64).clipShape(RoundedRectangle(cornerRadius: 8))
        .task {
            guard let assetID, let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject else { return }
            let opts = PHImageRequestOptions(); opts.deliveryMode = .opportunistic; opts.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 128, height: 128), contentMode: .aspectFill, options: opts) { img, _ in
                if let img { image = img }
            }
        }
    }
}

// MARK: - Wrapped

struct WrappedView: View {
    @Environment(AppModel.self) private var model
    @State private var startDate = Date()
    @State private var exportProgress: Double?
    @State private var exportedURL: URL?
    @State private var exportError: String?

    var body: some View {
        if let story = model.story, !story.legs.isEmpty {
            ZStack {
                GlobePreview(story: story, startDate: startDate).ignoresSafeArea()
                TimelineView(.animation) { ctx in
                    let t = ctx.date.timeIntervalSince(startDate)
                    PreviewHUD(frame: story.frame(at: min(t, story.duration)), story: story)
                }
                VStack {
                    Spacer()
                    controls(story)
                }
            }
        } else {
            Message(title: "No trips found in \(String(model.year))", text: "We didn't see you travel more than 100 km from home in your photos this year.")
        }
    }

    @ViewBuilder private func controls(_ story: Story) -> some View {
        HStack {
            Button { startDate = Date() } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.bordered)
            if let exportedURL {
                ShareLink(item: exportedURL) { Label("Share video", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.borderedProminent)
            } else if let p = exportProgress {
                ProgressView(value: p).frame(width: 160)
            } else {
                Button { export(story) } label: { Label("Export video", systemImage: "film") }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.bottom, 24)
        .alert("Export failed", isPresented: .constant(exportError != nil)) { Button("OK") { exportError = nil } } message: { Text(exportError ?? "") }
    }

    private func export(_ story: Story) {
        exportProgress = 0
        Task.detached(priority: .userInitiated) {
            do {
                let url = try await VideoExporter().export(story: story) { p in
                    Task { @MainActor in exportProgress = p }
                }
                await MainActor.run { exportedURL = url; exportProgress = nil }
            } catch {
                await MainActor.run { exportError = error.localizedDescription; exportProgress = nil }
            }
        }
    }
}

struct PreviewHUD: View {
    let frame: Story.Frame
    let story: Story
    var body: some View {
        VStack {
            if frame.km > 0 && !frame.isOutro {
                Text("+\(frame.km.formatted()) km").font(.title2.bold()).shadow(radius: 4).padding(.top, 60)
            }
            Spacer()
            if frame.isOutro {
                VStack(spacing: 12) {
                    Text(frame.title).font(.largeTitle.weight(.heavy))
                    ForEach(story.statLines, id: \.self) { Text($0).font(.title3.weight(.semibold)) }
                }
                .padding(28).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 20))
                Spacer()
            } else if !frame.title.isEmpty {
                Text(frame.title).font(.largeTitle.bold())
                    .padding(.horizontal, 20).padding(.vertical, 10)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 14))
                    .padding(.bottom, 110)
            }
        }
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }
}

/// Live SceneKit preview driven by the same `GlobeAnimator.apply(t:)` the exporter uses.
struct GlobePreview: UIViewRepresentable {
    let story: Story
    let startDate: Date

    final class Coordinator: NSObject, SCNSceneRendererDelegate {
        var animator: GlobeAnimator
        var startDate: Date
        init(animator: GlobeAnimator, startDate: Date) { self.animator = animator; self.startDate = startDate }
        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            let t = Date().timeIntervalSince(startDate)
            animator.apply(t: min(t, animator.story.duration))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(animator: GlobeAnimator(story: story), startDate: startDate) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.animator.scene
        view.pointOfView = context.coordinator.animator.cameraNode
        view.delegate = context.coordinator
        view.isPlaying = true
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        context.coordinator.startDate = startDate
    }
}
