#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

ESP32_IMAGE="${MINIDAQ_ESP32_IMAGE:-espressif/idf:latest}"
STM32_IMAGE="${MINIDAQ_STM32_IMAGE:-hosseinm98/stm32-builder:latest}"
RPI_IMAGE="${MINIDAQ_RPI_IMAGE:-minidaq/rpi-builder:latest}"
BBB_IMAGE="${MINIDAQ_BBB_IMAGE:-minidaq/bbb-builder:latest}"
EXPECTED_REGISTRY_MIRROR="${MINIDAQ_DOCKER_REGISTRY_MIRROR:-https://wzhy5dy9.mirror.aliyuncs.com}"

usage() {
  cat <<EOF
Usage: $(basename "$0") <status|install|update|repair>

Commands:
  status   Check Docker and show builder image status.
  install  Pull/build missing images and skip images that already exist.
  update   Pull upstream images and rebuild local builder images with cache.
  repair   Force-pull upstream images and rebuild local builder images without cache.

Environment overrides:
  MINIDAQ_ESP32_IMAGE  Default: $ESP32_IMAGE
  MINIDAQ_STM32_IMAGE  Default: $STM32_IMAGE
  MINIDAQ_RPI_IMAGE    Default: $RPI_IMAGE
  MINIDAQ_BBB_IMAGE    Default: $BBB_IMAGE
  MINIDAQ_DEBIAN_MIRROR
  MINIDAQ_RUSTUP_DIST_SERVER
  MINIDAQ_RUSTUP_UPDATE_ROOT
  MINIDAQ_CARGO_REGISTRY
  MINIDAQ_DOCKER_BUILDKIT  Default from active.sh: 0
  MINIDAQ_DOCKER_REGISTRY_MIRROR  Expected Docker daemon mirror: $EXPECTED_REGISTRY_MIRROR

Tip:
  Run "source tools/active.sh" to enable PATH and mirror environment variables.
  Run "source tools/deactive.sh" to restore the previous shell environment.
  Configure Docker daemon registry mirror with:
    https://wzhy5dy9.mirror.aliyuncs.com
EOF
}

require_docker() {
  if ! command -v docker >/dev/null 2>&1; then
    echo "error: docker is not installed or not in PATH" >&2
    exit 1
  fi

  if ! docker info >/dev/null 2>&1; then
    echo "error: docker daemon is not available" >&2
    exit 1
  fi
}

show_registry_mirrors() {
  local mirrors

  mirrors="$(docker info --format '{{range .RegistryConfig.Mirrors}}{{println .}}{{end}}' 2>/dev/null || true)"

  if [[ -z "$mirrors" ]]; then
    echo "docker registry mirrors: none"
    echo "warning: expected Docker daemon mirror is not configured: $EXPECTED_REGISTRY_MIRROR" >&2
    return
  fi

  echo "docker registry mirrors:"
  echo "$mirrors" | sed 's/^/  /'

  if ! echo "$mirrors" | grep -Fxq "$EXPECTED_REGISTRY_MIRROR/"; then
    if ! echo "$mirrors" | grep -Fxq "$EXPECTED_REGISTRY_MIRROR"; then
      echo "warning: expected Docker daemon mirror is not configured: $EXPECTED_REGISTRY_MIRROR" >&2
    fi
  fi
}

show_builder_mode() {
  echo "docker buildkit: ${DOCKER_BUILDKIT:-default}"
  if [[ "${DOCKER_BUILDKIT:-}" == "1" ]]; then
    echo "warning: BuildKit is enabled; some registry mirrors return 403 for BuildKit metadata requests" >&2
  fi
}

image_exists() {
  docker image inspect "$1" >/dev/null 2>&1
}

show_image() {
  local name="$1"
  local image="$2"

  if image_exists "$image"; then
    local details
    details="$(docker image inspect --format '{{.Id}} created={{.Created}}' "$image")"
    echo "$name: present $image $details"
  else
    echo "$name: missing $image"
  fi
}

pull_missing() {
  local image="$1"

  if image_exists "$image"; then
    echo "skip: $image already exists"
  else
    echo "pull: $image"
    docker pull "$image"
  fi
}

build_missing() {
  local image="$1"
  local dockerfile="$2"

  if image_exists "$image"; then
    echo "skip: $image already exists"
  else
    echo "build: $image"
    docker_build "$image" "$dockerfile"
  fi
}

pull_current() {
  local image="$1"

  echo "pull: $image"
  docker pull "$image"
}

build_current() {
  local image="$1"
  local dockerfile="$2"

  echo "build: $image"
  docker_build "$image" "$dockerfile" --pull
}

repair_build() {
  local image="$1"
  local dockerfile="$2"

  echo "repair build: $image"
  docker_build "$image" "$dockerfile" --pull --no-cache
}

docker_build() {
  local image="$1"
  local dockerfile="$2"
  shift 2

  local args=("$@")
  if [[ -n "${MINIDAQ_DEBIAN_MIRROR:-}" ]]; then
    local debian_mirror
    debian_mirror="$(normalize_apt_mirror "$MINIDAQ_DEBIAN_MIRROR")"
    echo "apt mirror: $debian_mirror"
    args+=(--build-arg "DEBIAN_MIRROR=$debian_mirror")
  fi
  if [[ -n "${MINIDAQ_RUSTUP_DIST_SERVER:-}" ]]; then
    args+=(--build-arg "RUSTUP_DIST_SERVER=$MINIDAQ_RUSTUP_DIST_SERVER")
  fi
  if [[ -n "${MINIDAQ_RUSTUP_UPDATE_ROOT:-}" ]]; then
    args+=(--build-arg "RUSTUP_UPDATE_ROOT=$MINIDAQ_RUSTUP_UPDATE_ROOT")
  fi
  if [[ -n "${MINIDAQ_CARGO_REGISTRY:-}" ]]; then
    args+=(--build-arg "CARGO_REGISTRY=$MINIDAQ_CARGO_REGISTRY")
  fi

  DOCKER_BUILDKIT="${MINIDAQ_DOCKER_BUILDKIT:-0}" \
    docker build "${args[@]}" -f "$dockerfile" -t "$image" "$SCRIPT_DIR/docker"
}

normalize_apt_mirror() {
  local mirror="${1%/}"

  # The base Debian image may not have CA certificates yet. Keep apt bootstrap
  # mirrors on HTTP so apt-get update can install ca-certificates first.
  if [[ "$mirror" == https://* ]]; then
    mirror="http://${mirror#https://}"
  fi

  printf '%s\n' "$mirror"
}

status() {
  require_docker
  show_registry_mirrors
  show_builder_mode
  show_image "esp32" "$ESP32_IMAGE"
  show_image "stm32" "$STM32_IMAGE"
  show_image "rpi" "$RPI_IMAGE"
  show_image "bbb" "$BBB_IMAGE"
}

install() {
  require_docker
  pull_missing "$ESP32_IMAGE"
  pull_missing "$STM32_IMAGE"
  build_missing "$RPI_IMAGE" "$SCRIPT_DIR/docker/rpi-builder.Dockerfile"
  build_missing "$BBB_IMAGE" "$SCRIPT_DIR/docker/bbb-builder.Dockerfile"
}

update() {
  require_docker
  pull_current "$ESP32_IMAGE"
  pull_current "$STM32_IMAGE"
  build_current "$RPI_IMAGE" "$SCRIPT_DIR/docker/rpi-builder.Dockerfile"
  build_current "$BBB_IMAGE" "$SCRIPT_DIR/docker/bbb-builder.Dockerfile"
}

repair() {
  require_docker
  pull_current "$ESP32_IMAGE"
  pull_current "$STM32_IMAGE"
  repair_build "$RPI_IMAGE" "$SCRIPT_DIR/docker/rpi-builder.Dockerfile"
  repair_build "$BBB_IMAGE" "$SCRIPT_DIR/docker/bbb-builder.Dockerfile"
}

case "${1:-}" in
  status)
    status
    ;;
  install)
    install
    ;;
  update)
    update
    ;;
  repair)
    repair
    ;;
  -h|--help|help)
    usage
    ;;
  "")
    usage
    exit 1
    ;;
  *)
    echo "error: unknown command: $1" >&2
    usage >&2
    exit 1
    ;;
esac
