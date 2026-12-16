# Require Python 3.14+ on PATH before any adapter invokes python3.
# Sourced by host adapters under `set -euo pipefail`.

_colloid_py_ver() {
  command -v "$1" >/dev/null 2>&1 || return 1
  "$1" -V 2>&1 || true
}

_colloid_py_ge_314() {
  local _v="${1:-}" _rest _major _minor
  [[ "$_v" == Python\ *.* ]] || return 1
  _rest="${_v#Python }"
  _major="${_rest%%.*}"
  _rest="${_rest#*.}"
  _minor="${_rest%%[!0-9]*}"
  case "$_major" in ''|*[!0-9]*) return 1 ;; esac
  case "$_minor" in ''|*[!0-9]*) return 1 ;; esac
  (( 10#"$_major" > 3 || (10#"$_major" == 3 && 10#"$_minor" >= 14) ))
}

_colloid_py_ver_found="$(_colloid_py_ver python3)" || _colloid_py_ver_found=""
if ! _colloid_py_ge_314 "$_colloid_py_ver_found"; then
  _colloid_py_ok=0
  _colloid_py_after=""
  _colloid_py_dir=""
  _colloid_py_probe="${COLLOID_PYTHON_PROBE-/opt/homebrew/bin/python3}"
  if [[ -n "$_colloid_py_probe" && "$_colloid_py_probe" == /* && -f "$_colloid_py_probe" && -x "$_colloid_py_probe" ]]; then
    _colloid_py_dir="${_colloid_py_probe%/*}"
    _colloid_py_dir="${_colloid_py_dir:-/}"
    PATH="${_colloid_py_dir}${PATH:+:$PATH}"
    export PATH
    hash -r 2>/dev/null || true
    _colloid_py_after="$(_colloid_py_ver python3)" || _colloid_py_after=""
    if _colloid_py_ge_314 "$_colloid_py_after"; then
      _colloid_py_ok=1
    fi
  fi
  if [[ "$_colloid_py_ok" -eq 0 ]]; then
    _colloid_py_shown="${_colloid_py_ver_found:-none}"
    if [[ -n "$_colloid_py_after" && "$_colloid_py_after" != "$_colloid_py_ver_found" ]]; then
      _colloid_py_shown="${_colloid_py_shown}, probed ${_colloid_py_after}"
    fi
    echo "adapter: Python 3.14+ required (found ${_colloid_py_shown}); install Homebrew python@3.14+ and put /opt/homebrew/bin ahead of /usr/bin on PATH" >&2
    exit 2
  fi
fi

unset -f _colloid_py_ver _colloid_py_ge_314
unset _colloid_py_ver_found _colloid_py_ok _colloid_py_probe _colloid_py_after _colloid_py_dir _colloid_py_shown
