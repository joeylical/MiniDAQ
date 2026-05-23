#!/usr/bin/env bash
# MiniDAQ dev environment — stop
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEVENV_DIR="${SCRIPT_DIR}/dev-env"

echo "[minidaq] Stopping dev environment..."
docker compose -f "${DEVENV_DIR}/docker-compose.yml" down
echo "[minidaq] Done."
