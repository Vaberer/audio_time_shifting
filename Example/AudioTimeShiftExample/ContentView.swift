import AudioTimeShifting
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @State private var model = ExampleModel()
    @State private var importing: Track.Role?
    @State private var aligned = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TrackRow(role: .reference, track: model.reference) { importing = .reference }
                    TrackRow(role: .other, track: model.other) { importing = .other }
                } header: {
                    Text("Recordings")
                } footer: {
                    Text("Two recordings of the same sound, for example from a phone and a camera. "
                         + "Any format AVFoundation reads, also video files.")
                }

                if let reference = model.reference, let other = model.other {
                    Section("Timeline") {
                        TimelineView(reference: reference, other: other,
                                     shift: aligned ? model.result?.seconds ?? 0 : 0)
                            .frame(height: 120)
                            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                        Toggle("Line up with the measured shift", isOn: $aligned)
                            .disabled(model.result == nil)
                    }
                }

                Section {
                    Button {
                        Task { await model.measure() }
                    } label: {
                        HStack {
                            Text("Measure time shift")
                            Spacer()
                            if model.isWorking { ProgressView() }
                        }
                    }
                    .disabled(model.reference == nil || model.other == nil || model.isWorking)

                    if let result = model.result {
                        ResultView(result: result, elapsed: model.elapsed, expected: model.expectedShift)
                    }
                    if let error = model.errorMessage {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button("Generate a demo pair") {
                        Task { await model.loadDemo() }
                    }
                    .disabled(model.isWorking)
                } footer: {
                    Text("Synthesizes a sound and records it twice: 44.1 kHz stereo and 48 kHz mono with noise, "
                         + "the second one starting at a random time.")
                }
            }
            .navigationTitle("Audio Time Shift")
            .fileImporter(
                isPresented: Binding(get: { importing != nil }, set: { if !$0 { importing = nil } }),
                allowedContentTypes: [.audio, .movie]
            ) { result in
                guard let role = importing, case .success(let url) = result else { return }
                Task { await model.importFile(url, as: role) }
            }
            .task { await model.loadDemo() }
        }
    }
}

private struct TrackRow: View {
    let role: Track.Role
    let track: Track?
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(role.title).foregroundStyle(.primary)
                    Text(track.map { "\($0.name) · \(Duration.seconds($0.duration).formatted(.time(pattern: .minuteSecond)))" }
                         ?? "Choose a file")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Image(systemName: "folder")
            }
        }
    }
}

private struct ResultView: View {
    let result: TimeShift
    let elapsed: Duration?
    let expected: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(result.seconds, format: .number.precision(.fractionLength(4)).sign(strategy: .always()))
                .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                .monospacedDigit()
            + Text(" s").font(.title2).foregroundStyle(.secondary)

            Text(summary).font(.callout)
            HStack(spacing: 16) {
                Label("\(result.confidence, format: .percent.precision(.fractionLength(0))) match",
                      systemImage: result.confidence > 0.1 ? "checkmark.seal" : "questionmark.circle")
                if let elapsed {
                    Label(elapsed.formatted(.units(allowed: [.seconds, .milliseconds], width: .narrow)),
                          systemImage: "stopwatch")
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            if let expected {
                Text("Generated with \(expected, format: .number.precision(.fractionLength(4))) s")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private var summary: String {
        if result.confidence < 0.1 { return "The recordings don't seem to contain the same sound." }
        let seconds = abs(result.seconds).formatted(.number.precision(.fractionLength(3)))
        return result.seconds >= 0
            ? "The other recording starts \(seconds) s after the reference."
            : "The other recording starts \(seconds) s before the reference."
    }
}

/// Both recordings on one timeline: the other one moved by `shift` seconds.
private struct TimelineView: View {
    let reference: Track
    let other: Track
    let shift: Double

    var body: some View {
        Canvas { context, size in
            let start = min(0, shift)
            let end = max(reference.duration, shift + other.duration)
            let pointsPerSecond = size.width / max(end - start, 0.001)
            let laneHeight = (size.height - 8) / 2

            func draw(_ track: Track, at seconds: Double, lane: Int, color: Color) {
                let x = (seconds - start) * pointsPerSecond
                let width = track.duration * pointsPerSecond
                let midY = CGFloat(lane) * (laneHeight + 8) + laneHeight / 2
                var path = Path()
                for (i, peak) in track.envelope.enumerated() {
                    let px = x + width * Double(i) / Double(track.envelope.count)
                    let h = max(1, CGFloat(peak) * laneHeight)
                    path.addRect(CGRect(x: px, y: midY - h / 2, width: max(1, width / Double(track.envelope.count) - 0.5), height: h))
                }
                context.fill(path, with: .color(color))
            }

            draw(reference, at: 0, lane: 0, color: .accentColor)
            draw(other, at: shift, lane: 1, color: .orange)
        }
        .animation(.snappy, value: shift)
        .accessibilityLabel("Timeline of both recordings")
    }
}
