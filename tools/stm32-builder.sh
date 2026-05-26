#!/usr/bin/env bash
set -euo pipefail

IMAGE="${MINIDAQ_STM32_IMAGE:-hosseinm98/stm32-builder:latest}"
WORKDIR="${MINIDAQ_CONTAINER_WORKDIR:-/workspace}"

if ! command -v docker >/dev/null 2>&1; then
  echo "error: docker is not installed or not in PATH" >&2
  exit 1
fi

run_flags=(--rm --init -v "$PWD:$WORKDIR" -w "$WORKDIR")
if [[ -t 0 && -t 1 ]]; then
  run_flags+=(-it)
fi

if [[ $# -eq 0 ]]; then
  docker run "${run_flags[@]}" "$IMAGE" bash
  exit $?
fi

docker run "${run_flags[@]}" "$IMAGE" bash -lc "$*"
