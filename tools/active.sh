#!/usr/bin/env sh

if ! (return 0 2>/dev/null); then
  echo "error: source this script instead of executing it: source tools/active.sh" >&2
  exit 1
fi

if [ -n "${ZSH_VERSION:-}" ]; then
  _MINIDAQ_ACTIVE_SCRIPT="${(%):-%x}"
elif [ -n "${BASH_SOURCE:-}" ]; then
  _MINIDAQ_ACTIVE_SCRIPT="${BASH_SOURCE}"
else
  _MINIDAQ_ACTIVE_SCRIPT="$0"
fi

_MINIDAQ_TOOLS_DIR="$(CDPATH= cd -- "$(dirname -- "$_MINIDAQ_ACTIVE_SCRIPT")" && pwd)"
_MINIDAQ_UNSET="__MINIDAQ_UNSET__"

_minidaq_save_var() {
  _minidaq_var="$1"
  eval "if [ \"\${${_minidaq_var}+x}\" = x ]; then export MINIDAQ_PREV_${_minidaq_var}=\"\${${_minidaq_var}}\"; else export MINIDAQ_PREV_${_minidaq_var}=\"${_MINIDAQ_UNSET}\"; fi"
}

if [ "${MINIDAQ_ACTIVE:-0}" != "1" ]; then
  _minidaq_save_var PATH
  _minidaq_save_var DOCKER_BUILDKIT
  _minidaq_save_var BUILDKIT_PROGRESS
  _minidaq_save_var MINIDAQ_DEBIAN_MIRROR
  _minidaq_save_var MINIDAQ_RUSTUP_DIST_SERVER
  _minidaq_save_var MINIDAQ_RUSTUP_UPDATE_ROOT
  _minidaq_save_var MINIDAQ_CARGO_REGISTRY
fi

case ":$PATH:" in
  *":$_MINIDAQ_TOOLS_DIR:"*) ;;
  *) export PATH="$_MINIDAQ_TOOLS_DIR:$PATH" ;;
esac

export DOCKER_BUILDKIT="${MINIDAQ_DOCKER_BUILDKIT:-0}"
export BUILDKIT_PROGRESS="${BUILDKIT_PROGRESS:-plain}"

export MINIDAQ_DEBIAN_MIRROR="${MINIDAQ_DEBIAN_MIRROR:-http://mirrors.tuna.tsinghua.edu.cn/debian}"
export MINIDAQ_RUSTUP_DIST_SERVER="${MINIDAQ_RUSTUP_DIST_SERVER:-https://mirrors.ustc.edu.cn/rust-static}"
export MINIDAQ_RUSTUP_UPDATE_ROOT="${MINIDAQ_RUSTUP_UPDATE_ROOT:-https://mirrors.ustc.edu.cn/rust-static/rustup}"
export MINIDAQ_CARGO_REGISTRY="${MINIDAQ_CARGO_REGISTRY:-sparse+https://mirrors.tuna.tsinghua.edu.cn/crates.io-index/}"
export MINIDAQ_ACTIVE=1

echo "MiniDAQ build environment active"
echo "tools added to PATH: $_MINIDAQ_TOOLS_DIR"
echo "Dockerfile mirrors enabled for Debian, rustup, and cargo"
echo "Docker build uses legacy builder: DOCKER_BUILDKIT=$DOCKER_BUILDKIT"
echo "Docker daemon registry mirror should be: https://wzhy5dy9.mirror.aliyuncs.com"
echo "Use: source $_MINIDAQ_TOOLS_DIR/deactive.sh"

unset _MINIDAQ_ACTIVE_SCRIPT
unset _MINIDAQ_TOOLS_DIR
unset _MINIDAQ_UNSET
unset _minidaq_var
unset -f _minidaq_save_var 2>/dev/null || true
