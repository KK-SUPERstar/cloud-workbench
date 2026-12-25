#!/usr/bin/env bash
# Low-friction start alias: full idempotent ensure handles install/repair/start.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec bash "$HERE/ensure.sh" "$@"