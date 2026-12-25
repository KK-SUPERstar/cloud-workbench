#!/usr/bin/env bash
# Install (or safely rebuild) the isolated per-user JupyterLab runtime.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

wb_init_layout
wb_install_runtime
wb_write_manifest
if [ "$WB_INSTALLED_RUNTIME" = 1 ]; then
  echo "bootstrap=installed"
else
  echo "bootstrap=present"
fi
echo "jupyterlab_version=$(wb_jupyterlab_version)"
echo "runtime_home=$WB_HOME"
echo "python=$WB_PY"