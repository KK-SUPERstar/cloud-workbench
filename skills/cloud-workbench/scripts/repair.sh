#!/usr/bin/env bash
# Explicit repair entry point: safe doctor --fix followed by idempotent ensure.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
bash "$HERE/doctor.sh" --fix >/dev/null || true
exec bash "$HERE/ensure.sh" "$@"