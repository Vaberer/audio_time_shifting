@preconcurrency import AVFoundation
import Foundation
import Testing
@testable import AudioTimeShifting

@Suite("Time shift of audio files")
struct AudioFileTests {

    /// Two recordings of the same sound made by different devices: different sample rates, channel counts
    /// and file formats, and the other one started `shift` seconds after the reference.
    @Test("Finds the shift between files in different formats", arguments: [
        (shift: 1.25, reference: Format.wav(sampleRate: 44_100, channels: 2), other: Format.caf(sampleRate: 48_000, channels: 1)),
        (shift: -0.8, reference: Format.caf(sampleRate: 16_000, channels: 1), other: Format.m4a(sampleRate: 44_100, channels: 2)),
        (shift: 3.0001, reference: Format.wav(sampleRate: 48_000, channels: 1), other: Format.wav(sampleRate: 48_000, channels: 1)),
    ])
    func shiftBetweenFiles(shift: Double, reference: Format, other: Format) async throws {
        let sound = Signals.Sound(seed: 20)
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }

        let referenceURL = try reference.write(sound, from: 5, duration: 8, to: directory.appending(path: "reference"))
        let otherURL = try other.write(sound, from: 5 + shift, duration: 4, to: directory.appending(path: "other"))

        let result = try await TimeShiftDetector().timeShift(of: otherURL, relativeTo: referenceURL)

        // m4a (AAC) files carry their encoder delay; AVFoundation trims it, within a few samples.
        let tolerance = (reference.isCompressed || other.isCompressed) ? 0.001 : 0.0002
        #expect(abs(result.seconds - shift) < tolerance, "\(result.seconds) vs \(shift)")
        #expect(result.confidence > 0.5)
    }

    @Test func fileThatIsNotAudioThrows() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let text = directory.appending(path: "notes.wav")
        try Data("not audio".utf8).write(to: text)

        await #expect(throws: (any Error).self) {
            try await TimeShiftDetector().timeShift(of: text, relativeTo: text)
        }
    }

    @Test func missingFileThrows() async {
        let missing = URL(fileURLWithPath: "/nonexistent/recording.m4a")
        await #expect(throws: (any Error).self) {
            try await TimeShiftDetector().timeShift(of: missing, relativeTo: missing)
        }
    }

    @Test func cancellation() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Format.wav(sampleRate: 48_000, channels: 2)
            .write(Signals.Sound(seed: 21, partialCount: 4), from: 0, duration: 30, to: directory.appending(path: "long"))

        let task = Task { try await TimeShiftDetector().timeShift(of: url, relativeTo: url) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func decodesToMonoAtTheAnalysisRate() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try Format.wav(sampleRate: 44_100, channels: 2)
            .write(Signals.Sound(seed: 22), from: 0, duration: 2, to: directory.appending(path: "stereo"))

        let samples = try await AudioDecoder.monoSamples(of: url, sampleRate: 8_000)
        #expect(abs(samples.count - 16_000) <= 1)
    }
}

// MARK: - Writing test files

struct Format: Sendable, CustomTestStringConvertible {
    enum Container: Sendable { case wav, caf, m4a }
    let container: Container
    let sampleRate: Double
    let channels: AVAudioChannelCount

    static func wav(sampleRate: Double, channels: AVAudioChannelCount) -> Format { .init(container: .wav, sampleRate: sampleRate, channels: channels) }
    static func caf(sampleRate: Double, channels: AVAudioChannelCount) -> Format { .init(container: .caf, sampleRate: sampleRate, channels: channels) }
    static func m4a(sampleRate: Double, channels: AVAudioChannelCount) -> Format { .init(container: .m4a, sampleRate: sampleRate, channels: channels) }

    var isCompressed: Bool { container == .m4a }
    var testDescription: String { "\(container) \(Int(sampleRate)) Hz \(channels) ch" }

    /// Writes `duration` seconds of `sound` from `start` seconds and returns the file's URL.
    func write(_ sound: Signals.Sound, from start: Double, duration: Double, to base: URL) throws -> URL {
        let url: URL
        var settings: [String: Any] = [AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels]
        switch container {
        case .wav:
            url = base.appendingPathExtension("wav")
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 16
            settings[AVLinearPCMIsFloatKey] = false
        case .caf:
            url = base.appendingPathExtension("caf")
            settings[AVFormatIDKey] = kAudioFormatLinearPCM
            settings[AVLinearPCMBitDepthKey] = 32
            settings[AVLinearPCMIsFloatKey] = true
        case .m4a:
            url = base.appendingPathExtension("m4a")
            settings[AVFormatIDKey] = kAudioFormatMPEG4AAC
            settings[AVEncoderBitRateKey] = 128_000
        }

        let samples = sound.samples(from: start, duration: duration, sampleRate: sampleRate)
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: channels)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for channel in 0..<Int(channels) {
            // Each channel at its own volume, as two microphones of a stereo recorder.
            let gain: Float = channel == 0 ? 0.8 : 0.5
            for (i, sample) in samples.enumerated() { buffer.floatChannelData![channel][i] = gain * sample }
        }

        // The file is closed (and an m4a finalized) when it goes out of scope.
        do {
            let file = try AVAudioFile(forWriting: url, settings: settings,
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        return url
    }
}

func temporaryDirectory() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "AudioTimeShiftingTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
