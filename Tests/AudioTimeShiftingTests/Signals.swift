import Foundation

/// Deterministic test signals: the same seed gives the same sound on every run and platform.
struct Signals {

    /// SplitMix64: small, fast and good enough for test noise.
    struct Generator: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// White noise in -1...1.
    static func noise(count: Int, seed: UInt64) -> [Float] {
        var generator = Generator(seed: seed)
        return (0..<count).map { _ in Float.random(in: -1...1, using: &generator) }
    }

    /// A continuous "sound" that can be sampled at any time and any sample rate:
    /// a mix of tones with slowly changing loudness, like music or speech.
    struct Sound: Sendable {
        let partials: [(frequency: Double, phase: Double, amplitude: Double, wobble: Double)]

        init(seed: UInt64, partialCount: Int = 48) {
            var generator = Generator(seed: seed)
            partials = (0..<partialCount).map { _ in
                (frequency: .random(in: 60...3_500, using: &generator),
                 phase: .random(in: 0...(2 * .pi), using: &generator),
                 amplitude: .random(in: 0.2...1, using: &generator),
                 wobble: .random(in: 0.3...4, using: &generator))
            }
        }

        func value(at time: Double) -> Float {
            var sum = 0.0
            for p in partials {
                let loudness = 0.5 + 0.5 * sin(2 * .pi * p.wobble * time + p.phase * 3)
                sum += p.amplitude * loudness * sin(2 * .pi * p.frequency * time + p.phase)
            }
            return Float(sum / Double(partials.count))
        }

        /// `duration` seconds of the sound starting at `start` seconds, sampled at `sampleRate`.
        func samples(from start: Double, duration: Double, sampleRate: Double) -> [Float] {
            let count = Int(duration * sampleRate)
            return (0..<count).map { value(at: start + Double($0) / sampleRate) }
        }
    }

    /// `count` samples of `source` from index `start` (zero outside of it), scaled by `gain` with added noise:
    /// a second recording of the same sound with another microphone.
    static func recording(of source: [Float], from start: Int, count: Int,
                          gain: Float = 1, noise level: Float = 0, seed: UInt64 = 99) -> [Float] {
        let hiss = noise(count: count, seed: seed)
        return (0..<count).map { i in
            let index = start + i
            let sample = source.indices.contains(index) ? source[index] : 0
            return gain * sample + level * hiss[i]
        }
    }
}
