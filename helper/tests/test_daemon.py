import hashlib
import hmac as hmac_mod
import io
import json
import pathlib
import subprocess
import threading
import time
from unittest import mock

import pytest
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from dashtouch_helper import daemon, protocol

VECTORS = json.loads(
    (pathlib.Path(__file__).parents[2] / "docs" / "protocol-vectors.json").read_text()
)
KEY = bytes.fromhex(VECTORS["pairing_key"])
TERMINAL = "/System/Applications/Utilities/Terminal.app/Contents/MacOS/Terminal"


def approved():
    return True, 42, TERMINAL


def make_ev_line(key: bytes, nonce_hex: str, counter: int, slot: int, score: int) -> str:
    """Build a validly-signed EV line for tests that need a second touch
    (the fixture vector only covers one counter value)."""
    canonical = f"EV {nonce_hex} {counter} {slot} {score}".encode()
    mac = hmac_mod.new(key, canonical, hashlib.sha256).hexdigest()
    return f"EV {nonce_hex} {counter} {slot} {score} {mac}"


def decrypt_pw_line(key: bytes, nonce: bytes, pw_line: str) -> str:
    _, gcm_hex, ct_hex = pw_line.split(" ")
    response_key = protocol.derive_response_key(key, nonce)
    pt = AESGCM(response_key).decrypt(bytes.fromhex(gcm_hex), bytes.fromhex(ct_hex), None)
    return pt.decode()


class FakeSerial:
    def __init__(self):
        self.written = []

    def write(self, b):
        self.written.append(b)

    def flush(self):
        pass


def make_daemon():
    with mock.patch.object(daemon.keychain, "get_pairing_key", return_value=KEY), \
         mock.patch.object(daemon.keychain, "get_password", return_value="pw123"):
        d = daemon.Daemon("SER1")
    d._ser = FakeSerial()
    d._probe = approved
    return d


@pytest.mark.parametrize("sample", [(False, 42, TERMINAL), (True, 42, "/Chat"), None])
def test_denied_consumes_before_encryption(sample):
    d = make_daemon()
    d._probe = lambda: sample
    with mock.patch.object(protocol, "encrypt_password", wraps=protocol.encrypt_password) as encrypt:
        d.handle_line(VECTORS["ev_line"])
        d._probe = approved
        d.handle_line(VECTORS["ev_line"])
        assert not encrypt.called
    assert d._last_counter == VECTORS["counter"]
    assert not d._ser.written and d.state["last_match"] is None


def test_switch_after_encryption_prevents_write():
    d = make_daemon()
    d._probe = mock.Mock(side_effect=[approved(), approved(), (True, 43, TERMINAL)] * 2)
    d.handle_line(VECTORS["ev_line"])
    assert not d._ser.written and d.state["last_match"] is None


CHECK = "CHECK " + bytes(range(16, 32)).hex()
NEXT = "CHECK " + "aa" * 16


@pytest.mark.parametrize('change', ['pid', 'path', 'insecure'])
def test_passwords_unlock_rechecks_before_every_chunk_and_return(change):
    # Synthetic session and fixture key only. Even another approved process
    # cannot take over the original Passwords match.
    d = make_daemon()
    path = '/System/Applications/Passwords.app/Contents/MacOS/Passwords'
    d._probe = lambda: (True, 42, path)
    d.handle_line('STATUS_OK gate=1 paused=0')
    d.handle_line('TOUCH')
    d.handle_line(VECTORS['ev_line'])
    assert d._ser.written[-1].startswith(b'PW ')
    d.handle_line(CHECK)
    assert d._ser.written[-1].startswith(b'CONTINUE ')
    d._probe = lambda: (change != 'insecure', 43 if change == 'pid' else 42,
                        TERMINAL if change == 'path' else path)
    d.handle_line(NEXT)
    assert d._pending is None and d._ser.written[-1] == b'STOP\n'
    d._probe = lambda: (True, 42, path)
    d.handle_line('CHECK ' + 'bb' * 16)
    assert d._ser.written[-1] == b'STOP\n'


def pending():
    d = make_daemon()
    d._clock = mock.Mock(return_value=1.)
    d.pairing_key = bytes(range(32))
    d.handle_line("STATUS_OK gate=1 paused=0")
    d.handle_line(make_ev_line(d.pairing_key, bytes(range(16)).hex(), 1, 2, 3))
    return d


def test_continuation_vector_and_replay():
    d = pending()
    d.handle_line(CHECK)
    assert d._ser.written[-1] == b"CONTINUE d7d6c8777bb09947ee056bd9d40d3ca37fee873f3199deba4b8beca92e177981\n"
    d.handle_line(NEXT)
    assert d._ser.written[-1].startswith(b"CONTINUE ")
    d.handle_line(CHECK)
    d.handle_line("CHECK " + "bb" * 16)
    assert d._ser.written[-2:] == [b"STOP\n"] * 2


@pytest.mark.parametrize("line", ["BOOT dashtouch v proto=1", "TOUCH", "TYPED", "ERR bad_response",
    "EV invalid", "PAUSE_OK 1", "PAUSE_OK 0", "STATUS_OK paused=1 gate=1", "CHECK", "CHECK z",
    "CHECK " + "AB" * 16, NEXT + "0", NEXT + " extra", "CHECK  " + "aa" * 16])
def test_pending_revoked(line):
    d = pending()
    d.handle_line(line)
    if line.startswith("CHECK"):
        assert d._ser.written[-1] == b"STOP\n"
    d.handle_line(CHECK)
    assert d._ser.written[-1] == b"STOP\n"


def test_fixed_deadline_and_idle_expiry():
    d = pending()
    d._clock.return_value = 5.99
    d.handle_line(CHECK)
    assert d._ser.written[-1].startswith(b"CONTINUE ")
    d._clock.return_value = 6.
    d.handle_line(NEXT)
    assert d._ser.written[-1] == b"STOP\n"
    d = pending()
    d._clock.return_value = 6.
    d._expire()
    assert d._pending is None and d.state["last_match"] is None


@pytest.mark.parametrize("change", ["pause", "expiry", "pid", "secure", "path"])
def test_change_during_check_stops_permanently(change):
    d = pending()
    def switch():
        if change == "pause":
            d.send_command("PAUSE 1")
        if change == "expiry":
            d._clock.return_value = 6.
        return change != "secure", 43 if change == "pid" else 42, (
            "/System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow"
            if change == "path" else TERMINAL)
    d._probe = switch
    d.handle_line(CHECK)
    d._probe = approved
    d.handle_line(NEXT)
    assert d._ser.written[-2:] == [b"STOP\n"] * 2 and d.state["last_match"] is None


def test_pause_before_ack_and_auto_resume():
    d = make_daemon()
    d.send_command("PAUSE 1")
    d.handle_line("STATUS_OK paused=0 gate=1")
    d.handle_line(VECTORS["ev_line"])
    assert d._ser.written == [b"PAUSE 1\n"]
    d.handle_line("PAUSE_OK 1")
    d.handle_line("PAUSE_OK 0")
    d.handle_line(make_ev_line(KEY, VECTORS["nonce"], d._last_counter + 1, 2, 3))
    assert d._ser.written[-1].startswith(b"PW ")


def test_old_board_and_reconnect_have_no_pending_authority():
    d = pending()
    d._on_connect()
    d.handle_line(CHECK)
    assert d._ser.written[-1] == b"STOP\n"
    d.handle_line(make_ev_line(d.pairing_key, VECTORS["nonce"], 2, 2, 3))
    assert d._ser.written[-1].startswith(b"PW ") and d._pending is None
    d.handle_line("STATUS_OK gate=1")
    d.handle_line(NEXT)
    assert d._ser.written[-1] == b"STOP\n"


@pytest.mark.parametrize("suffix", [b"", b" \n", b"\t\r\n"])
def test_serial_partial_or_padded_challenge_cannot_approve(suffix):
    d = pending()
    d._ser.readline = lambda: CHECK.encode() + suffix
    d.handle_line(daemon.serial_link.read_line(d._ser))
    assert not any(frame.startswith(b"CONTINUE") for frame in d._ser.written)
    assert d._pending is None


def test_disconnect_revokes_pending():
    d = pending()
    d._ser.write = mock.Mock(side_effect=OSError("private"))
    d.send_command("STATUS")
    assert d._pending is None and d._ser is None and not d.state["gate"]


def api_get(d, path):
    # Run the actual HTTP handler without opening a socket or starting a server.
    handler = daemon.webui._make_handler(d, "synthetic")
    request = object.__new__(handler)
    request.server = mock.Mock(server_address=("localhost", 1234))
    request.headers = {"Host": "localhost:1234", "X-DT-Token": "synthetic"}
    request.path = path
    request._json = mock.Mock()
    request.do_GET()
    status, data = request._json.call_args.args
    assert status == 200
    return data


IDENTIFY_ID = "AABBCCDD-1234-4567-890A-BBCCDD001122"


def post(d, body, path="/api/identify"):
    handler = daemon.webui._make_handler(d, "synthetic")
    request = object.__new__(handler)
    request.server = mock.Mock(server_address=("localhost", 1234))
    data = json.dumps(body).encode()
    request.headers = {"Host": "localhost:1234", "X-DT-Token": "synthetic",
                       "Content-Length": str(len(data))}
    request.rfile = io.BytesIO(data)
    request.path = path
    request._json = mock.Mock()
    request.do_POST()
    return request._json.call_args.args


def test_identify_handler_to_verified_match():
    d = make_daemon()
    d.state.update(connected=True, gate=True, last_match={"slot": 5})
    assert api_get(d, "/api/status")["identify"] is None
    assert post(d, {"action": "start", "id": IDENTIFY_ID}) == (202, {"ok": True})
    assert api_get(d, "/api/status")["identify"] == {"id": IDENTIFY_ID, "state": "waiting"}
    with mock.patch.object(protocol, "encrypt_password") as encrypt:
        d.handle_line("TOUCH")
        d.handle_line(make_ev_line(KEY, "ab" * 16, 1, 2, 80))
        encrypt.assert_not_called()
    assert api_get(d, "/api/status")["identify"] == {"id": IDENTIFY_ID, "state": "matched", "slot": 2}
    assert d._last_counter == 1 and d._pending is None
    assert d._ser.written == [b"STOP\n"]


def identifying():
    d = make_daemon()
    d.state.update(connected=True, gate=True)
    d._clock = mock.Mock(return_value=10.)
    assert d.identify("start", IDENTIFY_ID)
    return d


@pytest.mark.parametrize("end", ["cancel", "expiry", "poll", "idle"])
@pytest.mark.parametrize("touch", [True, False])
def test_identify_late_event_cannot_type(end, touch):
    d = identifying()
    if touch:
        d.handle_line("TOUCH")
    d._clock.return_value = 39.99
    assert d.identify_status()["state"] == "waiting"
    if end == "cancel":
        assert post(d, {"action": "cancel", "id": IDENTIFY_ID}) == (202, {"ok": True})
    else:
        d._clock.return_value = 40.
        if end == "poll":
            assert d.identify_status() is None
        elif end == "idle":
            d._expire()
    with mock.patch.object(protocol, "encrypt_password") as encrypt:
        d.handle_line(VECTORS["ev_line"])
        d.handle_line(VECTORS["ev_line"])
        d.handle_line(CHECK)
        encrypt.assert_not_called()
    assert d.identify_status() is None and d._last_counter == VECTORS["counter"]
    assert d._ser.written == [b"STOP\n", b"STOP\n"]
    d.handle_line("TOUCH")
    d.handle_line(make_ev_line(KEY, "aa" * 16, d._last_counter + 1, 2, 80))
    assert d._ser.written[-1].startswith(b"PW ") and d._pending


def test_identify_first_outcome_and_conflicts():
    d = identifying()
    for line in ("NO_MATCH extra", "EV invalid", VECTORS["ev_line"] + "0"):
        d.handle_line(line)
    assert d.identify_status()["state"] == "waiting" and d._last_counter == 0
    for action in ("start", "cancel"):
        assert post(d, {"action": action, "id": IDENTIFY_ID.replace("A", "B")})[0] == 409
    for route, data in [("enroll", {"slot": 2}), ("delete", {"slot": 2}),
                        ("settings", {"key": "idle_color", "value": 1})]:
        assert post(d, data, "/api/" + route)[0] == 409
    assert not d.pending_label and not d._ser.written
    d.handle_line("NO_MATCH")
    d.handle_line("TOUCH")
    d.handle_line(VECTORS["ev_line"])
    assert d.identify_status() == {"id": IDENTIFY_ID, "state": "no_match"}
    assert d.identify("cancel", IDENTIFY_ID)
    d.handle_line(VECTORS["ev_line"])
    assert d._ser.written == [b"STOP\n"]


def test_identify_rejects_busy_and_disconnected():
    d = make_daemon()
    assert not d.identify("start", IDENTIFY_ID)
    d.state["connected"] = True
    with d._diagnostic_lock:
        assert not d.identify("start", IDENTIFY_ID)
    d.send_command("PAUSE 1")
    assert not d.identify("start", IDENTIFY_ID)
    d.handle_line("PAUSE_OK 1")
    assert not d.identify("start", IDENTIFY_ID)
    d.handle_line("PAUSE_OK 0")
    assert post(d, {"slot": 1}, "/api/enroll")[0] == 202
    assert not d.identify("start", IDENTIFY_ID)
    d = pending()
    d.state["connected"] = True
    assert not d.identify("start", IDENTIFY_ID)


@pytest.mark.parametrize("reset", ["disconnect", "connect", "boot"])
def test_identify_reset(reset):
    d = identifying()
    if reset == "disconnect":
        with d._write_lock:
            d._disconnect_locked()
    elif reset == "connect":
        d._on_connect()
    else:
        d.handle_line("BOOT dashtouch v1")
    assert d.identify_status() is None


def test_identify_preserves_naming_pause_and_rejects_legacy_typing():
    d = identifying()
    assert post(d, {"paused": True}, "/api/pause")[0] == 202
    assert d.identify_status() is None and d._paused()
    assert not d.identify("start", IDENTIFY_ID)
    d = make_daemon()
    d.state["connected"] = True
    d.handle_line(VECTORS["ev_line"])
    assert not d.identify("start", IDENTIFY_ID)
    d.handle_line("TYPED")
    assert d.identify("start", IDENTIFY_ID)


def test_identify_touch_cannot_cross_sessions():
    d = identifying()
    d.handle_line("TOUCH")
    assert d.identify("cancel", IDENTIFY_ID)
    assert d.identify("start", IDENTIFY_ID)
    d.handle_line(VECTORS["ev_line"])
    assert d.identify_status()["state"] == "waiting"
    d.handle_line("TOUCH")
    d.handle_line(make_ev_line(KEY, "ab" * 16, d._last_counter + 1, 3, 80))
    d.handle_line("NO_MATCH")
    assert d.identify_status()["slot"] == 3 and d._ser.written == [b"STOP\n"] * 2


def test_identify_cancel_during_verification():
    d = identifying()
    barrier = threading.Barrier(2, timeout=2)
    verify = protocol.verify_ev

    def delayed(*args):
        barrier.wait()
        barrier.wait()
        return verify(*args)

    with mock.patch.object(protocol, "verify_ev", delayed):
        worker = threading.Thread(target=d.handle_line, args=(VECTORS["ev_line"],))
        worker.start()
        barrier.wait()
        assert d.identify("cancel", IDENTIFY_ID)
        assert d.identify("start", IDENTIFY_ID)
        barrier.wait()
        worker.join(2)
    assert d._ser.written == [b"STOP\n"] and d.identify_status()["state"] == "waiting"


def test_status_exposes_only_the_effective_board_account():
    d = make_daemon()
    d.serial_number = "Mixed-board_07.A"
    with mock.patch.object(d, "health", return_value=[]), \
         mock.patch.object(daemon.webui, "_load_labels", return_value={}):
        snapshot = api_get(d, "/api/status")
    assert snapshot.get("board_serial") == d.serial_number
    assert set(snapshot) - set(d.state) == {"board_serial", "slots", "health", "last_update_check", "diagnostics"}
    assert "board_serial" not in d.state and not d._ser.written


def test_password_account_and_cache_boundary(monkeypatch):
    d = make_daemon()
    d.serial_number = "Mixed-board_07.A"
    d._creds_loaded_at = 0
    now = 100.0
    monkeypatch.setattr(daemon.time, "time", lambda: now)
    first, second = (chr(i) * 8 for i in (65, 66))
    responses = iter([" " + first + " \n", second + "\n"])
    calls = []

    def read_fake(args):
        calls.append(args)
        if len(calls) > 2:
            raise daemon.keychain.KeychainError("unavailable")
        return next(responses)

    monkeypatch.setattr(daemon.keychain, "_run", read_fake)
    monkeypatch.setattr(daemon.keychain, "get_pairing_key", lambda _: KEY)
    assert d._refresh_credentials()
    assert calls == [["security", "find-generic-password", "-s", "DashboardTouch",
                      "-a", d.serial_number, "-w"]]
    now += 4.99
    assert d._refresh_credentials() and len(calls) == 1
    assert hmac_mod.compare_digest(d._password, first)
    now = 105.0
    assert d._refresh_credentials() and len(calls) == 2
    assert hmac_mod.compare_digest(d._password, second)
    now += 5
    assert not d._refresh_credentials()
    assert d._password is None and d.pairing_key is None and not d._ser.written


def test_ring_status_and_recovery():
    d = make_daemon()
    d.state.update(connected=True, sensor="ok")
    d._probe = lambda: (False, 42, TERMINAL)
    snapshots = []
    for line in ["TOUCH", VECTORS["ev_line"], "ERR helper_timeout", "TOUCH",
                 "ERR helper_timeout", "ERR typing_stopped", "ENROLL_WAIT_FINGER_1"]:
        d.handle_line(line)
        snapshots.append(api_get(d, "/api/status"))
    result = subprocess.run(["node", str(pathlib.Path(__file__).with_name("ring_harness.cjs"))],
                            input=json.dumps(snapshots), text=True, capture_output=True)
    assert result.returncode == 0, result.stderr


@pytest.mark.parametrize("reset", ["TOUCH", "NO_MATCH", "BOOT dashtouch v proto=1", "ENROLL_WAIT_FINGER_1", None])
def test_abort_preserves_reason_until_reset(reset):
    d = pending()
    d._probe = lambda: (True, 55, "/Chat")
    d.handle_line(CHECK)
    d.handle_line("ERR typing_stopped")
    assert d.state["match_denial"] == "unsupported_focus" and d.state["last_match"] is None
    if reset:
        d.handle_line(reset)
    else:
        d._on_connect()
    assert d.state["match_denial"] is None


def test_no_exchange_in_sinks(capsys):
    d = pending()
    before = len(d.events), d.state["event_seq"]
    d.handle_line(CHECK)
    d.handle_line(NEXT)
    assert before == (len(d.events), d.state["event_seq"])
    d._probe = mock.Mock(side_effect=RuntimeError("SENTINEL"))
    d.handle_line("CHECK " + "cb" * 16)
    for line in ["EV SENTINEL", "CHECK SENTINEL", "PW SENTINEL", "CONTINUE SENTINEL",
                 "ERR typing_stopped SENTINEL", "TYPED SENTINEL", "SENTINEL"]:
        d.handle_line(line)
    output = repr((api_get(d, "/api/status"), api_get(d, "/api/log"), capsys.readouterr()))
    for text in ["SENTINEL", TERMINAL, "pw123", "CHECK", "CONTINUE", "PW ", "EV ",
                 bytes(range(16)).hex(), *(b.decode().strip() for b in d._ser.written)]:
        assert text not in output


def test_pause_during_preflight_and_stale_ack():
    d = make_daemon()
    reads = iter(range(4))

    def pause_on_final_read():
        if next(reads) == 3:
            d.send_command("PAUSE 1")
            d.handle_line("PAUSE_OK 0")
        return approved()

    d._probe = pause_on_final_read
    d.handle_line(VECTORS["ev_line"])
    assert d._ser.written == [b"PAUSE 1\n"] and d.state["match_denial"] == "paused"


def make_unconfigured_daemon():
    """A daemon whose Keychain lookups fail, i.e. setup never finished.

    Say that with mocks rather than by constructing a bare Daemon and letting
    the lookup miss for real: a real miss shells out to `security` against the
    developer's own login Keychain, which is both a side effect no test should
    have and a thing that doesn't exist on the Linux CI runners.
    """
    err = daemon.keychain.KeychainError("nothing stored")
    with mock.patch.object(daemon.keychain, "get_pairing_key", side_effect=err), \
         mock.patch.object(daemon.keychain, "get_password", side_effect=err):
        d = daemon.Daemon("SER1")
    d._ser = FakeSerial()
    return d


def test_boot_resets_counter():
    d = make_daemon()
    d._last_counter = 99
    d.handle_line("BOOT dashtouch dt-0.1.0 proto=1")
    assert d._last_counter == 0


def test_valid_ev_gets_pw_reply():
    d = make_daemon()
    d.handle_line(VECTORS["ev_line"])
    assert len(d._ser.written) == 1
    reply = d._ser.written[0].decode()
    assert reply.startswith("PW ")
    assert d._last_counter == VECTORS["counter"]


def test_replayed_ev_gets_no_reply():
    d = make_daemon()
    d.handle_line(VECTORS["ev_line"])
    d.handle_line(VECTORS["ev_line"])  # same counter again
    assert len(d._ser.written) == 1


def test_tampered_ev_gets_no_reply():
    d = make_daemon()
    bad = VECTORS["ev_line"][:-1] + ("0" if VECTORS["ev_line"][-1] != "0" else "1")
    d.handle_line(bad)
    assert d._ser.written == []


def test_enroll_stage_tracked_for_webui():
    d = make_daemon()
    d.handle_line("ENROLL_WAIT_FINGER_1")
    assert d.state["enroll_stage"] == "ENROLL_WAIT_FINGER_1"
    d.handle_line("ENROLL_OK 3")
    assert d.state["enroll_stage"] == "ENROLL_OK 3"


def test_new_session_resets_counter():
    d = make_daemon()
    d._last_counter = 99
    d._on_connect()
    assert d._last_counter == 0
    # PAUSE 0 goes out first: a stale pause (page reload mid-naming, or this
    # helper restarting) must never survive a reconnect.
    assert d._ser.written == [b"PAUSE 0\n", b"STATUS\n", b"INDEX\n", b"SETTINGS\n"]


def test_on_connect_always_sends_pause_0():
    d = make_daemon()
    d._on_connect()
    assert b"PAUSE 0\n" in d._ser.written


def test_log_event_caps_at_400():
    d = make_daemon()
    for i in range(405):
        d.log_event("helper", f"event {i}")
    assert len(d.events) == 400
    assert d.events[0]["text"] == "event 5"
    assert d.events[-1]["text"] == "event 404"


def test_handle_line_logs_device_event():
    d = make_daemon()
    d.handle_line("TOUCH")
    assert d.events[-1] == {"t": d.events[-1]["t"], "dir": "device", "text": "TOUCH"}


def test_send_command_redacts_pw_payload():
    d = make_daemon()
    d.send_command("PW abc123")
    host_events = [e for e in d.events if e["dir"] == "host"]
    assert not host_events and not d._ser.written


def test_index_ok_parses_bitmap_into_slots_used():
    d = make_daemon()
    bitmap_hex = "0a" + "00" * 31  # byte 0 = 0b00001010: slots 1 and 3 set
    d.handle_line(f"INDEX_OK {bitmap_hex}")
    assert d.state["slots_used"] == [1, 3]
    assert d.events[-1] == {"t": d.events[-1]["t"], "dir": "device",
                            "text": f"INDEX_OK {bitmap_hex}"}


def test_enroll_ok_triggers_index_refresh():
    d = make_daemon()
    d.handle_line("ENROLL_OK 3")
    assert d._ser.written[-1] == b"INDEX\n"


def test_index_ok_does_not_update_last_line_or_event_seq():
    d = make_daemon()
    d.handle_line("TOUCH")
    initial_seq = d.state["event_seq"]
    initial_last_line = d.state["last_line"]
    d.handle_line("INDEX_OK 00" + "00" * 31)
    assert d.state["last_line"] == initial_last_line
    assert d.state["event_seq"] == initial_seq


def test_event_types_bump_seq():
    d = make_daemon()
    assert d.state["event_seq"] == 0
    d.handle_line("TOUCH")
    assert d.state["event_seq"] == 1
    assert d.state["last_line"] == "TOUCH"
    d.handle_line("TYPED")
    assert d.state["event_seq"] == 2
    assert d.state["last_line"] == "TYPED"


def test_hmac_failure_counted_by_error_code():
    d = make_daemon()
    # Tamper with the vector EV by flipping the last hex character
    tampered = VECTORS["ev_line"][:-1] + ("0" if VECTORS["ev_line"][-1] != "0" else "1")
    d.handle_line(tampered)
    assert d.state["hmac_failures"] == 1


def test_crafted_line_with_hmac_string_does_not_crash():
    d = make_daemon()
    # Crafted line containing "HMAC" but not a valid EV — should not increment hmac_failures
    d.handle_line("EV HMACAAAA junk")
    assert d.state["hmac_failures"] == 0


def test_replayed_ev_does_not_count_as_hmac_failure():
    d = make_daemon()
    # Feed the valid vector EV twice — second should be rejected as replay, not HMAC failure
    d.handle_line(VECTORS["ev_line"])
    assert d.state["hmac_failures"] == 0
    d.handle_line(VECTORS["ev_line"])
    assert d.state["hmac_failures"] == 0


# -- Task 7e: tolerant init + health() ---------------------------------------

def test_construct_survives_missing_keychain_entries():
    with mock.patch.object(daemon.keychain, "get_pairing_key",
                            side_effect=daemon.keychain.KeychainError("not found")), \
         mock.patch.object(daemon.keychain, "get_password",
                            side_effect=daemon.keychain.KeychainError("not found")):
        d = daemon.Daemon("SER1")
    assert d.pairing_key is None
    assert d._password is None
    rows = {r["id"]: r for r in d.health()}
    assert rows["password"]["ok"] is False
    assert rows["pairing"]["ok"] is False


def test_unconfigured_ev_writes_nothing_and_logs_helper_event():
    d = make_daemon()
    d.pairing_key = None
    d.handle_line(VECTORS["ev_line"])
    assert d._ser.written == []
    helper_events = [e for e in d.events if e["dir"] == "helper"]
    assert any("Mac-side setup is incomplete" in e["text"] for e in helper_events)


def test_tampered_ev_counts_hmac_failure_and_fails_pairing_health():
    d = make_daemon()
    bad = VECTORS["ev_line"][:-1] + ("0" if VECTORS["ev_line"][-1] != "0" else "1")
    d.handle_line(bad)
    assert d.state["hmac_failures"] == 1
    rows = {r["id"]: r for r in d.health()}
    assert rows["pairing"]["ok"] is False


# -- Task 7k: per-row state string alongside ok --------------------------

def test_health_rows_carry_state_string():
    d = make_daemon()
    rows = {r["id"]: r for r in d.health()}
    for row in rows.values():
        assert "state" in row


def test_disconnected_device_reports_bad_state():
    d = make_unconfigured_daemon()
    rows = {r["id"]: r for r in d.health()}
    assert rows["device"]["ok"] is False
    assert rows["device"]["state"] == "bad"


def test_autostart_off_reports_off_not_bad(monkeypatch):
    d = make_daemon()
    monkeypatch.setattr(daemon.pathlib.Path, "exists", lambda self: False)
    rows = {r["id"]: r for r in d.health()}
    assert rows["autostart"]["ok"] is None
    assert rows["autostart"]["state"] == "off"


def test_autostart_on_reports_ok_state(monkeypatch):
    d = make_daemon()
    monkeypatch.setattr(daemon.pathlib.Path, "exists", lambda self: True)
    rows = {r["id"]: r for r in d.health()}
    assert rows["autostart"]["state"] == "ok"


def test_failing_sensor_reports_bad_state():
    d = make_daemon()
    d.state["connected"] = True
    d.state["sensor"] = "fail"
    rows = {r["id"]: r for r in d.health()}
    assert rows["sensor"]["ok"] is False
    assert rows["sensor"]["state"] == "bad"


def test_valid_ev_records_last_match():
    d = make_daemon()
    d.handle_line(VECTORS["ev_line"])
    assert d.state["last_match"] == {"slot": VECTORS["slot"], "score": VECTORS["score"]}


def test_tampered_ev_does_not_record_last_match():
    d = make_daemon()
    bad = VECTORS["ev_line"][:-1] + ("0" if VECTORS["ev_line"][-1] != "0" else "1")
    d.handle_line(bad)
    assert d.state["last_match"] is None


def test_unconfigured_daemon_with_valid_ev_does_not_record_last_match():
    # No pairing key setup
    d = make_unconfigured_daemon()
    d.handle_line(VECTORS["ev_line"])
    assert d.state["last_match"] is None


def test_enroll_ok_writes_pending_label(tmp_path, monkeypatch):
    """ENROLL_OK with pending_label writes the label."""
    from dashtouch_helper import webui
    monkeypatch.setattr(webui, "LABELS_PATH", tmp_path / "labels.json")
    d = make_daemon()
    d.pending_label = {"slot": 3, "label": "right index"}
    d.handle_line("ENROLL_OK 3")
    # After ENROLL_OK, label should be written in object form, with a
    # freshly-set `added` timestamp (this is a brand new entry).
    labels = json.loads((tmp_path / "labels.json").read_text())
    assert labels["3"]["label"] == "right index"
    assert labels["3"]["added"] > 0
    assert d.pending_label is None


def test_enroll_ok_with_blank_pending_label_does_not_write(tmp_path, monkeypatch):
    """ENROLL_OK with a blank pending label (naming happens after enrollment
    now) leaves the slot unlabeled instead of writing an empty name."""
    from dashtouch_helper import webui
    monkeypatch.setattr(webui, "LABELS_PATH", tmp_path / "labels.json")
    d = make_daemon()
    d.pending_label = {"slot": 3, "label": ""}
    d.handle_line("ENROLL_OK 3")
    assert not (tmp_path / "labels.json").exists()
    assert d.pending_label is None


def test_enroll_fail_clears_pending_label():
    """ENROLL_FAIL clears pending_label without writing."""
    d = make_daemon()
    d.pending_label = {"slot": 3, "label": "right index"}
    d.handle_line("ENROLL_FAIL slot_3_used")
    assert d.pending_label is None


def test_index_ok_prunes_orphan_labels(tmp_path, monkeypatch):
    """INDEX_OK prunes labels for slots not in the bitmap."""
    from dashtouch_helper import webui
    monkeypatch.setattr(webui, "LABELS_PATH", tmp_path / "labels.json")
    d = make_daemon()
    # Pre-populate labels with a non-existent slot
    labels = {"1": "thumb", "5": "ghost", "3": "index"}
    (tmp_path / "labels.json").write_text(json.dumps(labels))
    # INDEX_OK with only slots 1, 3 enrolled
    # Slot 1: bit 1 in byte 0 (0b00000010 = 0x02)
    # Slot 3: bit 3 in byte 0 (0b00001000 = 0x08)
    # Combined: 0x02 | 0x08 = 0x0A
    d.handle_line("INDEX_OK 0a")
    # Slot 5 should be pruned
    updated_labels = json.loads((tmp_path / "labels.json").read_text())
    assert "1" in updated_labels
    assert "3" in updated_labels
    assert "5" not in updated_labels
    # Should have logged pruning
    helper_events = [e for e in d.events if e["dir"] == "helper"]
    assert any("tidied up" in e["text"] for e in helper_events)


# -- Task 7j: rotation-aware credential cache ---------------------------------

def test_daemon_picks_up_rotated_password_after_ttl(monkeypatch):
    with mock.patch.object(daemon.keychain, "get_pairing_key", return_value=KEY), \
         mock.patch.object(daemon.keychain, "get_password", return_value="old"):
        d = daemon.Daemon("SER1")
    d._ser = FakeSerial()
    d._probe = approved

    # First touch: within the TTL window, gets the "old" password.
    d.handle_line(VECTORS["ev_line"])
    assert len(d._ser.written) == 1
    reply1 = d._ser.written[0].decode()
    assert decrypt_pw_line(KEY, bytes.fromhex(VECTORS["nonce"]), reply1) == "old"

    # Rotate: Keychain now reports a new password, and the TTL has elapsed.
    real_time = time.time
    monkeypatch.setattr(daemon.time, "time", lambda: real_time() + 10)
    ev2 = make_ev_line(KEY, VECTORS["nonce"], VECTORS["counter"] + 1,
                       VECTORS["slot"], VECTORS["score"])
    with mock.patch.object(daemon.keychain, "get_pairing_key", return_value=KEY), \
         mock.patch.object(daemon.keychain, "get_password", return_value="new"):
        d.handle_line(ev2)

    assert len(d._ser.written) == 2
    reply2 = d._ser.written[1].decode()
    assert decrypt_pw_line(KEY, bytes.fromhex(VECTORS["nonce"]), reply2) == "new"


def test_daemon_does_not_reread_keychain_within_ttl(monkeypatch):
    """A touch within the TTL window must not shell out to `security` again
    — only the initial construction-time read should happen."""
    with mock.patch.object(daemon.keychain, "get_pairing_key", return_value=KEY) as gpk, \
         mock.patch.object(daemon.keychain, "get_password", return_value="old") as gp:
        d = daemon.Daemon("SER1")
        d._ser = FakeSerial()
        d._probe = approved
        d.handle_line(VECTORS["ev_line"])
        assert gpk.call_count == 1
        assert gp.call_count == 1


def test_keychain_failure_at_match_time_is_graceful(monkeypatch):
    with mock.patch.object(daemon.keychain, "get_pairing_key", return_value=KEY), \
         mock.patch.object(daemon.keychain, "get_password", return_value="old"):
        d = daemon.Daemon("SER1")
    d._ser = FakeSerial()

    # Advance past the TTL so the next EV forces a fresh Keychain read.
    real_time = time.time
    monkeypatch.setattr(daemon.time, "time", lambda: real_time() + 10)
    ev2 = make_ev_line(KEY, VECTORS["nonce"], VECTORS["counter"] + 1,
                       VECTORS["slot"], VECTORS["score"])
    # Both lookups have to be mocked here, not just the failing one: the TTL
    # has expired, so this EV refreshes the pairing key too, and an unmocked
    # call would read the real Keychain.
    with mock.patch.object(daemon.keychain, "get_pairing_key", return_value=KEY), \
         mock.patch.object(daemon.keychain, "get_password",
                           side_effect=daemon.keychain.KeychainError("locked")):
        d.handle_line(ev2)

    assert d._ser.written == []  # no serial write
    helper_events = [e for e in d.events if e["dir"] == "helper"]
    assert any("Mac-side setup is incomplete" in e["text"] for e in helper_events)
    assert d.pairing_key is None
    assert d._password is None


# -- Task 7m: device settings (idle ring color/style, press_enter) -----------

def test_settings_defaults_to_none_until_seen():
    d = make_daemon()
    assert d.state["settings"] is None


def test_settings_ok_parses_all_three_keys():
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    assert d.state["settings"] == {
        "idle_color": 3, "idle_style": 1, "press_enter": True, "fp_swap": False}


def test_settings_ok_parses_press_enter_false():
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=0 idle_style=2 press_enter=0 fp_swap=0")
    assert d.state["settings"] == {
        "idle_color": 0, "idle_style": 2, "press_enter": False, "fp_swap": False}


def test_set_ok_updates_idle_color_in_existing_settings():
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    d.handle_line("SET_OK idle_color 6")
    assert d.state["settings"] == {
        "idle_color": 6, "idle_style": 1, "press_enter": True, "fp_swap": False}


def test_set_ok_updates_idle_style_in_existing_settings():
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    d.handle_line("SET_OK idle_style 2")
    assert d.state["settings"] == {
        "idle_color": 3, "idle_style": 2, "press_enter": True, "fp_swap": False}


def test_set_ok_updates_press_enter_in_existing_settings():
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    d.handle_line("SET_OK press_enter 0")
    assert d.state["settings"] == {
        "idle_color": 3, "idle_style": 1, "press_enter": False, "fp_swap": False}


def test_set_ok_before_any_settings_ok_starts_from_empty():
    d = make_daemon()
    d.handle_line("SET_OK idle_color 4")
    assert d.state["settings"] == {"idle_color": 4}


# -- Task 7n: fp_swap (device-stored sensor pin orientation) ----------------

def test_settings_ok_parses_fp_swap_true():
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=1")
    assert d.state["settings"] == {
        "idle_color": 3, "idle_style": 1, "press_enter": True, "fp_swap": True}


def test_settings_ok_parses_fp_swap_false():
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    assert d.state["settings"]["fp_swap"] is False


def test_settings_ok_missing_fp_swap_leaves_settings_none():
    # Mirrors the old-firmware guard: a reply missing any of the four
    # known keys shouldn't produce a half-populated settings dict.
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1")
    assert d.state["settings"] is None


def test_set_ok_updates_fp_swap_in_existing_settings():
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    d.handle_line("SET_OK fp_swap 1")
    assert d.state["settings"] == {
        "idle_color": 3, "idle_style": 1, "press_enter": True, "fp_swap": True}


def test_set_ok_fp_swap_does_not_claim_a_fresh_status():
    # The firmware can't verify a live pin-orientation change (real
    # hardware testing showed in-place UART re-init is unreliable and can
    # report success falsely) — so the daemon has nothing trustworthy to
    # learn by asking again right now, and shouldn't pretend otherwise.
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    before = list(d._ser.written)
    d.handle_line("SET_OK fp_swap 1 reboot_required")
    after = d._ser.written
    assert after[len(before):] == []


def test_set_ok_fp_swap_marks_sensor_unverified_pending_reboot():
    d = make_daemon()
    d.state["connected"] = True
    d.state["sensor"] = "ok"  # describes the OLD orientation
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    d.handle_line("SET_OK fp_swap 1 reboot_required")
    assert d.state["sensor"] == "unknown"
    assert d.state["fp_swap_reboot_required"] is True
    rows = {r["id"]: r for r in d.health()}
    assert rows["sensor"]["state"] == "warn"
    assert rows["sensor"]["ok"] is None
    assert "power-cycle" in rows["sensor"]["detail"]


def test_boot_line_clears_fp_swap_reboot_required():
    d = make_daemon()
    d.state["connected"] = True
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    d.handle_line("SET_OK fp_swap 1 reboot_required")
    assert d.state["fp_swap_reboot_required"] is True
    d.handle_line("BOOT dashtouch 0.1.0 proto=1")
    assert d.state["fp_swap_reboot_required"] is False


def test_set_ok_idle_color_does_not_request_status():
    d = make_daemon()
    d.handle_line("SETTINGS_OK idle_color=3 idle_style=1 press_enter=1 fp_swap=0")
    before = list(d._ser.written)
    d.handle_line("SET_OK idle_color 5")
    after = d._ser.written
    assert after[len(before):] == []


def test_old_firmware_never_sends_settings_ok_state_stays_none():
    d = make_daemon()
    d.handle_line("STATUS_OK proto=1 fw=dt-0.1.0 sensor=ok cap=200")
    assert d.state["settings"] is None


# -- Task 7s: PAUSE (device stops matching while a naming field is open) -----

def test_state_defaults_to_unpaused():
    d = make_daemon()
    assert d.state["paused"] is False


def test_pause_ok_1_sets_paused_true():
    d = make_daemon()
    d.handle_line("PAUSE_OK 1")
    assert d.state["paused"] is True


def test_pause_ok_0_sets_paused_false():
    d = make_daemon()
    d.state["paused"] = True
    d.handle_line("PAUSE_OK 0")
    assert d.state["paused"] is False


def test_unsolicited_pause_ok_0_from_firmware_auto_resume_updates_state():
    # The firmware's 90s auto-resume announces PAUSE_OK 0 on its own —
    # never in reply to a host PAUSE command. handle_line() doesn't (and
    # shouldn't) distinguish solicited from unsolicited lines, so this must
    # update state the same way a reply would, with no request in flight.
    d = make_daemon()
    d.state["paused"] = True
    assert d._ser.written == []  # nothing sent by the daemon first
    d.handle_line("PAUSE_OK 0")
    assert d.state["paused"] is False
    device_events = [e for e in d.events if e["dir"] == "device"]
    assert any("PAUSE_OK 0" in e["text"] for e in device_events)


def test_status_ok_parses_paused_true():
    d = make_daemon()
    d.handle_line("STATUS_OK proto=1 fw=dt-0.1.0 sensor=ok cap=200 paused=1")
    assert d.state["paused"] is True


def test_status_ok_parses_paused_false():
    d = make_daemon()
    d.state["paused"] = True
    d.handle_line("STATUS_OK proto=1 fw=dt-0.1.0 sensor=ok cap=200 paused=0")
    assert d.state["paused"] is False


def test_status_ok_without_paused_field_leaves_it_unchanged():
    # Old-firmware tolerance, same pattern as the settings fields: a reply
    # missing paused= doesn't get guessed at.
    d = make_daemon()
    d.state["paused"] = True
    d.handle_line("STATUS_OK proto=1 fw=dt-0.1.0 sensor=ok cap=200")
    assert d.state["paused"] is True


# -- security review fixes ---------------------------------------------------

def test_send_command_write_failure_marks_disconnected():
    # A serial write failure must clear both `_ser` AND `connected` — leaving
    # `connected` True while `_ser` is None used to send the next read_line
    # call straight into an uncaught AttributeError.
    d = make_daemon()
    d.state["connected"] = True

    class BoomSerial:
        def write(self, b):
            raise OSError("gone")

        def flush(self):
            pass

    d._ser = BoomSerial()
    d.send_command("STATUS")
    assert d._ser is None
    assert d.state["connected"] is False


def test_run_forever_prints_bare_url_when_not_a_tty(monkeypatch, capsys):
    # Under launchd, stdout is a log file, not a terminal — the tokened URL
    # must never land there. Only the bare origin should be printed.
    d = make_daemon()
    monkeypatch.setattr(daemon.webui, "start",
                        lambda self: "http://127.0.0.1:3274/?token=SECRETTOKEN")
    monkeypatch.setattr(daemon.serial_link, "find_port", lambda: "/dev/fake")
    monkeypatch.setattr(daemon.serial_link, "open_port", lambda port: mock.Mock())
    monkeypatch.setattr(daemon.sys.stdout, "isatty", lambda: False)

    def boom(ser):
        raise RuntimeError("stop test loop")

    monkeypatch.setattr(daemon.serial_link, "read_line", boom)
    with pytest.raises(RuntimeError):
        d.run_forever()
    out = capsys.readouterr().out
    assert "SECRETTOKEN" not in out
    assert "http://127.0.0.1:3274" in out
    assert str(daemon.webui.URL_PATH) in out


def test_run_forever_prints_full_url_when_a_tty(monkeypatch, capsys):
    d = make_daemon()
    monkeypatch.setattr(daemon.webui, "start",
                        lambda self: "http://127.0.0.1:3274/?token=SECRETTOKEN")
    monkeypatch.setattr(daemon.serial_link, "find_port", lambda: "/dev/fake")
    monkeypatch.setattr(daemon.serial_link, "open_port", lambda port: mock.Mock())
    monkeypatch.setattr(daemon.sys.stdout, "isatty", lambda: True)

    def boom(ser):
        raise RuntimeError("stop test loop")

    monkeypatch.setattr(daemon.serial_link, "read_line", boom)
    with pytest.raises(RuntimeError):
        d.run_forever()
    out = capsys.readouterr().out
    assert "SECRETTOKEN" in out


def test_run_forever_survives_exception_in_handle_line(monkeypatch):
    # A bug anywhere in handle_line used to escape run_forever's narrow
    # (OSError, SerialException) handler and kill the daemon outright —
    # a crash-loop under launchd's KeepAlive. It must now be caught, logged,
    # and the loop must keep reading.
    d = make_daemon()
    monkeypatch.setattr(daemon.webui, "start", lambda self: "http://127.0.0.1:3274/?token=T")
    monkeypatch.setattr(daemon.serial_link, "find_port", lambda: "/dev/fake")
    monkeypatch.setattr(daemon.serial_link, "open_port", lambda port: mock.Mock())

    lines = iter(["BOGUS", None])

    def fake_read_line(ser):
        try:
            return next(lines)
        except StopIteration:
            raise RuntimeError("stop test loop")

    monkeypatch.setattr(daemon.serial_link, "read_line", fake_read_line)

    def boom(line):
        raise ValueError("kaboom")

    monkeypatch.setattr(d, "handle_line", boom)
    with pytest.raises(RuntimeError):
        d.run_forever()
    helper_events = [e for e in d.events if e["dir"] == "helper"]
    assert any("error handling device message" in e["text"] for e in helper_events)
    assert "kaboom" not in str(helper_events)


def test_run_forever_stops_reading_when_ser_dropped_mid_loop(monkeypatch):
    # Mirrors the scenario a write failure creates: `_ser` goes to None
    # mid-session. The inner loop must notice and hand control back to the
    # outer reconnect loop instead of calling read_line(None).
    d = make_daemon()
    monkeypatch.setattr(daemon.webui, "start", lambda self: "http://127.0.0.1:3274/?token=T")

    ports = iter(["/dev/fake", None])
    monkeypatch.setattr(daemon.serial_link, "find_port",
                        lambda: next(ports, "STOP"))
    monkeypatch.setattr(daemon.serial_link, "open_port", lambda port: mock.Mock())

    def fake_read_line(ser):
        d._ser = None  # simulate a write failure nulling it out
        return None

    monkeypatch.setattr(daemon.serial_link, "read_line", fake_read_line)

    def boom(*a, **k):
        raise RuntimeError("stop test loop")

    monkeypatch.setattr(daemon.time, "sleep", boom)
    with pytest.raises(RuntimeError):
        d.run_forever()


def test_health_picks_up_a_repaired_keychain_without_a_restart():
    # health() used to read the cached credential fields only, so a pairing
    # key repaired after startup still showed "Key missing" until the next
    # match — which sends you to re-run the command that just worked.
    err = daemon.keychain.KeychainError("corrupt")
    with mock.patch.object(daemon.keychain, "get_pairing_key", side_effect=err), \
         mock.patch.object(daemon.keychain, "get_password", return_value="pw123"):
        d = daemon.Daemon("SER1")
        d._ser = FakeSerial()
        rows = {r["id"]: r for r in d.health()}
        assert rows["pairing"]["state"] == "bad"
        # One Keychain error clears both values, so the password row goes
        # red too even though the password itself was readable.
        assert rows["password"]["state"] == "bad"

    d._creds_loaded_at = 0.0  # expire the TTL, as the passage of time would
    with mock.patch.object(daemon.keychain, "get_pairing_key", return_value=KEY), \
         mock.patch.object(daemon.keychain, "get_password", return_value="pw123"):
        rows = {r["id"]: r for r in d.health()}
    assert rows["pairing"]["state"] == "warn" and not rows["pairing"]["verified"]
    assert rows["password"]["state"] == "ok"


def test_run_forever_waits_out_several_boards_instead_of_crashing(monkeypatch, capsys):
    # With two usbmodem ports, find_port() raised straight out of
    # run_forever: under launchd's KeepAlive, a crash-loop until a board was
    # unplugged. The helper must keep looking, and connect once it can.
    d = make_daemon()
    monkeypatch.setattr(daemon.webui, "start", lambda self: "http://127.0.0.1:3274/?token=T")
    found = iter([daemon.serial_link.AmbiguousPortError("several boards found: [a, b]")] * 3
                 + ["/dev/fake"])

    def find_port():
        r = next(found)
        if isinstance(r, Exception):
            raise r
        return r

    monkeypatch.setattr(daemon.serial_link, "find_port", find_port)
    monkeypatch.setattr(daemon.time, "sleep", lambda s: None)
    opened = []
    monkeypatch.setattr(daemon.serial_link, "open_port",
                        lambda port: opened.append(port) or mock.Mock())

    def stop(ser):
        raise RuntimeError("stop test loop")

    monkeypatch.setattr(daemon.serial_link, "read_line", stop)
    with pytest.raises(RuntimeError, match="stop test loop"):
        d.run_forever()
    assert opened == ["/dev/fake"]
    assert d.state["port_problem"] is None
    # Said once, not once per retry.
    said = [e for e in d.events if "several boards found" in e["text"]]
    assert len(said) == 1
    assert capsys.readouterr().err.count("several boards found") == 1


def test_health_says_when_several_boards_are_the_reason():
    d = make_daemon()
    d.state["port_problem"] = "several boards found: [a, b]"
    rows = {r["id"]: r for r in d.health()}
    assert rows["device"]["state"] == "bad"
    assert rows["device"]["detail"] == "More than one board is plugged in"


def _main_port(monkeypatch, env=None, arg=None):
    seen = []

    class Fake:
        def __init__(self, serial, port=None):
            seen.append(port)

        def run_forever(self):
            pass

    monkeypatch.setattr(daemon, "Daemon", Fake)
    monkeypatch.delenv(daemon.PORT_ENV, raising=False)
    if env is not None:
        monkeypatch.setenv(daemon.PORT_ENV, env)
    daemon.main("SER1", arg)
    return seen[0]


def test_main_uses_the_port_from_the_environment(monkeypatch):
    # The launch agent can't take arguments, so install-agent --port sets
    # this variable in the plist.
    assert _main_port(monkeypatch, env="/dev/cu.usbmodem1101") == "/dev/cu.usbmodem1101"


def test_main_prefers_an_explicit_port_over_the_environment(monkeypatch):
    assert _main_port(monkeypatch, env="/dev/cu.a", arg="/dev/cu.b") == "/dev/cu.b"


def test_main_finds_the_board_itself_when_nothing_is_pinned(monkeypatch):
    assert _main_port(monkeypatch) is None
    assert _main_port(monkeypatch, env="  ") is None
