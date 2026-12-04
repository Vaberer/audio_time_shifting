import Testing
@testable import AudioTimeShifting

@Suite("Time shift of samples in memory")
struct TimeShiftDetectorTests {

    let sampleRate = 8_000.0
    let detector = TimeShiftDetector()

    @Test("Finds a known shift to the sample", arguments: [0, 1, -1, 37, -4_801, 12_000, -20_000])
    func knownShift(samples shift: Int) throws {
        // The reference starts at 30,000 samples into a long sound, the other recording `shift` samples later,
        // at a different volume and with its own background noise.
        let source = Signals.noise(count: 100_000, seed: 1)
        let reference = Signals.recording(of: source, from: 30_000, count: 40_000)
        let other = Signals.recording(of: source, from: 30_000 + shift, count: 25_000, gain: 0.3, noise: 0.3)

        let result = try detector.timeShift(of: other, relativeTo: reference, sampleRate: sampleRate)

        #expect(result.samples(atSampleRate: sampleRate) == shift)
        #expect(abs(result.seconds - Double(shift) / sampleRate) < 0.5 / sampleRate)
        #expect(result.confidence > 0.5)
    }

    @Test("Swapping the recordings negates the shift")
    func swapped() throws {
        let source = Signals.noise(count: 60_000, seed: 2)
        let a = Signals.recording(of: source, from: 0, count: 50_000)
        let b = Signals.recording(of: source, from: 12_345, count: 30_000, noise: 0.2)

        let forward = try detector.timeShift(of: b, relativeTo: a, sampleRate: sampleRate)
        let backward = try detector.timeShift(of: a, relativeTo: b, sampleRate: sampleRate)

        #expect(forward.samples(atSampleRate: sampleRate) == 12_345)
        #expect(backward.samples(atSampleRate: sampleRate) == -12_345)
        #expect(abs(forward.confidence - backward.confidence) < 1e-6)
    }

    @Test("Finds a shift between samples", arguments: [0.25, 1.5, 2.0 + 1 / 3, -0.75])
    func subSampleShift(seconds: Double) throws {
        // The shift is not a whole number of samples: the sound is sampled at different times.
        let sound = Signals.Sound(seed: 3)
        let shiftInSamples = 0.37
        let shift = seconds + shiftInSamples / sampleRate
        let reference = sound.samples(from: 10, duration: 6, sampleRate: sampleRate)
        let other = sound.samples(from: 10 + shift, duration: 3, sampleRate: sampleRate)

        let result = try detector.timeShift(of: other, relativeTo: reference, sampleRate: sampleRate)

        #expect(abs(result.seconds - shift) < 0.25 / sampleRate, "\(result.seconds) vs \(shift)")
        #expect(result.confidence > 0.85)
    }

    @Test func identicalRecordingsMatchFully() throws {
        let signal = Signals.noise(count: 10_000, seed: 4)
        let result = try detector.timeShift(of: signal, relativeTo: signal, sampleRate: sampleRate)
        #expect(abs(result.seconds) < 1e-9)
        #expect(abs(result.confidence - 1) < 1e-4)
    }

    @Test func unrelatedRecordingsHaveLowConfidence() throws {
        let a = Signals.noise(count: 40_000, seed: 5)
        let b = Signals.noise(count: 20_000, seed: 6)
        let result = try detector.timeShift(of: b, relativeTo: a, sampleRate: sampleRate)
        #expect(result.confidence < 0.1)
    }

    @Test("A constant offset (DC) in one recording doesn't move the match")
    func dcOffset() throws {
        let source = Signals.noise(count: 30_000, seed: 7)
        let reference = Signals.recording(of: source, from: 0, count: 30_000).map { $0 + 5 }
        let other = Signals.recording(of: source, from: 4_000, count: 10_000)
        let result = try detector.timeShift(of: other, relativeTo: reference, sampleRate: sampleRate)
        #expect(result.samples(atSampleRate: sampleRate) == 4_000)
    }

    @Test("maximumShift limits where the detector looks")
    func maximumShift() throws {
        let source = Signals.noise(count: 80_000, seed: 8)
        let reference = Signals.recording(of: source, from: 0, count: 80_000)
        let other = Signals.recording(of: source, from: 40_000, count: 8_000)   // 5 s later

        let wide = TimeShiftDetector(maximumShift: 6)
        let found = try wide.timeShift(of: other, relativeTo: reference, sampleRate: sampleRate)
        #expect(found.samples(atSampleRate: sampleRate) == 40_000)

        let narrow = TimeShiftDetector(maximumShift: 2)
        let limited = try narrow.timeShift(of: other, relativeTo: reference, sampleRate: sampleRate)
        #expect(abs(limited.seconds) <= 2)
        #expect(limited.confidence < 0.1)
    }

    @Test func errors() {
        #expect(throws: TimeShiftError.emptyAudio) {
            try detector.timeShift(of: [], relativeTo: [1, 2], sampleRate: sampleRate)
        }
        #expect(throws: TimeShiftError.silentAudio) {
            try detector.timeShift(of: [0.5, 0.5, 0.5], relativeTo: [1, -1, 1], sampleRate: sampleRate)
        }
        #expect(throws: TimeShiftError.invalidSampleRate(0)) {
            try detector.timeShift(of: [1, -1], relativeTo: [1, -1], sampleRate: 0)
        }
        #expect(throws: TimeShiftError.invalidMaximumShift(-1)) {
            try TimeShiftDetector(maximumShift: -1).timeShift(of: [1, -1], relativeTo: [1, -1], sampleRate: sampleRate)
        }
    }
}

@Suite("Cross-correlation")
struct CrossCorrelationTests {

    @Test("FFT result equals the direct sum at every lag", arguments: [(1, 1), (5, 3), (3, 5), (64, 64), (1_000, 333)])
    func matchesDirectSum(referenceCount: Int, otherCount: Int) {
        let a = Signals.noise(count: referenceCount, seed: 10)
        let b = Signals.noise(count: otherCount, seed: 11)
        let correlation = CrossCorrelation(reference: a, other: b)

        #expect(correlation.values.count == a.count + b.count - 1)
        for lag in correlation.minimumLag...correlation.maximumLag {
            var expected = 0.0
            for n in b.indices where a.indices.contains(n + lag) {
                expected += Double(a[n + lag]) * Double(b[n])
            }
            #expect(abs(Double(correlation.value(atLag: lag)) - expected) < 1e-3, "lag \(lag)")
        }
    }

    @Test func negativeCorrelationIsAMatchToo() throws {
        // A recording with inverted polarity (a microphone wired the other way) still lines up.
        let source = Signals.noise(count: 20_000, seed: 12)
        let other = Signals.recording(of: source, from: 3_000, count: 5_000, gain: -1)
        let result = try TimeShiftDetector().timeShift(of: other, relativeTo: source, sampleRate: 8_000)
        #expect(result.samples(atSampleRate: 8_000) == 3_000)
        #expect(result.confidence > 0.99)
    }
}
