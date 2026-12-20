#!/usr/bin/env bash
# Midnight FM (org.lodejs.radio) — Manual iOS release helper (macOS).
# Pulls signing credentials from Infisical into ephemeral memory / 0600 temp files,
# runs live endpoint checks, and invokes Fastlane.
#
# Usage:
#   INFISICAL_DOMAIN="https://your-infisical.example.com" \
#   INFISICAL_PROJECT_ID="<project-id>" \
#   ./scripts/release/ios-release.sh <command>
#
# Commands:
#   check            Verify production HTTPS endpoints and local toolchain
#   bootstrap-certs  One-time Match write (readonly: false) for org.lodejs.radio
#   sync-certs       Sync App Store certificate & profile (readonly: true)
#   build            Build signed release IPA
#   validate         Run App Store Connect readiness check via `asc validate`
#   upload           Upload existing IPA to TestFlight
#   beta             Check + build + upload to TestFlight
#   release          Check + build + validate + publish to App Store (add SUBMIT_REVIEW=1 to submit)
#
# Optional env:
#   INFISICAL_DOMAIN  Infisical API origin (e.g. https://app.infisical.com/api or self-hosted URL)
#   INFISICAL_ENV     default: prod
#   INFISICAL_PATH    default: /ai-radio/ios
#   MATCH_USE_LOCAL_SSH=1 use local writable SSH key instead of IOS_MATCH_DEPLOY_KEY_B64
#   BUILD_NAME        override CFBundleShortVersionString (e.g. 1.0.0)
#   BUILD_NUMBER      override CFBundleVersion (e.g. 1)
#   ASC_APP_ID        App Store Connect numeric App ID (required for validate/release)
#   SUBMIT_REVIEW=1   pass --submit --confirm to `asc publish appstore`
#   SKIP_LIVE_CHECK=1 skip HTTPS health check (not recommended)
#   SKIP_TESTS=1      skip flutter analyze & flutter test
set -euo pipefail

CMD="${1:-}"
if [[ -z "$CMD" ]]; then
  echo "Usage: $0 {check|bootstrap-certs|sync-certs|build|validate|upload|beta|release}" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRODUCT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
APP_DIR="$PRODUCT_ROOT/app"
IOS_DIR="$APP_DIR/ios"

INFISICAL_DOMAIN="${INFISICAL_DOMAIN:-}"
INFISICAL_ENV="${INFISICAL_ENV:-prod}"
INFISICAL_PATH="${INFISICAL_PATH:-/ai-radio/ios}"
INFISICAL_PROJECT_ID="${INFISICAL_PROJECT_ID:-}"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ai-radio-ios-release.XXXXXX")"
chmod 700 "$TMP_DIR"
trap 'rm -rf "$TMP_DIR"' EXIT

check_live_endpoints() {
  if [[ "${SKIP_LIVE_CHECK:-0}" == "1" ]]; then
    echo "[warn] SKIP_LIVE_CHECK=1; skipping production endpoint checks"
    return 0
  fi
  echo "[check] verifying production HTTPS origins"
  curl -fsS --max-time 10 "https://radio.lodejs.org/bootstrap.json" >/dev/null
  curl -fsS --max-time 10 "https://radio-api.lodejs.org/v1/config" >/dev/null
  curl -fsS --max-time 10 "https://radio-cdn.lodejs.org/manifests/fallback.json" >/dev/null
  echo "[check] production origins OK"
}

check_toolchain() {
  for bin in flutter xcodebuild bundle infisical curl; do
    command -v "$bin" >/dev/null 2>&1 || { echo "error: missing required tool: $bin" >&2; exit 1; }
  done
  echo "[check] toolchain OK ($(xcodebuild -version | head -n1), $(infisical --version))"
}

run_tests() {
  if [[ "${SKIP_TESTS:-0}" == "1" ]]; then
    echo "[warn] SKIP_TESTS=1; skipping flutter analyze/test"
    return 0
  fi
  echo "[test] running flutter analyze & flutter test"
  (cd "$APP_DIR" && flutter analyze --no-pub && flutter test --no-pub)
}

load_infisical_secrets() {
  [[ -n "$INFISICAL_DOMAIN" ]] || {
    echo "error: INFISICAL_DOMAIN is required (e.g. https://app.infisical.com/api or your self-hosted URL)" >&2
    exit 1
  }
  [[ -n "$INFISICAL_PROJECT_ID" ]] || {
    echo "error: INFISICAL_PROJECT_ID is required" >&2
    exit 1
  }

  local auth_args=()
  if [[ -n "${INFISICAL_TOKEN:-}" ]]; then
    auth_args=(--token="$INFISICAL_TOKEN")
  elif [[ -n "${INFISICAL_CLIENT_ID:-}" && -n "${INFISICAL_CLIENT_SECRET:-}" ]]; then
    local token
    token="$(infisical login \
      --domain="$INFISICAL_DOMAIN" \
      --method=universal-auth \
      --client-id="$INFISICAL_CLIENT_ID" \
      --client-secret="$INFISICAL_CLIENT_SECRET" \
      --plain --silent)"
    auth_args=(--token="$token")
  fi

  local export_file="$TMP_DIR/secrets.env"
  touch "$export_file"
  chmod 600 "$export_file"

  echo "[infisical] exporting secrets from $INFISICAL_DOMAIN (env=$INFISICAL_ENV, path=$INFISICAL_PATH)"
  infisical export \
    --domain="$INFISICAL_DOMAIN" \
    --projectId="$INFISICAL_PROJECT_ID" \
    --env="$INFISICAL_ENV" \
    --path="$INFISICAL_PATH" \
    --format=dotenv \
    "${auth_args[@]}" > "$export_file"

  set -a
  # shellcheck disable=SC1090
  source "$export_file"
  set +a

  for req in TEAM_ID ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 MATCH_GIT_URL MATCH_PASSWORD; do
    if [[ -z "${!req:-}" ]]; then
      echo "error: secret '$req' missing in Infisical ($INFISICAL_ENV:$INFISICAL_PATH)" >&2
      exit 1
    fi
  done

  export ASC_KEY_PATH="$TMP_DIR/AuthKey_${ASC_KEY_ID}.p8"
  # Supports raw PEM (with literal newlines or escaped \n) or base64-encoded .p8.
  if printf '%s' "$ASC_KEY_P8" | grep -q "BEGIN PRIVATE KEY"; then
    printf '%b\n' "$ASC_KEY_P8" > "$ASC_KEY_PATH"
  else
    printf '%s' "$ASC_KEY_P8" | base64 --decode > "$ASC_KEY_PATH"
  fi
  chmod 600 "$ASC_KEY_PATH"
  unset ASC_KEY_P8

  # Configure SSH deploy key for private Match repo when present (read-only CI/sync).
  if [[ "${MATCH_USE_LOCAL_SSH:-0}" != "1" && -n "${IOS_MATCH_DEPLOY_KEY_B64:-}" ]]; then
    local match_key="$TMP_DIR/match_deploy_key"
    printf '%s' "$IOS_MATCH_DEPLOY_KEY_B64" | base64 --decode > "$match_key"
    chmod 600 "$match_key"
    export GIT_SSH_COMMAND="ssh -i $match_key -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
    unset IOS_MATCH_DEPLOY_KEY_B64
  fi
}

run_fastlane() {
  local lane="$1"
  (cd "$IOS_DIR" && bundle check >/dev/null 2>&1 || bundle install)
  (cd "$IOS_DIR" && bundle exec fastlane ios "$lane")
}

resolve_version_name() {
  local raw
  if [[ -n "${BUILD_NAME:-}" ]]; then
    raw="$BUILD_NAME"
  else
    raw="$(grep -E '^version:' "$APP_DIR/pubspec.yaml" | head -n1 | sed -E 's/^version:[[:space:]]*([^+[:space:]]+).*/\1/')"
  fi
  # Apple normalizes trailing '.0' patch versions (e.g. 1.0.0 -> 1.0) in App Store Connect.
  printf '%s\n' "$raw" | sed -E 's/^([0-9]+\.[0-9]+)\.0$/\1/'
}

setup_asc_cli() {
  command -v asc >/dev/null 2>&1 || {
    echo "error: 'asc' CLI not found. Install via: brew install asc" >&2
    exit 1
  }
  [[ -n "${ASC_APP_ID:-}" ]] || {
    echo "error: ASC_APP_ID is required (set in Infisical prod:/ios or environment)" >&2
    exit 1
  }
  export ASC_CONFIG_PATH="$TMP_DIR/asc-config.json"
  asc auth login \
    --bypass-keychain \
    --name ci \
    --key-id "$ASC_KEY_ID" \
    --issuer-id "$ASC_ISSUER_ID" \
    --private-key "$ASC_KEY_PATH" >/dev/null
}

run_asc_validate() {
  setup_asc_cli
  local version
  version="$(resolve_version_name)"
  echo "[asc] validating App Store readiness for app=$ASC_APP_ID version=$version"
  asc validate --app "$ASC_APP_ID" --version "$version"
}

run_asc_publish() {
  setup_asc_cli
  local version ipa_path
  version="$(resolve_version_name)"
  ipa_path="$(ls "$APP_DIR"/build/ios/ipa/*.ipa 2>/dev/null | head -n1 || true)"
  [[ -n "$ipa_path" && -f "$ipa_path" ]] || {
    echo "error: no IPA found under $APP_DIR/build/ios/ipa" >&2
    exit 1
  }
  local submit_flags=()
  if [[ "${SUBMIT_REVIEW:-0}" == "1" ]]; then
    submit_flags=(--submit --confirm)
    echo "[asc] uploading, attaching, and submitting for App Review (app=$ASC_APP_ID version=$version)"
  else
    echo "[asc] uploading and attaching build (dry submission; pass SUBMIT_REVIEW=1 to submit)"
  fi
  asc publish appstore \
    --app "$ASC_APP_ID" \
    --ipa "$ipa_path" \
    --version "$version" \
    --wait \
    "${submit_flags[@]}"
}

case "$CMD" in
  check)
    check_toolchain
    check_live_endpoints
    ;;
  bootstrap-certs)
    check_toolchain
    load_infisical_secrets
    run_fastlane bootstrap_certs
    ;;
  sync-certs)
    check_toolchain
    load_infisical_secrets
    run_fastlane sync_certs
    ;;
  build)
    check_toolchain
    check_live_endpoints
    run_tests
    load_infisical_secrets
    run_fastlane build
    ;;
  validate)
    check_toolchain
    load_infisical_secrets
    run_asc_validate
    ;;
  upload)
    check_toolchain
    load_infisical_secrets
    run_fastlane upload_testflight
    ;;
  beta)
    check_toolchain
    check_live_endpoints
    run_tests
    load_infisical_secrets
    run_fastlane beta
    ;;
  release)
    check_toolchain
    check_live_endpoints
    run_tests
    load_infisical_secrets
    run_fastlane build
    run_asc_validate
    run_asc_publish
    ;;
  *)
    echo "error: unknown command: $CMD" >&2
    echo "Usage: $0 {check|bootstrap-certs|sync-certs|build|validate|upload|beta|release}" >&2
    exit 2
    ;;
esac
