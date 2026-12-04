import Accelerate

/// The full cross-correlation of two real signals, computed with one real DFT per signal.
///
/// `value(atLag: k)` is `Σₙ reference[n + k] · other[n]`: how well `other` matches the reference
/// when it starts at sample `k` of the reference. Lags go from `-(other.count - 1)` to `reference.count - 1`.
///
/// The direct sum costs O(n·m); through the frequency domain it is O(N log N) with N the next power of two
/// of `n + m`. That is what lets the detector compare whole recordings at full analysis rate
/// instead of throwing samples away (version 1 kept only every 50th sample).
struct CrossCorrelation {

    /// Correlation values for lags `-(otherCount - 1) ... referenceCount - 1`, in that order.
    let values: [Float]
    let referenceCount: Int
    let otherCount: Int

    var minimumLag: Int { -(otherCount - 1) }
    var maximumLag: Int { referenceCount - 1 }

    func value(atLag lag: Int) -> Float { values[lag - minimumLag] }

    init(reference: [Float], other: [Float]) {
        precondition(!reference.isEmpty && !other.isEmpty)
        referenceCount = reference.count
        otherCount = other.count

        // Zero-padding to at least n + m - 1 samples makes the circular correlation of the DFT
        // equal to the linear one: no lag wraps around onto another.
        let n = Self.transformLength(atLeast: reference.count + other.count - 1)
        guard
            let forward = vDSP_DFT_zrop_CreateSetup(nil, vDSP_Length(n), .FORWARD),
            let inverse = vDSP_DFT_zrop_CreateSetup(forward, vDSP_Length(n), .INVERSE)
        else { fatalError("vDSP_DFT_zrop_CreateSetup failed for \(n) points") }
        defer {
            vDSP_DFT_DestroySetup(inverse)
            vDSP_DFT_DestroySetup(forward)
        }

        // The spectrum of the reference becomes the spectrum of the correlation, then the correlation itself.
        var spectrum = Spectrum(of: reference, length: n, setup: forward)
        do {
            // Freed right after the product, before the result is allocated.
            var otherSpectrum = Spectrum(of: other, length: n, setup: forward)
            spectrum.multiplyByConjugate(of: &otherSpectrum)
        }
        spectrum.transform(inverse)

        // The forward real DFT returns 2× the DFT for each signal and the inverse returns n× the result:
        // 1 / (4n) gives back Σ a[n + k] · b[n].
        let scale = 1 / Float(4 * n)

        // The circular result stores sample i at real[i / 2] (even i) or imaginary[i / 2] (odd i).
        // Negative lags sit at its end.
        let count = reference.count + other.count - 1
        let negative = other.count - 1
        values = [Float](unsafeUninitializedCapacity: count) { buffer, initialized in
            for i in 0..<count {
                let lag = i - negative
                let index = lag >= 0 ? lag : n + lag
                let sample = index & 1 == 0 ? spectrum.real[index >> 1] : spectrum.imaginary[index >> 1]
                buffer[i] = sample * scale
            }
            initialized = count
        }
    }

    /// The smallest length vDSP's real DFT supports, f · 2^k with f in 1, 3, 5, 15 and k ≥ 4,
    /// of at least `count` samples. Compared to powers of two only, this pads a lot less on average.
    static func transformLength(atLeast count: Int) -> Int {
        [1, 3, 5, 15].map { factor in
            var length = factor << 4
            while length < count { length *= 2 }
            return length
        }.min()!
    }

    /// The lag with the strongest correlation (positive or negative), with sub-sample precision.
    ///
    /// `height` is the absolute correlation at `preciseLag`: the vertex of the fitted parabola.
    func peak(maximumLag limit: Int?) -> (lag: Int, preciseLag: Double, height: Double) {
        let low = max(minimumLag, -(limit ?? Int.max))
        let high = min(maximumLag, limit ?? Int.max)
        let start = low - minimumLag

        var magnitude: Float = 0
        var offset: vDSP_Length = 0
        values.withUnsafeBufferPointer { all in
            vDSP_maxmgvi(all.baseAddress! + start, 1, &magnitude, &offset, vDSP_Length(high - low + 1))
        }
        let lag = low + Int(offset)

        // Fit a parabola through the peak and its neighbours: its vertex is the sub-sample position.
        guard lag > minimumLag, lag < maximumLag else { return (lag, Double(lag), Double(magnitude)) }
        let sign: Float = value(atLag: lag) < 0 ? -1 : 1
        let left = Double(sign * value(atLag: lag - 1))
        let center = Double(sign * value(atLag: lag))
        let right = Double(sign * value(atLag: lag + 1))
        let curvature = left - 2 * center + right
        guard curvature < 0 else { return (lag, Double(lag), center) }
        let delta = min(0.5, max(-0.5, 0.5 * (left - right) / curvature))
        let height = center - 0.25 * (left - right) * delta
        return (lag, Double(lag) + delta, height)
    }

    /// A correlation `value` at `lag` divided by the energy of the overlapping parts of both signals:
    /// the cosine similarity of the overlap, from 0 to 1.
    func normalized(_ value: Double, atLag lag: Int, reference: [Float], other: [Float]) -> Double {
        let first = max(0, -lag)
        let end = min(other.count, reference.count - lag)
        guard end > first else { return 0 }
        let referenceEnergy = vDSP.sumOfSquares(reference[(first + lag)..<(end + lag)])
        let otherEnergy = vDSP.sumOfSquares(other[first..<end])
        let energy = (Double(referenceEnergy) * Double(otherEnergy)).squareRoot()
        guard energy > 0 else { return 0 }
        return min(1, abs(value) / energy)
    }
}

/// A real signal's spectrum in vDSP's packed split-complex layout.
private struct Spectrum {
    var real: [Float]
    var imaginary: [Float]

    /// The forward DFT of `signal` zero-padded to `length` samples.
    init(of signal: [Float], length: Int, setup: vDSP_DFT_Setup) {
        real = [Float](repeating: 0, count: length / 2)
        imaginary = [Float](repeating: 0, count: length / 2)

        // Even samples go to real, odd samples to imaginary: the layout the real DFT expects.
        // The zeros after the signal are already there.
        let pairs = signal.count / 2
        if pairs > 0 {
            withSplit { split in
                signal.withUnsafeBufferPointer { samples in
                    samples.withMemoryRebound(to: DSPComplex.self) { complex in
                        vDSP_ctoz(complex.baseAddress!, 2, &split, 1, vDSP_Length(pairs))
                    }
                }
            }
        }
        if signal.count % 2 == 1 { real[pairs] = signal[signal.count - 1] }

        transform(setup)
    }

    /// self = self · conj(other), bin by bin.
    mutating func multiplyByConjugate(of other: inout Spectrum) {
        // vDSP packs the purely real DC and Nyquist bins into element 0 (real and imaginary).
        // They multiply on their own; every other bin is a complex product.
        let dc = real[0] * other.real[0]
        let nyquist = imaginary[0] * other.imaginary[0]
        let count = vDSP_Length(real.count)
        withSplit { split in
            other.withSplit { b in
                var product = split   // the same memory: the product overwrites self
                vDSP_zvcmul(&b, 1, &split, 1, &product, 1, count)   // conj(b) · self
            }
        }
        real[0] = dc
        imaginary[0] = nyquist
    }

    /// Runs the DFT in place.
    mutating func transform(_ setup: vDSP_DFT_Setup) {
        withSplit { split in
            vDSP_DFT_Execute(setup, split.realp, split.imagp, split.realp, split.imagp)
        }
    }

    private mutating func withSplit(_ body: (inout DSPSplitComplex) -> Void) {
        real.withUnsafeMutableBufferPointer { r in
            imaginary.withUnsafeMutableBufferPointer { i in
                var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                body(&split)
            }
        }
    }
}
