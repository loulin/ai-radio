#!/usr/bin/env bash
# Upload launch artifacts to Cloudflare R2 (S3-compatible API) with the AWS CLI.
# NOT run automatically and never run against production in this workspace.
#
# Usage:
#   R2_ENDPOINT="https://<account_id>.r2.cloudflarestorage.com" \
#   R2_BUCKET="ai-radio-cdn" \
#   AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=... \
#   ./scripts/launch/upload-r2.sh
#
# Environment (credentials are read by the AWS CLI from standard env/profile;
# this script never prints or hardcodes them):
#   R2_ENDPOINT        required, S3 API endpoint URL
#   R2_BUCKET          required, bucket name (with or without s3:// prefix)
#   EXPORT_DIR         default: <product>/dist/launch-export
#   UPLOAD_DRYRUN=1    add --dryrun to every aws call
#   AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY / AWS_PROFILE / AWS_REGION
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PRODUCT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
EXPORT_DIR="${EXPORT_DIR:-$PRODUCT_ROOT/dist/launch-export}"

: "${R2_ENDPOINT:?R2_ENDPOINT is required (e.g. https://<account>.r2.cloudflarestorage.com)}"
: "${R2_BUCKET:?R2_BUCKET is required}"

BUCKET="${R2_BUCKET#s3://}"
BUCKET="${BUCKET%/}"

command -v aws >/dev/null 2>&1 || { echo "error: aws CLI is not installed" >&2; exit 1; }
[[ -d "$EXPORT_DIR" ]] || {
  echo "error: export directory not found: $EXPORT_DIR" >&2
  echo "run: pnpm -C service run launch:export -- --out-dir \"$EXPORT_DIR\" --copy-audio" >&2
  exit 1
}

DRY=()
if [[ "${UPLOAD_DRYRUN:-0}" == "1" ]]; then DRY+=(--dryrun); fi

if [[ -d "$EXPORT_DIR/tracks" ]]; then
  echo "syncing tracks -> s3://$BUCKET/tracks/"
  aws s3 sync "$EXPORT_DIR/tracks/" "s3://$BUCKET/tracks/" \
    --endpoint-url "$R2_ENDPOINT" \
    --content-type "audio/mp4" \
    --cache-control "public, max-age=86400, immutable" \
    --only-show-errors "${DRY[@]}"
else
  echo "warning: no tracks directory in $EXPORT_DIR; skipping audio sync" >&2
fi

for rel in bootstrap.json manifests/fallback.json manifests/catalog.json; do
  if [[ ! -f "$EXPORT_DIR/$rel" ]]; then
    echo "error: missing $rel in $EXPORT_DIR" >&2
    exit 1
  fi
  echo "uploading $rel -> s3://$BUCKET/$rel (no-store)"
  aws s3 cp "$EXPORT_DIR/$rel" "s3://$BUCKET/$rel" \
    --endpoint-url "$R2_ENDPOINT" \
    --content-type "application/json; charset=utf-8" \
    --cache-control "no-store" \
    --only-show-errors "${DRY[@]}"
done

echo "done: uploaded launch artifacts to s3://$BUCKET via $R2_ENDPOINT"
