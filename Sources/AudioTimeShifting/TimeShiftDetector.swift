import Accelerate
import Foundation

/// Measures the time shift between two recordings of the same sound with FFT cross-correlation.
///
/// ```swift
/// let detector = TimeShiftDetector()
/// let shift = try await detector.timeShift(of: phoneRecording, relativeTo: cameraRecording)
/// print(shift.seconds)      // 2.3471: the phone started recording 2.35 s after the camera
/// print(shift.confidence)   // 0.83
/// ```
///
/// Files are decoded with AVFoundation (any format it reads: m4a, mp3, wav, caf, aiff, video files with audio),
/// mixed down to mono and resampled to ``analysisSampleRate``, so the two files may have different
/// sample rates, channel counts and formats.
public struct TimeShiftDetector: Sendable {

    /// The sample rate both recordings are resampled to before they are compared, in Hz.
    ///
    /// The default 8,000 Hz keeps the speech and music range that matters for matching and is fast:
    /// two 10 minute recordings take well under a second. The result is interpolated between samples,
    /// so it is more precise than one sample (0.125 ms at 8 kHz).
    public var analysisSampleRate: Double

    /// The largest shift to look for, in seconds, in both directions. `nil` looks at every possible shift.
    ///
    /// Set it when you know roughly how far apart the recordings are: it avoids false matches
    /// in repetitive sounds such as music with a repeating chorus.
    public var maximumShift: Double?

    public init(analysisSampleRate: Double = 8_000, maximumShift: Double? = nil) {
        self.analysisSampleRate = analysisSampleRate
        self.maximumShift = maximumShift
    }

    /// Measures where `other` starts on the timeline of `reference`.
    ///
    /// Both files are decoded in parallel off the calling actor. The task can be cancelled.
    ///
    /// - Parameters:
    ///   - other: The recording to place on the reference's timeline.
    ///   - reference: The recording whose timeline the result is measured on.
    /// - Returns: The shift of `other` relative to `reference`. See ``TimeShift`` for the sign.
    /// - Throws: ``TimeShiftError``, an AVFoundation error when a file can't be read, or `CancellationError`.
    public func timeShift(of other: URL, relativeTo reference: URL) async throws -> TimeShift {
        try validate()
        let rate = analysisSampleRate
        async let referenceSamples = AudioDecoder.monoSamples(of: reference, sampleRate: rate)
        async let otherSamples = AudioDecoder.monoSamples(of: other, sampleRate: rate)
        var (a, b) = try await (referenceSamples, otherSamples)
        try Task.checkCancellation()
        return try measure(other: &b, reference: &a, sampleRate: rate)
    }

    /// Measures where `other` starts on the timeline of `reference`, for mono samples already in memory.
    ///
    /// ``analysisSampleRate`` is not used here: the samples are compared at `sampleRate`.
    /// This runs synchronously; call it off the main actor for long signals.
    ///
    /// - Parameters:
    ///   - other: Mono samples of the recording to place on the reference's timeline.
    ///   - reference: Mono samples of the reference recording.
    ///   - sampleRate: The sample rate of both signals, in Hz.
    public func timeShift(of other: [Float], relativeTo reference: [Float], sampleRate: Double) throws -> TimeShift {
        var a = reference
        var b = other
        return try measure(other: &b, reference: &a, sampleRate: sampleRate)
    }

    /// Measures in place: the signals are centered around zero, which changes them.
    private func measure(other b: inout [Float], reference a: inout [Float], sampleRate: Double) throws -> TimeShift {
        try validate()
        guard sampleRate > 0, sampleRate.isFinite else { throw TimeShiftError.invalidSampleRate(sampleRate) }
        guard !a.isEmpty, !b.isEmpty else { throw TimeShiftError.emptyAudio }

        Self.center(&a)
        Self.center(&b)
        guard vDSP.sumOfSquares(a) > 0, vDSP.sumOfSquares(b) > 0 else { throw TimeShiftError.silentAudio }

        let correlation = CrossCorrelation(reference: a, other: b)
        let maximumLag = maximumShift.map { Int(($0 * sampleRate).rounded(.up)) }
        let peak = correlation.peak(maximumLag: maximumLag)
        let confidence = correlation.normalized(peak.height, atLag: peak.lag, reference: a, other: b)

        return TimeShift(seconds: peak.preciseLag / sampleRate, confidence: confidence)
    }

    private func validate() throws {
        guard analysisSampleRate > 0, analysisSampleRate.isFinite else {
            throw TimeShiftError.invalidSampleRate(analysisSampleRate)
        }
        if let maximumShift, !(maximumShift >= 0) {
            throw TimeShiftError.invalidMaximumShift(maximumShift)
        }
    }

    /// Removes the signal's DC offset, so a constant offset in one recording doesn't bias the match.
    private static func center(_ signal: inout [Float]) {
        let mean = vDSP.mean(signal)
        vDSP.add(-mean, signal, result: &signal)
    }
}
