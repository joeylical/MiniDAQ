#!/usr/bin/env bash
set -euo pipefail

IMAGE="${MINIDAQ_RPI_IMAGE:-minidaq/rpi-builder:latest}"
WORKDIR="${MINIDAQ_CONTAINER_WORKDIR:-/workspace}"
CARGO_REGISTRY_VOLUME="${MINIDAQ_CARGO_REGISTRY_VOLUME:-minidaq-cargo-registry}"
CARGO_GIT_VOLUME="${MINIDAQ_CARGO_GIT_VOLUME:-minidaq-cargo-git}"

if ! command -v docker >/dev/null 2>&1; then
  echo "error: docker is not installed or not in PATH" >&2
  exit 1
fi

run_flags=(
  --rm
  --init
  -v "$PWD:$WORKDIR"
  -v "$CARGO_REGISTRY_VOLUME:/opt/cargo/registry"
  -v "$CARGO_GIT_VOLUME:/opt/cargo/git"
  -w "$WORKDIR"
)
if [[ -t 0 && -t 1 ]]; then
  run_flags+=(-it)
fi

if [[ $# -eq 0 ]]; then
  docker run "${run_flags[@]}" "$IMAGE" bash
  exit $?
fi

docker run "${run_flags[@]}" "$IMAGE" bash -lc "$*"
