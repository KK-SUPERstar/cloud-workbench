#!/usr/bin/env bash
# Stop only the JupyterLab process owned by this runtime's pid file.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

wb_stop_service
if wb_port_busy; then
  echo "stopped=false"
  exit 1
fi
echo "stopped=true"
echo "runtime_home=$WB_HOME"