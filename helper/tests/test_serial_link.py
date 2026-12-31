import os
from types import SimpleNamespace
from unittest import mock

import pytest

from dashtouch_helper import serial_link


def ports(*devices):
    return [comport(d, 0x303A, 0x1001) for d in devices]


def comport(device, vid=None, pid=None, serial_number=None, location=None,
            manufacturer=None, product=None, description="n/a"):
    return SimpleNamespace(device=device, vid=vid, pid=pid,
                           serial_number=serial_number, location=location,
                           manufacturer=manufacturer, product=product,
                           description=description)


def test_usb_ports_skips_ports_that_are_not_usb():
    with mock.patch("serial.tools.list_ports.comports", return_value=[
            comport("/dev/cu.Bluetooth-Incoming-Port"),
            comport("/dev/cu.usbmodem1402", 0x303A, 0x1001, "68:ee", None,
                    "Espressif Systems", "ESP32S3_DEV")]):
        ports = serial_link.usb_ports()
    assert [p.device for p in ports] == ["/dev/cu.usbmodem1402"]
    assert ports[0].label == "Espressif Systems ESP32S3_DEV"


def test_usb_ports_offers_only_ports_the_helper_would_find():
    # A CH340-style adapter is USB too, but the helper only looks at
    # usbmodem ports, so flashing one would leave a board it never finds.
    with mock.patch("serial.tools.list_ports.comports", return_value=[
            comport("/dev/cu.wchusbserial10", 0x1A86, 0x7523, None, "20-1"),
            comport("/dev/cu.usbmodem101", 0x303A, 0x1001, "68:ee")]):
        ports = serial_link.usb_ports()
    assert [p.device for p in ports] == ["/dev/cu.usbmodem101"]


def test_usb_port_identity_survives_a_new_device_node():
    # A reset can bring the same board back as a different /dev node; with
    # a serial number, it's still recognizably the same board.
    def listing(dev):
        return [comport(dev, 0x303A, 0x1001, "68:ee:8f", "20-1")]
    with mock.patch("serial.tools.list_ports.comports", return_value=listing("/dev/cu.usbmodem1")):
        a = serial_link.usb_ports()[0]
    with mock.patch("serial.tools.list_ports.comports", return_value=listing("/dev/cu.usbmodem2")):
        b = serial_link.usb_ports()[0]
    assert a.identity == b.identity


def test_find_port_none():
    with mock.patch("serial.tools.list_ports.comports", return_value=ports()):
        assert serial_link.find_port() is None


def test_find_port_single():
    with mock.patch("serial.tools.list_ports.comports",
                    return_value=ports("/dev/cu.usbmodem101", "/dev/cu.Bluetooth")):
        assert serial_link.find_port() == "/dev/cu.usbmodem101"


def test_find_port_ambiguous_raises():
    with mock.patch("serial.tools.list_ports.comports",
                    return_value=ports("/dev/cu.usbmodem101", "/dev/cu.usbmodem102")):
        with pytest.raises(serial_link.AmbiguousPortError):
            serial_link.find_port()


@pytest.mark.parametrize('reverse', [False, True])
def test_macbook_billboard_and_native_esp32s3(monkeypatch, reverse):
    billboard = comport('/dev/cu.usbmodemSN234567892', 13945, 1, 'SN23456789', '1-2',
                        'GsCooLink', 'USB BillBoard')
    # Run the exact reported pair locally without publishing a hardware MAC.
    board_id = os.environ.get('DASHTOUCH_TEST_USB_SERIAL', '0200000000AA')
    board = comport(f'/dev/cu.usbmodem{board_id}2', 0x303A, 0x1001, board_id, '1-3',
                    'Espressif Systems', 'ESP32S3_DEV')
    devices = [board, billboard] if reverse else [billboard, board]
    monkeypatch.setattr(serial_link.serial.tools.list_ports, 'comports', lambda: devices)
    assert serial_link.find_port() == board.device
    assert [p.device for p in serial_link.usb_ports()] == [board.device]


@pytest.mark.parametrize('vid,pid', [(13945, 1), (8711, 0x1001), (0x303A, 1), (0x239A, 0x8119),
                                     (None, None), (None, 0x1001), (0x303A, None)])
def test_ignore_other_cdc_even_with_matching_name(vid, pid):
    device = comport('/dev/cu.usbmodem123', vid, pid, product='ESP32S3_DEV')
    with mock.patch('serial.tools.list_ports.comports', return_value=[device]):
        assert serial_link.find_port() is None and serial_link.usb_ports() == []


def test_rom_debug_port_can_be_flashed_but_is_not_an_application():
    rom = comport('/dev/cu.usbmodem21401', 0x303A, 0x1001, '11:22:33:44:55:66',
                  product='USB JTAG/serial debug unit')
    with mock.patch('serial.tools.list_ports.comports', return_value=[rom]):
        assert serial_link.find_port() is None
        assert serial_link.usb_ports()[0].device == rom.device


def test_same_vid_pid_never_guesses_from_node_or_location():
    a = comport('/dev/cu.usbmodem102', *serial_link.NATIVE_USB, location='0200000000AA')
    b = comport('/dev/cu.usbmodem103', *serial_link.NATIVE_USB, serial_number='02:00:00:00:00:AA')
    with mock.patch('serial.tools.list_ports.comports', return_value=[a, b]):
        candidates = serial_link.runtime_ports()
        assert serial_link.select_port(candidates, '0200000000AA').device == b.device
        with pytest.raises(serial_link.AmbiguousPortError):
            serial_link.select_port(candidates, '0200000000BB')
        a.serial_number = '0200000000aa'
        with pytest.raises(serial_link.AmbiguousPortError):
            serial_link.select_port(serial_link.runtime_ports(), '0200000000AA')


class FakeSerial:
    def __init__(self, lines):
        self._lines = list(lines)

    def readline(self):
        return self._lines.pop(0) if self._lines else b""


def test_read_line_decodes_and_strips():
    assert serial_link.read_line(FakeSerial([b"PONG\r\n"])) == "PONG"


def test_read_line_timeout_is_none():
    assert serial_link.read_line(FakeSerial([])) is None
