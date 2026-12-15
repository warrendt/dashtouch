from unittest.mock import Mock

import pytest

from dashtouch_helper import safety_gate as gate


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
