# Troubleshooting

## `ffmpeg` or `ffprobe` not found

Install FFmpeg and ensure both binaries are on `PATH`.

## Python import errors

Install required Python packages such as `numpy`, and `matplotlib` if you want plots.

## Empty or partial reports

- verify the input directory actually contains `.ogg` files
- verify files decode correctly with `ffmpeg`
- check stderr logs in the output folder

## Huge repo size

Do not commit generated analysis output. Keep `analysis-*` directories ignored.
