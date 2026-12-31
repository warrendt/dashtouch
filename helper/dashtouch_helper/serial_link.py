"""Port discovery and line framing.

DTR must be asserted before opening or the ESP32-S3's native USB CDC
stays completely silent — the board looks dead. Hard-won; don't remove.
"""
from __future__ import annotations

from dataclasses import dataclass
import hashlib
import os
from pathlib import Path
import re
import tempfile

import serial
import serial.tools.list_ports

BAUD = 115200
# esp32:esp32:esp32s3, variants/esp32s3/pins_arduino.h (core 3.3.13).
NATIVE_USB = (0x303A, 0x1001)


class AmbiguousPortError(Exception):
    pass


@dataclass(frozen=True)
class UsbPort:
    device: str
    label: str
    # Stable across a re-enumeration onto a new /dev node, where the board
    # reports a serial number. Used to find the same board again after a
    # reset renames its port.
    identity: tuple
    serial_number: str | None = None
    bootloader: bool = False


def usb_ports() -> list[UsbPort]:
    """USB serial ports a dashtouch could be on, with a name for each.

    The ESP32-S3 ROM and the application share a VID/PID. Keep the ROM in
    the flash picker but exclude its known debug interface at runtime.
    """
    out = []
    for p in serial.tools.list_ports.comports():
        if (not p.device.startswith('/dev/cu.usbmodem') or
                (getattr(p, 'vid', None), getattr(p, 'pid', None)) != NATIVE_USB):
            continue
        product = getattr(p, 'product', None) or ''
        label = ' '.join(x for x in (getattr(p, 'manufacturer', None), product) if x)
        raw = getattr(p, 'serial_number', None) or ''
        serial_id = raw.replace(':', '').upper() if re.fullmatch(
            r'(?:[0-9a-fA-F]{12}|(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2})', raw) else None
        identity = (*NATIVE_USB, serial_id or raw or getattr(p, 'location', None) or p.device)
        out.append(UsbPort(p.device, label or getattr(p, 'description', None) or '', identity,
                           serial_id, product.casefold() == 'usb jtag/serial debug unit'))
    return out


def runtime_ports() -> list[UsbPort]:
    return [p for p in usb_ports() if not p.bootloader]


def select_port(ports: list[UsbPort], preferred: str | None = None) -> UsbPort | None:
    if len(ports) <= 1:
        return ports[0] if ports else None
    matches = [p for p in ports if preferred and p.serial_number == preferred]
    if len(matches) == 1:
        return matches[0]
    raise AmbiguousPortError('several boards found; no unique previously paired board')


def find_port() -> str | None:
    choice = select_port(runtime_ports())
    return choice.device if choice else None


class BoardPreference:
    """A routing hint learned from verified events, never proof of pairing.

    Scope the file to the account, and the opaque hint to this pairing key.
    Rotating the key invalidates the hint. No raw key, USB serial or port path
    is persisted. Device authentication still runs on every match.
    """

    def __init__(self, account: str):
        name = 'verified-usb-' + hashlib.sha256(account.encode()).hexdigest()
        self.path = Path.home() / '.dashtouch' / name
        try:
            self._hint = self.path.read_bytes() if self.path.is_file() and not self.path.is_symlink() else None
        except OSError:
            self._hint = None

    @staticmethod
    def _tag(key: bytes, serial_id: str) -> bytes:
        return hashlib.sha256(b'Dashtouch USB preference\0' + key + serial_id.encode('ascii')).digest()

    def preferred(self, ports: list[UsbPort], key: bytes | None) -> str | None:
        if not key or not self._hint:
            return None
        return next((p.serial_number for p in ports if p.serial_number and
                     self._tag(key, p.serial_number) == self._hint), None)

    def remember(self, serial_id: str, key: bytes, verified: bool) -> None:
        tag = self._tag(key, serial_id)
        if (self._hint == tag) == verified:
            return
        self._hint = tag if verified else None
        try:
            if not verified:
                self.path.unlink(missing_ok=True)
                return
            self.path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            with tempfile.NamedTemporaryFile(dir=self.path.parent, delete=False) as file:
                try:
                    file.write(tag)
                    file.flush()
                    os.replace(file.name, self.path)
                finally:
                    Path(file.name).unlink(missing_ok=True)
        except OSError:
            # A read-only home must not interrupt a verified match.
            pass


def open_port(port: str) -> serial.Serial:
    s = serial.Serial()
    s.port = port
    s.baudrate = BAUD
    s.timeout = 0.2
    s.dtr = True
    s.rts = False
    s.open()
    return s


def read_line(ser) -> str | None:
    raw = ser.readline()
    if not raw:
        return None
    # A readline timeout may return a prefix. Never approve that prefix or
    # normalise extra whitespace into a valid challenge.
    if not raw.endswith(b"\n"):
        return "CHECK" if raw.lstrip().upper().startswith(b"CHECK") else "ERR incomplete_frame"
    return raw[:-1].removesuffix(b"\r").decode("utf-8", "replace")
