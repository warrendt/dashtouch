from unittest.mock import Mock

import pytest

from dashtouch_helper import safety_gate as gate


PASSWORDS = "/System/Applications/Passwords.app/Contents/MacOS/Passwords"


def test_passwords_unlock_requires_exact_front_process_and_two_secure_samples():
    focused = (True, 42, PASSWORDS)
    assert gate.sample(lambda: focused) == ((42, PASSWORDS), None)
    for wrong in [PASSWORDS.replace('/System/', '/'), PASSWORDS + 'Helper',
                  '/System/Library/PrivateFrameworks/LocalAuthenticationUI.framework/Versions/A/'
                  'XPCServices/LocalAuthenticationRemoteService.xpc/Contents/MacOS/LocalAuthenticationRemoteService']:
        assert gate.sample(lambda: (True, 42, wrong)) == (None, 'unsupported_focus')
    assert gate.sample(Mock(side_effect=[focused, (False, 42, PASSWORDS)])) == (None, 'secure_input_off')
    assert gate.sample(Mock(side_effect=[focused, (True, 43, PASSWORDS)])) == (None, 'stopped')


@pytest.mark.parametrize("path", sorted(gate.ALLOWED))
@pytest.mark.parametrize("secure", [True, False])
def test_exact_surface_requires_secure_input(path, secure):
    probe = Mock(return_value=(secure, 12, path))
    identity, reason = gate.sample(probe)
    if secure:
        assert identity == (12, path) and reason is None and probe.call_count == 2
    else:
        assert not identity and reason == "secure_input_off"


def test_unstable_partial_and_lookalike_evidence():
    a, b = sorted(gate.ALLOWED)[:2]
    good = True, 12, a
    for bad in [(True, 0, a), (True, -1, a), (True, 13, a), (True, 12, b),
                (True, 12, a + ".copy"), (True, 12, "/tmp/Terminal"), (False, 12, a),
                (None, 12, a), (True, 12), None, OSError("private")]:
        assert gate.sample(Mock(side_effect=[good, bad]))[0] is None
    assert gate.sample(lambda: good, (13, a))[0] is None


@pytest.mark.parametrize("fault", [None, "front", "pid", "short", "truncated", "secure"])
def test_native_adapter_with_fake_primitives(monkeypatch, fault):
    path = sorted(gate.ALLOWED)[0].encode()

    def pid(psn, out):
        out._obj.value = 42
        return int(fault == "pid")

    def read_path(pid, buf, size):
        buf.value = path
        return size if fault == "truncated" else len(path) - int(fault == "short")

    secure = Mock(side_effect=[1, int(fault != "secure")] * 2)
    monkeypatch.setattr(gate, "_functions", lambda: (secure, lambda psn: int(fault == "front"), pid, read_path))
    identity, _ = gate.sample(gate.native_probe)
    assert identity == (None if fault else (42, path.decode()))
