# Changelog

This file is the authoritative release history. GitHub Releases reuse the corresponding version section.

## Unreleased

## 2.1.0 - 2026-12-21

- Added `wavedet` for ECG beat detection and `wavedel` for delineating supplied beat times, with optional wavelet reuse.

- Added `waveletbank` to reuse filters across ECGs sampled at the same frequency via `FilterBank`, and `waveletparams` to inspect defaults or override individual settings via `Params` in `wavedet` and `wavedel`.

### Upgrading from 0.3.1

- Use `pulsedet`, `pulsedel` and `pulsenv` in place of `pulsedetection`, `pulsedelineation` and `pulseenvelopes`.
- Replace `tidalvolume(resp, minSamples)` with `tidalvolume(resp, fs, minSamples/fs)`. Both crossing separation and `MaxGap` are in seconds.
- Pass `minSegmentSeparation` to `hjorthArtifacts` in seconds. It defaults to zero. Windows containing NaNs are excluded. Hjorth activity now measures mean-square power.
- Remove `MinProminence` and `MinSeparation` from `localmax` calls. The graphical slider utility has been removed.
- Supply a finite spectrum to `peakedness`. Automatic bands are no longer restricted to 0.15–0.8 Hz.

## 2.0.0-beta - 2026-11-20

- Breaking: `tidalvolume` now requires the sampling frequency. Replace `tidalvolume(resp, minSamples)` with `tidalvolume(resp, fs, minSamples/fs)`. Crossing separation and optional `MaxGap` are in seconds; complete cycles and their envelopes interpolate independently.

- Breaking: renamed `pulseenvelopes` to `pulsenv`. Envelopes use delineated or supplied basal and apex times and split interpolation at `MaxGap`.

- Breaking: renamed `pulsedetection` and `pulsedelineation` to `pulsedet` and `pulsedel`.

- `pulsedel` preserves detection order and missing entries, stops at PPG gaps and accepts an aligned derivative for its fourth output (onset).

## 1.1.0-beta - 2026-11-18

- Updated pulsedetection to keep adaptive state across the full signal and search in bounded blocks. Added optional inactivity resets and a gain-change example.

- Kept PPG fiducial times in seconds and aligned their notation across detection, delineation, and envelope examples. Added shared pulse detection tests.

## 1.0.0-beta - 2026-11-13

- Prepared the first 1.x beta with exact Biosiglib conformance and prerelease publication.

- Breaking: peakedness no longer restricts automatic bands to 0.15–0.8 Hz and rejects NaN spectra; corrected empty-reference handling and independent AKL calculation. Added shared peakedness/ispeaky cases.

- Corrected nanpwelch row-vector validation and missing-channel PSD alignment; added shared analytical cases and explicit parameter validation.

- Breaking: hjorthArtifacts now measures minSegmentSeparation in seconds, defaults to zero, merges overlapping/contiguous detections and always excludes NaN windows.

- Changed hjorth activity from sample variance to mean-square power, preserving the mobility and complexity formulas and defining short and degenerate cases.

- Breaking: localmax now selects the highest local peak without MinProminence or MinSeparation options. Preserved dimension selection and corrected missing peak values for integer input.

- Fixed slicesignal padding for nonempty signals no longer than the overlap, and added shared conformance cases.

- Corrected findsequences empty multiple outputs and integer run detection; added shared conformance coverage while preserving category order and one-based indices.

- Corrected interpgap neighboring interpolation support, preserved vector orientation, and aligned input validation with its shared specification and cases.

- Updated shared specification and case IDs to nanfilter, nanfiltfilt, lpdfilter, and snaptopeak; MATLAB public function names are unchanged.

- Aligned expandnans with the agreed gap-expansion behavior, validated real finite-or-NaN inputs and empty signals, and preserved row orientation on identity paths.

- Aligned trimnans with tools.trimnans: accept empty vectors and reject complex or infinite input; consume shared analytical cases.
- Removed the graphical slider utility, its tests, and calls from ECG examples.

## 0.3.1 - 2026-08-26

- Added CFF 1.2.0 metadata for citing the exact Biosigmat release and its confirmed software authors.
- Documented version-specific software citation alongside the original publications cataloged by Biosiglib.
- Added release validation for CFF structure, version, date, tag, and inclusion in the reviewed source archive.

## 0.3.0 - 2026-08-12

- Simplified the public documentation to Home, Installation, and API; moved contributor guidance to `CONTRIBUTING.md` and linked examples and source code directly from function pages.
- Replaced hardcoded package versions in installation documentation with the latest GitHub release.
- Removed generated module overviews, development statuses, timestamps, counts, and placeholder examples from the API documentation.
- Replaced `conformance.json` with a one-line `biosiglib.lock` against one exact Biosiglib commit; removed per-specification statuses, entry points, and duplicated release and repository metadata.
- Discover every specification and shared case in the pinned Biosiglib commit, rejecting specifications without cases and uncollected cases without a support filter.
- Changed the Biosiglib pin workflow to validate a commit before release rather than propagating partial support after release.
- Conformed sampled `hrv.ipfm` to the Biosiglib contract while retaining the MATLAB-only unevaluated spline convenience. The implementation now uses the canonical uniform sampling grid, enforces the input-dependent spline order bound, distinguishes the sampling-frequency requirements for `ihr` and `m`, and rejects insufficient or non-physiological numerical results.
- Consumed all six shared `hrv.ipfm` cases directly from Biosiglib, including the Biosigmat-backed nonuniform-event and TVIPFM fixture.
- Pinned conformance to the Biosiglib v2.0.0 release target at commit `9f2370451c6b77296c2714f719132edb7fa034c0`.

## 0.2.0 - 2026-08-04

[GitHub release](https://github.com/BSICoS/biosigmat/releases/tag/v0.2.0)

- Conformed `hrv.removefp` to the shared contract with strict event ordering, fixed adaptive-baseline settings, and simultaneous one-pass removal.
- Conformed `hrv.fillgaps` while retaining its iterative algorithm and interactive, attempt-by-attempt debug view. The function now rejects invalid event ordering, leaves false-positive removal explicit, exposes the empirical thresholds as arguments, uses the four normative PCHIP support intervals, and preserves unresolved original timestamps while marking their intervals NaN.
- Extended the shared-output verifier for literal vectors and added complete automatic shared-case coverage for `hrv.removefp`.
- Pinned conformance to Biosiglib v1.2.1 at commit `050a0527741415d4099ed6e2d8ba873fc76cf577`.

## 0.1.0 - 2026-08-03

[GitHub release](https://github.com/BSICoS/biosigmat/releases/tag/v0.1.0)

- Published the first reproducible pre-1.0 Biosigmat source release with a SHA-256 checksum.
- Added the package-qualified `biosigmat.version()` query backed by one authoritative version source without shadowing MATLAB's built-in `version`.
- Documented the tested MATLAB R2025a, Signal Processing Toolbox, and Curve Fitting Toolbox configuration.
- Integrated the shared Biosiglib `hrv.tdmetrics` conformance case and manifest.
- Aligned `hrv.tdmetrics` with the Biosiglib minimum-data contract, returning `NaN` only for metrics that are undefined for the available valid intervals.
- Discovered and executed every shared case for each conformant specification, with a suite-collection gate that detects unexecuted cases added by Biosiglib.
- Integrated the shared Biosiglib `ecg.pantompkins` conformance case using common fixture and output helpers.
- Implemented the complete five-output `ecg.sloperange` contract, adapting canonical zero-based positions only at the MATLAB conformance boundary.
- Reached conformance for all eight specifications in Biosiglib v1.0.0, pinned exactly to commit `ea2d5ded43e1348342f0db4fbd97d754b90a28c9`.
