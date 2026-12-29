from unittest.mock import Mock, patch

from test_daemon import make_daemon, identifying, VECTORS, KEY, daemon
from test_webui import req, start


def test_expired_cache_identification_uses_pairing_key_only():
    d = identifying()
    d._creds_loaded_at = 0
    with patch.object(daemon.keychain, 'get_password', side_effect=AssertionError), \
         patch.object(daemon.keychain, 'get_pairing_key', return_value=KEY):
        d.handle_line('TOUCH')
        d.handle_line(VECTORS['ev_line'])
    assert d.identify_status()['state'] == 'matched'
    assert d._ser.written == [b'STOP\n']
    d.handle_line('ERR typing_stopped')
    assert d.state['match_denial'] is None
    assert d.state['last_line'] == ''


def test_reconnect_forgets_previous_device_settings_and_pairing_evidence():
    d = identifying()
    d.handle_line(VECTORS['ev_line'])
    assert next(r for r in d.health() if r['id'] == 'pairing')['detail'] == 'Paired'
    d.state.update(fw='old', sensor='ok', settings={'idle_color': 1}, slots_used=[1])
    d._on_connect()
    assert d.state['settings'] is None and not d.state['slots_used']
    assert d.state['sensor'] == d.state['fw'] == 'unknown'
    assert 'waiting' in next(r for r in d.health() if r['id'] == 'pairing')['detail']


def test_diagnostics_require_token_and_only_expose_results():
    helper, host, port, token = start()
    helper.diagnose = Mock(return_value={'pong': True, 'selftest': False})
    assert req(host, port, 'POST', '/api/diagnostics')[0] == 403
    helper.diagnose.assert_not_called()
    assert req(host, port, 'POST', '/api/diagnostics', {}, token) == (200, {'pong': True, 'selftest': False})
    helper.diagnose.return_value = None
    assert req(host, port, 'POST', '/api/diagnostics', {}, token)[0] == 409


def test_device_checks_reject_conflicts_and_use_fresh_responses():
    d = make_daemon()
    assert d.diagnose() is None
    d.state.update(connected=True, paused=True)
    assert d.diagnose() is None
    d.state.update(paused=False)
    d.handle_line('SELFTEST_OK')
    writes = []
    def write(data):
        writes.append(data)
        d.handle_line('PONG' if data == b'PING\n' else 'SELFTEST_FAIL')
    d._ser.write = write
    assert d.diagnose() == {'pong': True, 'selftest': False}
    assert writes == [b'PING\n', b'SELFTEST\n']
    d._ser.write = lambda data: d.handle_line('PONG' if data == b'PING\n' else 'SELFTEST_OK')
    assert d.diagnose() == {'pong': True, 'selftest': True}
    d._ser.write = lambda data: None
    assert d.diagnose(timeout=0.001) == {'pong': False, 'selftest': False}
