# Architecture

## Overview

`analyze_transients.sh` is the orchestration layer. It validates dependencies, discovers input `.ogg` files, and invokes an embedded Python analysis pipeline per file.

## Components

- `scripts/analyze_transients.sh`: shell entrypoint and batch coordinator
- embedded Python analyzer: decode, FFT analysis, CSV/report generation
- `scripts/transients.md`: metric reference and interpretation
- `scripts/audio-analyze`: auxiliary wrapper kept with the original toolset
- `scripts/test.sh`: lightweight decode/test helper

## Processing Flow

1. Discover `.ogg` files recursively.
2. Decode each file to mono PCM via `ffmpeg`.
3. Run STFT-style FFT frame analysis.
4. Derive per-bin peak, rise, and change metrics.
5. Aggregate bins into fixed-width frequency bands.
6. Write per-file CSVs, summary reports, and optional PNGs.

## Outputs

- per-bin CSVs
- per-band summary CSVs
- text report
- optional plots when `matplotlib` is available

Generated analysis directories are output artifacts and are intentionally excluded from this repository.
