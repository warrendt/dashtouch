from unittest.mock import patch

import pytest

from test_daemon import IDENTIFY_ID, KEY, VECTORS, api_get, daemon, identifying, make_daemon, make_ev_line


def pairing(d):
    return next(row for row in d.health() if row['id'] == 'pairing')


@pytest.mark.parametrize('identify', [False, True])
def test_mismatch_stops_immediately_and_explains_both_paths(identify):
    d = identifying() if identify else make_daemon()
    d.state.update(connected=True, gate=True)
    d.handle_line('TOUCH')
    with patch.object(daemon.protocol, 'encrypt_password', side_effect=AssertionError):
        d.handle_line(make_ev_line(b'x'*32, 'ab'*16, 1, 2, 90))
    assert d._ser.written == [b'STOP\n'] and not d._pending
    d.handle_line('ERR typing_stopped')
    status = api_get(d, '/api/status')
    assert status['pairing_issue'] == 'mismatch'
    assert "This board isn't paired with this Mac" in pairing(d)['detail']
    assert pairing(d)['ok'] is False and not pairing(d)['verified']
    if identify:
        assert status['identify'] == {'id': IDENTIFY_ID, 'state': 'unpaired'}
        assert d.identify('cancel', IDENTIFY_ID)
    d.handle_line('TOUCH')
    d.handle_line(VECTORS['ev_line'])
    assert pairing(d)['verified'] and d.state['pairing_issue'] is None
    d.handle_line('BOOT dashtouch v proto=1')
    assert not pairing(d)['verified'] and pairing(d)['state'] != 'ok'


def test_valid_match_wrong_focus_is_stopped_without_timeout_or_pairing_error():
    d = make_daemon()
    d.state.update(connected=True, gate=True)
    d._probe = lambda: (True, 42, '/unapproved')
    d.handle_line('TOUCH')
    d.handle_line(VECTORS['ev_line'])
    assert d._ser.written == [b'STOP\n']
    d.handle_line('ERR typing_stopped')
    assert d.state['match_denial'] == 'unsupported_focus' and pairing(d)['verified']
    d.handle_line('ERR helper_timeout')
    assert d.state['pairing_issue'] is None and pairing(d)['verified']


def test_timeout_without_authenticated_event_does_not_claim_mismatch():
    d = identifying()
    d.handle_line('TOUCH')
    d.handle_line('ERR helper_timeout')
    assert d.identify_status()['state'] == 'timeout'
    assert pairing(d)['state'] == 'warn' and not pairing(d)['verified']
    d._on_connect()
    assert d.state['pairing_issue'] is None and not pairing(d)['verified']


def test_slow_keychain_cannot_deliver_late_password():
    d = make_daemon()
    d.state.update(connected=True, gate=True)
    d.handle_line('TOUCH')
    d._creds_loaded_at = 0
    start = d._clock()
    def lookup(_):
        d._clock = lambda: start + 4
        return KEY
    with patch.object(daemon.keychain, 'get_pairing_key', side_effect=lookup), \
         patch.object(daemon.keychain, 'get_password', return_value='fixture'):
        d.handle_line(VECTORS['ev_line'])
    assert not any(line.startswith(b'PW ') for line in d._ser.written)
    assert d.state['match_denial'] == 'timeout'


def test_stalled_keychain_is_not_a_pairing_mismatch():
    import subprocess
    d = identifying()
    d._creds_loaded_at = 0
    d.handle_line('TOUCH')
    with patch.object(daemon.keychain.subprocess, 'run', side_effect=subprocess.TimeoutExpired('fixture', 1)) as call:
        d.handle_line(VECTORS['ev_line'])
        assert 0 < call.call_args.kwargs['timeout'] < 1
    assert d._ser.written == [b'STOP\n']
    assert d.identify_status()['state'] == 'credentials'
    assert d.state['pairing_issue'] is None
