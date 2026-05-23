#!/usr/bin/env bash
# MiniDAQ dev environment — start
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEVENV_DIR="${SCRIPT_DIR}/dev-env"

echo "[minidaq] Starting dev environment..."
docker compose -f "${DEVENV_DIR}/docker-compose.yml" up -d

echo ""
echo "[minidaq] Services:"
docker compose -f "${DEVENV_DIR}/docker-compose.yml" ps
echo ""
echo "[minidaq] Mosquitto broker: mqtt://localhost:1883"
echo "[minidaq] To run simulator: bash tools/start_sim.sh [--verbose] [--broker HOST]"
echo "[minidaq] To monitor:       mosquitto_sub -h localhost -t 'iot/devices/+/up' -v"
