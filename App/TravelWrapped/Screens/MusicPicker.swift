import SwiftUI
import AVFoundation

/// "Add music", the Instagram way: search or browse, tap a song, slide it under the window
/// to choose which part plays. The window is as long as the video.
struct MusicPickerView: View {
    @Binding var choice: MusicChoice?
    /// The video's length in seconds.
    let length: Double
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var tab = Tab.trending
    @State private var results: [Song] = []
    @State private var loading = false
    @State private var failure: String?
    @State private var path: [Song] = []
    @State private var previewing: Int?
    @State private var player: AVPlayer?

    enum Tab: String, CaseIterable, Identifiable {
        case trending = "Trending", travel = "Travel", chill = "Chill"
        var id: String { rawValue }
        /// Songs that suit a travel video, looked up by title and artist.
        var picks: [String]? {
            switch self {
            case .trending: return nil
            case .travel: return ["Life Is a Highway Rascal Flatts", "On the Road Again Willie Nelson",
                                  "Send Me On My Way Rusted Root", "Adventure of a Lifetime Coldplay",
                                  "Budapest George Ezra", "Riptide Vance Joy", "Walking on Sunshine Katrina",
                                  "Home Edward Sharpe"]
            case .chill: return ["Banana Pancakes Jack Johnson", "Sunflower Post Malone Swae Lee",
                                 "Put Your Records On Corinne Bailey Rae", "Electric Feel MGMT",
                                 "Location Khalid", "Golden Hour JVKE", "Island in the Sun Weezer",
                                 "Yellow Coldplay"]
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 12) {
                searchField
                if query.isEmpty {
                    Picker("Browse", selection: $tab) {
                        ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                List {
                    noMusicRow
                    if let choice { currentRow(choice) }
                    if loading && results.isEmpty {
                        HStack { Spacer(); ProgressView().tint(.pcLilac); Spacer() }.listRowBackground(Color.clear)
                    } else if let failure, results.isEmpty {
                        Text(failure).font(.footnote).foregroundStyle(Color.pcSecondary).listRowBackground(Color.clear)
                    }
                    ForEach(results) { song in row(song) }
                    Text("Song previews courtesy of iTunes. Music plays in your video and its export.")
                        .font(.caption2).foregroundStyle(Color.pcSecondary)
                        .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
            }
            .padding(.horizontal, 16)
            .background(Color.pcInk)
            .navigationTitle("Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.bold() } }
            .navigationDestination(for: Song.self) { song in
                MusicTrimmerView(song: song, length: length, initialStart: choice?.song.id == song.id ? choice!.start : 0) { start in
                    choice = MusicChoice(song: song, start: start)
                    dismiss()
                }
            }
        }
        .tint(.pcLilac)
        .preferredColorScheme(.dark)
        // Typing waits a moment before searching (Apple allows ~20 searches a minute).
        .task(id: "\(query)|\(tab.rawValue)") { await load() }
        .onChange(of: path) { _, _ in stopPreview() }
        .onDisappear { stopPreview() }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.pcSecondary)
            TextField("Search music", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.pcSecondary) }
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.pcRaised))
        .padding(.top, 8)
    }

    private var noMusicRow: some View {
        Button { choice = nil; dismiss() } label: {
            HStack(spacing: 12) {
                Image(systemName: "speaker.slash.fill").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.pcSecondary)
                    .frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.pcRaised))
                Text("No music").font(.system(.body, design: .rounded, weight: .semibold))
                Spacer()
                if choice == nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.pcLime) }
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
    }

    private func currentRow(_ c: MusicChoice) -> some View {
        Button { path = [c.song] } label: {
            HStack(spacing: 12) {
                Artwork(song: c.song, size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.song.title).font(.system(.body, design: .rounded, weight: .semibold)).lineLimit(1)
                    Text("In your video · from \(MusicTrimmerView.time(c.start))").font(.caption).foregroundStyle(Color.pcLime)
                }
                Spacer()
                Text("Edit").font(.system(.subheadline, design: .rounded, weight: .bold)).foregroundStyle(Color.pcLilac)
            }
        }
        .buttonStyle(.plain)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
    }

    private func row(_ song: Song) -> some View {
        HStack(spacing: 12) {
            Button { togglePreview(song) } label: {
                Artwork(song: song, size: 48)
                    .overlay {
                        Image(systemName: previewing == song.id ? "pause.fill" : "play.fill")
                            .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 30, height: 30).background(Circle().fill(.black.opacity(0.45)))
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(previewing == song.id ? "Stop preview" : "Play preview of \(song.title)")
            Button { path = [song] } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.system(.body, design: .rounded, weight: .semibold)).lineLimit(1)
                        Text([song.artist, song.durationMs.map { MusicTrimmerView.time(Double($0) / 1000) }].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(Color.pcSecondary).lineLimit(1)
                    }
                    Spacer()
                    if choice?.song.id == song.id { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.pcLime) }
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.pcSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(song.title) by \(song.artist)")
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
    }

    private func load() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
        }
        loading = true; failure = nil
        defer { loading = false }
        do {
            let found: [Song]
            if !q.isEmpty { found = try await MusicService.search(q) }
            else if let p = tab.picks { found = try await MusicService.picks(p) }
            else { found = try await MusicService.trending() }
            guard !Task.isCancelled else { return }
            results = found
            if found.isEmpty { failure = "No songs found." }
        } catch {
            guard !Task.isCancelled else { return }
            results = []
            failure = error.localizedDescription
        }
    }

    private func togglePreview(_ song: Song) {
        if previewing == song.id { stopPreview(); return }
        stopPreview()
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        let p = AVPlayer(url: song.preview)
        p.play()
        player = p
        previewing = song.id
    }

    private func stopPreview() {
        player?.pause(); player = nil; previewing = nil
    }
}

struct Artwork: View {
    let song: Song
    let size: CGFloat
    var body: some View {
        AsyncImage(url: song.artwork(size > 100 ? 600 : 200)) { img in
            img.resizable().scaledToFill()
        } placeholder: {
            Color.pcRaised.overlay(Image(systemName: "music.note").foregroundStyle(Color.pcSecondary))
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size > 100 ? 18 : 10, style: .continuous))
    }
}

// MARK: - Trimmer

/// Choose the part of the song that plays: drag the waveform under the fixed window. The
/// window is the video's length; the part inside it loops while you choose.
struct MusicTrimmerView: View {
    let song: Song
    let length: Double
    let initialStart: Double
    let onDone: (Double) -> Void

    @State private var start: Double = 0
    @State private var dragFrom: Double?
    @State private var bars: [Float] = []
    @State private var songLength: Double = 30
    @State private var player: AVAudioPlayer?
    @State private var playhead: Double = 0
    @State private var failed: String?
    @State private var ready = false

    private var window: Double { min(length, songLength) }
    private var maxStart: Double { max(songLength - window, 0) }

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 8)
            Artwork(song: song, size: 190)
                .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
                .scaleEffect(player?.isPlaying == true ? 1 : 0.96)
                .animation(.smooth, value: player?.isPlaying)
            VStack(spacing: 4) {
                Text(song.title).font(.pcDisplay(22)).multilineTextAlignment(.center).lineLimit(2)
                Text(song.artist).font(.subheadline).foregroundStyle(Color.pcSecondary)
                if let url = song.appleMusic {
                    Link(destination: url) {
                        Label("Listen on Apple Music", systemImage: "music.note")
                            .font(.system(.caption, design: .rounded, weight: .bold))
                    }
                    .padding(.top, 4)
                }
            }
            Spacer()
            if let failed {
                Text(failed).font(.footnote).foregroundStyle(Color.pcSecondary).multilineTextAlignment(.center)
            } else if !ready {
                ProgressView().tint(.pcLilac)
            } else {
                trimmer
            }
            Spacer(minLength: 8)
        }
        .padding(20)
        .background(Color.pcInk)
        .navigationTitle("Choose the part")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Use song") { player?.stop(); onDone(start) }.bold().disabled(!ready)
            }
        }
        .task { await prepare() }
        .task(id: ready) { await loop() }
        .onDisappear { player?.stop() }
        .sensoryFeedback(.selection, trigger: Int(start))
    }

    private var trimmer: some View {
        VStack(spacing: 14) {
            HStack {
                Text(Self.time(start)).font(.system(.headline, design: .rounded, weight: .bold)).monospacedDigit()
                    .contentTransition(.numericText())
                Spacer()
                Text("\(Self.time(window)) of music").font(.caption).foregroundStyle(Color.pcSecondary)
            }
            GeometryReader { geo in
                let windowWidth = geo.size.width * (maxStart > 0 ? 0.62 : 0.9)
                let left = (geo.size.width - windowWidth) / 2
                let pps = windowWidth / max(window, 0.1)
                let barWidth = songLength * pps / Double(max(bars.count, 1))
                ZStack(alignment: .leading) {
                    // The whole preview, sliding under the window.
                    HStack(alignment: .center, spacing: 0) {
                        ForEach(Array(bars.enumerated()), id: \.offset) { i, v in
                            let t = (Double(i) + 0.5) * songLength / Double(bars.count)
                            let inside = t >= start && t <= start + window
                            Capsule()
                                .fill(inside ? (t <= playhead ? Color.pcLime : Color.white) : Color.white.opacity(0.28))
                                .frame(width: max(barWidth - 2, 1), height: max(6, CGFloat(v) * 64))
                                .frame(width: barWidth)
                        }
                    }
                    .frame(height: 80)
                    .offset(x: left - start * pps)
                    // The window.
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white, lineWidth: 3)
                        .frame(width: windowWidth, height: 88)
                        .offset(x: left)
                        .allowsHitTesting(false)
                }
                .frame(width: geo.size.width, height: 88, alignment: .leading)
                .clipped()
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { g in
                        guard maxStart > 0 else { return }
                        if dragFrom == nil { dragFrom = start; player?.pause() }
                        start = min(max((dragFrom ?? 0) - g.translation.width / pps, 0), maxStart)
                        playhead = start
                    }
                    .onEnded { _ in
                        dragFrom = nil
                        playFromStart()
                    })
                .accessibilityElement()
                .accessibilityLabel("Song start")
                .accessibilityValue(Self.time(start))
                .accessibilityAdjustableAction { dir in
                    start = min(max(start + (dir == .increment ? 1 : -1), 0), maxStart)
                    playFromStart()
                }
            }
            .frame(height: 88)
            Text(maxStart > 0 ? "Slide the song to choose the part that plays." :
                    "Your video is longer than the song's 30-second preview, so it plays from the start and loops.")
                .font(.caption).foregroundStyle(Color.pcSecondary).multilineTextAlignment(.center)
        }
    }

    private func prepare() async {
        do {
            let url = try await MusicService.file(for: song)
            songLength = await MusicService.duration(of: url)
            bars = await MusicService.waveform(url, bars: Int(songLength * 4))
            start = min(initialStart, max(songLength - min(length, songLength), 0))
            playhead = start
            player = try AVAudioPlayer(contentsOf: url)
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            ready = true
            playFromStart()
        } catch {
            failed = error.localizedDescription
        }
    }

    private func playFromStart() {
        guard let player else { return }
        player.currentTime = start
        player.play()
    }

    /// Keeps the playhead moving and loops the window.
    private func loop() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
            guard let player, dragFrom == nil, player.isPlaying || player.currentTime > 0 else { continue }
            if player.currentTime >= start + window - 0.02 || !player.isPlaying && player.currentTime == 0 {
                playFromStart()
            }
            playhead = player.currentTime
        }
    }

    static func time(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
}
