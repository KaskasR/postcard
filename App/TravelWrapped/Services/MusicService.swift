import Foundation
import AVFoundation
import TripCore

/// A song from Apple's music catalogue (iTunes Search API). Only its 30-second preview is
/// used. Previews are provided courtesy of iTunes.
struct Song: Codable, Hashable, Identifiable, Sendable {
    var id: Int
    var title: String
    var artist: String
    var artwork: URL?
    var preview: URL
    var appleMusic: URL?
    /// Length of the whole song (the preview is ~30 s of it).
    var durationMs: Int?

    func artwork(_ px: Int) -> URL? {
        artwork.flatMap { URL(string: $0.absoluteString.replacingOccurrences(of: "100x100bb", with: "\(px)x\(px)bb")) }
    }
}

/// The music on one video: a song and where in its preview the video's music starts.
struct MusicChoice: Codable, Equatable, Sendable {
    var song: Song
    var start: Double
}

/// Saved music per video (the year's reel per year, each trip's own).
enum MusicStore {
    static func key(scope: String, source: ReelSource) -> String { "music.\(scope).\(source.id)" }

    static func load(_ key: String) -> MusicChoice? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(MusicChoice.self, from: $0) }
    }

    static func save(_ choice: MusicChoice?, _ key: String) {
        if let choice, let data = try? JSONEncoder().encode(choice) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

enum MusicService {
    enum Failure: LocalizedError {
        case network, noPreview
        var errorDescription: String? {
            switch self {
            case .network: return "Couldn't reach Apple Music. Check your connection."
            case .noPreview: return "This song has no preview."
            }
        }
    }

    private struct SearchResponse: Decodable {
        struct Item: Decodable {
            var trackId: Int?
            var trackName: String?
            var artistName: String?
            var artworkUrl100: String?
            var previewUrl: String?
            var trackViewUrl: String?
            var trackTimeMillis: Int?
        }
        var results: [Item]
    }

    private static var country: String { Locale.current.region?.identifier ?? "US" }

    private static func songs(_ data: Data) throws -> [Song] {
        try JSONDecoder().decode(SearchResponse.self, from: data).results.compactMap { r in
            guard let id = r.trackId, let title = r.trackName, let p = r.previewUrl, let preview = URL(string: p) else { return nil }
            return Song(id: id, title: title, artist: r.artistName ?? "", artwork: r.artworkUrl100.flatMap(URL.init(string:)),
                        preview: preview, appleMusic: r.trackViewUrl.flatMap(URL.init(string:)), durationMs: r.trackTimeMillis)
        }
    }

    static func search(_ term: String, limit: Int = 30) async throws -> [Song] {
        var c = URLComponents(string: "https://itunes.apple.com/search")!
        c.queryItems = [.init(name: "term", value: term), .init(name: "media", value: "music"), .init(name: "entity", value: "song"),
                        .init(name: "limit", value: String(limit)), .init(name: "country", value: country)]
        guard let (data, _) = try? await URLSession.shared.data(from: c.url!) else { throw Failure.network }
        return try songs(data)
    }

    /// A hand-picked list: each phrase's best match, in order (looked up together, kept for
    /// the session so flipping tabs doesn't spend Apple's search allowance).
    @MainActor private static var picksCache: [String: [Song]] = [:]

    @MainActor static func picks(_ phrases: [String]) async throws -> [Song] {
        let key = phrases.joined(separator: "|")
        if let hit = picksCache[key] { return hit }
        let found = await withTaskGroup(of: (Int, Song?).self) { group in
            for (i, phrase) in phrases.enumerated() {
                group.addTask { (i, try? await search(phrase, limit: 1).first) }
            }
            var out: [(Int, Song)] = []
            for await (i, song) in group { if let song { out.append((i, song)) } }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
        guard !found.isEmpty else { throw Failure.network }
        picksCache[key] = found
        return found
    }

    /// Apple Music's most played songs right now (chart ids, then one lookup for previews).
    static func trending() async throws -> [Song] {
        let feed = URL(string: "https://rss.marketingtools.apple.com/api/v2/\(country.lowercased())/music/most-played/40/songs.json")!
        struct Feed: Decodable { struct F: Decodable { var results: [R] }; struct R: Decodable { var id: String }; var feed: F }
        guard let (data, _) = try? await URLSession.shared.data(from: feed),
              let ids = try? JSONDecoder().decode(Feed.self, from: data).feed.results.map(\.id), !ids.isEmpty else {
            return try await search("summer hits")
        }
        var c = URLComponents(string: "https://itunes.apple.com/lookup")!
        c.queryItems = [.init(name: "id", value: ids.joined(separator: ",")), .init(name: "country", value: country)]
        guard let (look, _) = try? await URLSession.shared.data(from: c.url!) else { throw Failure.network }
        let found = try songs(look)
        // Keep the chart's order.
        let order = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        return found.sorted { (order[String($0.id)] ?? 99) < (order[String($1.id)] ?? 99) }
    }

    // MARK: Preview files

    private static var folder: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("music")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// The preview as a local file (needed to read its waveform and to mix it into the video).
    static func file(for song: Song) async throws -> URL {
        let url = folder.appendingPathComponent("\(song.id).m4a")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard let (tmp, response) = try? await URLSession.shared.download(from: song.preview),
              (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.network }
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: tmp, to: url)
        return url
    }

    static func duration(of url: URL) async -> Double {
        let d = (try? await AVURLAsset(url: url).load(.duration))?.seconds ?? 30
        return d.isFinite && d > 1 ? d : 30
    }

    /// Loudness of the preview in `bars` slices, 0...1 (square-rooted so quiet parts show).
    static func waveform(_ url: URL, bars: Int) async -> [Float] {
        await Task.detached(priority: .userInitiated) { () -> [Float] in
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let reader = try? AVAssetReader(asset: asset) else { return [] }
            let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                AVLinearPCMIsBigEndianKey: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 11025,
            ])
            reader.add(output)
            reader.startReading()
            var samples: [Int16] = []
            while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
                let n = CMBlockBufferGetDataLength(block)
                var chunk = [Int16](repeating: 0, count: n / 2)
                chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n, destination: $0.baseAddress!) }
                samples += chunk
            }
            guard samples.count > bars else { return [] }
            let per = samples.count / bars
            var out: [Float] = []
            for b in 0..<bars {
                var sum: Float = 0
                for s in samples[(b * per)..<((b + 1) * per)] { let f = Float(s) / 32768; sum += f * f }
                out.append(sqrt(sum / Float(per)))
            }
            let peak = out.max() ?? 1
            return out.map { sqrt($0 / max(peak, 0.0001)) }
        }.value
    }

    // MARK: Mixing

    /// The video's soundtrack: the preview from `start` to its end, then again from the top
    /// (crossfaded) for as long as the video runs, fading in at the start and out at the end.
    /// Cached, so the player and the export share one file.
    static func soundtrack(_ choice: MusicChoice, length: Double) async throws -> URL {
        let key = "v2-\(choice.song.id)-\(Int(choice.start * 10))-\(Int(length * 10))"
        let out = folder.appendingPathComponent("mix-\(key).m4a")
        if FileManager.default.fileExists(atPath: out.path) { return out }
        let source = try await file(for: choice.song)
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw Failure.noPreview }
        let songLength = try await asset.load(.duration)
        let total = CMTime(seconds: length, preferredTimescale: 600)

        // Where each loop of the song goes and how loud each track is when: worked out in
        // TripCore (and tested there against AVFoundation), because overlapping volume ramps
        // throw an Objective-C exception that kills the app.
        let plan = SoundtrackPlan(songLength: songLength.seconds, start: choice.start, length: length)
        guard !plan.pieces.isEmpty, plan.isValid else { throw Failure.noPreview }
        func tick(_ s: Double) -> CMTime { CMTime(value: CMTimeValue((s * SoundtrackPlan.timescale).rounded()), timescale: CMTimeScale(SoundtrackPlan.timescale)) }

        let comp = AVMutableComposition()
        let tracks = [comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!,
                      comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!]
        for piece in plan.pieces {
            let range = CMTimeRange(start: tick(piece.from), duration: CMTimeMinimum(tick(piece.length), songLength - tick(piece.from)))
            guard range.duration > .zero else { continue }
            try tracks[piece.track].insertTimeRange(range, of: track, at: tick(piece.at))
        }
        let params = tracks.map { AVMutableAudioMixInputParameters(track: $0) }
        for (t, ramps) in plan.ramps.enumerated() {
            var last = CMTime.zero
            for r in ramps {
                // Whole ticks, each ramp starting where the last one ended or later: no overlap.
                let a = CMTimeMaximum(tick(r.start), last), b = tick(r.end)
                guard b > a else { continue }
                params[t].setVolumeRamp(fromStartVolume: r.from, toEndVolume: r.to, timeRange: CMTimeRange(start: a, end: b))
                last = b
            }
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = params
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetAppleM4A) else { throw Failure.noPreview }
        session.audioMix = mix
        session.timeRange = CMTimeRange(start: .zero, duration: total)
        let tmp = folder.appendingPathComponent("tmp-\(UUID().uuidString).m4a")
        try await export(session, to: tmp, type: .m4a)
        // The player and an export can make the same mix at once: the first one in wins.
        do { try FileManager.default.moveItem(at: tmp, to: out) } catch {
            try? FileManager.default.removeItem(at: tmp)
            guard FileManager.default.fileExists(atPath: out.path) else { throw error }
        }
        return out
    }

    /// The finished video with the soundtrack added (the video itself is copied, not re-encoded).
    static func addSoundtrack(_ audio: URL, to video: URL) async throws -> URL {
        let v = AVURLAsset(url: video), a = AVURLAsset(url: audio)
        guard let vt = try await v.loadTracks(withMediaType: .video).first,
              let at = try await a.loadTracks(withMediaType: .audio).first else { return video }
        let vd = try await v.load(.duration), ad = try await a.load(.duration)
        let comp = AVMutableComposition()
        let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try cv.insertTimeRange(CMTimeRange(start: .zero, duration: vd), of: vt, at: .zero)
        let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(vd, ad)), of: at, at: .zero)
        guard let session = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetPassthrough) else { return video }
        let out = video.deletingLastPathComponent().appendingPathComponent(video.deletingPathExtension().lastPathComponent + "-music.mp4")
        try? FileManager.default.removeItem(at: out)
        try await export(session, to: out, type: .mp4)
        try? FileManager.default.removeItem(at: video)
        return out
    }

    private static func export(_ session: AVAssetExportSession, to url: URL, type: AVFileType) async throws {
        if #available(iOS 18.0, *) {
            try await session.export(to: url, as: type)
        } else {
            session.outputURL = url
            session.outputFileType = type
            await session.export()
            if let e = session.error { throw e }
        }
    }
}

/// Plays a video's soundtrack in step with the preview's clock.
@MainActor
final class SoundtrackPlayer {
    private var player: AVAudioPlayer?
    private(set) var url: URL?

    func load(_ url: URL?) {
        guard url != self.url else { return }
        player?.stop()
        self.url = url
        player = url.flatMap { try? AVAudioPlayer(contentsOf: $0) }
        player?.prepareToPlay()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// Follow the video: same position, playing only while it plays.
    func sync(t: Double, playing: Bool) {
        guard let player else { return }
        if playing && t < player.duration {
            if !player.isPlaying { player.currentTime = t; player.play() }
            else if abs(player.currentTime - t) > 0.15 { player.currentTime = t }
        } else if player.isPlaying {
            player.pause()
        }
    }

    func stop() { player?.stop(); player = nil; url = nil }
}
