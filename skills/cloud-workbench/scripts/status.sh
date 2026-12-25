#!/usr/bin/env bash
# Read-only status of the managed cloud-workbench runtime.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

JSON=0
if [ "${1:-}" = "--json" ]; then
  JSON=1
fi

HTTP="$(wb_http_code)"
HEALTHY=0
wb_service_healthy && HEALTHY=1
MANAGED=0
wb_pid_ours_alive && MANAGED=1
BUSY=0
wb_port_busy && BUSY=1
PID="$(wb_pid_file)"
CFG=0
wb_config_valid && CFG=1
RUNTIME=0
if [ -x "$WB_JUPYTER" ] && [ -x "$WB_PY" ] && "$WB_PY" -c 'import jupyterlab, ipykernel, ipywidgets' >/dev/null 2>&1; then
  RUNTIME=1
fi

if [ "$HEALTHY" = 1 ] && [ "$MANAGED" = 1 ]; then
  STATE="running"
elif [ "$HEALTHY" = 1 ]; then
  STATE="untracked_service"
elif [ "$MANAGED" = 1 ]; then
  STATE="degraded"
elif [ "$BUSY" = 1 ]; then
  STATE="port_conflict"
else
  STATE="stopped"
fi

if [ "$JSON" = 1 ]; then
  PY="$(wb_py_any)"
  "$PY" - "$STATE" "$HTTP" "$HEALTHY" "$MANAGED" "$BUSY" "$PID" "$CFG" "$RUNTIME" \
    "$WB_HOME" "$WB_WORKSPACE" "$WB_URL" "$WB_PORT" "$(wb_jupyterlab_version)" <<'PY'
import json
import sys

state, http, healthy, managed, busy, pid, cfg, runtime, home, ws, url, port, jver = sys.argv[1:14]
print(json.dumps({
    "ok": True,
    "state": state,
    "running": state == "running",
    "http_code": http,
    "service_healthy": healthy == "1",
    "pid_managed": managed == "1",
    "port_busy": busy == "1",
    "pid": int(pid) if str(pid).isdigit() else None,
    "config_valid": cfg == "1",
    "runtime_installed": runtime == "1",
    "jupyterlab_version": jver,
    "wb_home": home,
    "workspace": ws,
    "url": url,
    "port": int(port),
}, ensure_ascii=False))
PY
else
  echo "state=$STATE"
  echo "running=$([ "$STATE" = running ] && echo true || echo false)"
  echo "http_code=$HTTP"
  echo "pid=${PID:-none}"
  echo "pid_managed=$MANAGED"
  echo "port_busy=$BUSY"
  echo "config_valid=$CFG"
  echo "runtime_installed=$RUNTIME"
  echo "wb_home=$WB_HOME"
  echo "workspace=$WB_WORKSPACE"
  echo "url=$WB_URL"
  echo "jupyterlab_version=$(wb_jupyterlab_version)"
fi