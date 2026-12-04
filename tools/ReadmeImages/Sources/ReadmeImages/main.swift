// Renders resources/banner-{light,dark}.png (1280×640, also the social preview) and resources/showcase-{light,dark}.png.
// Two "recordings" of one synthesized melody; the shift, its confidence and the correlation curve come from the library.

import AudioTimeShifting
import SwiftUI

struct Palette {
    let dark: Bool
    var bg: Color { dark ? Color(red: 0.05, green: 0.07, blue: 0.09) : Color(red: 0.97, green: 0.97, blue: 0.98) }
    var card: Color { dark ? Color(red: 0.09, green: 0.11, blue: 0.14) : .white }
    var stroke: Color { dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07) }
    var text: Color { dark ? Color(white: 0.94) : Color(white: 0.1) }
    var secondary: Color { dark ? Color(white: 0.62) : Color(white: 0.4) }
    var grid: Color { dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05) }
    let accent = Color(red: 0.94, green: 0.32, blue: 0.22)   // Swift orange-red
    let blue = Color(red: 0.33, green: 0.52, blue: 0.98)
    let green = Color(red: 0.2, green: 0.72, blue: 0.45)
}

// MARK: - Data

/// A melody with irregular notes and rhythm, so it matches itself at one shift only. Same notes on every run.
let notes: [(start: Double, frequency: Double, loudness: Double)] = {
    var state: UInt64 = 2015
    func next() -> Double {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Double(state >> 11) / Double(1 << 53)
    }
    var result: [(Double, Double, Double)] = []
    var t = -2.0
    while t < 18 {
        let semitones = Double(Int(next() * 15))
        result.append((t, 196 * pow(2, semitones / 12), 0.45 + 0.55 * next()))
        t += [0.18, 0.27, 0.36, 0.54][Int(next() * 4)]
    }
    return result
}()

func melody(at t: Double) -> Float {
    var sum = 0.0
    for note in notes where t >= note.start && t < note.start + 1.0 {
        let age = t - note.start
        let envelope = note.loudness * min(1, age * 40) * exp(-age * 4)
        sum += envelope * (sin(2 * .pi * note.frequency * t) + 0.4 * sin(4 * .pi * note.frequency * t))
    }
    return Float(sum * 0.3)
}

struct Recordings {
    static let rate = 8_000.0
    static let trueShift = 4.42
    let reference: [Float]
    let other: [Float]
    let shift: TimeShift
    let correlation: [Float]   // normalized, lags from -otherDuration to referenceDuration, coarse

    init() throws {
        var generator = SystemRandomNumberGenerator()
        reference = (0..<Int(12 * Self.rate)).map { melody(at: Double($0) / Self.rate) }
        other = (0..<Int(6 * Self.rate)).map {
            0.7 * melody(at: Self.trueShift + Double($0) / Self.rate) + 0.04 * Float.random(in: -1...1, using: &generator)
        }
        shift = try TimeShiftDetector().timeShift(of: other, relativeTo: reference, sampleRate: Self.rate)

        // A coarse correlation curve for the picture: envelopes every 10 ms, every lag.
        let step = Int(Self.rate / 100)
        func envelope(_ x: [Float]) -> [Float] {
            stride(from: 0, to: x.count - step, by: step).map { i in x[i..<(i + step)].map { $0 * $0 }.reduce(0, +).squareRoot() }
        }
        let a = envelope(reference), b = envelope(other)
        let ma = a.reduce(0, +) / Float(a.count), mb = b.reduce(0, +) / Float(b.count)
        let ac = a.map { $0 - ma }, bc = b.map { $0 - mb }
        var values: [Float] = []
        for lag in -(bc.count - 1)..<ac.count {
            var s: Float = 0
            for n in bc.indices where ac.indices.contains(n + lag) { s += ac[n + lag] * bc[n] }
            values.append(s)
        }
        let peak = values.map(abs).max() ?? 1
        correlation = values.map { max(0, $0 / peak) }
    }

    var referenceDuration: Double { Double(reference.count) / Self.rate }
    var otherDuration: Double { Double(other.count) / Self.rate }
}

func peaks(_ x: [Float], count: Int) -> [Float] {
    let size = max(1, x.count / count)
    let values = stride(from: 0, to: x.count, by: size).map { i in x[i..<min(x.count, i + size)].map(abs).max() ?? 0 }
    let top = values.max() ?? 1
    return values.map { $0 / top }
}

// MARK: - Views

/// Both recordings on one timeline, the other one starting at `offset` seconds.
struct Lanes: View {
    let p: Palette
    let data: Recordings
    let offset: Double
    var laneHeight: CGFloat = 54
    /// The visible time range; by default just what both recordings cover.
    var range: ClosedRange<Double>? = nil

    var body: some View {
        Canvas { context, size in
            let start = range?.lowerBound ?? min(0, offset)
            let end = range?.upperBound ?? max(data.referenceDuration, offset + data.otherDuration)
            let scale = size.width / (end - start)
            func lane(_ samples: [Float], at seconds: Double, duration: Double, y: CGFloat, color: Color) {
                let bars = peaks(samples, count: Int(duration * 9))
                let x0 = (seconds - start) * scale
                let w = duration * scale / Double(bars.count)
                var path = Path()
                for (i, v) in bars.enumerated() {
                    let h = max(2, CGFloat(v) * laneHeight)
                    path.addRoundedRect(in: CGRect(x: x0 + Double(i) * w, y: y + (laneHeight - h) / 2, width: max(1.5, w - 1.8), height: h),
                                        cornerSize: CGSize(width: 1, height: 1))
                }
                context.fill(path, with: .color(color))
            }
            lane(data.reference, at: 0, duration: data.referenceDuration, y: 0, color: p.blue)
            lane(data.other, at: offset, duration: data.otherDuration, y: laneHeight + 14, color: p.accent)
        }
        .frame(height: laneHeight * 2 + 14)
    }
}

/// The correlation over all shifts, with the peak marked.
struct CorrelationPlot: View {
    let p: Palette
    let data: Recordings
    var height: CGFloat = 70

    var body: some View {
        Canvas { context, size in
            let values = data.correlation
            let xStep = size.width / CGFloat(values.count - 1)
            var line = Path()
            for (i, v) in values.enumerated() {
                let point = CGPoint(x: CGFloat(i) * xStep, y: size.height - CGFloat(v) * (size.height - 6))
                i == 0 ? line.move(to: point) : line.addLine(to: point)
            }
            var fill = line
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            context.fill(fill, with: .linearGradient(Gradient(colors: [p.green.opacity(0.35), p.green.opacity(0.02)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(line, with: .color(p.green), lineWidth: 2)

            let peakIndex = values.indices.max { values[$0] < values[$1] }!
            let x = CGFloat(peakIndex) * xStep
            context.fill(Path(ellipseIn: CGRect(x: x - 6, y: 0, width: 12, height: 12)), with: .color(p.green))
        }
        .frame(height: height)
    }
}

struct Legend: View {
    let p: Palette
    var body: some View {
        HStack(spacing: 18) {
            dot(p.blue, "Reference"); dot(p.accent, "Other recording"); dot(p.green, "Correlation")
        }
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(p.secondary)
    }
    func dot(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 7) { Circle().fill(color).frame(width: 9, height: 9); Text(title) }
    }
}

func seconds(_ s: Double) -> String { String(format: "%+.4f s", s) }

struct Banner: View {
    let p: Palette
    let data: Recordings
    var body: some View {
        HStack(spacing: 56) {
            VStack(alignment: .leading, spacing: 22) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 76, height: 76)
                    .background(LinearGradient(colors: [p.accent, .orange], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text("Audio Time Shifting")
                    .font(.system(size: 58, weight: .bold, design: .rounded))
                    .foregroundStyle(p.text)
                Text("Finds the time shift between two\nrecordings of the same sound.")
                    .font(.system(size: 26))
                    .foregroundStyle(p.secondary)
                    .lineSpacing(6)
                HStack(spacing: 10) {
                    chip("FFT cross-correlation"); chip("Swift 6"); chip("async")
                }
                .padding(.top, 6)
            }
            .frame(width: 560, alignment: .leading)

            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .firstTextBaseline) {
                    Text(seconds(data.shift.seconds))
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(p.text)
                    Spacer()
                    Text("\(Int((data.shift.confidence * 100).rounded())) % match")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(p.green)
                }
                Lanes(p: p, data: data, offset: data.shift.seconds, laneHeight: 50)
                CorrelationPlot(p: p, data: data, height: 64)
                Legend(p: p)
            }
            .padding(28)
            .frame(width: 520)
            .background(p.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(p.stroke))
        }
        .padding(.horizontal, 64)
        .frame(width: 1280, height: 640)
        .background(p.bg)
    }
    func chip(_ s: String) -> some View {
        Text(s).font(.system(size: 17, weight: .medium)).foregroundStyle(p.text)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(p.card, in: Capsule()).overlay(Capsule().stroke(p.stroke))
    }
}

struct Showcase: View {
    let p: Palette
    let data: Recordings
    var kw: Color { p.dark ? Color(red: 0.99, green: 0.47, blue: 0.66) : Color(red: 0.66, green: 0.05, blue: 0.57) }
    var ty: Color { p.dark ? Color(red: 0.55, green: 0.8, blue: 1) : Color(red: 0.11, green: 0.36, blue: 0.62) }
    var cm: Color { p.dark ? Color(white: 0.5) : Color(white: 0.55) }

    func code(_ parts: [(String, Color)]) -> Text {
        parts.reduce(Text("")) { $0 + Text($1.0).foregroundColor($1.1) }
    }

    var body: some View {
        let range = min(0, data.shift.seconds)...max(data.referenceDuration, data.shift.seconds + data.otherDuration)
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                code([("let", kw), (" detector = ", p.text), ("TimeShiftDetector", ty), ("()", p.text)])
                code([("let", kw), (" shift = ", p.text), ("try await", kw), (" detector", p.text)])
                code([("    .", p.text), ("timeShift", ty), ("(of: phone, relativeTo: camera)", p.text)])
                Text(" ")
                code([("shift.", p.text), ("seconds", ty), ("      // ", cm), (seconds(data.shift.seconds), cm)])
                code([("shift.", p.text), ("confidence", ty), ("   // ", cm), (String(format: "%.2f", data.shift.confidence), cm)])
            }
            .font(.system(size: 17, design: .monospaced))
            .padding(32)
            .frame(width: 540, alignment: .leading)

            Rectangle().fill(p.stroke).frame(width: 1)

            VStack(alignment: .leading, spacing: 12) {
                label("Before")
                Lanes(p: p, data: data, offset: 0, laneHeight: 30, range: range)
                label("After, other recording moved by \(seconds(data.shift.seconds))")
                    .padding(.top, 6)
                Lanes(p: p, data: data, offset: data.shift.seconds, laneHeight: 30, range: range)
            }
            .padding(32)
        }
        .background(p.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(p.stroke))
        .padding(4)
        .frame(width: 1152)
    }

    func label(_ s: String) -> some View {
        Text(s).font(.system(size: 16, weight: .semibold)).foregroundStyle(p.secondary)
    }
}

@MainActor func save(_ view: some View, _ name: String) {
    let r = ImageRenderer(content: view); r.scale = 2
    let rep = NSBitmapImageRep(cgImage: r.cgImage!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1] + "/" + name))
}

let data = try Recordings()
print("shift \(data.shift)")
await MainActor.run {
    for dark in [false, true] {
        let p = Palette(dark: dark)
        save(Banner(p: p, data: data).environment(\.colorScheme, dark ? .dark : .light), "banner-\(dark ? "dark" : "light").png")
        save(Showcase(p: p, data: data).environment(\.colorScheme, dark ? .dark : .light), "showcase-\(dark ? "dark" : "light").png")
    }
}
