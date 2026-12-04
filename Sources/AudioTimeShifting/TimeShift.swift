import Foundation

/// The time shift between two recordings of the same sound.
///
/// `seconds` is where the other recording starts on the reference's timeline:
///
/// - positive: the other recording starts `seconds` **after** the reference started,
///   so its first sample matches the reference at `seconds`;
/// - negative: the other recording started earlier, and the reference's first sample
///   matches the other recording at `-seconds`.
///
/// To line them up, delay the other recording by `seconds` (or the reference by `-seconds`).
public struct TimeShift: Sendable, Hashable, CustomStringConvertible {

    /// Where the other recording starts on the reference's timeline, in seconds.
    public let seconds: Double

    /// How well the two recordings match at this shift: the normalized cross-correlation
    /// of the overlapping part, from 0 (unrelated) to 1 (identical up to volume).
    ///
    /// Two recordings of the same sound with different microphones typically score 0.2–0.9.
    /// Unrelated sounds or noise score close to 0. Use it to reject a result, for example below 0.1.
    public let confidence: Double

    public init(seconds: Double, confidence: Double) {
        self.seconds = seconds
        self.confidence = confidence
    }

    /// The shift in samples at the given sample rate, rounded to the nearest sample.
    public func samples(atSampleRate sampleRate: Double) -> Int {
        Int((seconds * sampleRate).rounded())
    }

    public var description: String {
        String(format: "%+.4f s (confidence %.2f)", seconds, confidence)
    }
}

/// Errors thrown while measuring a time shift.
public enum TimeShiftError: Error, Equatable, Sendable {
    /// One of the recordings has no samples.
    case emptyAudio
    /// One of the recordings is silent (all samples are equal), so there is nothing to match.
    case silentAudio
    /// The sample rate is not a positive number.
    case invalidSampleRate(Double)
    /// The maximum shift is negative.
    case invalidMaximumShift(Double)
    /// AVFoundation could not convert the file to mono at the analysis sample rate.
    case cannotConvert(URL)
}
