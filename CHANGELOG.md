# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and versions follow [Semantic Versioning](https://semver.org).

## [2.0.0] - 2026-12-04

The first release since 2017: a rewrite of the Objective-C sample as a Swift package.

### Added
- Swift package `AudioTimeShifting`: `TimeShiftDetector` with an `async` API for two files and a synchronous one for samples in memory.
- `TimeShift` with a signed `seconds`, a `confidence` score and `samples(atSampleRate:)`.
- Options `maximumShift` and `analysisSampleRate`.
- Files with different sample rates, channel counts and formats, decoded and resampled with `AVAudioConverter`.
- Sub-sample precision by interpolating the correlation peak.
- `TimeShiftError` and cancellation.
- `audio-time-shift` command line tool.
- Tests with Swift Testing on generated signals with known shifts, GitHub Actions, SwiftUI example app.

### Changed
- FFT cross-correlation with vDSP's real DFT on every sample at the analysis rate, instead of a direct correlation of every 50th sample.
- Swift 6 with strict concurrency; iOS 16, macOS 13, tvOS 16 and visionOS.

### Fixed
- The leading silence of the second file was measured on the first file (#1).
- The correlation peak was compared by magnitude but stored with its sign.

### Removed
- The Objective-C `ShiftModel` and the iOS 8 sample app.
- The two sample recordings (a recorded song); they stay in the Git history.

## 1.0 - 2015-05-27

Objective-C sample for iOS 8: the time shift between two bundled recordings.

[2.0.0]: https://github.com/Vaberer/audio_time_shifting/releases/tag/2.0.0
