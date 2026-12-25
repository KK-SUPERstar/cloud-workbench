#!/usr/bin/env bash
# Backward-compatible alias for the v2 lifecycle entry point.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$HERE/ensure.sh" "$@"