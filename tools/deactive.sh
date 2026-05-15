#!/usr/bin/env sh

if ! (return 0 2>/dev/null); then
  echo "error: source this script instead of executing it: source tools/deactive.sh" >&2
  exit 1
fi

_MINIDAQ_UNSET="__MINIDAQ_UNSET__"

_minidaq_restore_var() {
  _minidaq_var="$1"
  _minidaq_saved_var="MINIDAQ_PREV_${_minidaq_var}"
  eval "_minidaq_saved_value=\"\${${_minidaq_saved_var}-${_MINIDAQ_UNSET}}\""

  if [ "$_minidaq_saved_value" = "$_MINIDAQ_UNSET" ]; then
    unset "$_minidaq_var"
  else
    export "$_minidaq_var=$_minidaq_saved_value"
  fi

  unset "$_minidaq_saved_var"
}

if [ "${MINIDAQ_ACTIVE:-0}" != "1" ]; then
  echo "MiniDAQ build environment is not active"
  unset _MINIDAQ_UNSET
  unset -f _minidaq_restore_var 2>/dev/null || true
  return 0
fi

_minidaq_restore_var PATH
_minidaq_restore_var DOCKER_BUILDKIT
_minidaq_restore_var BUILDKIT_PROGRESS
_minidaq_restore_var MINIDAQ_DEBIAN_MIRROR
_minidaq_restore_var MINIDAQ_RUSTUP_DIST_SERVER
_minidaq_restore_var MINIDAQ_RUSTUP_UPDATE_ROOT
_minidaq_restore_var MINIDAQ_CARGO_REGISTRY

unset MINIDAQ_ACTIVE

echo "MiniDAQ build environment deactivated"

unset _MINIDAQ_UNSET
unset _minidaq_var
unset _minidaq_saved_var
unset _minidaq_saved_value
unset -f _minidaq_restore_var 2>/dev/null || true
