#!/usr/bin/env bash
# =============================================================================
# MiniDAQ Raspberry Pi Gateway - Setup Script
# =============================================================================
# Target: Raspberry Pi OS Lite (Bookworm / Bullseye, 64-bit recommended)
# Run as: sudo bash setup_gateway.sh
# =============================================================================

set -euo pipefail

# --------------------------------------------------------------------------- #
# Config
# --------------------------------------------------------------------------- #
MINIDAQ_USER="${SUDO_USER:-pi}"
MINIDAQ_HOME="/opt/minidaq"
MINIDAQ_LOG="/var/log/minidaq"
MINIDAQ_DATA="/var/lib/minidaq"
MOSQUITTO_CONF="/etc/mosquitto/conf.d/minidaq.conf"
UDEV_RULES="/etc/udev/rules.d/99-minidaq.rules"
LOGROTATE_CONF="/etc/logrotate.d/minidaq"

PYTHON_PACKAGES=(
    "pyserial>=3.5"
    "pymodbus>=3.6"
    "paho-mqtt>=2.0"
    "aiosqlite>=0.19"
    "pyyaml>=6.0"
    "uvicorn[standard]>=0.29"
    "fastapi>=0.111"
)

# --------------------------------------------------------------------------- #
# Helpers
# --------------------------------------------------------------------------- #
log()  { echo -e "\033[1;32m[SETUP]\033[0m $*"; }
warn() { echo -e "\033[1;33m[WARN ]\033[0m $*"; }
die()  { echo -e "\033[1;31m[ERROR]\033[0m $*" >&2; exit 1; }

require_root() {
    [[ $EUID -eq 0 ]] || die "This script must be run as root (sudo)."
}

confirm() {
    read -r -p "$1 [y/N] " resp
    [[ "${resp,,}" == "y" ]]
}

# --------------------------------------------------------------------------- #
# 0. Pre-flight checks
# --------------------------------------------------------------------------- #
require_root

log "MiniDAQ Gateway Setup"
log "Target user : ${MINIDAQ_USER}"
log "Install dir : ${MINIDAQ_HOME}"
echo

# --------------------------------------------------------------------------- #
# 1. System update
# --------------------------------------------------------------------------- #
log "Step 1/8 - Updating package lists..."
apt-get update -qq

# --------------------------------------------------------------------------- #
# 2. System packages
# --------------------------------------------------------------------------- #
log "Step 2/8 - Installing system packages..."
PACKAGES=(
    # MQTT broker
    mosquitto
    mosquitto-clients
    # SQLite
    sqlite3
    # Python runtime
    python3
    python3-pip
    python3-venv
    # Serial / RS485
    minicom
    # udev helpers
    udev
    # Logrotate
    logrotate
    # Misc utilities
    curl
    jq
    git
)
apt-get install -y --no-install-recommends "${PACKAGES[@]}"
log "System packages installed."

# --------------------------------------------------------------------------- #
# 3. Python virtual environment
# --------------------------------------------------------------------------- #
log "Step 3/8 - Creating Python virtual environment at ${MINIDAQ_HOME}/venv..."
mkdir -p "${MINIDAQ_HOME}"
python3 -m venv "${MINIDAQ_HOME}/venv"

log "Installing Python packages..."
"${MINIDAQ_HOME}/venv/bin/pip" install --upgrade pip --quiet
for pkg in "${PYTHON_PACKAGES[@]}"; do
    "${MINIDAQ_HOME}/venv/bin/pip" install --quiet "${pkg}"
    log "  installed: ${pkg}"
done

# --------------------------------------------------------------------------- #
# 4. Directory structure
# --------------------------------------------------------------------------- #
log "Step 4/8 - Creating runtime directories..."
install -d -m 755 \
    "${MINIDAQ_HOME}" \
    "${MINIDAQ_HOME}/config" \
    "${MINIDAQ_HOME}/collectors" \
    "${MINIDAQ_HOME}/rules" \
    "${MINIDAQ_DATA}" \
    "${MINIDAQ_DATA}/sqlite" \
    "${MINIDAQ_LOG}"

# SQLite database file (empty, schema applied by collector on first run)
touch "${MINIDAQ_DATA}/sqlite/minidaq.db"
chown -R "${MINIDAQ_USER}:${MINIDAQ_USER}" \
    "${MINIDAQ_HOME}" \
    "${MINIDAQ_DATA}" \
    "${MINIDAQ_LOG}"
log "Directories created."

# --------------------------------------------------------------------------- #
# 5. Mosquitto configuration
# --------------------------------------------------------------------------- #
log "Step 5/8 - Configuring Mosquitto..."
cat > "${MOSQUITTO_CONF}" <<'EOF'
# MiniDAQ Mosquitto configuration
listener 1883 localhost
allow_anonymous true

# Persistence
persistence true
persistence_location /var/lib/mosquitto/

# Logging — keep minimal on 1 GB Pi
log_dest syslog
log_type error
log_type warning

# Connection limits
max_connections 64
EOF

systemctl enable mosquitto
systemctl restart mosquitto
log "Mosquitto configured and started (localhost:1883)."

# --------------------------------------------------------------------------- #
# 6. udev rules (RS485 adapter + LoRa USB CDC)
# --------------------------------------------------------------------------- #
log "Step 6/8 - Installing udev rules..."
cat > "${UDEV_RULES}" <<'EOF'
# MiniDAQ udev rules
#
# RS485 USB adapter  → /dev/minidaq_rs485
# Adjust idVendor/idProduct to match your specific adapter.
# Common FTDI-based adapters: 0403:6001
# Common CH340-based adapters: 1a86:7523
SUBSYSTEM=="tty", ATTRS{idVendor}=="0403", ATTRS{idProduct}=="6001", \
    SYMLINK+="minidaq_rs485", MODE="0664", GROUP="dialout"

SUBSYSTEM=="tty", ATTRS{idVendor}=="1a86", ATTRS{idProduct}=="7523", \
    SYMLINK+="minidaq_rs485", MODE="0664", GROUP="dialout"

# ESP32-S3 LoRa gateway via USB CDC → /dev/minidaq_lora
# ESP32-S3 native USB (TinyUSB): 303a:1001
SUBSYSTEM=="tty", ATTRS{idVendor}=="303a", ATTRS{idProduct}=="1001", \
    SYMLINK+="minidaq_lora", MODE="0664", GROUP="dialout"
EOF

udevadm control --reload-rules
udevadm trigger
log "udev rules installed."

# Add MINIDAQ_USER to dialout group for serial access
usermod -aG dialout "${MINIDAQ_USER}"
log "User '${MINIDAQ_USER}' added to 'dialout' group."

# --------------------------------------------------------------------------- #
# 7. logrotate configuration
# --------------------------------------------------------------------------- #
log "Step 7/8 - Installing logrotate configuration..."
cat > "${LOGROTATE_CONF}" <<'EOF'
/var/log/minidaq/*.log {
    daily
    rotate 7
    compress
    delaycompress
    missingok
    notifempty
    create 0644 pi pi
    postrotate
        systemctl kill -s HUP minidaq-*.service 2>/dev/null || true
    endscript
}
EOF
log "logrotate configured (7-day retention, daily rotation)."

# --------------------------------------------------------------------------- #
# 8. Sample configuration file
# --------------------------------------------------------------------------- #
log "Step 8/8 - Writing sample gateway configuration..."
GATEWAY_CONFIG="${MINIDAQ_HOME}/config/gateway.yaml"
if [[ ! -f "${GATEWAY_CONFIG}" ]]; then
    cat > "${GATEWAY_CONFIG}" <<'EOF'
# MiniDAQ Gateway Configuration
# Edit before starting services.

gateway:
  id: "rpi-gateway-001"
  log_level: "INFO"

modbus:
  enabled: true
  port: "/dev/minidaq_rs485"
  baudrate: 9600
  parity: "N"
  stopbits: 1
  bytesize: 8
  timeout_s: 1.0
  poll_interval_s: 1.0
  devices:
    - slave_id: 1
      device_id: "stm32-daq-001"
      device_type: "pump_station"

mqtt:
  enabled: true
  broker: "localhost"
  port: 1883
  client_id: "minidaq-collector"
  subscribe_topics:
    - "iot/devices/+/up"
    - "iot/devices/+/ota"
    - "minidaq/can/telemetry"
    - "minidaq/can/alerts"
    - "minidaq/lora/telemetry"
    - "minidaq/lora/status"

lora_cdc:
  enabled: true
  port: "/dev/minidaq_lora"
  baudrate: 115200

sqlite:
  path: "/var/lib/minidaq/sqlite/minidaq.db"
  batch_size: 50
  flush_interval_s: 5.0
  max_queue: 2000

backend:
  enabled: false
  url: "http://localhost:8000"
  upload_interval_s: 10.0
  retry_max: 5
  retry_backoff_s: 2.0

rules:
  path: "/opt/minidaq/rules/rules.yaml"

health:
  check_interval_s: 30
EOF
    chown "${MINIDAQ_USER}:${MINIDAQ_USER}" "${GATEWAY_CONFIG}"
    log "Sample config written to ${GATEWAY_CONFIG}"
else
    warn "Config already exists, skipping: ${GATEWAY_CONFIG}"
fi

# --------------------------------------------------------------------------- #
# Done
# --------------------------------------------------------------------------- #
echo
log "======================================================"
log " MiniDAQ Gateway setup complete."
log "======================================================"
echo
echo "  Next steps:"
echo "  1. Plug in USB-RS485 adapter and LoRa USB-CDC device."
echo "  2. Verify symlinks:  ls -l /dev/minidaq_*"
echo "  3. Adjust Modbus slave IDs in: ${GATEWAY_CONFIG}"
echo "  4. Deploy collector and service files (see src/rpi/)."
echo "  5. Log out and back in (or reboot) for dialout group to take effect."
echo
warn "A reboot is recommended after first-time setup."
