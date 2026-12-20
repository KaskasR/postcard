import Foundation
import Testing
import AVFoundation
@testable import TripCore

// The reel's soundtrack used to crash the app ("The timeRange of a ramp must not overlap the
// timeRange of an existing ramp") whenever the song looped and the last piece was short:
// a 30–32.6 s video with a song from 0:00, for one. These run the plan over every song,
// start and video length the app can produce and hand each one to AVFoundation itself.

@Suite struct SoundtrackPlanTests {
    static let songs = [29.98, 30.0, 30.03, 12.0, 4.0]

    @Test func everyCombinationIsValid() {
        var n = 0
        for song in Self.songs {
            for start in stride(from: 0.0, through: song, by: 0.5) {
                for length in stride(from: 0.2, through: 125.0, by: 0.1) {
                    let plan = SoundtrackPlan(songLength: song, start: start, length: length)
                    #expect(plan.isValid, "song \(song) start \(start) video \(length)")
                    n += 1
                }
            }
        }
        #expect(n > 50_000)
    }

    /// The same, through AVMutableAudioMixInputParameters: an overlap throws an Objective-C
    /// exception that kills the test run, so getting to the end is the test.
    @Test func avFoundationAcceptsEveryPlan() {
        let comp = AVMutableComposition()
        for song in Self.songs {
            for start in stride(from: 0.0, through: song, by: 1.0) {
                for length in stride(from: 0.3, through: 95.0, by: 0.1) {
                    let plan = SoundtrackPlan(songLength: song, start: start, length: length)
                    for ramps in plan.ramps {
                        let track = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)!
                        let p = AVMutableAudioMixInputParameters(track: track)
                        for r in ramps {
                            p.setVolumeRamp(fromStartVolume: r.from, toEndVolume: r.to, timeRange: CMTimeRange(
                                start: CMTime(seconds: r.start, preferredTimescale: 600),
                                end: CMTime(seconds: r.end, preferredTimescale: 600)))
                        }
                        comp.removeTrack(track)
                    }
                }
            }
        }
    }

    @Test func theCrashingCasesNowWork() {
        // The shipped code crashed on all of these.
        for length in [30.0, 30.5, 31.2, 32.5, 60.4, 61.0] {
            let plan = SoundtrackPlan(songLength: 29.98, start: 0, length: length)
            #expect(plan.isValid)
            #expect(plan.pieces.count >= 2)
            #expect(abs(plan.pieces.last!.end - length) < 0.01)
        }
    }

    /// What it sounds like: silent at the very start and end, full volume in the middle,
    /// and through a loop the two tracks add up to about full volume.
    @Test func volumeShape() {
        let plan = SoundtrackPlan(songLength: 30, start: 0, length: 41.7)
        #expect(plan.pieces.count == 2)
        #expect(plan.pieces[1].at == 29.4)
        #expect(plan.pieces[1].from == 0)
        func volume(_ track: Int, _ t: Double) -> Double {
            guard let r = plan.ramps[track].first(where: { t >= $0.start && t <= $0.end }) else { return 0 }
            return Double(r.from) + (Double(r.to) - Double(r.from)) * (t - r.start) / (r.end - r.start)
        }
        #expect(volume(0, 0) == 0)
        #expect(volume(0, 10) == 1)
        #expect(abs(volume(0, 29.7) + volume(1, 29.7) - 1) < 0.01)
        #expect(volume(1, 35) == 1)
        #expect(volume(1, 41.7) == 0)
        #expect(abs(volume(1, 40.7) - 0.5) < 0.01)
        // Ramps cover the whole video on the track that plays at the end.
        #expect(plan.ramps[1].last?.end == 41.7)
    }

    @Test func startIsKeptAndShortVideosFit() {
        let plan = SoundtrackPlan(songLength: 30, start: 7.4, length: 10)
        #expect(plan.pieces == [.init(track: 0, at: 0, from: 7.4, length: 10)])
        #expect(plan.isValid)
        // A start past the end of the song still leaves a second of it.
        let late = SoundtrackPlan(songLength: 30, start: 45, length: 10)
        #expect(late.pieces.first?.from == 29)
        #expect(late.isValid)
    }

    @Test func nonsenseGivesNoMusicNotACrash() {
        for (song, length) in [(0.0, 10.0), (30.0, 0.0), (.nan, 10.0), (30.0, .infinity), (-5.0, 10.0)] {
            let plan = SoundtrackPlan(songLength: song, start: 0, length: length)
            #expect(plan.pieces.isEmpty)
            #expect(plan.isValid)
        }
    }
}
