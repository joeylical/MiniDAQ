"""
MiniDAQ Binary Protocol — Common packing / parsing utilities.

References:
    design/minidaq/27-binary-protocol-layering.md
    design/minidaq/28-command-definitions.md

Byte order: little-endian for all multi-byte fields.
seq starts from 1.
"""

import random
import struct
from dataclasses import dataclass

# ---------------------------------------------------------------------------
# CMD constants  (doc 28)
# ---------------------------------------------------------------------------

# Telemetry
CMD_TEMP_C_X100              = 0x1000  # no message_id
CMD_TEMP_C_X100_WITH_ID      = 0x1002
CMD_HUMIDITY_RH_X100_WITH_ID = 0x1004
CMD_WIFI_RSSI_DBM_WITH_ID    = 0x1006
CMD_BATTERY_MV_WITH_ID       = 0x1008
CMD_TELEMETRY_BLOB_WITH_ID   = 0x100A

# Status
CMD_DEVICE_STATUS_WITH_ID    = 0x2000
CMD_LINK_STATUS_WITH_ID      = 0x2002
CMD_RESOURCE_STATUS_WITH_ID  = 0x2004

# Control
CMD_SET_SAMPLE_INTERVAL_REQ  = 0x3000
CMD_SET_SAMPLE_INTERVAL_ACK  = 0x3001
CMD_RESET_FAULT_REQ          = 0x3002
CMD_RESET_FAULT_ACK          = 0x3003
CMD_SET_OUTPUT_REQ           = 0x3004
CMD_SET_OUTPUT_ACK           = 0x3005

# Configuration
CMD_SET_REPORT_MODE_REQ      = 0x4000
CMD_SET_REPORT_MODE_ACK      = 0x4001
CMD_REQUEST_STATUS_ONCE_REQ  = 0x4002
CMD_REQUEST_STATUS_ONCE_ACK  = 0x4003

# Fault / Event / Alarm
CMD_FAULT_EVENT_WITH_ID      = 0x5000
CMD_ERROR_EVENT_WITH_ID      = 0x5002
CMD_ALARM_EVENT_WITH_ID      = 0x5004

# ---------------------------------------------------------------------------
# ACK codes  (doc 28, authoritative)
# ---------------------------------------------------------------------------

ACK_ACCEPTED       = 0x0000
ACK_EXECUTED       = 0x0001
ACK_BUSY           = 0x0002
ACK_UNSUPPORTED    = 0x0003
ACK_INVALID_PARAM  = 0x0004
ACK_SAFETY_REJECT  = 0x0005
ACK_TIMEOUT        = 0x0006
ACK_DEVICE_FAULT   = 0x0007
ACK_MALFORMED      = 0x0008

# ---------------------------------------------------------------------------
# Human-readable name tables
# ---------------------------------------------------------------------------

CMD_NAMES: dict[int, str] = {
    CMD_TEMP_C_X100:              "TEMP_C_X100",
    CMD_TEMP_C_X100_WITH_ID:      "TEMP_C_X100_WITH_ID",
    CMD_HUMIDITY_RH_X100_WITH_ID: "HUMIDITY_RH_X100_WITH_ID",
    CMD_WIFI_RSSI_DBM_WITH_ID:    "WIFI_RSSI_DBM_WITH_ID",
    CMD_BATTERY_MV_WITH_ID:       "BATTERY_MV_WITH_ID",
    CMD_TELEMETRY_BLOB_WITH_ID:   "TELEMETRY_BLOB_WITH_ID",
    CMD_DEVICE_STATUS_WITH_ID:    "DEVICE_STATUS_WITH_ID",
    CMD_LINK_STATUS_WITH_ID:      "LINK_STATUS_WITH_ID",
    CMD_RESOURCE_STATUS_WITH_ID:  "RESOURCE_STATUS_WITH_ID",
    CMD_SET_SAMPLE_INTERVAL_REQ:  "SET_SAMPLE_INTERVAL_REQ",
    CMD_SET_SAMPLE_INTERVAL_ACK:  "SET_SAMPLE_INTERVAL_ACK",
    CMD_RESET_FAULT_REQ:          "RESET_FAULT_REQ",
    CMD_RESET_FAULT_ACK:          "RESET_FAULT_ACK",
    CMD_SET_OUTPUT_REQ:           "SET_OUTPUT_REQ",
    CMD_SET_OUTPUT_ACK:           "SET_OUTPUT_ACK",
    CMD_SET_REPORT_MODE_REQ:      "SET_REPORT_MODE_REQ",
    CMD_SET_REPORT_MODE_ACK:      "SET_REPORT_MODE_ACK",
    CMD_REQUEST_STATUS_ONCE_REQ:  "REQUEST_STATUS_ONCE_REQ",
    CMD_REQUEST_STATUS_ONCE_ACK:  "REQUEST_STATUS_ONCE_ACK",
    CMD_FAULT_EVENT_WITH_ID:      "FAULT_EVENT_WITH_ID",
    CMD_ERROR_EVENT_WITH_ID:      "ERROR_EVENT_WITH_ID",
    CMD_ALARM_EVENT_WITH_ID:      "ALARM_EVENT_WITH_ID",
}

ACK_NAMES: dict[int, str] = {
    ACK_ACCEPTED:      "accepted",
    ACK_EXECUTED:      "executed",
    ACK_BUSY:          "busy",
    ACK_UNSUPPORTED:   "unsupported_cmd",
    ACK_INVALID_PARAM: "invalid_param",
    ACK_SAFETY_REJECT: "safety_rejected",
    ACK_TIMEOUT:       "timeout",
    ACK_DEVICE_FAULT:  "device_fault",
    ACK_MALFORMED:     "malformed_item",
}


def cmd_name(cmd: int) -> str:
    return CMD_NAMES.get(cmd, f"UNKNOWN(0x{cmd:04X})")


def ack_name(code: int) -> str:
    return ACK_NAMES.get(code, f"UNKNOWN(0x{code:04X})")


# ---------------------------------------------------------------------------
# message_id helpers
# ---------------------------------------------------------------------------

def random_boot_id() -> int:
    """Generate a random boot_id for sim / dev use (doc 26 fallback)."""
    return random.randint(1, 0xFFFF_FFFF)


def format_message_id(uptime_ms: int, boot_id: int, seq: int) -> str:
    """String form of message_id for logs: u<uptime_ms>-b<boot_id>-s<seq>."""
    return f"u{uptime_ms:010d}-b{boot_id:010d}-s{seq:010d}"


# ---------------------------------------------------------------------------
# Item packing — items produced by devices
#
# Binary layout (all little-endian):
#   Items WITH message_id:
#     cmd(H=u16) uptime_ms(I=u32) boot_id(I=u32) seq(I=u32) [body]
#   ACK items (reference acked request, no own message_id):
#     cmd(H=u16) acked_uptime_ms(I=u32) acked_boot_id(I=u32) acked_seq(I=u32) ack_code(H=u16) [extra]
# ---------------------------------------------------------------------------

_HDR_WITH_ID = "<HIII"   # cmd + uptime_ms + boot_id + seq → 14 bytes


def _pack_with_id(
    cmd: int,
    uptime_ms: int, boot_id: int, seq: int,
    body_fmt: str, *body_values: object,
) -> bytes:
    """Pack an application item that carries its own message_id."""
    header = struct.pack(_HDR_WITH_ID, cmd, uptime_ms, boot_id, seq)
    body   = struct.pack(body_fmt, *body_values) if body_fmt else b""
    return header + body


# --- Telemetry items --------------------------------------------------------

def pack_temp_c_x100_with_id(
    uptime_ms: int, boot_id: int, seq: int, temp_c: float,
) -> bytes:
    """TEMP_C_X100_WITH_ID (0x1002): value = temp_c * 100, i16."""
    return _pack_with_id(
        CMD_TEMP_C_X100_WITH_ID, uptime_ms, boot_id, seq,
        "<h", round(temp_c * 100),
    )


def pack_humidity_rh_x100_with_id(
    uptime_ms: int, boot_id: int, seq: int, rh: float,
) -> bytes:
    """HUMIDITY_RH_X100_WITH_ID (0x1004): value = rh% * 100, u16."""
    return _pack_with_id(
        CMD_HUMIDITY_RH_X100_WITH_ID, uptime_ms, boot_id, seq,
        "<H", round(rh * 100),
    )


def pack_wifi_rssi_dbm_with_id(
    uptime_ms: int, boot_id: int, seq: int, rssi_dbm: int,
) -> bytes:
    """WIFI_RSSI_DBM_WITH_ID (0x1006): value = rssi_dbm, i16."""
    return _pack_with_id(
        CMD_WIFI_RSSI_DBM_WITH_ID, uptime_ms, boot_id, seq,
        "<h", rssi_dbm,
    )


def pack_battery_mv_with_id(
    uptime_ms: int, boot_id: int, seq: int, mv: int,
) -> bytes:
    """BATTERY_MV_WITH_ID (0x1008): value = battery voltage in mV, u16."""
    return _pack_with_id(
        CMD_BATTERY_MV_WITH_ID, uptime_ms, boot_id, seq,
        "<H", mv,
    )


# --- Status items -----------------------------------------------------------

def pack_device_status_with_id(
    uptime_ms: int, boot_id: int, seq: int,
    mode: int, status_bits: int, fault_code: int,
) -> bytes:
    """DEVICE_STATUS_WITH_ID (0x2000): mode=u8, status_bits=u32, fault_code=u16.
    status_bits bit definitions pending (doc 28).
    """
    return _pack_with_id(
        CMD_DEVICE_STATUS_WITH_ID, uptime_ms, boot_id, seq,
        "<BIH", mode, status_bits, fault_code,
    )


# --- ACK items (reference the request's message_id, no own message_id) -----

def pack_set_sample_interval_ack(
    acked_uptime_ms: int, acked_boot_id: int, acked_seq: int,
    ack_code: int, effective_interval_ms: int,
) -> bytes:
    """SET_SAMPLE_INTERVAL_ACK (0x3001). Total: 20 bytes."""
    return struct.pack(
        "<HIIIHI",
        CMD_SET_SAMPLE_INTERVAL_ACK,
        acked_uptime_ms, acked_boot_id, acked_seq,
        ack_code, effective_interval_ms,
    )


def pack_reset_fault_ack(
    acked_uptime_ms: int, acked_boot_id: int, acked_seq: int,
    ack_code: int, fault_code: int,
) -> bytes:
    """RESET_FAULT_ACK (0x3003). Total: 18 bytes."""
    return struct.pack(
        "<HIIIHH",
        CMD_RESET_FAULT_ACK,
        acked_uptime_ms, acked_boot_id, acked_seq,
        ack_code, fault_code,
    )


def pack_set_output_ack(
    acked_uptime_ms: int, acked_boot_id: int, acked_seq: int,
    ack_code: int, channel: int, effective_value: int,
) -> bytes:
    """SET_OUTPUT_ACK (0x3005). Total: 21 bytes."""
    return struct.pack(
        "<HIIIHBi",
        CMD_SET_OUTPUT_ACK,
        acked_uptime_ms, acked_boot_id, acked_seq,
        ack_code, channel, effective_value,
    )


def pack_set_report_mode_ack(
    acked_uptime_ms: int, acked_boot_id: int, acked_seq: int,
    ack_code: int, report_mode: int,
) -> bytes:
    """SET_REPORT_MODE_ACK (0x4001). Total: 17 bytes."""
    return struct.pack(
        "<HIIIHB",
        CMD_SET_REPORT_MODE_ACK,
        acked_uptime_ms, acked_boot_id, acked_seq,
        ack_code, report_mode,
    )


# ---------------------------------------------------------------------------
# Item parsing — for incoming request items (received on 'down' topic)
#
# All request cmds carry message_id (uptime_ms/boot_id/seq).
# Layout after cmd(u16):
#   uptime_ms(u32) boot_id(u32) seq(u32) [body]
# ---------------------------------------------------------------------------

@dataclass
class RequestItem:
    cmd: int
    uptime_ms: int
    boot_id: int
    seq: int
    body: bytes

    @property
    def cmd_name(self) -> str:
        return cmd_name(self.cmd)


# cmd → (body_bytes_after_message_id, struct_fmt_for_body)
# body_bytes = -1 means variable-length (not parsed in sim)
_REQUEST_LAYOUTS: dict[int, tuple[int, str]] = {
    CMD_SET_SAMPLE_INTERVAL_REQ: (4, "<I"),    # interval_ms u32
    CMD_RESET_FAULT_REQ:         (2, "<H"),    # fault_code u16
    CMD_SET_OUTPUT_REQ:          (5, "<Bi"),   # channel u8 + value i32
    CMD_SET_REPORT_MODE_REQ:     (1, "<B"),    # report_mode u8
    CMD_REQUEST_STATUS_ONCE_REQ: (4, "<I"),    # mask u32
}

_HDR_REQUEST_SIZE = 2 + 4 + 4 + 4  # cmd + uptime_ms + boot_id + seq


def parse_request_items(payload: bytes) -> list[RequestItem]:
    """
    Parse an ApplicationPayload received on the 'down' topic.
    Returns a list of successfully parsed request items.
    Stops (does not raise) on malformed data.
    """
    items: list[RequestItem] = []
    offset = 0

    while offset < len(payload):
        # --- read cmd ---
        if offset + 2 > len(payload):
            break
        cmd, = struct.unpack_from("<H", payload, offset)
        offset += 2

        # --- read message_id fields ---
        if offset + 12 > len(payload):
            break
        uptime_ms, boot_id, seq = struct.unpack_from("<III", payload, offset)
        offset += 12

        # --- read body ---
        layout = _REQUEST_LAYOUTS.get(cmd)
        if layout is None:
            # Unknown cmd: consume 0 body bytes, still report the item
            items.append(RequestItem(cmd=cmd, uptime_ms=uptime_ms,
                                     boot_id=boot_id, seq=seq, body=b""))
            continue

        body_len, _ = layout
        if body_len < 0 or offset + body_len > len(payload):
            break

        body = payload[offset: offset + body_len]
        offset += body_len
        items.append(RequestItem(cmd=cmd, uptime_ms=uptime_ms,
                                 boot_id=boot_id, seq=seq, body=body))

    return items


def decode_request_body(item: RequestItem) -> dict:
    """Decode a request item's body into a dict of named fields."""
    layout = _REQUEST_LAYOUTS.get(item.cmd)
    if layout is None or not item.body:
        return {}
    _, fmt = layout
    values = struct.unpack(fmt, item.body)

    field_names: dict[int, list[str]] = {
        CMD_SET_SAMPLE_INTERVAL_REQ: ["interval_ms"],
        CMD_RESET_FAULT_REQ:         ["fault_code"],
        CMD_SET_OUTPUT_REQ:          ["channel", "value"],
        CMD_SET_REPORT_MODE_REQ:     ["report_mode"],
        CMD_REQUEST_STATUS_ONCE_REQ: ["mask"],
    }
    names = field_names.get(item.cmd, [])
    return dict(zip(names, values))
