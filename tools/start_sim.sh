#!/usr/bin/env bash
# MiniDAQ — start MQTT device simulator
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SIM_DIR="${SCRIPT_DIR}/dev-env/sim"
VENV_DIR="${SIM_DIR}/.venv"

# --------------------------------------------------------------------------- #
# 1. Create venv and install dependencies (idempotent)
# --------------------------------------------------------------------------- #
if [[ ! -d "${VENV_DIR}" ]]; then
    echo "[sim] Creating virtual environment..."
    python3 -m venv "${VENV_DIR}"
fi

echo "[sim] Installing/checking dependencies..."
"${VENV_DIR}/bin/pip" install --quiet -r "${SIM_DIR}/requirements.txt"

# --------------------------------------------------------------------------- #
# 2. Parse optional args and forward to the sim script
# --------------------------------------------------------------------------- #
echo "[sim] Starting MQTT device simulator (Ctrl-C to stop)..."
echo ""
"${VENV_DIR}/bin/python" "${SIM_DIR}/mqtt/sim_mqtt_node.py" "$@"
