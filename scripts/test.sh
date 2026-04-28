python3 - <<'PY'
import os
import subprocess
import tempfile

input_path = os.path.expanduser("~/Programs/Godot/LIMITED/assets/audio/music/Trance/Kick.ogg")

fd, tmp_path = tempfile.mkstemp(suffix=".wav")
os.close(fd)

try:
    cmd = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
        "-i", input_path,
        "-ac", "1",
        "-ar", "48000",
        "-c:a", "pcm_s16le",
        tmp_path
    ]
    subprocess.run(cmd, check=True)
    print("Wrote:", tmp_path, "size:", os.path.getsize(tmp_path))
finally:
    try:
        os.unlink(tmp_path)
    except FileNotFoundError:
        pass
PY
