# Audio Time Shifting

[![CI](https://github.com/Vaberer/audio_time_shifting/actions/workflows/ci.yml/badge.svg)](https://github.com/Vaberer/audio_time_shifting/actions/workflows/ci.yml)
![Swift 6](https://img.shields.io/badge/Swift-6-orange.svg)
![Platforms](https://img.shields.io/badge/platforms-iOS%2016%20%7C%20macOS%2013%20%7C%20tvOS%2016%20%7C%20visionOS-blue.svg)
![SPM](https://img.shields.io/badge/SPM-compatible-brightgreen.svg)

Finds the time shift between two recordings of the same sound: a phone and a camera at the same concert,
two microphones in one room, a podcast recorded on both ends of a call. Swift 6, async, built on AVFoundation
and Accelerate, with no other dependencies.

```swift
let shift = try await TimeShiftDetector().timeShift(of: phoneRecording, relativeTo: cameraRecording)
shift.seconds      // 2.3471: the phone started recording 2.35 s after the camera
shift.confidence   // 0.83: how well the recordings match at that shift
```

## What's new in 2.0

Version 1 (2015) was an Objective-C sample for iOS 8. Version 2.0 is a rewrite:

- **Swift package** with an `async` API, Swift 6 strict concurrency, iOS 16+, macOS 13+, tvOS 16+ and visionOS.
- **FFT cross-correlation** with Accelerate (vDSP): O(N log N) on every sample at the analysis rate. Version 1 correlated
  directly in O(N·M) and kept only every 50th sample to be fast enough, which cost precision (60 ms off on its own
  sample recordings, now exact) and could miss the match in high-pitched sound.
- **Sub-sample precision**: the correlation peak is interpolated, typically better than 0.1 ms.
- **Any two files**: different sample rates, channel counts and formats (m4a, mp3, wav, caf, aiff, video files) are
  mixed down to mono and resampled with `AVAudioConverter`. Version 1 required equal sample rates.
- **Signed result**: tells which recording started first. Version 1 always compared the longer file against the
  shorter one and lost the sign.
- **Confidence** of the match, to reject recordings that don't contain the same sound.
- **Bug fixes**: the leading silence of the second file was measured on the first file
  ([#1](https://github.com/Vaberer/audio_time_shifting/issues/1)), the peak was compared by magnitude but stored with
  its sign, and errors were only logged.
- **Tests** with Swift Testing on generated signals with known shifts, **GitHub Actions** on macOS and the iOS simulator.
- **SwiftUI example app** and a **command line tool**.

## Requirements

- Xcode 16 or newer (Swift 6). Tested with Xcode 27.2.
- iOS 16, macOS 13, tvOS 16 or visionOS 1.

## Installation

In Xcode: **File › Add Package Dependencies…** and enter `https://github.com/Vaberer/audio_time_shifting`.

Or in `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/Vaberer/audio_time_shifting.git", from: "2.0.0"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "AudioTimeShifting", package: "audio_time_shifting"),
    ]),
]
```

```swift
import AudioTimeShifting
```

## Usage

### Files

```swift
let detector = TimeShiftDetector()
let shift = try await detector.timeShift(of: otherURL, relativeTo: referenceURL)

if shift.confidence < 0.1 {
    // the recordings probably don't contain the same sound
}
```

`shift.seconds` is where the other recording starts on the reference's timeline:

- **positive**: the other recording started later. Its first sample matches the reference at `shift.seconds`.
- **negative**: the other recording started earlier. The reference's first sample matches it at `-shift.seconds`.

To line them up, delay the other recording by `shift.seconds`, for example by inserting it at that time
in an `AVMutableComposition`, or trim `shift.seconds` from the start of the reference.

The two files are decoded in parallel, off the calling actor, so you can call it from a SwiftUI view.
The work stops when the task is cancelled.

### Options

```swift
var detector = TimeShiftDetector()
detector.maximumShift = 10           // only look for shifts up to ±10 s
detector.analysisSampleRate = 16_000  // compare at 16 kHz instead of 8 kHz
```

- **`maximumShift`**: when you know roughly how far apart the recordings are. It avoids false matches in repetitive
  sound, such as a song with a repeating chorus.
- **`analysisSampleRate`**: both recordings are resampled to it before they are compared. The default 8 kHz keeps the
  range that matters for matching speech and music, and is fast. The result is interpolated between samples either way.

### Samples in memory

When you already have mono samples, for example from an `AVAudioEngine` tap:

```swift
let shift = try detector.timeShift(of: otherSamples, relativeTo: referenceSamples, sampleRate: 48_000)
shift.samples(atSampleRate: 48_000)   // the shift in whole samples
```

This one is synchronous: call it off the main actor for long signals.

### Errors

`TimeShiftError.emptyAudio` and `.silentAudio` when there is nothing to compare, `.invalidSampleRate` and
`.invalidMaximumShift` for wrong options, `.cannotConvert` when AVFoundation can't convert a file, and the
AVFoundation error when a file can't be read.

## How it works

1. **Decode**: each file is read in chunks and converted to mono `Float` samples at the analysis rate with
   `AVAudioConverter`. The mean is subtracted, so a DC offset in one recording doesn't bias the match.
2. **Cross-correlate**: for every possible shift `k`, the cross-correlation `c[k] = Σ reference[n + k] · other[n]`
   measures how similar the recordings are when the other one starts at sample `k`. Computed directly that is
   `N · M` multiplications (10¹³ for two 10 minute recordings at 8 kHz). Through the frequency domain it is three FFTs:
   `c = IFFT(FFT(reference) · conj(FFT(other)))`, with both signals zero-padded to a power of two of at least
   `N + M − 1` samples, so no shift wraps around. The transforms are vDSP's real DFT (`vDSP_DFT_zrop`), whose
   lengths of 1, 3, 5 or 15 × 2ᵏ need less padding than powers of two.
3. **Find the peak**: the shift with the largest absolute correlation wins (a recording with inverted polarity
   matches too), within `maximumShift` if set. A parabola through the peak and its two neighbours gives the position
   between samples.
4. **Confidence**: the peak divided by the energy of the overlapping parts of both recordings, the cosine similarity
   of the overlap: 1 for identical recordings up to volume, around 0 for unrelated sound.

Speed and memory: two 10 minute recordings take about 2 seconds and 400 MB at the default 8 kHz on an M5 Mac
(command line tool, release build), both growing linearly with the length. For hours of audio, use a lower
`analysisSampleRate` or compare excerpts.

## Command line tool

```bash
swift run -c release audio-time-shift reference.m4a other.m4a
# 179.9621 s  confidence 0.89  (computed in 0.74 s)

swift run -c release audio-time-shift reference.m4a other.m4a --max-shift 10 --rate 16000
```

## Example app

[`Example/`](Example) is a SwiftUI app: pick two recordings (audio or video) from Files, measure the shift and see
both on one timeline, lined up. It can also synthesize a demo pair (44.1 kHz stereo and 48 kHz mono with noise,
shifted by a random time) and shows the shift it was generated with next to the measured one.
Open `Example/AudioTimeShiftExample.xcodeproj` and run it. The project is generated with
[XcodeGen](https://github.com/yonaskolb/XcodeGen) from `Example/project.yml`.

<p align="center">
  <img width="320" src="resources/example-app.png" alt="The example app with two recordings lined up on a timeline"/>
</p>

## Tests

```bash
swift test
```

The tests generate their signals, so the expected shift is known exactly: noise and tone mixes shifted by whole and
fractional samples, with other volume and added noise, swapped recordings, polarity, DC offset, `maximumShift`,
the FFT result against the direct sum at every lag, files in WAV, CAF and AAC with different sample rates and
channel counts, errors and cancellation.

## License

[MIT](LICENSE), © 2015–2026 Patrik Vaberer.

## Author

Patrik Vaberer · [LinkedIn](https://www.linkedin.com/in/vaberer) · [GitHub](https://github.com/Vaberer)

Thanks to Tomas Milo for help with version 1. Version 2.0 was modernized with the help of
[Claude Code](https://claude.com/claude-code).
