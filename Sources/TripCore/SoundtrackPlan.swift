import Foundation

/// How a video's soundtrack is cut from a song preview: the pieces of the song to lay down
/// (alternating between two tracks so each loop can crossfade into the next), and each
/// track's volume as a list of ramps.
///
/// AVFoundation throws an uncatchable exception (and the app dies) if two volume ramps on
/// one track overlap in time, so the ramps here are built to only ever touch end to start:
/// each track's volume is worked out as one curve from 0 to the end of the video, and the
/// ramps are the straight lines between its corners. They can't overlap however short a
/// piece of the song is, which loop lengths, start points and video lengths used to allow.
public struct SoundtrackPlan: Equatable, Sendable {
    /// One stretch of the song, placed in the video.
    public struct Piece: Equatable, Sendable {
        public var track: Int        // 0 or 1
        public var at: Double        // where it starts in the video (s)
        public var from: Double      // where it starts in the song (s)
        public var length: Double    // how long (s)
        public var end: Double { at + length }
    }
    /// A straight change of volume over `start..<end`. Ramps on one track never overlap.
    public struct Ramp: Equatable, Sendable {
        public var start: Double
        public var end: Double
        public var from: Float
        public var to: Float
    }

    public var pieces: [Piece] = []
    public var ramps: [[Ramp]] = [[], []]

    /// Times are kept on this grid (the timescale the composition uses) so ramps that
    /// should touch still touch once they are turned into CMTimes.
    public static let timescale: Double = 600

    public init(songLength: Double, start: Double, length: Double,
                crossfade: Double = 0.6, fadeIn: Double = 0.6, fadeOut: Double = 2) {
        func snap(_ x: Double) -> Double { (x * Self.timescale).rounded() / Self.timescale }
        let total = snap(length)
        guard songLength > 0.05, total > 0.05, songLength.isFinite, total.isFinite else { return }
        let overlap = snap(min(crossfade, songLength / 4))
        let fadeIn = snap(min(fadeIn, total / 4)), fadeOut = snap(min(fadeOut, total / 4))

        // The pieces: from the chosen start to the end of the song, then the song again
        // from the top, each starting a crossfade before the last one ends.
        var cursor = 0.0
        var from = snap(min(max(start, 0), max(songLength - 1, 0)))
        while cursor < total, pieces.count < 500 {
            let len = snap(min(songLength - from, total - cursor))
            guard len > 0.05 else { break }
            pieces.append(Piece(track: pieces.count % 2, at: cursor, from: from, length: len))
            let end = cursor + len
            if end >= total - 0.001 { break }
            cursor = snap(end - overlap)
            from = 0
        }

        // Each piece's own volume: up over the crossfade at its start, down over the one at
        // its end (squeezed if the piece is too short for both); the first piece starts at
        // full volume and the last one ends at full volume, as the video's own fade-in and
        // fade-out shape those ends.
        func pieceVolume(_ i: Int, _ x: Double) -> Double {
            let p = pieces[i]
            guard x >= p.at - 1e-9, x <= p.end + 1e-9 else { return 0 }
            var up = i == 0 ? 0 : overlap, down = i == pieces.count - 1 ? 0 : overlap
            if up + down > p.length { let k = p.length / (up + down); up *= k; down *= k }
            if up > 0, x < p.at + up { return max(0, (x - p.at) / up) }
            if down > 0, x > p.end - down { return max(0, (p.end - x) / down) }
            return 1
        }
        func videoVolume(_ x: Double) -> Double {
            var v = 1.0
            if fadeIn > 0, x < fadeIn { v = min(v, x / fadeIn) }
            if fadeOut > 0, x > total - fadeOut { v = min(v, (total - x) / fadeOut) }
            return max(0, min(1, v))
        }

        for track in 0..<2 {
            let mine = pieces.indices.filter { pieces[$0].track == track }
            guard !mine.isEmpty else { continue }
            // The corners of this track's curve: where any piece or fade starts or ends.
            var corners: Set<Double> = [0, total, fadeIn, total - fadeOut]
            for i in mine {
                let p = pieces[i]
                corners.formUnion([p.at, p.end, p.at + overlap, p.end - overlap])
            }
            let xs = corners.map(snap).filter { $0 >= 0 && $0 <= total }.sorted()
            var ys: [Double] = []
            for x in xs {
                // Pieces on one track don't overlap, so the louder one is the one playing.
                let piece = mine.map { pieceVolume($0, x) }.max() ?? 0
                ys.append(piece * videoVolume(x))
            }
            var out: [Ramp] = []
            for k in 0..<(xs.count - 1) where xs[k + 1] - xs[k] >= 1 / Self.timescale {
                out.append(Ramp(start: xs[k], end: xs[k + 1], from: Float(ys[k]), to: Float(ys[k + 1])))
            }
            ramps[track] = out
        }
    }

    /// True when no two ramps on a track overlap (they may touch), each runs forwards,
    /// and they are in time order: what AVFoundation requires.
    public var isValid: Bool {
        for track in ramps {
            var last = -Double.infinity
            for r in track {
                if r.end <= r.start || r.start < last - 1e-9 { return false }
                last = r.end
            }
        }
        return true
    }
}
