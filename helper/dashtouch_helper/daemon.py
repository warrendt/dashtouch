"""The long-running Mac-side half of Dashboard Touch.

Owns the serial port exclusively. Everything else (web UI, CLI) talks to
this process, never to the port directly.
"""
from __future__ import annotations

import os
import pathlib
import re
import sys
import threading
import time
from dataclasses import dataclass, field

from . import keychain, protocol, safety_gate, serial_link
from . import webui

DEFAULT_SERIAL = "68EE8F6E7390"


@dataclass(repr=False)
class _Pending:
    nonce: bytes
    identity: tuple[int, str]
    deadline: float
    seen: set[bytes] = field(default_factory=set)


class Daemon:
    # How long a cached password/pairing key is trusted before a match
    # forces a fresh Keychain read. Long enough that a touch doesn't shell
    # out to `security` on every poll; short enough that `dashtouch
    # password`/`dashtouch pairing` take effect within one blink of the
    # helper's ring, no restart required.
    _CREDENTIAL_TTL = 5.0

    def __init__(self, serial_number: str, port: str | None = None):
        self.serial_number = serial_number
        self.port = port
        self.pairing_key = None
        self._password = None
        self._creds_loaded_at = 0.0
        self._credentials_lock = threading.Lock()
        self._probe = safety_gate.native_probe
        self._clock = time.monotonic
        self._pause_requested = False
        self._write_epoch = 0
        self._pending = None
        # Tolerant: a fresh checkout (or a setup that never finished) has
        # nothing in the Keychain yet. Run anyway — health() surfaces the
        # gap instead of the process refusing to start.
        self._refresh_credentials()
        self._last_counter = 0
        self._ser = None
        self._write_lock = threading.Lock()
        self._events_lock = threading.Lock()
        self.events: list[dict] = []
        self.pending_label = None
        # Set only by a click on the page's "check for updates" button
        # (POST /api/check-update); never populated automatically. Kept
        # in memory only — not persisted, doesn't survive a restart — so
        # /api/status can hand it back to the page without re-fetching.
        self.last_update_check = None
        self.state = {"connected": False, "last_line": "", "sensor": "unknown",
                      "fw": "unknown", "enroll_stage": "", "cap": "",
                      "slots_used": [], "event_seq": 0, "hmac_failures": 0,
                      "last_match": None, "match_denial": None, "gate": False,
                      # None until a SETTINGS_OK reply is seen — the page
                      # renders "reading…" (or, if it never arrives, an
                      # old-firmware notice) rather than assuming a value.
                      "settings": None,
                      # True from a SET_OK fp_swap ... reboot_required reply
                      # until the next BOOT line. The firmware can't verify
                      # a pin-orientation change without a live UART
                      # re-init, and real hardware testing showed that
                      # in-place re-init isn't trustworthy — it can report
                      # success falsely. So health() must not assert the
                      # sensor is ok (or even definitively bad) while this
                      # is true; a power-cycle is the only way to know.
                      "fp_swap_reboot_required": False,
                      # Mirrors the firmware's transient PAUSE state (see
                      # docs/protocol.md). Updated from PAUSE_OK replies and
                      # STATUS_OK's paused= field; never persisted.
                      "paused": False,
                      # Why the board can't be picked out, while that's the
                      # case (currently: several usbmodem ports at once).
                      "port_problem": None}

    # -- connection lifecycle -----------------------------------------------
    def _on_connect(self) -> None:
        """New serial session: counter restarts per protocol.md replay rules.
        Event seq is NOT reset — it's monotonic across reconnects so the web page's
        polling logic remains simple."""
        self._last_counter = 0
        self.state["connected"] = True
        self._pending = None
        self.state.update(paused=False, last_match=None, match_denial=None, gate=False,
                          last_line="", enroll_stage="")
        self._pause_requested = False
        # A stale pause (page reload mid-naming, or this helper itself
        # restarting) must never survive a reconnect — clear it before
        # anything else so the sensor is guaranteed live again.
        self.send_command("PAUSE 0")
        self.send_command("STATUS")
        self.send_command("INDEX")
        self.send_command("SETTINGS")

    # -- activity log (backs the web UI's debug view) ------------------------
    def log_event(self, direction: str, text: str) -> None:
        """Append to the bounded in-memory event log; oldest entries drop first."""
        with self._events_lock:
            self.events.append({"t": time.time(), "dir": direction, "text": text})
            if len(self.events) > 400:
                del self.events[: len(self.events) - 400]

    # -- credentials (rotation-aware) ----------------------------------
    def _refresh_credentials(self) -> bool:
        """Re-read the pairing key and password from the Keychain if the
        cached copies are older than _CREDENTIAL_TTL (or have never been
        loaded). Called at construction and again at the moment a match
        needs them, so `dashtouch password`/`dashtouch pairing` take
        effect without a helper restart.

        On a Keychain read failure, both values are cleared to None —
        the same "setup incomplete" state a fresh checkout starts in —
        rather than silently trusting a stale cached secret. Returns
        True if both values are available after the call.
        """
        with self._credentials_lock:
            return self._refresh_locked()

    def _refresh_locked(self):
        now = time.time()
        if self._creds_loaded_at and now - self._creds_loaded_at < self._CREDENTIAL_TTL:
            return self.pairing_key is not None and self._password is not None
        try:
            self.pairing_key = keychain.get_pairing_key(self.serial_number)
            self._password = keychain.get_password(self.serial_number)
        except keychain.KeychainError:
            self.pairing_key = None
            self._password = None
        self._creds_loaded_at = now
        return self.pairing_key is not None and self._password is not None

    def _deny(self, reason):
        self._pending = None
        if self.state["match_denial"]:
            return
        self.state.update(last_match=None, match_denial=reason)
        self.log_event("helper", f"Typing blocked: {reason}")

    def _expire(self):
        with self._write_lock:
            if self._pending and self._clock() >= self._pending.deadline:
                self._deny("stopped")

    def _check(self, line):
        epoch = self._write_epoch
        pending = self._pending
        challenge = (bytes.fromhex(line[6:]) if re.fullmatch(r"CHECK [0-9a-f]{32}", line)
                     else None)
        reason = "stopped"
        if (pending and challenge and challenge not in pending.seen
                and self._clock() < pending.deadline and not self._paused()):
            _, reason = safety_gate.sample(self._probe, pending.identity)
        with self._write_lock:
            key = self.pairing_key
            if (reason or self._paused() or self._pending is not pending or epoch != self._write_epoch
                    or not key or self._clock() >= pending.deadline):
                self._deny(reason or "stopped")
                self._write_locked("STOP")
                return
            pending.seen.add(challenge)
            reply = protocol.continuation(key, pending.nonce, challenge)
            if self._clock() >= pending.deadline:
                self._deny("stopped")
                self._write_locked("STOP")
                return
            if not self._write_locked(reply):
                self._deny("stopped")

    def _paused(self):
        return self._pause_requested or self.state["paused"]

    def _match(self, line):
        epoch = self._write_epoch
        # health() can refresh concurrently. Verify and encrypt with one snapshot.
        with self._credentials_lock:
            if not self._refresh_locked():
                self.log_event("helper", "Mac-side setup is incomplete — run ./setup")
                return
            key, password = self.pairing_key, self._password
        try:
            ev = protocol.verify_ev(key, line, self._last_counter)
        except protocol.ProtocolError as exc:
            if exc.code == "hmac":
                self.state["hmac_failures"] += 1
                self.log_event("helper", "Pairing check failed")
            return
        self._last_counter = ev.counter
        self.state.update(last_match=None, match_denial=None)
        if self._paused():
            return self._deny("paused")
        identity, reason = safety_gate.sample(self._probe)
        if reason or self._paused():
            return self._deny(reason or "paused")
        reply = protocol.encrypt_password(key, ev.nonce, password)
        _, reason = safety_gate.sample(self._probe, identity)
        with self._write_lock:
            if reason or self._paused() or epoch != self._write_epoch:
                return self._deny(reason or ("paused" if self._paused() else "stopped"))
            deadline = self._clock() + 5.0
            if not self._write_locked(reply):
                return self._deny("stopped")
            if self.state["gate"]:
                self._pending = _Pending(ev.nonce, identity, deadline)
            self.state["last_match"] = {"slot": ev.slot, "score": ev.score}

    # -- pure logic (unit-tested) ------------------------------------
    def handle_line(self, line: str) -> None:
        if line.lstrip().upper().startswith("CHECK"):
            return self._check(line)
        if line.lstrip().upper().startswith("EV"):
            self._pending = None
            self.state["last_match"] = None
            return self._match(line)
        # Never echo unknown serial payloads into launchd, history or status.
        if line.startswith("ENROLL_FAIL"):
            line = "ENROLL_FAIL"
        elif line.startswith(("ENROLL_", "DELETE_")) and not re.fullmatch(
                r"ENROLL_WAIT_FINGER_[12]|ENROLL_REMOVE_FINGER|(?:ENROLL_OK|DELETE_OK|DELETE_FAIL) [0-9]{1,3}", line):
            return
        if line.startswith("ERR"):
            self._pending = None
            self.state["last_match"] = None
            if line == "ERR typing_stopped":
                self._deny("stopped")
            elif line not in ("ERR helper_timeout", "ERR bad_response", "ERR sensor_unreachable"):
                line = "ERR device"
        elif line == "TOUCH" or line.startswith("ENROLL_"):
            self._pending = None
            self.state.update(last_match=None, match_denial=None, enroll_stage="")
        elif line in ("NO_MATCH", "TYPED") or line.startswith("BOOT "):
            self._pending = None
            if line == "NO_MATCH":
                self.state["last_match"] = None
        elif line.startswith(("TOUCH", "TYPED", "NO_MATCH", "PW", "CONTINUE", "STOP")):
            if self._pending:
                self._deny("stopped")
            return
        # Event-type lines: update last_line and bump sequence number.
        # All other lines (BOOT, INDEX_OK, STATUS_OK, etc.) are logged but don't
        # update the "latest event" or trigger page re-renders.
        event_types = ("TOUCH", "TYPED", "NO_MATCH", "ERR ", "ENROLL_", "DELETE_")
        is_event = line.startswith(event_types)

        if is_event:
            self.state["last_line"] = line
            self.state["event_seq"] += 1

        if line.startswith("BOOT "):
            self.state.update(gate=False, last_line="", enroll_stage="", last_match=None, match_denial=None)
            self._last_counter = 0
            parts = line.split()
            if len(parts) >= 3 and re.fullmatch(r"[a-zA-Z0-9._-]{1,31}", parts[2]):
                self.state["fw"] = parts[2]
            # A real reboot is the only thing that has ever been shown to
            # bring the sensor back correctly after a pin-orientation
            # change — this is that reboot, so the "go verify with a
            # power-cycle" flag is now satisfied. The STATUS reply that
            # _on_connect() requests next carries the real, fresh reading.
            self.state["fp_swap_reboot_required"] = False
            self.send_command("STATUS")
            self.log_event("device", "BOOT")
        elif line.startswith(("ENROLL_", "DELETE_")):
            self.state["enroll_stage"] = line
            print(f"device: {line}")
            self.log_event("device", line)
            if line.startswith("ENROLL_OK"):
                # Save pending label if it matches this slot. A blank label
                # means the page's own naming step hasn't run yet (naming
                # happens after enrollment now) — leave the slot unlabeled
                # rather than writing an empty name.
                if self.pending_label and self.pending_label.get("label"):
                    # Extract slot from line: "ENROLL_OK <slot>"
                    parts = line.split()
                    if len(parts) >= 2:
                        try:
                            enrolled_slot = int(parts[1])
                            if self.pending_label["slot"] == enrolled_slot:
                                webui.save_label(enrolled_slot, self.pending_label["label"])
                        except (ValueError, IndexError):
                            pass
                self.pending_label = None
                self.send_command("INDEX")
            elif line.startswith("ENROLL_FAIL"):
                # Discard pending label on failure
                self.pending_label = None
                self.send_command("INDEX")
            elif line.startswith("DELETE_OK"):
                self.send_command("INDEX")
        elif line.startswith("STATUS_OK "):
            self.state["gate"] = "gate=1" in line.split()
            for tok in line.split():
                if tok in ("sensor=ok", "sensor=fail"):
                    self.state["sensor"] = tok.split("=", 1)[1]
                if re.fullmatch(r"fw=[a-zA-Z0-9._-]{1,31}", tok):
                    self.state["fw"] = tok.split("=", 1)[1]
                if re.fullmatch(r"cap=[0-9]{1,5}", tok):
                    self.state["cap"] = tok.split("=", 1)[1]
                if tok in ("paused=0", "paused=1"):
                    self.state["paused"] = tok.split("=", 1)[1] == "1"
            if self._pending and (self._paused() or not self.state["gate"]):
                self._deny("paused" if self._paused() else "stopped")
        elif line in ("PAUSE_OK 0", "PAUSE_OK 1"):
            self.log_event("device", line)
            with self._write_lock:
                if self._pending:
                    self._deny("paused")
                self.state["paused"] = line == "PAUSE_OK 1"
                if self.state["paused"]:
                    self._pause_requested = False
        elif line.startswith("INDEX_OK "):
            hex_str = line[len("INDEX_OK "):].strip()
            try:
                bitmap = bytes.fromhex(hex_str)
            except ValueError:
                return
            self.log_event("device", "INDEX_OK " + bitmap.hex())
            used = [b * 8 + i for b, byte in enumerate(bitmap) for i in range(8)
                    if byte >> i & 1]
            self.state["slots_used"] = sorted(s for s in used if 1 <= s <= 200)

            # Clean up orphan labels: drop any label for a slot not in slots_used and not pending
            labels_to_check = set(self.state["slots_used"])
            if self.pending_label:
                labels_to_check.add(self.pending_label["slot"])
            orphan_count = webui.prune_labels(labels_to_check)
            if orphan_count > 0:
                self.log_event("helper", f"tidied up {orphan_count} leftover name(s)")
        elif line.startswith("SETTINGS_OK "):
            self.log_event("device", "SETTINGS_OK")
            settings = {}
            for tok in line.split()[1:]:
                if "=" not in tok:
                    continue
                key, val = tok.split("=", 1)
                if key in ("press_enter", "fp_swap"):
                    settings[key] = val == "1"
                elif key in ("idle_color", "idle_style"):
                    try:
                        settings[key] = int(val)
                    except ValueError:
                        continue
            if {"idle_color", "idle_style", "press_enter", "fp_swap"} <= settings.keys():
                self.state["settings"] = settings
        elif line.startswith("SET_OK "):
            self.log_event("device", "SET_OK")
            parts = line.split()
            if len(parts) >= 3:
                key, val = parts[1], parts[2]
                current = dict(self.state["settings"] or {})
                if key in ("press_enter", "fp_swap"):
                    current[key] = val == "1"
                    self.state["settings"] = current
                    if key == "fp_swap":
                        # The firmware does NOT verify this live — real
                        # hardware testing showed an in-place UART re-init
                        # is unreliable and can report success falsely.
                        # Requesting a fresh STATUS here would just read
                        # back the same "can't trust it" state, so don't
                        # bother. Instead: forget whatever the sensor row
                        # said before (it described the OLD orientation,
                        # not this one) and require a power-cycle before
                        # health() will assert anything about the sensor
                        # again.
                        self.state["sensor"] = "unknown"
                        self.state["fp_swap_reboot_required"] = True
                elif key in ("idle_color", "idle_style"):
                    try:
                        current[key] = int(val)
                        self.state["settings"] = current
                    except ValueError:
                        pass
        elif is_event:
            print(f"device: {line}")
            self.log_event("device", line)

    # -- health snapshot (backs the web UI's Checkup list) -------------------
    def health(self) -> list[dict]:
        """Computed fresh on every call — cheap checks, no caching needed."""
        # Re-read the Keychain (TTL-cached, so at most once every few
        # seconds) rather than trusting whatever was cached at construction.
        # _refresh_credentials exists so `dashtouch pairing`/`password` take
        # effect without a helper restart; reading only the cached fields
        # here left the Checkup showing "Key missing" long after the key was
        # fixed, which sends people to re-run the very command that worked.
        self._refresh_credentials()
        connected = self.state["connected"]
        rows = []

        rows.append({
            "id": "device",
            "label": "Device",
            "ok": connected,
            "state": "ok" if connected else "bad",
            "detail": "Connected" if connected
                      else "More than one board is plugged in" if self.state["port_problem"]
                      else "Not connected",
            "fix": "help-not-connected",
        })

        if not connected:
            sensor_ok, sensor_state, sensor_detail = None, "off", "Can't check — connect the device first"
        elif self.state["fp_swap_reboot_required"]:
            # The orientation just changed and the firmware didn't (and
            # can't reliably) verify it live. Don't assert ok OR bad here —
            # both would be a guess dressed up as a fact.
            sensor_ok, sensor_state, sensor_detail = None, "warn", \
                "Pin orientation changed — power-cycle the device to check it"
        elif self.state["sensor"] == "ok":
            sensor_ok, sensor_state, sensor_detail = True, "ok", "Sensor's talking"
        else:
            sensor_ok, sensor_state, sensor_detail = False, "bad", "Not answering — check the wiring"
        rows.append({
            "id": "sensor",
            "label": "Sensor",
            "ok": sensor_ok,
            "state": sensor_state,
            "detail": sensor_detail,
            "fix": "help-no-purple",
        })

        password_ok = self._password is not None
        rows.append({
            "id": "password",
            "label": "Password",
            "ok": password_ok,
            "state": "ok" if password_ok else "bad",
            "detail": "In your Keychain" if password_ok
                      else "Not set up yet",
            "fix": "help-rotate",
        })

        n = self.state["hmac_failures"]
        if n > 0:
            pairing_ok = False
            pairing_state = "bad"
            pairing_detail = f"{n} rejected signatures — the gadget and this Mac disagree"
        elif self.pairing_key is not None:
            pairing_ok, pairing_state, pairing_detail = True, "ok", "Paired"
        else:
            pairing_ok, pairing_state, pairing_detail = False, "bad", "Key missing"
        rows.append({
            "id": "pairing",
            "label": "Pairing",
            "ok": pairing_ok,
            "state": pairing_state,
            "detail": pairing_detail,
            "fix": "help-pairing",
        })

        plist = pathlib.Path.home() / "Library" / "LaunchAgents" / "com.dashtouch.helper.plist"
        autostart_on = plist.exists()
        rows.append({
            "id": "autostart",
            "label": "Autostart",
            "ok": None,  # info row, never red — running by hand is a fine choice
            "state": "ok" if autostart_on else "off",
            "detail": "Starts at login" if autostart_on
                      else "Only while you run it by hand",
            "fix": "help-autostart",
        })

        return rows

    # -- I/O ----------------------------------------------------------
    def _disconnect_locked(self):
        self._pending = None
        self._ser = None
        self.state.update(connected=False, gate=False, last_match=None)

    def _write_locked(self, line):
        if self._ser is None:
            return False
        try:
            data = (line + "\n").encode()
            written = self._ser.write(data)
            if isinstance(written, int) and written != len(data):
                raise OSError("short write")
            self._ser.flush()
            return True
        except (OSError, serial_link.serial.SerialException):
            self._disconnect_locked()
            return False

    def send_command(self, line: str) -> None:
        if line.startswith(("PW", "CONTINUE", "STOP")):
            return  # Match traffic has no general command path.
        with self._write_lock:
            if line in ("PAUSE 1", "PAUSE 0"):
                self._pause_requested = line == "PAUSE 1"
                if self._pending:
                    self._deny("paused")
            self.log_event("host", line)
            self._write_locked(line)
            # Evidence sampled before a competing serial write may be stale.
            self._write_epoch += 1

    def run_forever(self) -> None:
        url = webui.start(self)
        if sys.stdout.isatty():
            print(f"web UI: {url}")
        else:
            # Not a terminal — almost certainly launchd, whose log file is
            # not private the way ~/.dashtouch/webui-url is. Never write
            # the token where a shared, world-readable log can pick it up.
            origin = url.split("?")[0]
            print(f"web UI: {origin}")
            print(f"(the full link, with your session token, is in {webui.URL_PATH})")
        while True:
            try:
                port = self.port or serial_link.find_port()
                if self.port and not pathlib.Path(self.port).exists():
                    # Pinned to a port that isn't there (board unplugged).
                    # Wait quietly, like an absent board, rather than
                    # failing to open it and logging every second.
                    port = None
            except serial_link.AmbiguousPortError as e:
                # Letting this escape crash-looped the helper under
                # launchd's KeepAlive until someone unplugged a board. Wait
                # it out like any other absence, and say why once rather
                # than every second.
                if self.state["port_problem"] != str(e):
                    msg = f"{e} — unplug the one that isn't Dashboard Touch"
                    print(msg, file=sys.stderr)
                    self.log_event("helper", msg)
                self.state["port_problem"] = str(e)
                port = None
            else:
                self.state["port_problem"] = None
            if port is None:
                self.state["connected"] = False
                time.sleep(1.0)
                continue
            try:
                with self._write_lock:
                    self._ser = serial_link.open_port(port)
                print(f"helper listening on {port}")
                self.log_event("helper", f"helper listening on {port}")
                self._on_connect()
                while True:
                    ser = self._ser
                    if ser is None:
                        # A write failure elsewhere (send_command) already
                        # dropped the port and marked us disconnected; stop
                        # reading here and let the outer loop look for the
                        # board again, instead of calling read_line(None).
                        break
                    line = serial_link.read_line(ser)
                    self._expire()
                    if line is not None:
                        try:
                            self.handle_line(line)
                        except Exception:
                            # A bug anywhere in handle_line must not kill
                            # the daemon — under launchd's KeepAlive an
                            # uncaught exception here is a crash-loop with
                            # no diagnostic. Log it and keep reading.
                            self._deny("stopped")
                            msg = "error handling device message"
                            print(msg, file=sys.stderr)
                            self.log_event("helper", msg)
            except (OSError, serial_link.serial.SerialException):
                with self._write_lock:
                    self._disconnect_locked()
                print("port lost; waiting for the board to come back...")
                self.log_event("helper", "port lost; waiting for the board to come back...")
                time.sleep(1.0)


PORT_ENV = "DASHTOUCH_SERIAL_PORT"


def main(serial_number: str = DEFAULT_SERIAL, port: str | None = None) -> None:
    """`port` pins the helper to one serial port; otherwise $DASHTOUCH_SERIAL_PORT
    (what the launch agent sets), otherwise it finds the board itself."""
    Daemon(serial_number, port or os.environ.get(PORT_ENV, "").strip() or None).run_forever()


if __name__ == "__main__":
    main()
