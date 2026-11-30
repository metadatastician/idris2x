#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell
# bench-decompress.sh RELEASE_DIR — wall time to unpack each capsule variant (3 runs, best)
set -euo pipefail

if [[ $# != 1 || ! -d $1 ]]; then
  echo "usage: bench-decompress.sh RELEASE_DIR" >&2
  exit 2
fi
shopt -s nullglob
archives=("$1"/idris2-*.tar)
if (( ${#archives[@]} == 0 )); then
  echo "no capsule tar in $1; no benchmark performed" >&2
  exit 2
fi
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT

unpack() {
  case "$1" in
    *.gz) tar -xzf "$1" -C "$T/x" ;;
    *.zst) zstd -dc "$1" | tar -xf - -C "$T/x" ;;
    *.xz) tar -xJf "$1" -C "$T/x" ;;
  esac
}

for raw in "${archives[@]}"; do
  if [[ ! -f $raw.gz ]]; then
    echo "missing required capsule: $raw.gz" >&2
    exit 2
  fi
  for format in gz zst xz; do
    f=$raw.$format
    if [[ ! -f $f ]]; then
      echo "SKIP: $f absent; no unpack timing" >&2
      continue
    fi
    case "$format" in
      gz) tool=gzip ;;
      zst) tool=zstd ;;
      xz) tool=xz ;;
    esac
    command -v "$tool" >/dev/null || { echo "missing decompressor: $tool" >&2; exit 2; }
    if (( ${#archives[@]} > 1 )); then echo "archive: $f"; fi
    size=$(stat -c%s "$f")
    best=''
    for _ in 1 2 3; do
      rm -rf "$T/x"
      mkdir "$T/x"
      start=$(date +%s%N)
      if ! unpack "$f"; then
        echo "unpack failed: $f" >&2
        exit 1
      fi
      elapsed=$(( ($(date +%s%N) - start) / 1000000 ))
      if [[ -z $best ]] || (( elapsed < best )); then best=$elapsed; fi
    done
    printf '%-8s %10s bytes  unpack best-of-3: %6s ms\n' "$format" "$size" "$best"
  done
  start=$(date +%s%N)
  size=$(gzip -1 -c "$raw" | wc -c)
  printf 'gzip -1 (fast re-pack reference): %d bytes in %d ms\n' "$size" "$(( ($(date +%s%N) - start) / 1000000 ))"
done
