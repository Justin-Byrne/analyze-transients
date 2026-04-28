#!/usr/bin/env bash
set -euo pipefail

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 <input-dir> [output-dir] [sample-rate] [window-size] [hop-size] [band-width-hz]"
  echo "Example: $0 ~/audio ~/reports 48000 2048 128 100"
  exit 1
fi

INPUT_DIR="${1/#\~/$HOME}"
OUTDIR="${2:-ogg_reports}"
OUTDIR="${OUTDIR/#\~/$HOME}"
SR="${3:-48000}"
WIN="${4:-2048}"
HOP="${5:-128}"
BAND_WIDTH="${6:-100}"

if [[ ! -d "$INPUT_DIR" ]]; then
  echo "Error: input directory not found: $INPUT_DIR"
  exit 1
fi

if ! command -v ffmpeg >/dev/null 2>&1; then
  echo "Error: ffmpeg is required"
  exit 1
fi

if ! command -v ffprobe >/dev/null 2>&1; then
  echo "Error: ffprobe is required"
  exit 1
fi

if ! command -v python3 >/dev/null 2>&1; then
  echo "Error: python3 is required"
  exit 1
fi

mkdir -p "$OUTDIR"

MASTER_SUMMARY="$OUTDIR/master_summary.csv"
FAILURES="$OUTDIR/failures.csv"

cat > "$MASTER_SUMMARY" <<'CSV'
file_path,file_name,duration_s,sample_rate_hz,frames,top_peak_freq_hz,top_peak_magnitude,top_peak_time_s,top_rise_freq_hz,top_rise_value,top_rise_time_s,top_change_freq_hz,top_change_value,top_band_lo_hz,top_band_hi_hz,top_band_total_change,top_band_rise,top_band_peak
CSV

cat > "$FAILURES" <<'CSV'
file_path,error
CSV

sanitize_path() {
  local s="$1"
  s="${s#./}"
  s="${s#/}"
  s="${s//\//__}"
  s="${s// /_}"
  s="${s//[^A-Za-z0-9._-]/_}"
  printf '%s\n' "$s"
}

find "$INPUT_DIR" -type f \( -iname '*.ogg' \) -print0 |
while IFS= read -r -d '' file; do
  rel="$file"
  safe_name="$(sanitize_path "$rel")"
  file_out="$OUTDIR/$safe_name"
  mkdir -p "$file_out"

  ERR_LOG="$file_out/error.log"
  OUT_LOG="$file_out/stdout.log"

  echo "Analyzing: $file"

  if python3 - "$file" "$file_out" "$SR" "$WIN" "$HOP" "$BAND_WIDTH" "$MASTER_SUMMARY" >"$OUT_LOG" 2>"$ERR_LOG" <<'PY'
import csv
import math
import os
import subprocess
import sys
import wave
import tempfile
import numpy as np

input_path = os.path.expanduser(sys.argv[1])
outdir = os.path.expanduser(sys.argv[2])
sr_target = int(sys.argv[3])
win_size = int(sys.argv[4])
hop = int(sys.argv[5])
band_width = int(sys.argv[6])
master_summary = os.path.expanduser(sys.argv[7])

os.makedirs(outdir, exist_ok=True)

try:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    HAVE_MPL = True
except Exception:
    HAVE_MPL = False


def ffprobe_duration(path):
    cmd = [
        "ffprobe", "-v", "error",
        "-show_entries", "format=duration",
        "-of", "default=noprint_wrappers=1:nokey=1",
        path,
    ]
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, check=False)
    except FileNotFoundError:
        return None

    if p.returncode != 0:
        return None

    try:
        return float(p.stdout.strip())
    except Exception:
        return None


def decode_to_wav(src_path, wav_path, sr):
    cmd = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-i", src_path,
        "-ac", "1",
        "-ar", str(sr),
        "-c:a", "pcm_s16le",
        wav_path,
    ]
    subprocess.run(cmd, check=True)


def read_wav_mono(path):
    with wave.open(path, "rb") as wf:
        sr = wf.getframerate()
        n = wf.getnframes()
        ch = wf.getnchannels()
        sw = wf.getsampwidth()
        raw = wf.readframes(n)

    if sw == 2:
        x = np.frombuffer(raw, dtype=np.int16).astype(np.float32) / 32768.0
    elif sw == 4:
        x = np.frombuffer(raw, dtype=np.int32).astype(np.float32) / 2147483648.0
    else:
        raise RuntimeError(f"Unsupported sample width: {sw} bytes")

    if ch > 1:
        x = x.reshape(-1, ch).mean(axis=1)

    return sr, x


def write_csv(path, header, rows):
    with open(path, "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(header)
        w.writerows(rows)


def hz_label(lo, hi):
    return f"{int(round(lo))}-{int(round(hi))} Hz"


def analyze_audio(x, sr, win_size, hop, band_width):
    if len(x) < win_size:
        raise RuntimeError("Audio too short for chosen window size")

    window = np.hanning(win_size)
    frames = []

    for start in range(0, len(x) - win_size + 1, hop):
        frame = x[start:start + win_size] * window
        spec = np.abs(np.fft.rfft(frame))
        frames.append(spec)

    S = np.array(frames)
    if S.shape[0] < 2:
        raise RuntimeError("Not enough frames for change analysis")

    freqs = np.fft.rfftfreq(win_size, d=1.0 / sr)
    times = np.arange(S.shape[0]) * hop / sr

    dS = np.diff(S, axis=0)
    pos_dS = np.maximum(dS, 0.0)

    peak_mag_per_bin = S.max(axis=0)
    peak_time_idx_per_bin = np.argmax(S, axis=0)
    peak_time_per_bin = times[peak_time_idx_per_bin]

    max_rise_per_bin = pos_dS.max(axis=0)
    rise_time_idx_per_bin = np.argmax(pos_dS, axis=0)
    rise_time_per_bin = times[rise_time_idx_per_bin + 1]

    total_change_per_bin = np.abs(dS).sum(axis=0)
    total_positive_flux_per_frame = pos_dS.sum(axis=1)

    start_bin = 1 if len(freqs) > 1 else 0

    bins_peak_rows = []
    bins_rise_rows = []
    bins_change_rows = []

    for i in range(start_bin, len(freqs)):
        bins_peak_rows.append([
            i,
            float(freqs[i]),
            float(peak_mag_per_bin[i]),
            float(peak_time_per_bin[i]),
        ])
        bins_rise_rows.append([
            i,
            float(freqs[i]),
            float(max_rise_per_bin[i]),
            float(rise_time_per_bin[i]),
        ])
        bins_change_rows.append([
            i,
            float(freqs[i]),
            float(total_change_per_bin[i]),
        ])

    max_freq = freqs[-1]
    num_bands = int(math.ceil(max_freq / band_width))
    band_rows = []

    for b in range(num_bands):
        lo = b * band_width
        hi = min((b + 1) * band_width, max_freq + 1e-9)
        idx = np.where((freqs >= lo) & (freqs < hi))[0]
        idx = idx[idx >= start_bin]
        if len(idx) == 0:
            continue

        band_peak = float(peak_mag_per_bin[idx].max())
        band_peak_bin = idx[np.argmax(peak_mag_per_bin[idx])]
        band_peak_freq = float(freqs[band_peak_bin])
        band_peak_time = float(peak_time_per_bin[band_peak_bin])

        band_rise = float(max_rise_per_bin[idx].max())
        band_rise_bin = idx[np.argmax(max_rise_per_bin[idx])]
        band_rise_freq = float(freqs[band_rise_bin])
        band_rise_time = float(rise_time_per_bin[band_rise_bin])

        band_change = float(total_change_per_bin[idx].sum())

        band_pos = pos_dS[:, idx]
        flat = np.argmax(band_pos)
        t_rel, f_rel = np.unravel_index(flat, band_pos.shape)
        f_idx = idx[f_rel]
        fastest_time = float(times[t_rel + 1])
        fastest_freq = float(freqs[f_idx])
        fastest_rise = float(pos_dS[t_rel, f_idx])

        band_rows.append([
            float(lo),
            float(hi),
            band_peak,
            band_peak_freq,
            band_peak_time,
            band_rise,
            band_rise_freq,
            band_rise_time,
            band_change,
            fastest_time,
            fastest_freq,
            fastest_rise,
        ])

    peak_bin_idx = start_bin + int(np.argmax(peak_mag_per_bin[start_bin:]))
    rise_bin_idx = start_bin + int(np.argmax(max_rise_per_bin[start_bin:]))
    change_bin_idx = start_bin + int(np.argmax(total_change_per_bin[start_bin:]))

    top_band = max(band_rows, key=lambda r: r[8])

    summary = {
        "sample_rate_hz": sr,
        "frames": int(S.shape[0]),
        "top_peak_freq_hz": float(freqs[peak_bin_idx]),
        "top_peak_magnitude": float(peak_mag_per_bin[peak_bin_idx]),
        "top_peak_time_s": float(peak_time_per_bin[peak_bin_idx]),
        "top_rise_freq_hz": float(freqs[rise_bin_idx]),
        "top_rise_value": float(max_rise_per_bin[rise_bin_idx]),
        "top_rise_time_s": float(rise_time_per_bin[rise_bin_idx]),
        "top_change_freq_hz": float(freqs[change_bin_idx]),
        "top_change_value": float(total_change_per_bin[change_bin_idx]),
        "top_band_lo_hz": float(top_band[0]),
        "top_band_hi_hz": float(top_band[1]),
        "top_band_total_change": float(top_band[8]),
        "top_band_rise": float(top_band[5]),
        "top_band_peak": float(top_band[2]),
        "top_peak_bin_idx": int(peak_bin_idx),
        "top_rise_bin_idx": int(rise_bin_idx),
        "top_change_bin_idx": int(change_bin_idx),
    }

    aux = {
        "S": S,
        "freqs": freqs,
        "times": times,
        "pos_dS": pos_dS,
        "flux_times": times[1:],
        "flux_values": total_positive_flux_per_frame,
    }

    return bins_peak_rows, bins_rise_rows, bins_change_rows, band_rows, summary, aux


def save_spectrogram_png(outdir, file_label, aux, summary):
    if not HAVE_MPL:
        return None

    S = aux["S"]
    freqs = aux["freqs"]
    times = aux["times"]
    eps = 1e-10
    spec_db = 20.0 * np.log10(S + eps)

    fig, ax = plt.subplots(figsize=(12, 6))
    if len(times) > 0:
        t0 = 0.0
        t1 = float(times[-1])
    else:
        t0, t1 = 0.0, 0.0
    f0 = float(freqs[0]) if len(freqs) else 0.0
    f1 = float(freqs[-1]) if len(freqs) else 0.0

    im = ax.imshow(
        spec_db.T,
        origin="lower",
        aspect="auto",
        extent=[t0, t1, f0, f1],
    )
    fig.colorbar(im, ax=ax, label="Magnitude (dB)")

    ax.scatter(
        [summary["top_peak_time_s"]],
        [summary["top_peak_freq_hz"]],
        marker="o",
        s=50,
        label="Top peak",
    )
    ax.scatter(
        [summary["top_rise_time_s"]],
        [summary["top_rise_freq_hz"]],
        marker="x",
        s=70,
        label="Top rise",
    )

    ax.set_title(f"Spectrogram: {file_label}")
    ax.set_xlabel("Time (s)")
    ax.set_ylabel("Frequency (Hz)")
    ax.legend()

    path = os.path.join(outdir, "spectrogram.png")
    fig.tight_layout()
    fig.savefig(path, dpi=150)
    plt.close(fig)
    return path


def save_top_bands_png(outdir, file_label, band_rows, value_index, title, filename, top_n=12):
    if not HAVE_MPL or not band_rows:
        return None

    rows = sorted(band_rows, key=lambda r: r[value_index], reverse=True)[:top_n]
    labels = [hz_label(r[0], r[1]) for r in rows][::-1]
    values = [r[value_index] for r in rows][::-1]

    fig, ax = plt.subplots(figsize=(10, max(4, 0.45 * len(labels) + 1.5)))
    ax.barh(labels, values)
    ax.set_title(f"{title}: {file_label}")
    ax.set_xlabel(title)
    ax.set_ylabel("Band")

    path = os.path.join(outdir, filename)
    fig.tight_layout()
    fig.savefig(path, dpi=150)
    plt.close(fig)
    return path


def save_flux_png(outdir, file_label, aux):
    if not HAVE_MPL:
        return None

    t = aux["flux_times"]
    y = aux["flux_values"]
    if len(t) == 0 or len(y) == 0:
        return None

    fig, ax = plt.subplots(figsize=(12, 4.5))
    ax.plot(t, y)
    ax.set_title(f"Positive spectral flux over time: {file_label}")
    ax.set_xlabel("Time (s)")
    ax.set_ylabel("Flux")

    path = os.path.join(outdir, "flux.png")
    fig.tight_layout()
    fig.savefig(path, dpi=150)
    plt.close(fig)
    return path


duration = ffprobe_duration(input_path)

fd, tmp_path = tempfile.mkstemp(suffix=".wav")
os.close(fd)
try:
    decode_to_wav(input_path, tmp_path, sr_target)
    sr, x = read_wav_mono(tmp_path)
    bins_peak_rows, bins_rise_rows, bins_change_rows, band_rows, summary, aux = analyze_audio(
        x, sr, win_size, hop, band_width
    )
finally:
    try:
        os.unlink(tmp_path)
    except FileNotFoundError:
        pass

write_csv(
    os.path.join(outdir, "bins_peak.csv"),
    ["bin_index", "frequency_hz", "peak_magnitude", "peak_time_s"],
    bins_peak_rows,
)

write_csv(
    os.path.join(outdir, "bins_rise.csv"),
    ["bin_index", "frequency_hz", "max_instantaneous_rise", "rise_time_s"],
    bins_rise_rows,
)

write_csv(
    os.path.join(outdir, "bins_change.csv"),
    ["bin_index", "frequency_hz", "total_change"],
    bins_change_rows,
)

write_csv(
    os.path.join(outdir, "bands_summary.csv"),
    [
        "band_lo_hz",
        "band_hi_hz",
        "band_peak_magnitude",
        "band_peak_freq_hz",
        "band_peak_time_s",
        "band_max_rise",
        "band_rise_freq_hz",
        "band_rise_time_s",
        "band_total_change",
        "band_fastest_event_time_s",
        "band_fastest_event_freq_hz",
        "band_fastest_event_rise",
    ],
    band_rows,
)

file_label = os.path.basename(input_path)
generated_visuals = []
for maybe_path in [
    save_spectrogram_png(outdir, file_label, aux, summary),
    save_top_bands_png(outdir, file_label, band_rows, 8, "Top bands by total change", "top_bands_change.png"),
    save_top_bands_png(outdir, file_label, band_rows, 5, "Top bands by max rise", "top_bands_rise.png"),
    save_top_bands_png(outdir, file_label, band_rows, 2, "Top bands by peak magnitude", "top_bands_peak.png"),
    save_flux_png(outdir, file_label, aux),
]:
    if maybe_path:
        generated_visuals.append(os.path.basename(maybe_path))

with open(os.path.join(outdir, "report.txt"), "w") as f:
    f.write(f"File: {input_path}\n")
    f.write(f"Duration (s): {'' if duration is None else duration:.6f}\n" if duration is not None else "Duration (s): unknown\n")
    f.write(f"Sample rate (Hz): {summary['sample_rate_hz']}\n")
    f.write(f"Frames: {summary['frames']}\n")
    f.write("\n")
    f.write("Summary\n")
    f.write("-------\n")
    f.write(f"Top peak: {summary['top_peak_freq_hz']:.3f} Hz at {summary['top_peak_time_s']:.6f} s, magnitude={summary['top_peak_magnitude']:.6f}\n")
    f.write(f"Top rise: {summary['top_rise_freq_hz']:.3f} Hz at {summary['top_rise_time_s']:.6f} s, rise={summary['top_rise_value']:.6f}\n")
    f.write(f"Top change: {summary['top_change_freq_hz']:.3f} Hz, total_change={summary['top_change_value']:.6f}\n")
    f.write(
        f"Top band by total change: {summary['top_band_lo_hz']:.0f}-{summary['top_band_hi_hz']:.0f} Hz, "
        f"total_change={summary['top_band_total_change']:.6f}, rise={summary['top_band_rise']:.6f}, peak={summary['top_band_peak']:.6f}\n"
    )
    f.write("\n")
    f.write("Metric Reference\n")
    f.write("----------------\n")
    f.write("Top peak / magnitude:\n")
    f.write("  Highest raw FFT magnitude reached by a single frequency bin at any analyzed frame.\n")
    f.write("  Use it to identify the strongest absolute spectral spike.\n")
    f.write("\n")
    f.write("Top rise / rise:\n")
    f.write("  Largest positive frame-to-frame increase in magnitude for a single frequency bin.\n")
    f.write("  Use it to identify the sharpest attack-like transient jump.\n")
    f.write("\n")
    f.write("Top change / total_change:\n")
    f.write("  Sum of absolute frame-to-frame magnitude changes for a single frequency bin across the full file.\n")
    f.write("  Use it to identify the most cumulatively active bin over time.\n")
    f.write("\n")
    f.write("Top band by total change / total_change:\n")
    f.write("  Sum of total_change across all bins inside the winning frequency band.\n")
    f.write("  Use it to identify the most dynamically active frequency range overall.\n")
    f.write("\n")
    f.write("Top band by total change / rise:\n")
    f.write("  Largest single-bin positive rise found inside the winning band.\n")
    f.write("  Use it to see the sharpest transient inside that frequency range.\n")
    f.write("\n")
    f.write("Top band by total change / peak:\n")
    f.write("  Largest single-bin peak magnitude found inside the winning band.\n")
    f.write("  Use it to see the strongest absolute spectral event inside that range.\n")
    f.write("\n")
    f.write("Full reference: ../transients.md\n")
    if HAVE_MPL:
        if generated_visuals:
            f.write("Visual outputs:\n")
            for name in generated_visuals:
                f.write(f"  - {name}\n")
        else:
            f.write("Visual outputs: matplotlib available, but no visual files were generated.\n")
    else:
        f.write("Visual outputs: skipped because matplotlib is not installed.\n")

with open(master_summary, "a", newline="") as f:
    w = csv.writer(f)
    w.writerow([
        input_path,
        os.path.basename(input_path),
        "" if duration is None else f"{duration:.6f}",
        summary["sample_rate_hz"],
        summary["frames"],
        f"{summary['top_peak_freq_hz']:.6f}",
        f"{summary['top_peak_magnitude']:.6f}",
        f"{summary['top_peak_time_s']:.6f}",
        f"{summary['top_rise_freq_hz']:.6f}",
        f"{summary['top_rise_value']:.6f}",
        f"{summary['top_rise_time_s']:.6f}",
        f"{summary['top_change_freq_hz']:.6f}",
        f"{summary['top_change_value']:.6f}",
        f"{summary['top_band_lo_hz']:.6f}",
        f"{summary['top_band_hi_hz']:.6f}",
        f"{summary['top_band_total_change']:.6f}",
        f"{summary['top_band_rise']:.6f}",
        f"{summary['top_band_peak']:.6f}",
    ])

print(f"OK: {input_path}")
print(f"  -> {outdir}")
if not HAVE_MPL:
    print("  -> visual outputs skipped (matplotlib not installed)")
PY
  then
    echo "OK: $file"
  else
    err="$(tr '\n' ' ' < "$ERR_LOG" | sed "s/\"/'/g" | cut -c1-500)"
    printf '"%s","%s"\n' "$file" "$err" >> "$FAILURES"
    echo "FAILED: $file"
    echo "  reason: $err"
  fi
done


COMPOSITE_LOG="$OUTDIR/composite_generation.log"

python3 - "$OUTDIR" >"$COMPOSITE_LOG" 2>&1 <<'PY'
import math
import os
import sys
from collections import defaultdict
from pathlib import Path

outdir = Path(os.path.expanduser(sys.argv[1]))

try:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    import matplotlib.image as mpimg
    HAVE_MPL = True
except Exception:
    HAVE_MPL = False

if not HAVE_MPL:
    print("Composite skipped: matplotlib not installed.")
    raise SystemExit(0)

TYPE_ORDER = [
    ("spectrogram.png", "Spectrograms"),
    ("top_bands_change.png", "Top Bands by Total Change"),
    ("top_bands_rise.png", "Top Bands by Max Rise"),
    ("top_bands_peak.png", "Top Bands by Peak Magnitude"),
    ("flux.png", "Positive Spectral Flux"),
]

all_pngs = sorted(
    p for p in outdir.rglob("*.png")
    if not p.name.startswith("composite_summary")
)

if not all_pngs:
    print("Composite skipped: no PNG files found.")
    raise SystemExit(0)

grouped = defaultdict(list)
other = []

for p in all_pngs:
    matched = False
    for filename, _label in TYPE_ORDER:
        if p.name == filename:
            grouped[filename].append(p)
            matched = True
            break
    if not matched:
        other.append(p)

section_defs = []
for filename, label in TYPE_ORDER:
    items = grouped.get(filename, [])
    if items:
        section_defs.append((label, items))

if other:
    section_defs.append(("Other PNG Outputs", other))

if not section_defs:
    print("Composite skipped: no recognized PNG files found.")
    raise SystemExit(0)

per_page = 12
cols = 3

def chunked(seq, n):
    for i in range(0, len(seq), n):
        yield seq[i:i+n]

pages = []
for label, items in section_defs:
    for chunk_idx, chunk in enumerate(chunked(items, per_page), start=1):
        part_label = label if len(items) <= per_page else f"{label} ({chunk_idx}/{math.ceil(len(items)/per_page)})"
        pages.append((part_label, chunk))

written = []
for page_idx, (page_label, page_items) in enumerate(pages, start=1):
    page_rows = math.ceil(len(page_items) / cols)
    fig, axes = plt.subplots(page_rows, cols, figsize=(cols * 5.2, page_rows * 4.0))
    if hasattr(axes, "ravel"):
        axes = axes.ravel()
    else:
        axes = [axes]

    for ax in axes:
        ax.axis("off")

    for ax, img_path in zip(axes, page_items):
        try:
            img = mpimg.imread(img_path)
            ax.imshow(img)
        except Exception as exc:
            ax.text(0.5, 0.5, f"Could not load image:\n{img_path.name}\n{exc}", ha="center", va="center")
        rel_parent = img_path.parent.relative_to(outdir)
        caption = f"{rel_parent}\n{img_path.name}" if str(rel_parent) != "." else img_path.name
        ax.set_title(caption, fontsize=9)
        ax.axis("off")

    fig.suptitle(
        f"{page_label} — {page_idx}/{len(pages)}",
        fontsize=16,
    )
    fig.tight_layout(rect=[0, 0, 1, 0.97])

    safe_label = (
        page_label.lower()
        .replace(" ", "_")
        .replace("/", "_")
        .replace("(", "")
        .replace(")", "")
        .replace("__", "_")
    )
    out_name = f"composite_summary_{safe_label}.png"
    out_path = outdir / out_name
    fig.savefig(out_path, dpi=150)
    plt.close(fig)
    written.append(out_path.name)
    print(f"Wrote {out_path}")

print("Composite generation complete.")
print("Generated files:")
for name in written:
    print(f"  {name}")
PY

echo
echo "Done."
echo "Master summary: $MASTER_SUMMARY"
echo "Failures:       $FAILURES"
