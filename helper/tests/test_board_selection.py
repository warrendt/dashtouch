import pytest

from dashtouch_helper import serial_link
from test_daemon import KEY, VECTORS, make_daemon, make_ev_line, api_get
from test_serial_link import comport


@pytest.fixture
def devices(monkeypatch):
    listing = [comport('/dev/cu.usbmodem111', 0x303A, 0x1001, '02:00:00:00:00:AA')]
    monkeypatch.setattr(serial_link.serial.tools.list_ports, 'comports', lambda: listing)
    return listing


def learn(devices):
    d = make_daemon()
    assert d._find_port() == devices[0].device
    d._on_connect()
    assert d.identify('start', 'fixture')
    d.handle_line('TOUCH')
    d.handle_line(VECTORS['ev_line'])
    assert d.identify_status()['state'] == 'matched'
    assert not any(line.startswith(b'PW ') for line in d._ser.written)
    return d


def test_verified_choice_survives_restart_and_node_change_only_for_same_pairing(devices):
    original = learn(devices)
    path = original._preference.path
    assert path.stat().st_mode & 0o777 == 0o600
    assert KEY not in path.read_bytes() and b'0200000000AA' not in path.read_bytes()
    devices[0].device = '/dev/cu.usbmodem222'
    devices[0].serial_number = '0200000000aa'
    devices.insert(0, comport('/dev/cu.usbmodem333', 0x303A, 0x1001, '0200000000BB'))
    d = make_daemon()
    assert d._find_port() == '/dev/cu.usbmodem222'
    d._on_connect()
    status = api_get(d, '/api/status')
    assert status['preferred_board'] and not status['port_problem']
    assert not next(row for row in status['health'] if row['id'] == 'pairing')['verified']
    assert serial_link.BoardPreference('different').preferred(serial_link.runtime_ports(), KEY) is None
    d.pairing_key = b'x' * 32
    with pytest.raises(serial_link.AmbiguousPortError):
        d._find_port()


def test_rejected_board_does_not_displace_paired_one(devices):
    d = learn(devices)
    a = devices.pop()
    devices.append(comport('/dev/cu.usbmodem222', 0x303A, 0x1001, '0200000000BB'))
    assert d._find_port() == devices[0].device
    d._on_connect()
    d.handle_line('TOUCH')
    d.handle_line(make_ev_line(b'x' * 32, 'aa'*16, 2, 1, 90))
    devices.append(a)
    assert d._reselect_if_idle(devices[0].device)
    assert d._find_port() == a.device


def test_hotplug_during_identify_defers_reselection(devices):
    d = learn(devices)
    devices.append(comport('/dev/cu.usbmodem222', 0x303A, 0x1001, '0200000000BB'))
    assert not d._reselect_if_idle(devices[0].device)
    assert d.identify('cancel', 'fixture')
    d._next_discovery = 0
    assert not d._reselect_if_idle(devices[0].device)
    assert d.state['preferred_board']
    devices.pop()
    d._next_discovery = 0
    assert not d._reselect_if_idle(devices[0].device)
    assert not d.state['preferred_board']


def test_same_device_with_new_key_invalidates_preference(devices):
    d = learn(devices)
    d._on_connect()
    d.handle_line('TOUCH')
    d.handle_line(make_ev_line(b'x' * 32, 'aa'*16, 2, 1, 90))
    assert not d._preference.path.exists()
    devices.append(comport('/dev/cu.usbmodem222', 0x303A, 0x1001, '0200000000BB'))
    with pytest.raises(serial_link.AmbiguousPortError):
        d._find_port()
