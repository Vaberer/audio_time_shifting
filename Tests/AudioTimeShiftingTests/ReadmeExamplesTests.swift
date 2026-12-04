import Foundation
import Testing
import AudioTimeShifting

/// The code from README.md, so the examples keep compiling when the API changes.
@Suite("README examples")
struct ReadmeExamplesTests {

    @Test func usage() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let sound = Signals.Sound(seed: 30, partialCount: 16)
        let referenceURL = try Format.wav(sampleRate: 16_000, channels: 1).write(sound, from: 0, duration: 4, to: directory.appending(path: "a"))
        let otherURL = try Format.wav(sampleRate: 16_000, channels: 1).write(sound, from: 1.5, duration: 2, to: directory.appending(path: "b"))

        // Files
        let detector = TimeShiftDetector()
        let shift = try await detector.timeShift(of: otherURL, relativeTo: referenceURL)

        if shift.confidence < 0.1 {
            // the recordings probably don't contain the same sound
        }
        #expect(abs(shift.seconds - 1.5) < 0.001)

        // Options
        var options = TimeShiftDetector()
        options.maximumShift = 10           // only look for shifts up to ±10 s
        options.analysisSampleRate = 16_000  // compare at 16 kHz instead of 8 kHz
        #expect(try await options.timeShift(of: otherURL, relativeTo: referenceURL).samples(atSampleRate: 16_000) == 24_000)
    }

    @Test func samplesInMemory() throws {
        let detector = TimeShiftDetector()
        let referenceSamples = Signals.noise(count: 48_000, seed: 31)
        let otherSamples = Array(referenceSamples[4_800..<24_000])

        let shift = try detector.timeShift(of: otherSamples, relativeTo: referenceSamples, sampleRate: 48_000)
        #expect(shift.samples(atSampleRate: 48_000) == 4_800)   // the shift in whole samples
        #expect(shift.description == "+0.1000 s (confidence 1.00)")
    }
}
