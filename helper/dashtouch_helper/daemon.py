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
        self._preference = serial_link.BoardPreference(serial_number)
        self._usb_serial = None
        self._next_discovery = 0.0
        self.pairing_key = None
        self._password = None
        self._creds_loaded_at = 0.0
        self._credentials_lock = threading.Lock()
        self._probe = safety_gate.native_probe
        self._clock = time.monotonic
        self._pause_requested = False
        self._write_epoch = 0
        self._identify_deadline = 0.0
        self._legacy_typing_until = 0.0
        self._touch_inflight = False
        self._touch_started = None
        self._discard_ev = False
        self._pending = None
        # Tolerant: a fresh checkout (or a setup that never finished) has
        # nothing in the Keychain yet. Run anyway — health() surfaces the
        # gap instead of the process refusing to start.
        self._refresh_credentials()
        self._last_counter = 0
        self._ser = None
        self._write_lock = threading.Lock()
        self._events_lock = threading.Lock()
        self._diagnostic_lock = threading.Lock()
        self._diagnostic_reply = threading.Event()
        self._diagnostic_expected = None
        self._pairing_confirmed = False
        self._identify_stop = False
        self.events: list[dict] = []
        self.pending_label = None
        # Set only by a click on the page's "check for updates" button
        # (POST /api/check-update); never populated automatically. Kept
        # in memory only — not persisted, doesn't survive a restart — so
        # /api/status can hand it back to the page without re-fetching.
        self.last_update_check = None
        self.state = {"connected": False, "identify": None, "last_line": "", "sensor": "unknown",
                      "fw": "unknown", "enroll_stage": "", "cap": "",
                      "slots_used": [], "event_seq": 0, "hmac_failures": 0, "pairing_issue": None,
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
                      "port_problem": None, "preferred_board": False}

    # -- connection lifecycle -----------------------------------------------
    def _on_connect(self) -> None:
        """New serial session: counter restarts per protocol.md replay rules.
        Event seq is NOT reset — it's monotonic across reconnects so the web page's
        polling logic remains simple."""
        with self._write_lock:
            self._reset_identify_locked()
            self._last_counter = 0
            self._pending = None
            self.pending_label = None
            # A new USB session can be a different board on the same port.
            self._pairing_confirmed = False
            self.state.update(connected=True, paused=False, last_match=None, match_denial=None,
                              gate=False, last_line="", enroll_stage="", settings=None,
                              slots_used=[], cap="", sensor="unknown", fw="unknown", hmac_failures=0)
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
        # A status poll must not queue behind other slow Keychain calls.
        if not self._credentials_lock.acquire(timeout=0.1):
            return False
        try:
            return self._refresh_locked()
        finally:
            self._credentials_lock.release()

    @keychain.bounded_reads()
    def _refresh_locked(self):
        now = time.time()
        if self._creds_loaded_at and now - self._creds_loaded_at < self._CREDENTIAL_TTL:
            return self.pairing_key is not None and self._password is not None
        try:
            key = keychain.get_pairing_key(self.serial_number)
            if key != self.pairing_key:
                self._pairing_confirmed = False
            self.pairing_key = key
            self._password = keychain.get_password(self.serial_number)
        except keychain.KeychainError:
            self.pairing_key = None
            self._password = None
            self._pairing_confirmed = False
        self._creds_loaded_at = now
        return self.pairing_key is not None and self._password is not None

    def _deny(self, reason):
        self._pending = None
        if self.state["match_denial"]:
            return
        self.state.update(last_match=None, match_denial=reason)
        self.log_event("helper", f"Typing blocked: {reason}")
        print(f"Typing blocked: {reason}", flush=True)

    def _end_identify_locked(self):
        # Firmware emits TOUCH then EV. A queued EV still belongs to the old
        # session even if a client cancels or the idle loop expires it first.
        self._discard_ev = True
        self.state["identify"] = None
        self._write_epoch += 1

    def _reset_identify_locked(self):
        self._end_identify_locked()
        self._touch_started = None
        self._pairing_confirmed = False
        self.state.update(hmac_failures=0, pairing_issue=None)
        self._identify_stop = False
        self._touch_inflight = self._discard_ev = False
        self._legacy_typing_until = 0.0

    def _expire_identify_locked(self):
        if self.state["identify"] and self._clock() >= self._identify_deadline:
            self._end_identify_locked()

    def identify_status(self):
        with self._write_lock:
            self._expire_identify_locked()
            return self.state["identify"]

    def identify(self, action, session_id):
        with self._write_lock:
            self._expire_identify_locked()
            active = self.state["identify"]
            if action == "cancel":
                if not active or active["id"] != session_id:
                    return False
                self._end_identify_locked()
                return True
            if (action != "start" or active or not self.state["connected"] or self._ser is None
                    or self._diagnostic_lock.locked() or self._paused() or self._pending
                    or self._clock() < self._legacy_typing_until
                    or self.pending_label or self.state["enroll_stage"].startswith(("ENROLL_WAIT", "ENROLL_REMOVE"))):
                return False
            self._write_epoch += 1
            self._discard_ev = self._touch_inflight
            self._identify_deadline = self._clock() + 30.0
            self.state.update(identify={"id": session_id, "state": "waiting"}, last_match=None)
            return True

    def _expire(self):
        with self._write_lock:
            self._expire_identify_locked()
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

    def _refuse_locked(self, reason, session=None):
        """Close only a real TOUCH exchange. Never send a typing reply on failure."""
        if (session and session is self.state['identify'] and session['state'] == 'waiting'):
            self.state['identify'] = dict(session, state=reason)
        if reason == 'unpaired':
            self._pairing_confirmed = False
            self.state['pairing_issue'] = 'mismatch'
        self._deny(reason)
        if self._touch_inflight:
            self._touch_inflight = False
            self._write_locked('STOP')

    @keychain.bounded_reads()
    def _match(self, line):
        with self._write_lock:
            epoch = self._write_epoch
            session = self.state["identify"]
            discard = self._discard_ev
            self._pending = None
            self.state["last_match"] = None
            started = self._touch_started if self._touch_inflight else None
        # Leave headroom inside the firmware's three-second initial deadline.
        def late():
            return started is not None and self._clock() - started >= 2.5

        def refuse(reason):
            with self._write_lock:
                self._refuse_locked(reason, session)

        # Identify only needs the pairing key. Never obtain a password for a scan.
        if not self._credentials_lock.acquire(timeout=0.25):
            return refuse('credentials')
        try:
            if session or discard:
                try:
                    key = (self.pairing_key if self.pairing_key and self._creds_loaded_at and
                           time.time() - self._creds_loaded_at < self._CREDENTIAL_TTL else
                           keychain.get_pairing_key(self.serial_number))
                except keychain.KeychainError:
                    return refuse('credentials')
            elif not self._refresh_locked():
                self.log_event("helper", "Mac-side setup is incomplete — run ./setup")
                return refuse('credentials')
            else:
                key, password = self.pairing_key, self._password
        finally:
            self._credentials_lock.release()
        try:
            ev = protocol.verify_ev(key, line, self._last_counter)
        except protocol.ProtocolError as exc:
            if exc.code == "hmac":
                with self._write_lock:
                    self.state["hmac_failures"] += 1
                    self.log_event("helper", "Pairing check failed")
                    self._refuse_locked('unpaired', session)
                    self.state['preferred_board'] = False
                if self._usb_serial:
                    self._preference.remember(self._usb_serial, key, False)
            return
        # The USB serial is a routing hint only after a verified EV, even
        # when typing is subsequently denied or this is an Identify scan.
        if self._usb_serial and self.pairing_key == key:
            self._preference.remember(self._usb_serial, key, True)
        with self._write_lock:
            self._last_counter = ev.counter
            self._pairing_confirmed = self.pairing_key == key
            self.state.update(hmac_failures=0, pairing_issue=None)
            self._expire_identify_locked()
            if late():
                return self._refuse_locked('timeout', session)
            if discard or session or epoch != self._write_epoch:
                if (not discard and session and session is self.state["identify"]
                        and session["state"] == "waiting" and 1 <= ev.slot <= 200):
                    self.state["identify"] = dict(session, state="matched", slot=ev.slot)
                self._identify_stop = self._write_locked("STOP") and bool(session or discard)
                self._touch_inflight = False
                return
            self.state.update(last_match=None, match_denial=None)
        if self._paused():
            return refuse("paused")
        identity, reason = safety_gate.sample(self._probe)
        if reason or self._paused():
            return refuse(reason or "paused")
        reply = protocol.encrypt_password(key, ev.nonce, password)
        _, reason = safety_gate.sample(self._probe, identity)
        with self._write_lock:
            if late():
                return self._refuse_locked('timeout')
            if reason or self._paused() or epoch != self._write_epoch:
                return self._refuse_locked(reason or ("paused" if self._paused() else "stopped"))
            self._touch_inflight = False
            deadline = self._clock() + 5.0
            if not self._write_locked(reply):
                return self._deny("stopped")
            if self.state["gate"]:
                self._pending = _Pending(ev.nonce, identity, deadline)
            else:
                # Older firmware has no CHECK exchange to mark active typing.
                self._legacy_typing_until = deadline
            self.state["last_match"] = {"slot": ev.slot, "score": ev.score}

    def diagnose(self, timeout=0.65):
        """Check the serial link and board's built-in test vectors on request."""
        if not self._diagnostic_lock.acquire(blocking=False):
            return None
        try:
            result = {'pong': False, 'selftest': False}
            link = self._ser
            for command, field, replies in [('PING', 'pong', ('PONG',)),
                                             ('SELFTEST', 'selftest', ('SELFTEST_OK', 'SELFTEST_FAIL'))]:
                with self._write_lock:
                    if (link is None or self._ser is not link or not self.state['connected']
                            or self._paused() or self._pending or self.state.get('identify')
                            or self.state['enroll_stage'].startswith(('ENROLL_WAIT', 'ENROLL_REMOVE'))):
                        return None
                    self._diagnostic_expected = replies
                    self._diagnostic_reply.clear()
                    self._write_epoch += 1
                    if not self._write_locked(command):
                        return None
                if not self._diagnostic_reply.wait(timeout) or self._ser is not link:
                    break
                result[field] = self._diagnostic_value == replies[0]
            return result
        finally:
            self._diagnostic_expected = None
            self._diagnostic_lock.release()

    # -- pure logic (unit-tested) ------------------------------------
    def handle_line(self, line: str) -> None:
        if self._identify_stop:
            self._identify_stop = False
            if line == 'ERR typing_stopped':
                # The deliberate STOP ends this match without typing. It isn't a failed login.
                self.state['last_line'] = ''
                self.log_event('device', 'Identify finished')
                return
        if line in ('PONG', 'SELFTEST_OK', 'SELFTEST_FAIL'):
            if line in (self._diagnostic_expected or ()):
                self._diagnostic_value = line
                self._diagnostic_expected = None
                self._diagnostic_reply.set()
                self.log_event('device', line)
            return
        if line.lstrip().upper().startswith("CHECK"):
            return self._check(line)
        if line.lstrip().upper().startswith("EV"):
            return self._match(line)
        if line in ("TOUCH", "NO_MATCH"):
            epoch = self._write_epoch
            with self._write_lock:
                crossed_boundary = epoch != self._write_epoch
                self._expire_identify_locked()
                session = self.state["identify"]
                self._touch_inflight = line == "TOUCH"
                self._touch_started = self._clock() if self._touch_inflight else None
                if self._touch_inflight:
                    self._discard_ev = crossed_boundary
                elif not crossed_boundary and session and session["state"] == "waiting":
                    self.state["identify"] = dict(session, state="no_match")
        elif line == "TYPED" or line.startswith("ERR "):
            with self._write_lock:
                self._legacy_typing_until = 0.0
                if line == 'ERR helper_timeout' and self._touch_inflight and not self.state['match_denial']:
                    # A missing/invalid frame is inconclusive, unlike a rejected signature.
                    self._touch_inflight = False
                    if self.state['pairing_issue'] != 'mismatch':
                        self.state['pairing_issue'] = 'timeout'
                    self._refuse_locked('timeout', self.state['identify'])
                self._touch_inflight = False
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
        elif line in ("TOUCH", "NO_MATCH") or line.startswith("ENROLL_"):
            self._pending = None
            self.state.update(last_match=None, match_denial=None, enroll_stage="")
        elif line == "TYPED" or line.startswith("BOOT "):
            self._pending = None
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
            with self._write_lock:
                self._reset_identify_locked()
                self.pending_label = None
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

        if self.state['pairing_issue'] == 'mismatch':
            pairing_ok = False
            pairing_state = "bad"
            pairing_detail = "This board isn't paired with this Mac. Pair it or plug in the paired board."
        elif self.pairing_key is None:
            pairing_ok, pairing_state, pairing_detail = False, 'bad', 'Key unavailable'
        elif self.state['pairing_issue'] == 'timeout':
            pairing_ok, pairing_state, pairing_detail = None, 'warn', 'Match timed out. Check the helper and retry.'
        elif connected and self._pairing_confirmed:
            pairing_ok, pairing_state, pairing_detail = True, 'ok', 'Paired'
        else:
            pairing_ok, pairing_state, pairing_detail = None, 'warn', 'Key configured · waiting for a verified match'
        rows.append({
            "id": "pairing",
            "label": "Pairing",
            "ok": pairing_ok,
            "state": pairing_state,
            "detail": pairing_detail,
            "verified": bool(connected and pairing_ok and self._pairing_confirmed),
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
        self._reset_identify_locked()
        self._pending = None
        self._ser = None
        self.state.update(connected=False, gate=False, last_match=None, preferred_board=False)
        self._usb_serial = None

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

    def send_command(self, line: str, *, pending_label=None) -> bool:
        if line.startswith(("PW", "CONTINUE", "STOP")):
            return False  # Match traffic has no general command path.
        with self._write_lock:
            self._expire_identify_locked()
            if self.state["identify"]:
                if line == "PAUSE 1":
                    # Naming must always be able to prevent typing.
                    self._end_identify_locked()
                elif line.startswith(("PAUSE ", "ENROLL ", "DELETE ", "SET ")):
                    return False
            if line.startswith("ENROLL "):
                self.pending_label = pending_label
                self.state["enroll_stage"] = ""
            if line in ("PAUSE 1", "PAUSE 0"):
                self._pause_requested = line == "PAUSE 1"
                if self._pending:
                    self._deny("paused")
            self.log_event("host", line)
            self._write_locked(line)
            # Evidence sampled before a competing serial write may be stale.
            self._write_epoch += 1
            return True

    def _find_port(self):
        self._usb_serial = None
        self.state['preferred_board'] = False
        ports = serial_link.runtime_ports()
        preferred = self._preference.preferred(ports, self.pairing_key)
        choice = serial_link.select_port(ports, preferred)
        if not choice:
            return None
        self._usb_serial = choice.serial_number
        self.state['preferred_board'] = len(ports) > 1
        return choice.device

    def _reselect_if_idle(self, current):
        # A second board can arrive while a spare is already connected. Do
        # not change endpoints during a touch, a command, or a naming lease.
        if self.port or self._clock() < self._next_discovery:
            return False
        self._next_discovery = self._clock() + 2
        epoch = self._write_epoch
        ports = serial_link.runtime_ports()
        preferred = self._preference.preferred(ports, self.pairing_key)
        try:
            selected = serial_link.select_port(ports, preferred)
        except serial_link.AmbiguousPortError:
            selected = None
        with self._write_lock:
            if (epoch != self._write_epoch or self._touch_inflight or self._pending or self._paused()
                    or self.state['identify'] or self.pending_label or self._diagnostic_lock.locked()
                    or self._clock() < self._legacy_typing_until
                    or self.state['enroll_stage'].startswith(('ENROLL_WAIT', 'ENROLL_REMOVE'))):
                return False
            if selected and selected.device == current and selected.serial_number == self._usb_serial:
                self.state['preferred_board'] = len(ports) > 1
                return False
            self._disconnect_locked()
            return True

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
                port = self.port or self._find_port()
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
                    msg = f"{e} — connect only the paired board and use Identify once"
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
                print(f"helper listening on {port}", flush=True)
                self.log_event("helper", f"helper listening on {port}")
                self._on_connect()
                self._next_discovery = self._clock() + 2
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
                    if line is None and self._reselect_if_idle(port):
                        ser.close()
                        break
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
