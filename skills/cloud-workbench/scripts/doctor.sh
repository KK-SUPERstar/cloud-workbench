#!/usr/bin/env bash
# Diagnose the workbench runtime; with --fix apply safe repairs only.
# - never removes workspace files
# - never rotates an existing token or cookie secret (only generates if missing)
# - never kills a foreign process occupying the port
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "$HERE/lib.sh"

FIX=0
JSON=0
for arg in "$@"; do
  case "$arg" in
    --fix) FIX=1 ;;
    --json) JSON=1 ;;
    *) echo "usage: doctor.sh [--fix] [--json]" >&2; exit 64 ;;
  esac
done

if [ "$FIX" = 1 ]; then
  wb_init_layout
  wb_adopt_legacy
  wb_ensure_workspace
  wb_ensure_auth
  wb_ensure_config
  wb_ensure_welcome
  wb_install_runtime
  wb_write_manifest
  chmod 600 "$WB_TOKEN" "$WB_COOKIE" "$WB_CONFIG" 2>/dev/null || true
  chmod 700 "$WB_HOME" "$WB_CONFIG_DIR" "$WB_DATA" "$WB_STATE" 2>/dev/null || true
fi

ISSUES=()
add_issue() { ISSUES+=("$1"); }

WORKSPACE_OK=0
[ -d "$WB_WORKSPACE" ] && [ -w "$WB_WORKSPACE" ] && WORKSPACE_OK=1 || add_issue workspace_unavailable

AUTH_OK=0
[ -s "$WB_TOKEN" ] && [ -s "$WB_COOKIE" ] && AUTH_OK=1 || add_issue auth_files_missing

TOKEN_PERM="$(stat -c '%a' "$WB_TOKEN" 2>/dev/null || echo missing)"
COOKIE_PERM="$(stat -c '%a' "$WB_COOKIE" 2>/dev/null || echo missing)"
PERM_OK=0
if [ "$TOKEN_PERM" = "600" ] && [ "$COOKIE_PERM" = "600" ]; then
  PERM_OK=1
else
  add_issue credential_permissions_not_600
fi

CONFIG_OK=0
wb_config_valid && CONFIG_OK=1 || add_issue config_missing_or_invalid

RUNTIME_OK=0
if [ -x "$WB_JUPYTER" ] && [ -x "$WB_PY" ] && "$WB_PY" -c 'import jupyterlab, ipykernel, ipywidgets' >/dev/null 2>&1; then
  RUNTIME_OK=1
else
  add_issue runtime_missing_or_broken
fi

HEALTHY=0
wb_service_healthy && HEALTHY=1 || true
MANAGED=0
wb_pid_ours_alive && MANAGED=1 || true
BUSY=0
wb_port_busy && BUSY=1 || true

if [ "$BUSY" = 1 ] && [ "$HEALTHY" = 0 ]; then
  add_issue port_occupied_by_non_jupyter_process
fi
if [ "$HEALTHY" = 1 ] && [ "$MANAGED" = 0 ]; then
  add_issue port_served_by_unmanaged_process
fi
if [ "$MANAGED" = 1 ] && [ "$HEALTHY" = 0 ]; then
  add_issue managed_process_unresponsive
fi

STRUCT_OK=1
if [ "$WORKSPACE_OK" != 1 ] || [ "$AUTH_OK" != 1 ] || [ "$PERM_OK" != 1 ] || [ "$CONFIG_OK" != 1 ] || [ "$RUNTIME_OK" != 1 ]; then
  STRUCT_OK=0
fi
if [ "$BUSY" = 1 ] && [ "$HEALTHY" = 0 ]; then STRUCT_OK=0; fi
if [ "$HEALTHY" = 1 ] && [ "$MANAGED" = 0 ]; then STRUCT_OK=0; fi

if [ "$JSON" = 1 ]; then
  PY="$(wb_py_any)"
  PID="$(wb_pid_file)"
  ACTIONS=("${WB_ACTIONS[@]+"${WB_ACTIONS[@]}"}")
  "$PY" - "$STRUCT_OK" "$WORKSPACE_OK" "$AUTH_OK" "$PERM_OK" "$CONFIG_OK" "$RUNTIME_OK" \
    "$HEALTHY" "$MANAGED" "$BUSY" "$PID" "$WB_HOME" "$WB_WORKSPACE" "$WB_URL" "$WB_PORT" \
    "$TOKEN_PERM" "$COOKIE_PERM" "$(wb_jupyterlab_version)" \
    "${ISSUES[@]+"${ISSUES[@]}"}" -- "${ACTIONS[@]+"${ACTIONS[@]}"}" <<'PY'
import json
import sys

args = sys.argv[1:]
if "--" in args:
    split = args.index("--")
    checks = args[:split]
    actions = args[split + 1:]
else:
    checks, actions = args, []
(ok, ws, auth, perm, cfg, runtime, healthy, managed, busy, pid, home, workspace, url, port,
 tok_perm, cookie_perm, jver, *issues) = checks
print(json.dumps({
    "ok": ok == "1",
    "workspace_ok": ws == "1",
    "auth_ok": auth == "1",
    "credential_perms_ok": perm == "1",
    "token_perm": tok_perm,
    "cookie_perm": cookie_perm,
    "config_ok": cfg == "1",
    "runtime_ok": runtime == "1",
    "service_healthy": healthy == "1",
    "pid_managed": managed == "1",
    "port_busy": busy == "1",
    "pid": int(pid) if str(pid).isdigit() else None,
    "wb_home": home,
    "workspace": workspace,
    "url": url,
    "port": int(port),
    "jupyterlab_version": jver,
    "issues": issues,
    "actions": actions,
}, ensure_ascii=False))
PY
else
  echo "ok=$([ "$STRUCT_OK" = 1 ] && echo true || echo false)"
  echo "workspace_ok=$WORKSPACE_OK"
  echo "auth_ok=$AUTH_OK"
  echo "credential_perms_ok=$PERM_OK"
  echo "config_ok=$CONFIG_OK"
  echo "runtime_ok=$RUNTIME_OK"
  echo "service_healthy=$HEALTHY"
  echo "pid_managed=$MANAGED"
  echo "port_busy=$BUSY"
  echo "wb_home=$WB_HOME"
  echo "workspace=$WB_WORKSPACE"
  echo "url=$WB_URL"
  echo "issues=${ISSUES[*]+${ISSUES[*]}}"
  echo "actions=${WB_ACTIONS[*]+${WB_ACTIONS[*]}}"
fi

if [ "$STRUCT_OK" != 1 ]; then
  exit 1
fi
exit 0