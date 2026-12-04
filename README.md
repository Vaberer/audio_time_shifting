<picture>
  <source media="(prefers-color-scheme: dark)" srcset="resources/banner-dark.png">
  <img alt="Audio Time Shifting: finds the time shift between two recordings of the same sound" src="resources/banner-light.png" width="100%">
</picture>

<p align="center">
  <a href="https://github.com/Vaberer/audio_time_shifting/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/Vaberer/audio_time_shifting/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="Platforms" src="https://img.shields.io/badge/iOS%2016%20%7C%20macOS%2013%20%7C%20tvOS%2016%20%7C%20visionOS-blue">
  <img alt="Swift Package Manager" src="https://img.shields.io/badge/SPM-compatible-brightgreen">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-lightgrey"></a>
</p>

<p align="center">
  <a href="#installation">Installation</a> ·
  <a href="#usage">Usage</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#command-line-tool">Command line</a> ·
  <a href="#example-app">Example app</a>
</p>

Finds the time shift between two recordings of the same sound: a phone and a camera at the same concert,
two microphones in one room, both ends of a recorded call. FFT cross-correlation with Accelerate,
sub-sample precision, an `async` API and no dependencies.

```swift
import AudioTimeShifting

let shift = try await TimeShiftDetector().timeShift(of: phone, relativeTo: camera)
shift.seconds      // +4.4200: the phone started recording 4.42 s after the camera
shift.confidence   // 0.94: how well the recordings match at that shift
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="resources/showcase-dark.png">
  <img alt="The code next to two recordings before and after they are lined up with the measured shift" src="resources/showcase-light.png" width="100%">
</picture>

## Features

- **Any two files**: m4a, mp3, wav, caf, aiff or video, with different sample rates and channel counts.
- **Fast**: FFT cross-correlation with Accelerate, two 10 minute recordings in about 2 seconds.
- **Precise**: the peak is interpolated between samples, typically better than 0.1 ms.
- **Signed**: tells which recording started first.
- **Confidence**: a 0–1 score to reject recordings that don't contain the same sound.
- **Swift 6** with strict concurrency, `async` and cancellable, decodes off the calling actor.

## Installation

### Swift Package Manager

In Xcode choose **File › Add Package Dependencies…** and enter:

```
https://github.com/Vaberer/audio_time_shifting
```

Or add it to `Package.swift`:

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

| Requirement | Version |
|---|---|
| Xcode | 16 or newer (Swift 6), tested with 27.2 |
| iOS / iPadOS | 16+ |
| macOS | 13+ |
| tvOS | 16+ |
| visionOS | 1+ |

## Usage

### Two files

```swift
let detector = TimeShiftDetector()
let shift = try await detector.timeShift(of: otherURL, relativeTo: referenceURL)

if shift.confidence < 0.1 {
    // the recordings probably don't contain the same sound
}
```

`shift.seconds` is where the other recording starts on the reference's timeline:

| `shift.seconds` | Meaning |
|---|---|
| positive | The other recording started later. Its first sample matches the reference at `shift.seconds`. |
| negative | The other recording started earlier. The reference's first sample matches it at `-shift.seconds`. |

To line them up, delay the other recording by `shift.seconds`, for example by inserting it at that time
in an `AVMutableComposition`, or trim `shift.seconds` from the start of the reference.

Both files are decoded in parallel, off the calling actor, so you can call it from a SwiftUI view.
The work stops when the task is cancelled.

### Options

```swift
var detector = TimeShiftDetector()
detector.maximumShift = 10           // only look for shifts up to ±10 s
detector.analysisSampleRate = 16_000  // compare at 16 kHz instead of 8 kHz
```

| Option | Default | When to change it |
|---|---|---|
| `maximumShift` | `nil`, every shift | You know roughly how far apart the recordings are. Avoids false matches in repetitive sound, such as a chorus. |
| `analysisSampleRate` | 8,000 Hz | Both recordings are resampled to it. 8 kHz keeps what matters for speech and music and is fast. |

<details>
<summary><b>Samples in memory</b>: from an <code>AVAudioEngine</code> tap or your own decoder</summary>

```swift
let shift = try detector.timeShift(of: otherSamples, relativeTo: referenceSamples, sampleRate: 48_000)
shift.samples(atSampleRate: 48_000)   // the shift in whole samples
```

The samples are mono `Float`s at one sample rate. This one is synchronous: call it off the main actor for long signals.
</details>

<details>
<summary><b>Errors</b></summary>

| Error | When |
|---|---|
| `TimeShiftError.emptyAudio` | A recording has no samples. |
| `TimeShiftError.silentAudio` | A recording is silent, so there is nothing to match. |
| `TimeShiftError.invalidSampleRate` | The sample rate is not a positive number. |
| `TimeShiftError.invalidMaximumShift` | `maximumShift` is negative. |
| `TimeShiftError.cannotConvert` | AVFoundation can't convert a file to mono at the analysis rate. |
| AVFoundation's error | A file can't be read. |
| `CancellationError` | The task was cancelled. |
</details>

## How it works

1. **Decode**: each file is read in chunks and converted to mono `Float` samples at the analysis rate with
   `AVAudioConverter`. The mean is subtracted, so a DC offset in one recording doesn't bias the match.
2. **Cross-correlate**: for every shift `k`, `c[k] = Σ reference[n + k] · other[n]` measures how similar the
   recordings are when the other one starts at sample `k`. Directly that is `N · M` multiplications,
   10¹³ for two 10 minute recordings. In the frequency domain it is three transforms:
   `c = IFFT(FFT(reference) · conj(FFT(other)))`, zero-padded to at least `N + M − 1` samples so no shift wraps around.
   The transforms are vDSP's real DFT, whose lengths of 1, 3, 5 or 15 × 2ᵏ need less padding than powers of two.
3. **Find the peak**: the shift with the largest absolute correlation wins (inverted polarity matches too),
   within `maximumShift`. A parabola through the peak and its two neighbours gives the position between samples.
4. **Confidence**: the peak divided by the energy of the overlapping parts of both recordings,
   the cosine similarity of the overlap: 1 for identical recordings up to volume, about 0 for unrelated sound.

> [!NOTE]
> Two 10 minute recordings take about 2 seconds and 400 MB at 8 kHz on an M5 Mac (release build).
> Both grow linearly with the length. For hours of audio, use a lower `analysisSampleRate` or compare excerpts.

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
Open `Example/AudioTimeShiftExample.xcodeproj` and run it.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="resources/example-app-dark.png">
    <img width="320" alt="The example app with two recordings lined up on a timeline" src="resources/example-app-light.png">
  </picture>
</p>

## Upgrading from 1.x

> [!TIP]
> 1.x was an Objective-C sample for iOS 8 with two bundled recordings, not a library. 2.0 is a rewrite.

<details>
<summary><b>What changed</b></summary>

| 1.x | 2.0 |
|---|---|
| `[ShiftModel getTimeShiftFirstAudioURL:secondAudio:]` | `try await TimeShiftDetector().timeShift(of:relativeTo:)` |
| Always positive, the longer file is the reference | Signed, you choose the reference |
| `DBL_MIN` on error, details only in the log | Thrown errors |
| Equal sample rates required | Any sample rates, channel counts and formats |
| Direct correlation of every 50th sample | FFT correlation of every sample at 8 kHz, interpolated |
| Copy the files into your app | Swift Package Manager |

On the two 1.x sample recordings, 1.x measured 180.0219 s and 2.0 measures 179.9621 s,
the same as an independent NumPy computation at the full 16 kHz.
</details>

## Contributing

Issues and pull requests are welcome. Run the tests with `swift test` (macOS) or
`xcodebuild test -scheme AudioTimeShifting-Package -destination 'platform=iOS Simulator,name=iPhone 17'`.
The tests generate their signals, so every expected shift is known exactly.
The README images are rendered with SwiftUI by [`tools/ReadmeImages`](tools/ReadmeImages), with the shift and the
correlation computed by the library: `swift run --package-path tools/ReadmeImages ReadmeImages resources`.
See [CHANGELOG.md](CHANGELOG.md) for the release history.

## License

[MIT](LICENSE), © 2015–2026 Patrik Vaberer.

## Author

Made by [Patrik Vaberer](https://www.linkedin.com/in/vaberer), with thanks to Tomas Milo for help with version 1.
Version 2.0 was modernized with [Claude Code](https://claude.com/claude-code).

If the library saves you time, a ⭐ helps others find it.
