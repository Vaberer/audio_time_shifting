import AudioTimeShifting
import Foundation

let usage = """
    Usage: audio-time-shift <reference> <other> [--max-shift <seconds>] [--rate <hz>]

    Prints where <other> starts on the timeline of <reference>, in seconds,
    and how well the two recordings match (confidence 0–1).

      --max-shift <seconds>  look for shifts up to this many seconds in both directions
      --rate <hz>            analysis sample rate (default 8000)
    """

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("\(message)\n\n\(usage)\n".utf8))
    exit(64)
}

var paths: [String] = []
var detector = TimeShiftDetector()
var arguments = CommandLine.arguments.dropFirst()
while let argument = arguments.popFirst() {
    switch argument {
    case "--max-shift":
        guard let value = arguments.popFirst().flatMap(Double.init) else { fail("--max-shift needs a number") }
        detector.maximumShift = value
    case "--rate":
        guard let value = arguments.popFirst().flatMap(Double.init) else { fail("--rate needs a number") }
        detector.analysisSampleRate = value
    case "-h", "--help":
        print(usage)
        exit(0)
    default:
        paths.append(argument)
    }
}
guard paths.count == 2 else { fail("Expected two audio files.") }

let reference = URL(fileURLWithPath: paths[0])
let other = URL(fileURLWithPath: paths[1])
let clock = ContinuousClock()
do {
    let start = clock.now
    let shift = try await detector.timeShift(of: other, relativeTo: reference)
    let duration = clock.now - start
    let elapsed = Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    print(String(format: "%.4f s  confidence %.2f  (computed in %.2f s)", shift.seconds, shift.confidence, elapsed))
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(1)
}
