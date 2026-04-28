# Coding Style

## Shell

- Use `bash` with `set -euo pipefail` for non-trivial scripts.
- Prefer readable helper functions over dense one-liners.
- Quote paths and variables consistently.

## Python

- Keep dependencies minimal.
- Prefer explicit variable names over short abbreviations unless mathematically standard.
- Keep analysis math readable and grouped by stage.

## General

- Default to ASCII.
- Document external tool dependencies near entrypoints.
- Keep generated outputs out of version control.
