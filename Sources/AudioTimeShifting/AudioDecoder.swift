@preconcurrency import AVFoundation

/// Decodes an audio file to mono `Float` samples at a given sample rate.
enum AudioDecoder {

    /// How many frames are read from the file at a time.
    private static let chunkFrames: AVAudioFrameCount = 32_768

    static func monoSamples(of url: URL, sampleRate: Double) async throws -> [Float] {
        try decode(url, sampleRate: sampleRate)
    }

    /// Reads the file in chunks and converts it with `AVAudioConverter`: channels are mixed down
    /// and the sample rate converted in one pass, so memory stays at the size of the result.
    static func decode(_ url: URL, sampleRate: Double) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let inputFormat = file.processingFormat
        guard
            let outputFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: inputFormat, to: outputFormat),
            let input = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: chunkFrames)
        else { throw TimeShiftError.cannotConvert(url) }
        converter.downmix = true

        let ratio = sampleRate / inputFormat.sampleRate
        let outputCapacity = AVAudioFrameCount((Double(chunkFrames) * ratio).rounded(.up)) + 1_024
        guard let output = AVAudioPCMBuffer(pcmFormat: outputFormat, frameCapacity: outputCapacity) else {
            throw TimeShiftError.cannotConvert(url)
        }

        var samples: [Float] = []
        samples.reserveCapacity(Int((Double(file.length) * ratio).rounded(.up)) + Int(outputCapacity))

        var readError: Error?
        var reachedEnd = false
        while true {
            try Task.checkCancellation()
            output.frameLength = 0
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
                // AVAudioFile fails without an error when asked to read past the end.
                if reachedEnd || file.framePosition >= file.length {
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                do {
                    try file.read(into: input, frameCount: chunkFrames)
                } catch {
                    readError = error
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                if input.frameLength == 0 {
                    reachedEnd = true
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return input
            }

            if let readError { throw readError }
            if status == .error { throw conversionError ?? TimeShiftError.cannotConvert(url) }
            if let channel = output.floatChannelData?[0], output.frameLength > 0 {
                samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
            }
            if status == .endOfStream { break }
        }
        return samples
    }
}
