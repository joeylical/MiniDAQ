#!/usr/bin/env python3
"""
MiniDAQ MQTT Device Simulator

Simulates 3 ESP32-like devices, each publishing binary ApplicationPayload
to MQTT topic  iot/devices/<device_id>/up
and responding to commands on  iot/devices/<device_id>/down.

Binary protocol: see design/minidaq/27-binary-protocol-layering.md
                      design/minidaq/28-command-definitions.md

Usage:
    python sim_mqtt_node.py [--broker HOST] [--port PORT] [--verbose]

Devices:
    esp32s3-mqtt-000001  TEMP + BATTERY + STATUS  every 2 s
    esp32s3-mqtt-000002  TEMP + WIFI_RSSI + STATUS  every 3 s
    esp32s3-mqtt-000003  HUMIDITY + BATTERY + STATUS  every 5 s
"""

import argparse
import logging
import math
import random
import struct
import sys
import threading
import time
from pathlib import Path

# ---------------------------------------------------------------------------
# Path setup so we can import common.protocol
# ---------------------------------------------------------------------------
sys.path.insert(0, str(Path(__file__).parent.parent))

import paho.mqtt.client as mqtt

from common.protocol import (
    # packing
    pack_temp_c_x100_with_id,
    pack_humidity_rh_x100_with_id,
    pack_wifi_rssi_dbm_with_id,
    pack_battery_mv_with_id,
    pack_device_status_with_id,
    pack_set_sample_interval_ack,
    pack_reset_fault_ack,
    pack_set_output_ack,
    pack_set_report_mode_ack,
    # parsing
    parse_request_items,
    decode_request_body,
    # constants
    CMD_SET_SAMPLE_INTERVAL_REQ,
    CMD_RESET_FAULT_REQ,
    CMD_SET_OUTPUT_REQ,
    CMD_SET_REPORT_MODE_REQ,
    ACK_ACCEPTED,
    ACK_UNSUPPORTED,
    # helpers
    random_boot_id,
    format_message_id,
    cmd_name,
    ack_name,
)

# ---------------------------------------------------------------------------
# Device mode constants (doc 22)
# ---------------------------------------------------------------------------
MODE_AUTO   = 0x00
MODE_MANUAL = 0x01
MODE_LOCKED = 0x02


# ---------------------------------------------------------------------------
# Sensor simulation helpers
# ---------------------------------------------------------------------------

def _noisy_sine(center: float, amplitude: float, period_s: float,
                noise_std: float, t: float) -> float:
    """Smooth sine wave with Gaussian noise."""
    base = center + amplitude * math.sin(2 * math.pi * t / period_s)
    return base + random.gauss(0, noise_std)


class SensorModel:
    """Per-device simulated sensor state."""

    def __init__(self, seed: int = 0) -> None:
        rng = random.Random(seed)
        self._temp_phase   = rng.uniform(0, 2 * math.pi)
        self._humid_phase  = rng.uniform(0, 2 * math.pi)
        # Start battery at a random level between 3.6 V and 4.1 V
        self._battery_mv   = rng.randint(3600, 4100)

    def temperature_c(self, t: float) -> float:
        return 25.0 + 5.0 * math.sin(2 * math.pi * t / 60 + self._temp_phase) \
               + random.gauss(0, 0.3)

    def humidity_rh(self, t: float) -> float:
        v = 60.0 + 10.0 * math.sin(2 * math.pi * t / 120 + self._humid_phase) \
            + random.gauss(0, 1.0)
        return max(0.0, min(100.0, v))

    def wifi_rssi_dbm(self) -> int:
        return -65 + random.randint(-8, 5)

    def battery_mv(self) -> int:
        # Slow discharge simulation (≈1 mV per call)
        self._battery_mv -= random.randint(0, 2)
        self._battery_mv = max(3000, self._battery_mv)
        return self._battery_mv + random.randint(-10, 10)


# ---------------------------------------------------------------------------
# SimDevice
# ---------------------------------------------------------------------------

SENSOR_FUNC = {
    "temp":      lambda dev, t: pack_temp_c_x100_with_id(
                     dev.uptime_ms(), dev.boot_id, dev.next_seq(),
                     dev.sensors.temperature_c(t)),
    "humidity":  lambda dev, t: pack_humidity_rh_x100_with_id(
                     dev.uptime_ms(), dev.boot_id, dev.next_seq(),
                     dev.sensors.humidity_rh(t)),
    "wifi_rssi": lambda dev, t: pack_wifi_rssi_dbm_with_id(
                     dev.uptime_ms(), dev.boot_id, dev.next_seq(),
                     dev.sensors.wifi_rssi_dbm()),
    "battery":   lambda dev, t: pack_battery_mv_with_id(
                     dev.uptime_ms(), dev.boot_id, dev.next_seq(),
                     dev.sensors.battery_mv()),
    "status":    lambda dev, t: pack_device_status_with_id(
                     dev.uptime_ms(), dev.boot_id, dev.next_seq(),
                     dev.mode, dev.status_bits, dev.fault_code),
}


class SimDevice:
    """
    A single simulated MQTT device.

    Publishes a multi-item binary ApplicationPayload every `interval_s`.
    Subscribes to the 'down' topic and responds to commands.
    """

    def __init__(
        self,
        device_id: str,
        sensor_types: list[str],
        interval_s: float,
        broker_host: str,
        broker_port: int,
        verbose: bool,
        seed: int = 0,
    ) -> None:
        self.device_id   = device_id
        self.sensor_types = sensor_types
        self.interval_s  = interval_s
        self.verbose     = verbose

        self.boot_id     = random_boot_id()
        self._seq        = 0
        self._seq_lock   = threading.Lock()
        self._start_mono = time.monotonic()

        self.sensors     = SensorModel(seed=seed)

        # Device state
        self.mode        = MODE_AUTO
        self.status_bits = 0x00000001   # bit 0 = running (definition pending)
        self.fault_code  = 0x0000

        self.up_topic    = f"iot/devices/{device_id}/up"
        self.down_topic  = f"iot/devices/{device_id}/down"

        self.log = logging.getLogger(device_id)

        # MQTT client
        self._client = mqtt.Client(
            mqtt.CallbackAPIVersion.VERSION2,
            client_id=f"sim-{device_id}",
        )
        self._client.on_connect    = self._on_connect
        self._client.on_disconnect = self._on_disconnect
        self._client.on_message    = self._on_message
        self._client.connect(broker_host, broker_port, keepalive=60)

    # ------------------------------------------------------------------
    # Sequence / timing helpers
    # ------------------------------------------------------------------

    def next_seq(self) -> int:
        with self._seq_lock:
            self._seq += 1
            return self._seq

    def uptime_ms(self) -> int:
        return int((time.monotonic() - self._start_mono) * 1000)

    # ------------------------------------------------------------------
    # MQTT callbacks
    # ------------------------------------------------------------------

    def _on_connect(self, client, userdata, flags, reason_code, properties):
        if reason_code == 0:
            self.log.info("Connected → subscribing %s", self.down_topic)
            client.subscribe(self.down_topic, qos=1)
        else:
            self.log.error("Connect failed: %s", reason_code)

    def _on_disconnect(self, client, userdata, flags, reason_code, properties):
        self.log.warning("Disconnected (rc=%s)", reason_code)

    def _on_message(self, client, userdata, msg):
        self._handle_down(msg.payload)

    # ------------------------------------------------------------------
    # Command handler
    # ------------------------------------------------------------------

    def _handle_down(self, payload: bytes) -> None:
        items = parse_request_items(payload)
        if not items:
            self.log.warning(
                "RX ← [%s] malformed or empty payload (%d bytes): %s",
                self.down_topic, len(payload), payload.hex(),
            )
            return

        for item in items:
            body_fields = decode_request_body(item)
            self.log.info(
                "RX ← cmd=%-30s mid=%s %s",
                item.cmd_name,
                format_message_id(item.uptime_ms, item.boot_id, item.seq),
                body_fields,
            )
            ack_payload = self._build_ack(item, body_fields)
            if ack_payload:
                self._client.publish(self.up_topic, ack_payload, qos=1)
                if self.verbose:
                    self.log.debug("TX → ACK %s bytes: %s",
                                   len(ack_payload), ack_payload.hex())

    def _build_ack(self, item, body_fields: dict) -> bytes | None:
        u, b, s = item.uptime_ms, item.boot_id, item.seq

        if item.cmd == CMD_SET_SAMPLE_INTERVAL_REQ:
            new_interval = body_fields.get("interval_ms", 0)
            if 100 <= new_interval <= 60_000:
                self.interval_s = new_interval / 1000.0
                self.log.info("Interval updated → %.1f s", self.interval_s)
                return pack_set_sample_interval_ack(u, b, s, ACK_ACCEPTED, new_interval)
            else:
                return pack_set_sample_interval_ack(u, b, s, ACK_ACCEPTED,
                                                    int(self.interval_s * 1000))

        elif item.cmd == CMD_RESET_FAULT_REQ:
            fc = body_fields.get("fault_code", 0)
            self.fault_code = 0x0000
            self.log.info("Fault reset (fault_code=0x%04X)", fc)
            return pack_reset_fault_ack(u, b, s, ACK_ACCEPTED, fc)

        elif item.cmd == CMD_SET_OUTPUT_REQ:
            ch  = body_fields.get("channel", 0)
            val = body_fields.get("value", 0)
            self.log.info("SET_OUTPUT channel=%d value=%d (sim: no physical output)", ch, val)
            return pack_set_output_ack(u, b, s, ACK_ACCEPTED, ch, val)

        elif item.cmd == CMD_SET_REPORT_MODE_REQ:
            mode = body_fields.get("report_mode", 0)
            self.log.info("SET_REPORT_MODE mode=0x%02X", mode)
            return pack_set_report_mode_ack(u, b, s, ACK_ACCEPTED, mode)

        else:
            self.log.warning("Unsupported cmd 0x%04X → no ACK", item.cmd)
            return None

    # ------------------------------------------------------------------
    # Telemetry publish loop
    # ------------------------------------------------------------------

    def _build_payload(self) -> bytes:
        t = time.monotonic() - self._start_mono
        parts = []
        for sensor in self.sensor_types:
            fn = SENSOR_FUNC.get(sensor)
            if fn:
                parts.append(fn(self, t))
        return b"".join(parts)

    def run(self) -> None:
        """Main loop — call from a dedicated thread."""
        self._client.loop_start()
        # Brief delay to let the MQTT connect callback fire
        time.sleep(0.5)

        while True:
            payload = self._build_payload()
            self._client.publish(self.up_topic, payload, qos=1)

            if self.verbose:
                self.log.debug(
                    "TX → %s  %d bytes  hex=%s",
                    self.up_topic, len(payload), payload.hex(),
                )
            else:
                self.log.info(
                    "TX → %s  %d bytes  seq=%d  boot_id=0x%08X",
                    self.up_topic, len(payload), self._seq, self.boot_id,
                )

            time.sleep(self.interval_s)


# ---------------------------------------------------------------------------
# Device configuration
# ---------------------------------------------------------------------------

DEVICE_CONFIGS = [
    {
        "device_id":    "esp32s3-mqtt-000001",
        "sensor_types": ["temp", "battery", "status"],
        "interval_s":   2.0,
        "seed":         1,
    },
    {
        "device_id":    "esp32s3-mqtt-000002",
        "sensor_types": ["temp", "wifi_rssi", "status"],
        "interval_s":   3.0,
        "seed":         2,
    },
    {
        "device_id":    "esp32s3-mqtt-000003",
        "sensor_types": ["humidity", "battery", "status"],
        "interval_s":   5.0,
        "seed":         3,
    },
]


# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

def main() -> None:
    parser = argparse.ArgumentParser(
        description="MiniDAQ MQTT device simulator (binary protocol)",
    )
    parser.add_argument("--broker", default="localhost",
                        help="MQTT broker host (default: localhost)")
    parser.add_argument("--port", type=int, default=1883,
                        help="MQTT broker port (default: 1883)")
    parser.add_argument("--verbose", "-v", action="store_true",
                        help="Print hex dump of every published payload")
    args = parser.parse_args()

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s  %(name)-28s  %(levelname)-7s  %(message)s",
        datefmt="%H:%M:%S",
    )

    log = logging.getLogger("sim")
    log.info("Connecting to MQTT broker %s:%d", args.broker, args.port)
    log.info("Starting %d simulated devices...", len(DEVICE_CONFIGS))

    threads = []
    for cfg in DEVICE_CONFIGS:
        dev = SimDevice(
            device_id    = cfg["device_id"],
            sensor_types = cfg["sensor_types"],
            interval_s   = cfg["interval_s"],
            broker_host  = args.broker,
            broker_port  = args.port,
            verbose      = args.verbose,
            seed         = cfg["seed"],
        )
        t = threading.Thread(
            target=dev.run,
            name=cfg["device_id"],
            daemon=True,
        )
        threads.append(t)
        t.start()
        log.info("  started: %s  sensors=%s  interval=%.1fs",
                 cfg["device_id"], cfg["sensor_types"], cfg["interval_s"])

    log.info("All devices running. Press Ctrl-C to stop.")
    try:
        while True:
            time.sleep(1)
    except KeyboardInterrupt:
        log.info("Stopping simulator.")


if __name__ == "__main__":
    main()
