#!/usr/bin/env bash
# Prepare locally served AAC/M4A copies of the available Opus library for the
# lean overseas launch (iOS/Web/Android all play the same .m4a files).
#
# Usage:
#   ./scripts/launch/prepare-cdn-audio.sh
#
# Inputs (overridable):
#   AUDIO_DIR  default: media-worker/data/audio/tracks  (files <id> or <id>.opus)
#   CDN_DIR    default: media-worker/data/cdn/tracks    (output <id>.m4a)
#   JOBS       default: 4
#   BITRATE    default: 128k
#   FORCE=1    re-encode even if the target is newer than the source
#
# Idempotent: a target newer-or-equal to its source is skipped. Safe to rerun.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRODUCT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

AUDIO_DIR="${AUDIO_DIR:-$PRODUCT_ROOT/media-worker/data/audio/tracks}"
CDN_DIR="${CDN_DIR:-$PRODUCT_ROOT/media-worker/data/cdn/tracks}"
JOBS="${JOBS:-4}"
BITRATE="${BITRATE:-128k}"
FORCE="${FORCE:-0}"

command -v ffmpeg >/dev/null 2>&1 || { echo "error: ffmpeg is required" >&2; exit 1; }
[[ -d "$AUDIO_DIR" ]] || { echo "error: audio source directory not found: $AUDIO_DIR" >&2; exit 1; }
mkdir -p "$CDN_DIR"

export CDN_DIR BITRATE FORCE

transcode_one() {
  local src="$1"
  local base target tmp
  base="$(basename "$src")"
  case "$base" in
    *.opus) base="${base%.opus}" ;;
  esac
  # Only UUID-named audio sources are expected in the store.
  if ! [[ "$base" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
    return 0
  fi
  target="$CDN_DIR/$base.m4a"
  if [[ "$FORCE" != "1" && -f "$target" && ! "$src" -nt "$target" ]]; then
    return 0
  fi
  tmp="$CDN_DIR/.$base.tmp.$$.m4a"
  rm -f "$tmp"
  if ffmpeg -hide_banner -loglevel error -y -i "$src" -vn -map_metadata -1 \
      -c:a aac -b:a "$BITRATE" -movflags +faststart "$tmp"; then
    mv -f "$tmp" "$target"
    echo "encoded $(basename "$target")"
  else
    rm -f "$tmp"
    echo "failed: $src" >&2
    return 1
  fi
}
export -f transcode_one

find "$AUDIO_DIR" -maxdepth 1 -type f \( -name '*.opus' -o -name '*-*-*-*-*' \) -print0 \
  | xargs -0 -P "$JOBS" -I{} bash -c 'transcode_one "$1"' _ {}

count="$(find "$CDN_DIR" -maxdepth 1 -type f -name '*.m4a' | wc -l | tr -d ' ')"
echo "ready: $count m4a files in $CDN_DIR"
