# Transient Metrics Reference

This document explains the key transient-analysis values produced by [`analyze_transients.sh`](./analyze_transients.sh).

## How to Read These Values

The script:

1. Decodes audio to mono PCM.
2. Splits it into FFT analysis frames.
3. Measures spectral magnitude per frequency bin over time.
4. Derives three main kinds of activity:
   - strongest absolute magnitude
   - fastest positive rise
   - greatest cumulative change
5. Groups bins into fixed-width frequency bands and computes the same ideas at band level.

These are analysis metrics, not perceptual loudness metrics. Their exact values depend on:

- sample rate
- FFT window size
- hop size
- band width
- Hann windowing

Use them comparatively under the same analysis settings.

## Top Peak

### `magnitude`

This is the highest raw FFT magnitude reached by the single strongest frequency bin at any analyzed moment.

What it represents:

- the strongest absolute spectral energy spike
- one winning bin, not a whole band
- a raw linear FFT magnitude, not dB and not normalized loudness

> Practical interpretation:

- high value means one frequency bin became very strong at least once
- useful for spotting the most ***dominant instantaneous spectral peak***

## Top Rise

### `rise`

This is the largest positive frame-to-frame increase in magnitude for the winning frequency bin.

What it represents:

- the sharpest upward jump between two adjacent analysis frames
- only increases count; decreases are ignored
- a measure of attack-like transient sharpness

> Practical interpretation:

- high value means one bin “turned on” very quickly
- useful for finding the most ***abrupt transient event***

## Top Change

### `total_change`

This is the sum of absolute frame-to-frame magnitude changes for the winning frequency bin across the whole file.

What it represents:

- total cumulative movement over time
- both rises and falls contribute
- ongoing activity, not just one peak moment

> Practical interpretation:

- high value means the bin was very active overall
- useful for finding bins that ***pulse, jitter, swell, or repeatedly change***

## Top Band by Total Change

This is the fixed-width frequency band whose bins produce the greatest total cumulative change overall.

### `total_change`

This is the sum of all per-bin `total_change` values inside the winning band.

What it represents:

- overall spectral motion inside that frequency range
- the main reason the band ranks first

> Practical interpretation:

- high value means that band is the most ***dynamically active region in the file***

### `rise`

This is the largest single-bin positive rise found anywhere inside the winning band.

What it represents:

- the strongest instantaneous upward jump inside that band
- not a sum across the band

> Practical interpretation:

- useful for seeing how sharp the ***strongest transient inside the band is***

### `peak`

This is the largest single-bin peak magnitude found anywhere inside the winning band.

What it represents:

- the strongest absolute spectral peak inside that frequency range
- not an average and not a band sum

> Practical interpretation:

- useful for seeing how strong the ***loudest local spectral event inside the band becomes***

## Short Reference

- `Top peak / magnitude`: strongest absolute bin magnitude
- `Top rise / rise`: fastest positive bin jump between adjacent frames
- `Top change / total_change`: greatest cumulative bin movement over the full file
- `Top band by total change / total_change`: total cumulative movement summed across the winning band
- `Top band by total change / rise`: strongest single-bin rise inside the winning band
- `Top band by total change / peak`: strongest single-bin peak magnitude inside the winning band
