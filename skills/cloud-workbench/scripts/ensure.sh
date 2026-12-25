#!/usr/bin/env bash
# Primary idempotent lifecycle entry point for the cloud-workbench plugin.
# First call: detect -> init dirs/auth/config/workspace -> install isolated
# JupyterLab -> start -> verify. Later calls: reuse, start if stopped, repair
# safe damage, never rotate credentials or delete user projects.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

FIRST_RUN=false
if [ ! -f "$WB_MANIFEST" ]; then
  FIRST_RUN=true
fi

wb_init_layout
wb_adopt_legacy
wb_ensure_workspace
wb_ensure_auth
wb_ensure_config
wb_ensure_welcome

# v1 runtime migration: stop only the legacy JupyterLab process recorded in
# the legacy pid file before taking over the loopback port. Never kill foreign
# processes.
wb_stop_legacy_service

# If an invalid config was repaired while our own service was still running,
# restart it so the corrected config is actually loaded (workspace/auth are
# untouched).
if [ "$WB_RENDERED_CONFIG" = 1 ] && wb_service_healthy && wb_pid_ours_alive; then
  wb_stop_service
  wb_note_action restarted_after_config_repair
fi

# Install only if the isolated venv is missing/incomplete; no reinstall on a
# healthy second call. Rebuild of a damaged venv preserves auth/workspace.
wb_install_runtime
wb_write_manifest

if ! wb_service_healthy; then
  wb_start_service
fi

if ! wb_service_healthy; then
  echo "cloud-workbench: service is not healthy on ${WB_URL}" >&2
  exit 1
fi

if ! wb_pid_ours_alive; then
  echo "cloud-workbench: port ${WB_PORT} is served by an unmanaged process; refusing to claim it" >&2
  exit 2
fi

JSON_PY="$(wb_py_any)"
JVER="$(wb_jupyterlab_version)"
PYVER="$("$WB_PY" -c 'import sys; print(sys.version.split()[0])' 2>/dev/null || true)"
PID="$(wb_pid_file)"
ACTIONS=("${WB_ACTIONS[@]+"${WB_ACTIONS[@]}"}")

"$JSON_PY" - "$WB_HOME" "$WB_WORKSPACE" "$WB_URL" "$WB_PORT" "$PID" \
  "$FIRST_RUN" "$WB_INSTALLED_RUNTIME" "$WB_STARTED_RUNTIME" "$WB_ADOPTED_LEGACY" \
  "$JVER" "$PYVER" "$BUNDLE_VERSION" "$WB_TOKEN" "$WB_COOKIE" \
  "${ACTIONS[@]+"${ACTIONS[@]}"}" <<'PY'
import json
import sys

(
    wb_home,
    workspace,
    url,
    port,
    pid,
    first_run,
    installed,
    started,
    adopted,
    jver,
    pyver,
    bundle,
    token_file,
    cookie_file,
    *actions,
) = sys.argv[1:]

def as_bool(value):
    return str(value).lower() in ("1", "true", "yes")

out = {
    "ok": True,
    "status": "running",
    "first_run": as_bool(first_run),
    "installed_jupyterlab": as_bool(installed),
    "started_service": as_bool(started),
    "adopted_legacy": as_bool(adopted),
    "actions": actions,
    "bundle_version": bundle,
    "wb_home": wb_home,
    "workspace": workspace,
    "url": url,
    "port": int(port),
    "pid": int(pid) if str(pid).isdigit() else None,
    "token_file": token_file,
    "cookie_secret_file": cookie_file,
    "jupyterlab_version": jver,
    "python_version": pyver,
    "runtime_managed": True,
}
print(json.dumps(out, ensure_ascii=False))
PY