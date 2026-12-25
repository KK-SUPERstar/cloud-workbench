#!/usr/bin/env bash
# cloud-workbench shared runtime library.
# All paths are derived from the current user's HOME; plugin code stays in the
# installed plugin directory and the runtime lives under $HOME.

set -euo pipefail
umask 077

BUNDLE_VERSION="2.0.0"
WB_HOST="127.0.0.1"
WB_HOME="${CLOUD_WORKBENCH_HOME:-$HOME/.local/share/cloud-workbench}"
WB_WORKSPACE="${CLOUD_WORKBENCH_WORKSPACE:-$HOME/projects}"
WB_PORT="${CLOUD_WORKBENCH_PORT:-8890}"
WB_URL="${CLOUD_WORKBENCH_URL:-http://${WB_HOST}:${WB_PORT}/lab}"
WB_PYTHON_CMD="${CLOUD_WORKBENCH_PYTHON:-python3}"
WB_LEGACY_HOME="${CLOUD_WORKBENCH_LEGACY_HOME:-$HOME/.local/share/jupyterlab}"

WB_VENV="$WB_HOME/venv"
WB_PY="$WB_VENV/bin/python"
WB_JUPYTER="$WB_VENV/bin/jupyter-lab"
WB_CONFIG_DIR="$WB_HOME/config"
WB_CONFIG="$WB_CONFIG_DIR/jupyter_server_config.py"
WB_TOKEN="$WB_HOME/token"
WB_COOKIE="$WB_CONFIG_DIR/jupyter_cookie_secret"
WB_DATA="$WB_HOME/data"
WB_STATE="$WB_HOME/state"
WB_MANIFEST="$WB_STATE/manifest.json"
WB_LOG="$WB_HOME/server.log"
WB_PID="$WB_HOME/server.pid"
WB_INSTALL_LOG="$WB_HOME/install.log"
WB_RUNTIME="${CLOUD_WORKBENCH_RUNTIME_DIR:-/tmp/cloud-workbench-runtime-$(id -u)}"

WB_SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WB_SKILL_DIR="$(cd "$WB_SCRIPT_DIR/.." && pwd)"
WB_TEMPLATE="$WB_SKILL_DIR/templates/jupyter_server_config.py.tmpl"
WB_WELCOME_TEMPLATE="$WB_SKILL_DIR/templates/welcome.ipynb"
WB_REQUIREMENTS="$WB_SKILL_DIR/requirements.txt"

WB_ACTIONS=()
WB_ADOPTED_LEGACY=0
WB_INSTALLED_RUNTIME=0
WB_STARTED_RUNTIME=0
WB_CREATED_TOKEN=0
WB_CREATED_COOKIE=0
WB_RENDERED_CONFIG=0
WB_BASE_PYTHON=""

wb_note_action() {
  WB_ACTIONS+=("$1")
}

wb_python_cmd() {
  local cmd="$WB_PYTHON_CMD"
  if [[ "$cmd" == */* ]]; then
    [ -x "$cmd" ] || return 1
    printf '%s\n' "$cmd"
  else
    command -v "$cmd" 2>/dev/null || return 1
  fi
}

wb_py_any() {
  if [ -x "$WB_PY" ]; then
    printf '%s\n' "$WB_PY"
    return 0
  fi
  wb_python_cmd
}

wb_gen_secret() {
  od -An -N32 -tx1 /dev/urandom | tr -d ' \n'
}

wb_init_layout() {
  mkdir -p "$WB_HOME" "$WB_CONFIG_DIR" "$WB_DATA" "$WB_STATE" "$WB_WORKSPACE"
  chmod 700 "$WB_HOME" "$WB_CONFIG_DIR" "$WB_DATA" "$WB_STATE"
  chmod u+rwx "$WB_WORKSPACE"
}

wb_ensure_workspace() {
  if [ ! -d "$WB_WORKSPACE" ] || [ ! -w "$WB_WORKSPACE" ]; then
    mkdir -p "$WB_WORKSPACE"
    chmod u+rwx "$WB_WORKSPACE"
    wb_note_action created_workspace
  fi
}

wb_adopt_legacy() {
  # Only on first initialization of the new runtime, copy existing credentials
  # from the v1 runtime. Never copy secrets into the plugin package or logs.
  local legacy="$WB_LEGACY_HOME"
  [ "$WB_HOME" != "$legacy" ] || return 0
  [ -f "$WB_MANIFEST" ] && return 0
  [ -d "$legacy" ] || return 0
  local copied=0
  if [ ! -s "$WB_TOKEN" ] && [ -s "$legacy/token" ]; then
    cp "$legacy/token" "$WB_TOKEN"
    chmod 600 "$WB_TOKEN"
    copied=1
  fi
  if [ ! -s "$WB_COOKIE" ] && [ -s "$legacy/config/jupyter_cookie_secret" ]; then
    cp "$legacy/config/jupyter_cookie_secret" "$WB_COOKIE"
    chmod 600 "$WB_COOKIE"
    copied=1
  fi
  if [ "$copied" = 1 ]; then
    WB_ADOPTED_LEGACY=1
    wb_note_action adopted_legacy_auth
  fi
}

wb_ensure_auth() {
  if [ ! -s "$WB_TOKEN" ]; then
    wb_gen_secret > "$WB_TOKEN"
    printf '\n' >> "$WB_TOKEN"
    chmod 600 "$WB_TOKEN"
    WB_CREATED_TOKEN=1
    wb_note_action created_token
  fi
  chmod 600 "$WB_TOKEN" 2>/dev/null || true
  if [ ! -s "$WB_COOKIE" ]; then
    wb_gen_secret > "$WB_COOKIE"
    printf '\n' >> "$WB_COOKIE"
    chmod 600 "$WB_COOKIE"
    WB_CREATED_COOKIE=1
    wb_note_action created_cookie_secret
  fi
  chmod 600 "$WB_COOKIE" 2>/dev/null || true
}

wb_render_config() {
  local py
  py="$(wb_py_any)" || { echo "cloud-workbench: python3 is required" >&2; return 1; }
  [ -f "$WB_TEMPLATE" ] || { echo "cloud-workbench: missing config template: $WB_TEMPLATE" >&2; return 1; }
  WB_HOME="$WB_HOME" WB_WORKSPACE="$WB_WORKSPACE" WB_PORT="$WB_PORT" "$py" - "$WB_TEMPLATE" "$WB_CONFIG" <<'PY'
import json
import os
import sys

src = open(sys.argv[1], encoding="utf-8").read()
src = src.replace("__WB_HOME__", json.dumps(os.environ["WB_HOME"]))
src = src.replace("__WORKSPACE__", json.dumps(os.environ["WB_WORKSPACE"]))
src = src.replace("__PORT__", str(int(os.environ["WB_PORT"])))
tmp = sys.argv[2] + ".tmp"
with open(tmp, "w", encoding="utf-8") as fh:
    fh.write(src)
os.chmod(tmp, 0o600)
os.replace(tmp, sys.argv[2])
PY
  chmod 600 "$WB_CONFIG"
  WB_RENDERED_CONFIG=1
  wb_note_action rendered_config
}

wb_config_valid() {
  [ -f "$WB_CONFIG" ] || return 1
  local py
  py="$(wb_py_any)" || return 1
  "$py" - "$WB_CONFIG" "$WB_HOME" "$WB_WORKSPACE" "$WB_PORT" <<'PY'
import ast
import sys

path, home, ws, port = sys.argv[1:5]
try:
    src = open(path, encoding="utf-8").read()
    ast.parse(src)
except Exception:
    sys.exit(1)
required = [
    "127.0.0.1",
    f"port = {int(port)}",
    "jupyter_cookie_secret",
    "token",
    "allow_remote_access = False",
    "default_url = \"/lab\"",
]
if home not in src or ws not in src:
    sys.exit(1)
if any(item not in src for item in required):
    sys.exit(1)
sys.exit(0)
PY
}

wb_ensure_config() {
  if [ -f "$WB_CONFIG" ] && wb_config_valid; then
    chmod 600 "$WB_CONFIG" 2>/dev/null || true
    return 0
  fi
  if [ -f "$WB_CONFIG" ]; then
    mv "$WB_CONFIG" "$WB_CONFIG.invalid.bak"
    wb_note_action backed_up_invalid_config
  fi
  wb_render_config
}

wb_ensure_welcome() {
  [ -f "$WB_WELCOME_TEMPLATE" ] || return 0
  local first_entry
  first_entry="$(find "$WB_WORKSPACE" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null || true)"
  if [ -z "$first_entry" ] && [ ! -e "$WB_WORKSPACE/welcome.ipynb" ]; then
    cp "$WB_WELCOME_TEMPLATE" "$WB_WORKSPACE/welcome.ipynb"
    chmod u+rw "$WB_WORKSPACE/welcome.ipynb"
    wb_note_action created_welcome
  fi
}

wb_install_runtime() {
  WB_INSTALLED_RUNTIME=0
  if [ -x "$WB_JUPYTER" ] && [ -x "$WB_PY" ] && \
     "$WB_PY" -c 'import jupyterlab, ipykernel, ipywidgets' >/dev/null 2>&1; then
    return 0
  fi

  # Try the requested interpreter first, then well-known Python locations.
  # Some Debian images ship /usr/bin/python3 without ensurepip; falling back
  # to a complete Python (e.g. /opt/python3.12) keeps zero-touch first run
  # working without apt/sudo or platform changes.
  local candidates=()
  local seen=" "
  local c resolved
  for c in "$WB_PYTHON_CMD" python3 /opt/python3.12/bin/python3 /usr/local/bin/python3 /usr/bin/python3 python3.12 python3.11 python3.10; do
    [ -n "$c" ] || continue
    if [[ "$c" == */* ]]; then
      [ -x "$c" ] || continue
      resolved="$c"
    else
      resolved="$(command -v "$c" 2>/dev/null || true)"
      [ -n "$resolved" ] || continue
    fi
    case "$seen" in
      *" $resolved "*) continue ;;
    esac
    seen="${seen}${resolved} "
    candidates+=("$resolved")
  done
  if [ "${#candidates[@]}" -eq 0 ]; then
    echo "cloud-workbench: no python3 interpreter found (set CLOUD_WORKBENCH_PYTHON)" >&2
    return 1
  fi

  # A broken or partial venv is safe to rebuild; auth/config/workspace live
  # outside venv and are never removed here.
  local venv_ok=0
  : > "$WB_INSTALL_LOG"
  for c in "${candidates[@]}"; do
    if ! "$c" -c 'import sys; raise SystemExit(0 if sys.version_info >= (3, 9) else 1)' >/dev/null 2>&1; then
      echo "[skip] $c: Python 3.9+ required" >>"$WB_INSTALL_LOG"
      continue
    fi
    rm -rf "$WB_VENV"
    echo "[try] creating venv with $c" >>"$WB_INSTALL_LOG"
    if ! "$c" -m venv "$WB_VENV" >>"$WB_INSTALL_LOG" 2>&1; then
      echo "[fail] venv creation failed with $c" >>"$WB_INSTALL_LOG"
      rm -rf "$WB_VENV"
      continue
    fi
    if ! "$WB_PY" -m pip --version >/dev/null 2>&1; then
      echo "[fail] pip unavailable in venv created by $c" >>"$WB_INSTALL_LOG"
      rm -rf "$WB_VENV"
      continue
    fi
    WB_BASE_PYTHON="$c"
    venv_ok=1
    break
  done
  if [ "$venv_ok" != 1 ]; then
    echo "cloud-workbench: failed to create a working venv with available Python interpreters; see $WB_INSTALL_LOG" >&2
    tail -n 30 "$WB_INSTALL_LOG" >&2 || true
    return 1
  fi
  chmod 700 "$WB_VENV" 2>/dev/null || true
  echo "[selected] $WB_BASE_PYTHON" >>"$WB_INSTALL_LOG"

  if ! "$WB_PY" -m pip --version >/dev/null 2>&1; then
    "$WB_PY" -m ensurepip --upgrade >>"$WB_INSTALL_LOG" 2>&1 || true
  fi
  if ! "$WB_PY" -m pip install --disable-pip-version-check --no-input --retries 2 \
       -r "$WB_REQUIREMENTS" >>"$WB_INSTALL_LOG" 2>&1; then
    echo "cloud-workbench: pip install failed; see $WB_INSTALL_LOG" >&2
    tail -n 40 "$WB_INSTALL_LOG" >&2 || true
    return 1
  fi
  if ! "$WB_PY" -c 'import jupyterlab, ipykernel, ipywidgets' >/dev/null 2>&1; then
    echo "cloud-workbench: runtime installed but imports failed" >&2
    tail -n 30 "$WB_INSTALL_LOG" >&2 || true
    return 1
  fi
  chmod 600 "$WB_INSTALL_LOG" 2>/dev/null || true
  WB_INSTALLED_RUNTIME=1
  wb_note_action installed_runtime
}

wb_jupyterlab_version() {
  if [ -x "$WB_PY" ]; then
    "$WB_PY" -c 'import jupyterlab; print(jupyterlab.__version__)' 2>/dev/null || true
  fi
}

wb_write_manifest() {
  local py jver
  py="$(wb_py_any)" || return 0
  jver="$(wb_jupyterlab_version)"
  "$py" - "$WB_MANIFEST" "$WB_HOME" "$WB_WORKSPACE" "$WB_PORT" "$BUNDLE_VERSION" "$jver" <<'PY'
import json
import os
import sys
import time

path, home, workspace, port, bundle, jver = sys.argv[1:7]
data = {}
if os.path.exists(path):
    try:
        with open(path, encoding="utf-8") as fh:
            data = json.load(fh)
    except Exception:
        data = {}
now = time.strftime("%Y-%m-%dT%H:%M:%S%z")
data.setdefault("initialized_at", now)
data.update({
    "schema": 2,
    "bundle_version": bundle,
    "runtime_home": home,
    "workspace": workspace,
    "port": int(port),
    "jupyterlab_version": jver,
    "last_ensure_at": now,
})
os.makedirs(os.path.dirname(path), exist_ok=True)
tmp = path + ".tmp"
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(data, fh, ensure_ascii=False, indent=2)
    fh.write("\n")
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
}

wb_http_code() {
  local code
  code="$(curl -sS --max-time 2 -o /dev/null -w '%{http_code}' "http://${WB_HOST}:${WB_PORT}/login" 2>/dev/null || true)"
  printf '%s\n' "${code:-000}"
}

wb_service_healthy() {
  local body
  body="$(curl -sS --max-time 2 "http://${WB_HOST}:${WB_PORT}/login" 2>/dev/null || true)"
  [ -n "$body" ] || return 1
  printf '%s' "$body" | grep -qi 'jupyter' || return 1
  return 0
}

wb_port_busy() {
  local py
  py="$(wb_py_any)" || return 1
  "$py" - "$WB_HOST" "$WB_PORT" <<'PY'
import socket
import sys

host, port = sys.argv[1], int(sys.argv[2])
try:
    with socket.create_connection((host, port), timeout=0.6):
        pass
except OSError:
    sys.exit(1)
sys.exit(0)
PY
}

wb_pid_alive() {
  local pid="${1:-}"
  [ -n "$pid" ] && [ -d "/proc/$pid" ]
}

wb_pid_is_jupyter() {
  local pid="${1:-}"
  wb_pid_alive "$pid" || return 1
  tr '\0' ' ' < "/proc/$pid/cmdline" 2>/dev/null | grep -q 'jupyterlab'
}

wb_pid_file() {
  [ -f "$WB_PID" ] || return 0
  tr -dc '0-9' < "$WB_PID" | head -c 16 || true
}

wb_pid_ours_alive() {
  local pid
  pid="$(wb_pid_file)"
  wb_pid_is_jupyter "$pid"
}

wb_stop_service() {
  local pid
  pid="$(wb_pid_file)"
  if wb_pid_is_jupyter "$pid"; then
    kill "$pid" 2>/dev/null || true
    local i
    for i in $(seq 1 30); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.2
    done
    if kill -0 "$pid" 2>/dev/null; then
      kill -9 "$pid" 2>/dev/null || true
      sleep 0.2
    fi
  fi
  rm -f "$WB_PID"
}

wb_legacy_pid_file() {
  [ -f "$WB_LEGACY_HOME/server.pid" ] || return 0
  tr -dc '0-9' < "$WB_LEGACY_HOME/server.pid" | head -c 16 || true
}

wb_port_pid() {
  ss -ltnp 2>/dev/null | awk -v p=":${WB_PORT}" '$4 ~ p"$" {print $0; exit}' | grep -o 'pid=[0-9]*' | head -1 | cut -d= -f2 || true
}

wb_pid_owned_by_legacy() {
  local pid="${1:-}" marker
  wb_pid_is_jupyter "$pid" || return 1
  [ "$(id -u)" = "$(stat -c '%u' "/proc/$pid" 2>/dev/null || echo x)" ] || return 1
  marker="JUPYTER_CONFIG_DIR=${WB_LEGACY_HOME}/config"
  tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | grep -Fxq "$marker" || return 1
  return 0
}

wb_stop_legacy_service() {
  [ "$WB_HOME" != "$WB_LEGACY_HOME" ] || return 0
  local pid port_pid
  pid="$(wb_legacy_pid_file)"
  if wb_pid_is_jupyter "$pid"; then
    kill "$pid" 2>/dev/null || true
    local i
    for i in $(seq 1 30); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.2
    done
    kill -9 "$pid" 2>/dev/null || true
    rm -f "$WB_LEGACY_HOME/server.pid"
    wb_note_action stopped_legacy_service
  fi

  # The v1 runtime may have a stale pidfile (e.g. started manually). If a
  # same-user JupyterLab still owns our loopback port and its environment
  # points at the legacy config directory, it is unambiguously the old v1
  # workbench: stop it during migration, never a foreign process.
  if [ -d "$WB_LEGACY_HOME" ] && wb_port_busy; then
    port_pid="$(wb_port_pid)"
    if wb_pid_owned_by_legacy "$port_pid"; then
      kill "$port_pid" 2>/dev/null || true
      local i
      for i in $(seq 1 30); do
        kill -0 "$port_pid" 2>/dev/null || break
        sleep 0.2
      done
      kill -9 "$port_pid" 2>/dev/null || true
      rm -f "$WB_LEGACY_HOME/server.pid"
      wb_note_action stopped_legacy_service
    fi
  fi
}

wb_start_service() {
  WB_STARTED_RUNTIME=0
  if wb_service_healthy; then
    return 0
  fi

  local own_pid
  own_pid="$(wb_pid_file)"
  if wb_pid_is_jupyter "$own_pid"; then
    # Our own process exists but is not healthy yet; give it a short grace
    # period, then safely restart only our own JupyterLab process.
    local i
    for i in $(seq 1 10); do
      wb_service_healthy && return 0
      sleep 0.3
    done
    wb_stop_service
    wb_note_action restarted_unresponsive_service
  elif [ -n "$own_pid" ]; then
    rm -f "$WB_PID"
  fi

  if wb_port_busy; then
    echo "cloud-workbench: port ${WB_PORT} is occupied by another process; refusing to kill it" >&2
    return 2
  fi
  if [ ! -x "$WB_PY" ] || [ ! -f "$WB_CONFIG" ]; then
    echo "cloud-workbench: runtime is not initialized; run ensure.sh" >&2
    return 1
  fi

  mkdir -p "$WB_RUNTIME"
  chmod 700 "$WB_RUNTIME"
  find "$WB_RUNTIME" -mindepth 1 -maxdepth 1 -exec rm -rf {} + 2>/dev/null || true
  : > "$WB_LOG"
  chmod 600 "$WB_LOG"

  export JUPYTER_CONFIG_DIR="$WB_CONFIG_DIR"
  export JUPYTER_DATA_DIR="$WB_DATA"
  export JUPYTER_RUNTIME_DIR="$WB_RUNTIME"
  cd "$WB_WORKSPACE"
  setsid nohup "$WB_PY" -m jupyterlab --no-browser >"$WB_LOG" 2>&1 < /dev/null &
  local pid=$!
  printf '%s\n' "$pid" > "$WB_PID"
  chmod 600 "$WB_PID"

  local i
  for i in $(seq 1 80); do
    if ! kill -0 "$pid" 2>/dev/null; then
      echo "cloud-workbench: JupyterLab exited during startup; log tail:" >&2
      tail -n 20 "$WB_LOG" >&2 || true
      rm -f "$WB_PID"
      return 1
    fi
    if wb_service_healthy; then
      WB_STARTED_RUNTIME=1
      wb_note_action started_service
      return 0
    fi
    sleep 0.5
  done
  echo "cloud-workbench: JupyterLab did not become healthy on 127.0.0.1:${WB_PORT}; log tail:" >&2
  tail -n 30 "$WB_LOG" >&2 || true
  wb_stop_service
  return 1
}

wb_redact_log_tail() {
  local file="${1:-$WB_LOG}"
  [ -f "$file" ] || return 0
  tail -n 40 "$file" | sed -E 's/(token=)[^ &]+/\1[redacted]/g; s/("token"[[:space:]]*:[[:space:]]*")[^"]+/\1[redacted]/g'
}