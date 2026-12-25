#!/usr/bin/env bash
# Initialize persistent layout, workspace, auth credentials and config.
# Never rotates existing token/cookie and never overwrites existing projects.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

wb_init_layout
wb_adopt_legacy
wb_ensure_workspace
wb_ensure_auth
wb_ensure_config
wb_ensure_welcome
wb_write_manifest

echo "initialized=1"
echo "runtime_home=$WB_HOME"
echo "workspace=$WB_WORKSPACE"
echo "port=$WB_PORT"
echo "actions=${WB_ACTIONS[*]+${WB_ACTIONS[*]}}"