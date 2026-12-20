#!/usr/bin/env bash
# Midnight FM (org.lodejs.radio) — Reusable App Store Screenshot & Preview Video Workflow (macOS).
#
# Modes:
#   capture    Boot iOS Simulator, override status bar (9:41), run integration_test/screenshot_tour_test.dart,
#              capture native PNG screenshots on [SHOT] markers + record raw video, then transcode & verify.
#   transcode  Convert any raw screen recording (QuickTime iPhone capture, iOS screen recording, Simulator,
#              or cropped iPhone Mirroring) into App Store Connect compliant preview + review demo videos.
#   verify     Validate any video file against Apple App Store Connect App Preview specifications via ffprobe.
#
# Examples:
#   ./scripts/release/ios-appstore-media.sh capture
#   ./scripts/release/ios-appstore-media.sh capture --device "iPhone 16 Pro Max" --audio /path/to/track.m4a
#   ./scripts/release/ios-appstore-media.sh transcode ~/Desktop/raw-iphone.mov --start 2 --duration 26
#   ./scripts/release/ios-appstore-media.sh verify dist/appstore-media/latest/app_preview_iphone_6.9.mp4
#
# Environment overrides:
#   XCODE_DEVELOPER_DIR  default: /Applications/Xcode.app/Contents/Developer
#   FFMPEG_BIN           default: auto-detected (ffmpeg / /opt/homebrew/bin/ffmpeg / /usr/local/bin/ffmpeg)
#   FFPROBE_BIN          default: auto-detected (ffprobe / /opt/homebrew/bin/ffprobe / /usr/local/bin/ffprobe)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRODUCT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
APP_DIR="$PRODUCT_ROOT/app"
OUT_BASE="$PRODUCT_ROOT/dist/appstore-media"

XCODE_DEVELOPER_DIR="${XCODE_DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

resolve_bin() {
  local name="$1"
  if command -v "$name" >/dev/null 2>&1; then
    command -v "$name"
    return 0
  fi
  for candidate in "/opt/homebrew/bin/$name" "/usr/local/bin/$name"; do
    if [[ -x "$candidate" ]]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

FFMPEG_BIN="${FFMPEG_BIN:-$(resolve_bin ffmpeg || true)}"
FFPROBE_BIN="${FFPROBE_BIN:-$(resolve_bin ffprobe || true)}"

usage() {
  cat <<'EOF'
Usage:
  ios-appstore-media.sh capture [options]
  ios-appstore-media.sh transcode <input_video> [options]
  ios-appstore-media.sh verify <video_file>

Capture options:
  --device <name|udid>   Simulator name or UDID (default: newest available Pro Max iPhone)
  --out <dir>            Output directory (default: products/ai-radio/dist/appstore-media/<timestamp>)
  --start <sec>          Preview clip start offset in seconds (default: 0)
  --duration <sec>       Preview clip duration, 15..30 (default: 28)
  --speed <factor>       Speed multiplier for preview clip, e.g. 1.5 (default: 1.0)
  --audio <file>         Optional audio track (.m4a/.mp3/.wav) to mux into the preview video
  --no-audio             Omit audio track from preview video
  --local                Use debug local backend instead of production URLs

Transcode options:
  --out <dir>            Output directory
  --start <sec>          Preview clip start offset in seconds (default: 0)
  --duration <sec>       Preview clip duration, 15..30 (default: 28)
  --speed <factor>       Speed multiplier for preview clip (default: 1.0)
  --crop <w:h:x:y>       Optional ffmpeg crop before scaling (useful for iPhone Mirroring captures)
  --audio <file>         Optional replacement audio track
  --no-audio             Omit audio track from preview video
EOF
}

require_ffmpeg() {
  [[ -n "$FFMPEG_BIN" && -x "$FFMPEG_BIN" ]] || {
    echo "error: ffmpeg not found. Install via: brew install ffmpeg" >&2
    exit 1
  }
  [[ -n "$FFPROBE_BIN" && -x "$FFPROBE_BIN" ]] || {
    echo "error: ffprobe not found. Install via: brew install ffmpeg" >&2
    exit 1
  }
}

setup_xcode_env() {
  if [[ -d "$XCODE_DEVELOPER_DIR" ]]; then
    export DEVELOPER_DIR="$XCODE_DEVELOPER_DIR"
  fi
  if ! xcrun simctl help >/dev/null 2>&1; then
    echo "error: 'xcrun simctl' is unavailable." >&2
    echo "Hint: ensure full Xcode is installed at /Applications/Xcode.app or run:" >&2
    echo "  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer" >&2
    exit 1
  fi
}

pick_simulator_udid() {
  local requested="${1:-}"
  if [[ -n "$requested" ]]; then
    # If already a UUID, return directly.
    if [[ "$requested" =~ ^[0-9A-Fa-f-]{36}$ ]]; then
      echo "$requested"
      return 0
    fi
    local matched
    matched="$(xcrun simctl list devices available -j | python3 -c '
import json, sys
target = sys.argv[1].lower()
data = json.load(sys.stdin)
for runtime, devs in data.get("devices", {}).items():
    if "iOS" not in runtime:
        continue
    for d in devs:
        if d.get("isAvailable") and d.get("name", "").lower() == target:
            print(d["udid"])
            sys.exit(0)
' "$requested")"
    if [[ -n "$matched" ]]; then
      echo "$matched"
      return 0
    fi
    echo "error: simulator not found: $requested" >&2
    exit 1
  fi

  # Default: prefer already booted iPhone, else newest Pro Max (6.9"/6.7"), else newest iPhone.
  xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)
ios_devices = []
for runtime, devs in sorted(data.get("devices", {}).items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for d in devs:
        if d.get("isAvailable") and "iPhone" in d.get("name", ""):
            ios_devices.append((runtime, d))

for _, d in ios_devices:
    if d.get("state") == "Booted":
        print(d["udid"])
        sys.exit(0)

for _, d in ios_devices:
    if "Pro Max" in d.get("name", ""):
        print(d["udid"])
        sys.exit(0)

if ios_devices:
    print(ios_devices[0][1]["udid"])
    sys.exit(0)

sys.exit(1)
' || {
    echo "error: no available iOS iPhone simulator found in Xcode." >&2
    exit 1
  }
}

verify_video() {
  require_ffmpeg
  local video="$1"
  [[ -f "$video" ]] || { echo "error: file not found: $video" >&2; exit 1; }

  python3 - "$FFPROBE_BIN" "$video" <<'PY'
import json, os, subprocess, sys

ffprobe, path = sys.argv[1], sys.argv[2]
cmd = [
    ffprobe, "-v", "error",
    "-show_format", "-show_streams",
    "-of", "json", path
]
info = json.loads(subprocess.check_output(cmd, text=True))
fmt = info.get("format", {})
streams = info.get("streams", [])
vstreams = [s for s in streams if s.get("codec_type") == "video"]
astreams = [s for s in streams if s.get("codec_type") == "audio"]

if not vstreams:
    print("FAIL: no video stream found")
    sys.exit(1)

vs = vstreams[0]
w, h = int(vs.get("width", 0)), int(vs.get("height", 0))
codec = vs.get("codec_name", "")
pix_fmt = vs.get("pix_fmt", "")
duration = float(fmt.get("duration") or vs.get("duration") or 0.0)
size_mb = os.path.getsize(path) / (1024 * 1024)

fps_raw = vs.get("avg_frame_rate") or vs.get("r_frame_rate") or "0/1"
num, den = (fps_raw.split("/") + ["1"])[:2]
fps = float(num) / float(den) if float(den) else 0.0

accepted_dims = {
    (886, 1920), (1920, 886),     # iPhone 6.9"/6.5"/6.3"/6.1"
    (1080, 1920), (1920, 1080),   # iPhone 5.5" / Mac / Apple TV
    (750, 1334), (1334, 750),     # iPhone 4.7"
    (1200, 1600), (1600, 1200),   # iPad
}

checks = [
    ("Resolution", (w, h) in accepted_dims, f"{w}x{h} (expected 886x1920 for modern iPhone)"),
    ("Duration", 15.0 <= duration <= 30.0, f"{duration:.2f}s (required 15.0..30.0s)"),
    ("Frame rate", 0 < fps <= 30.05, f"{fps:.2f} fps (max 30 fps)"),
    ("Video codec", codec in ("h264", "prores"), f"{codec} (required h264 or prores)"),
    ("Pixel format", pix_fmt == "yuv420p" or codec == "prores", f"{pix_fmt}"),
    ("File size", size_mb <= 500.0, f"{size_mb:.2f} MB (max 500 MB)"),
]

if astreams:
    a = astreams[0]
    acodec = a.get("codec_name", "")
    sr = int(a.get("sample_rate") or 0)
    ch = int(a.get("channels") or 0)
    checks.append(("Audio", acodec == "aac" and sr in (44100, 48000) and ch == 2,
                   f"{acodec}, {sr} Hz, {ch}ch (expected aac, 44100/48000 Hz, 2ch)"))
else:
    checks.append(("Audio", True, "none (optional for App Store Preview)"))

failed = 0
print(f"=== App Store Preview Verification: {path} ===")
for name, ok, detail in checks:
    status = "PASS" if ok else "FAIL"
    if not ok:
        failed += 1
    print(f"  [{status}] {name:14s}: {detail}")

sys.exit(1 if failed else 0)
PY
}

transcode_videos() {
  require_ffmpeg
  local input="$1"
  local out_dir="$2"
  local start_sec="$3"
  local target_dur="$4"
  local speed="$5"
  local crop_expr="$6"
  local audio_file="$7"
  local no_audio="$8"

  [[ -f "$input" ]] || { echo "error: input video not found: $input" >&2; exit 1; }
  mkdir -p "$out_dir"

  local preview_out="$out_dir/app_preview_iphone_6.9.mp4"
  local review_out="$out_dir/review_demo.mp4"

  # Probe input duration & audio presence
  local raw_dur has_audio
  raw_dur="$("$FFPROBE_BIN" -v error -show_entries format=duration -of default=nw=1:nk=1 "$input" || echo "0")"
  has_audio="$("$FFPROBE_BIN" -v error -select_streams a -show_entries stream=index -of csv=p=0 "$input" | head -n1 || true)"

  # Build video filter chain for 886x1920 App Store iPhone Preview
  local vf_parts=()
  if [[ -n "$crop_expr" ]]; then
    vf_parts+=("crop=$crop_expr")
  fi
  if [[ "$speed" != "1.0" && "$speed" != "1" ]]; then
    vf_parts+=("setpts=PTS/$speed")
  fi
  # Scale to fill 886x1920 cleanly without distortion, then center-crop to exact 886x1920
  vf_parts+=("scale=886:1920:force_original_aspect_ratio=increase:flags=lanczos")
  vf_parts+=("crop=886:1920")
  vf_parts+=("fps=30")
  vf_parts+=("format=yuv420p")

  local vf_chain
  vf_chain="$(IFS=,; echo "${vf_parts[*]}")"

  # Compute safe duration: if raw clip is shorter than 15s, warn user.
  local eff_dur
  eff_dur="$(python3 -c '
import sys
raw = float(sys.argv[1] or 0)
start = float(sys.argv[2])
target = float(sys.argv[3])
speed = float(sys.argv[4])
avail = max(0.0, (raw - start) / speed)
dur = min(target, avail) if avail > 0 else target
# Clamp to Apple max 29.8s so rounding never exceeds 30.0s
dur = min(dur, 29.8)
print(f"{dur:.2f}")
' "$raw_dur" "$start_sec" "$target_dur" "$speed")"

  echo "[transcode] building App Store Preview (886x1920, 30fps, H.264, ${eff_dur}s) -> $preview_out"

  local ff_args=(-y -ss "$start_sec" -i "$input")
  if [[ "$no_audio" == "1" ]]; then
    ff_args+=(
      -t "$eff_dur"
      -vf "$vf_chain"
      -c:v libx264 -profile:v high -level:v 4.0 -pix_fmt yuv420p
      -b:v 11M -maxrate 12M -bufsize 24M
      -r 30 -fps_mode cfr
      -an
      -movflags +faststart
      "$preview_out"
    )
  elif [[ -n "$audio_file" ]]; then
    [[ -f "$audio_file" ]] || { echo "error: audio file not found: $audio_file" >&2; exit 1; }
    local fade_out_start
    fade_out_start="$(python3 -c "print(max(0.0, float('$eff_dur') - 1.2))")"
    ff_args+=(
      -i "$audio_file"
      -t "$eff_dur"
      -map 0:v:0 -map 1:a:0
      -vf "$vf_chain"
      -af "afade=t=in:st=0:d=0.6,afade=t=out:st=${fade_out_start}:d=1.2"
      -c:v libx264 -profile:v high -level:v 4.0 -pix_fmt yuv420p
      -b:v 11M -maxrate 12M -bufsize 24M
      -r 30 -fps_mode cfr
      -c:a aac -b:a 256k -ar 48000 -ac 2
      -shortest
      -movflags +faststart
      "$preview_out"
    )
  elif [[ -n "$has_audio" && "$speed" == "1.0" || -n "$has_audio" && "$speed" == "1" ]]; then
    ff_args+=(
      -t "$eff_dur"
      -vf "$vf_chain"
      -c:v libx264 -profile:v high -level:v 4.0 -pix_fmt yuv420p
      -b:v 11M -maxrate 12M -bufsize 24M
      -r 30 -fps_mode cfr
      -c:a aac -b:a 256k -ar 48000 -ac 2
      -movflags +faststart
      "$preview_out"
    )
  else
    # Add compliant silent stereo AAC 48kHz 256k track when source has no audio (e.g. Simulator)
    ff_args+=(
      -f lavfi -i "anullsrc=channel_layout=stereo:sample_rate=48000"
      -t "$eff_dur"
      -map 0:v:0 -map 1:a:0
      -vf "$vf_chain"
      -c:v libx264 -profile:v high -level:v 4.0 -pix_fmt yuv420p
      -b:v 11M -maxrate 12M -bufsize 24M
      -r 30 -fps_mode cfr
      -c:a aac -b:a 256k -ar 48000 -ac 2
      -shortest
      -movflags +faststart
      "$preview_out"
    )
  fi

  "$FFMPEG_BIN" -loglevel warning "${ff_args[@]}"

  # Also build full-length review demo video (compact, crisp 30fps H.264 for App Review Notes)
  echo "[transcode] building full App Review demo video -> $review_out"
  local review_vf="scale='min(886,iw)':-2:flags=lanczos,fps=30,format=yuv420p"
  if [[ -n "$crop_expr" ]]; then
    review_vf="crop=${crop_expr},${review_vf}"
  fi
  if [[ -n "$has_audio" ]]; then
    "$FFMPEG_BIN" -loglevel warning -y -i "$input" \
      -vf "$review_vf" \
      -c:v libx264 -profile:v high -level:v 4.0 -pix_fmt yuv420p -crf 20 \
      -c:a aac -b:a 192k -ar 48000 -ac 2 \
      -movflags +faststart \
      "$review_out"
  else
    "$FFMPEG_BIN" -loglevel warning -y -i "$input" \
      -vf "$review_vf" \
      -c:v libx264 -profile:v high -level:v 4.0 -pix_fmt yuv420p -crf 20 \
      -an -movflags +faststart \
      "$review_out"
  fi

  verify_video "$preview_out" || true
  echo "[done] Outputs saved in: $out_dir"
}

run_capture() {
  require_ffmpeg
  setup_xcode_env
  command -v flutter >/dev/null 2>&1 || {
    echo "error: flutter not found in PATH" >&2
    exit 1
  }

  local device="" out_dir="" start_sec="0" duration="28" speed="1.0" audio_file="" no_audio="0" use_local="0"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --device) device="$2"; shift 2 ;;
      --out) out_dir="$2"; shift 2 ;;
      --start) start_sec="$2"; shift 2 ;;
      --duration) duration="$2"; shift 2 ;;
      --speed) speed="$2"; shift 2 ;;
      --audio) audio_file="$2"; shift 2 ;;
      --no-audio) no_audio="1"; shift ;;
      --local) use_local="1"; shift ;;
      -h|--help) usage; exit 0 ;;
      *) echo "error: unknown option: $1" >&2; usage; exit 2 ;;
    esac
  done

  local ts
  ts="$(date +%Y%m%d-%H%M%S)"
  out_dir="${out_dir:-$OUT_BASE/$ts}"
  local shots_dir="$out_dir/screenshots"
  mkdir -p "$shots_dir"

  local udid
  udid="$(pick_simulator_udid "$device")"
  echo "[sim] using simulator UDID: $udid"

  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$udid" -b

  # Clean Apple-style 9:41 status bar
  xcrun simctl status_bar "$udid" override \
    --time "9:41" \
    --dataNetwork wifi \
    --wifiMode active \
    --wifiBars 3 \
    --cellularMode active \
    --cellularBars 4 \
    --batteryState charged \
    --batteryLevel 100

  local raw_video="$out_dir/raw_simulator.mov"
  local rec_pid=""
  cleanup() {
    if [[ -n "${rec_pid:-}" ]] && kill -0 "${rec_pid:-}" >/dev/null 2>&1; then
      kill -INT "${rec_pid:-}" >/dev/null 2>&1 || true
      wait "${rec_pid:-}" >/dev/null 2>&1 || true
    fi
    if [[ -n "${udid:-}" ]]; then
      xcrun simctl status_bar "$udid" clear >/dev/null 2>&1 || true
    fi
  }
  trap cleanup EXIT

  echo "[record] starting simulator capture -> $raw_video"
  xcrun simctl io "$udid" recordVideo --codec=h264 --force "$raw_video" >/dev/null 2>&1 &
  rec_pid=$!
  sleep 2

  local dart_defines=()
  if [[ "$use_local" == "0" ]]; then
    dart_defines+=(
      --dart-define=AI_RADIO_BOOTSTRAP_URL=https://radio.lodejs.org/bootstrap.json
      --dart-define=AI_RADIO_API_ORIGIN=https://radio-api.lodejs.org
      --dart-define=AI_RADIO_CDN_ORIGIN=https://radio-cdn.lodejs.org
      --dart-define=AI_RADIO_WEB_ORIGIN=https://radio.lodejs.org
    )
  fi

  echo "[tour] running integration_test/screenshot_tour_test.dart on $udid"
  local shot_idx=0
  (
    cd "$APP_DIR"
    flutter test integration_test/screenshot_tour_test.dart -d "$udid" "${dart_defines[@]}" 2>&1
  ) | while IFS= read -r line; do
    echo "$line"
    if [[ "$line" =~ \[SHOT\][[:space:]]+([a-zA-Z0-9_-]+) ]]; then
      local shot_name="${BASH_REMATCH[1]}"
      if [[ "$shot_name" != "done" ]]; then
        shot_idx=$((shot_idx + 1))
        local shot_file
        shot_file="$(printf '%s/%02d_%s.png' "$shots_dir" "$shot_idx" "$shot_name")"
        xcrun simctl io "$udid" screenshot "$shot_file" >/dev/null 2>&1 && \
          echo "[shot] captured $shot_file"
      fi
    fi
  done

  echo "[record] stopping simulator recording"
  if [[ -n "$rec_pid" ]] && kill -0 "$rec_pid" >/dev/null 2>&1; then
    kill -INT "$rec_pid" >/dev/null 2>&1 || true
    wait "$rec_pid" >/dev/null 2>&1 || true
    rec_pid=""
  fi
  xcrun simctl status_bar "$udid" clear >/dev/null 2>&1 || true

  transcode_videos "$raw_video" "$out_dir" "$start_sec" "$duration" "$speed" "" "$audio_file" "$no_audio"

  if [[ "$out_dir" == "$OUT_BASE"* ]]; then
    mkdir -p "$OUT_BASE"
    ln -sfn "$out_dir" "$OUT_BASE/latest"
    echo "[done] Latest symlink updated: $OUT_BASE/latest"
  fi
}

CMD="${1:-}"
shift || true

case "$CMD" in
  capture)
    run_capture "$@"
    ;;
  transcode)
    [[ $# -ge 1 ]] || { usage; exit 2; }
    INPUT_VIDEO="$1"; shift
    OUT_DIR="$OUT_BASE/$(date +%Y%m%d-%H%M%S)"
    START_SEC="0"; DURATION="28"; SPEED="1.0"; CROP_EXPR=""; AUDIO_FILE=""; NO_AUDIO="0"
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --out) OUT_DIR="$2"; shift 2 ;;
        --start) START_SEC="$2"; shift 2 ;;
        --duration) DURATION="$2"; shift 2 ;;
        --speed) SPEED="$2"; shift 2 ;;
        --crop) CROP_EXPR="$2"; shift 2 ;;
        --audio) AUDIO_FILE="$2"; shift 2 ;;
        --no-audio) NO_AUDIO="1"; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "error: unknown option: $1" >&2; usage; exit 2 ;;
      esac
    done
    transcode_videos "$INPUT_VIDEO" "$OUT_DIR" "$START_SEC" "$DURATION" "$SPEED" "$CROP_EXPR" "$AUDIO_FILE" "$NO_AUDIO"
    if [[ "$OUT_DIR" == "$OUT_BASE"* ]]; then
      mkdir -p "$OUT_BASE"
      ln -sfn "$OUT_DIR" "$OUT_BASE/latest"
      echo "[done] Latest symlink updated: $OUT_BASE/latest"
    fi
    ;;
  verify)
    [[ $# -ge 1 ]] || { usage; exit 2; }
    verify_video "$1"
    ;;
  -h|--help|"")
    usage
    exit 0
    ;;
  *)
    echo "error: unknown command: $CMD" >&2
    usage
    exit 2
    ;;
esac
