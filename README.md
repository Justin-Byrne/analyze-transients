# Analyze Transients

Batch audio-analysis tooling for extracting transient-focused spectral metrics from `.ogg` files.

## Status

Repository-ready extraction from a larger local project. Intended for offline analysis workflows and report generation.

## What It Does

- scans a directory tree for `.ogg` files
- decodes audio to mono PCM
- computes FFT-frame analysis and derived transient metrics
- writes CSV reports, text summaries, and optional visual outputs

Core metrics:

- `Top peak / magnitude`
- `Top rise / rise`
- `Top change / total_change`
- `Top band by total change / total_change`
- `Top band by total change / rise`
- `Top band by total change / peak`

## Layout

- `scripts/analyze_transients.sh`
- `scripts/audio-analyze`
- `scripts/test.sh`
- `scripts/transients.md`
- `docs/`

## Requirements

- `bash`
- `python3`
- `ffmpeg`
- `ffprobe`
- `numpy`
- optional `matplotlib`

## Usage

```bash
./scripts/analyze_transients.sh <input-dir> [output-dir] [sample-rate] [window-size] [hop-size] [band-width-hz]
```

Example:

```bash
./scripts/analyze_transients.sh ~/audio ~/reports 48000 2048 128 100
```

## Notes

- generated `analysis-*` output folders are intentionally not included in this repo
- the tool is designed for offline analysis, not real-time monitoring
- CI validates shell syntax and basic static analysis
