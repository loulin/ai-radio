#!/usr/bin/env bash
# Capacity-aware daily/weekly top-up for the local ACE Music catalog.
# Adds at most TOPUP_ADD (default 10) newly completed, unimported tracks,
# bounded by the station/global track and storage headroom. Idempotent.
# Usage:
#   TOPUP_ADD=10 TOPUP_JOBS=4 ./scripts/launch/top-up-ace-catalog.sh
#   ./scripts/launch/top-up-ace-catalog.sh --dry-run
#   ./scripts/launch/top-up-ace-catalog.sh --add 25
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec node "$SCRIPT_DIR/import-ace-catalog.mjs" top-up --add "${TOPUP_ADD:-10}" --jobs "${TOPUP_JOBS:-6}" "$@"
