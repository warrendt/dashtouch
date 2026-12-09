# Dashboard Touch

**Touch ID for your Mac, without an Apple keyboard.**

> Dashboard Touch is built on the work of [tinyTouch](https://github.com/ZimengXiong/tinyTouch)
> by **[Zimeng Xiong](https://github.com/ZimengXiong)**, which defined this entire
> approach. This project is an extensive refactoring of that original work, and
> shares its MIT license. If you find Dashboard Touch useful, go star tinyTouch —
> none of this exists without it. TinyTouch also supports other authentication
> methods that Dashboard Touch doesn't, so it's worth checking out just to learn
> what's possible!

Automatically type in your password at the tap of your finger, anywhere your Mac
asks for it. For those of us who use our own keyboards, but miss the convenience
and ease of Touch ID on Apple devices, Dashboard Touch lets you build your own
solution from parts that you can get for about $30.

Best of all, you get to decide exactly where the sensor lives: on your desk, in
a custom enclosure, or wherever else you can imagine.

Once you've installed a few simple tools, you can manage the whole thing through
a friendly web interface, and it's all FREE and open source, with no
surveillance or data sent anywhere. Your fingerprints never leave your sensor
device, and your password never leaves your Mac.

![The Dashboard Touch helper page: a glowing purple ring showing the device
is ready, a row of enrolled fingers, and a setup checklist with everything
green.](docs/images/web-ui.png)

The page above is where you add fingerprints and check that everything's
working. It runs entirely on your own Mac.

![A round fingerprint sensor set into a small wooden block, its ring lit
purple, wired to a thumb-sized microcontroller on a workbench.](docs/images/device.jpg)

_A look at a Dashboard Touch build in progress, with the fingerprint sensor
mounted in a small wooden block designed to mount to a desk, the connection
wires soldered to the QT Py microcontroller, and a standard USB plug providing
power and sending the signal to the computer._

## How it works, and why it's safe

Dashboard Touch works by **typing your real password** as soon as your
fingerprint has been verified by the sensor. Behind the scenes, the system
basically looks like a keyboard to your Mac, which just happens to type in the
correct password _only_ if your securely-recorded fingerprint is pressed to the
device. This design is why it works everywhere, but it also entails a real
security tradeoff that you should understand before building one. The short
version: anyone with physical access to your desk and your Dashboard Touch
hardware, if they have enough expertise, could cause you real problems. You can
read over [docs/security.md](docs/security.md) and decide if that tradeoff is
fine for where your Mac is located. (For most normal households and home
offices, it will probably be something most people are comfortable with.)

## What you need to get started

The build really only requires a few simple parts. These are the exact devices
that I used to build mine, but there are _lots_ of similar variants and you
could probably get them to work with a little bit of effort, too.

**This fork** defaults to a generic ESP32-S3-N16R8 board (see
[ESP32-S3-N16R8](#esp32-s3-n16r8-this-forks-default-board) below). The original
Adafruit QT Py ESP32-S3 remains fully supported via `--board qtpy`.

| Part               | Product                                   | Cost         | Where                                                 |
| ------------------ | ----------------------------------------- | ------------ | ----------------------------------------------------- |
| Microcontroller    | Generic ESP32-S3-WROOM-1-N16R8 (default)  | ~$8–12       | [robotics.org.za](https://www.robotics.org.za/ESP32-S3-N16R8) |
| _or_               | Adafruit QT Py ESP32-S3                   | ~$12.50      | [adafruit.com](https://www.adafruit.com/product/5426) |
| Fingerprint sensor | Simlug R503 clone                         | ~$10–20      | [Amazon](https://amzn.to/4wnVuO9)                     |
| USB-C cable        | Must be a _data_ cable, not just charging | you have one | [Amazon](https://amzn.to/4zjg9p9)                     |

Of course, it's likely a lot of this will work with [tinyTouch](https://tinytouch.dev),
which Zimeng Xiong is now selling as a hardware device designed to work with
his code. You should definitely support his project! And I'm sure his
enclosure will look really clean and elegant on any setup. 

Presumably a [cheaper board](https://amzn.to/4gjkss2) could work here too. I
haven't tested any of those other variants, but if you do and it works, please
do share your notes back. If the Amazon sensor is out of stock,
[Adafruit sells the same part](https://www.adafruit.com/product/4651); it was
just out of stock (and a lot more expensive) when I was doing my build. (Some of
these links are affiliate links. If I make any money from that, I'll use it to
help folks who want to build some of this stuff but don't have the tools/etc.
that they need.)

The fingerprint sensor is a round cylinder about an inch across with a threaded
barrel. I built a very simple wooden panel to mount mine on (you just poke it
through the hole and screw the bolt on the back), but if you don't want to build
an enclosure, I think [this one](https://amzn.to/4wwqw6m) would probably fit
with no work required.

## How to hook it up (what you need to solder)

You'll need to solder a few small connections to put together the QT Py board
and the sensor. It's not hard if you have experience soldering, but it can be a
little bit fiddly.

The fingerprint sensor's cable has six colored leads. By default, they're
attached to a little connector plug (it's a JST-SH connector with a 1mm pitch,
if you are a nerd) so you will need to either pull the connector pins out of the
plug or cut the wires so that you can solder them to the board.

The wires connect to the QT Py like this:

| Wire      | Meaning         | Goes to                                 |
| --------- | --------------- | --------------------------------------- |
| Red       | power           | `3V`                                    |
| Black     | ground          | `GND`                                   |
| Yellow    | sensor talks    | `RX`                                    |
| Brown     | sensor listens  | `TX`                                    |
| Blue      | touch wake      | `A3`                                    |
| **White** | **touch power** | **`3V` (the same pin as the red wire)** |

Make sure you wire up the white wire to the power lead just like the red wire.
It's easy to get excited and leave it off, because the sensor will power up and
light up without it, but nothing will work right if you don't, so save yourself
some trouble and be sure to get all 6 wires going.

## ESP32-S3-N16R8 (this fork's default board)

This fork is set up for a generic ESP32-S3 DevKit-style board built around the
**ESP32-S3-WROOM-1-N16R8** module (16 MB flash, 8 MB OPI PSRAM, two USB-C
ports). One example is
[this N16R8 board](https://www.robotics.org.za/ESP32-S3-N16R8). Firmware and
helper defaults assume that board; they have **not** been run on hardware yet.

The R503 still talks 3.3 V UART. Use the board's **3.3 V** pin, never 5 V.

### Which USB-C port to use

The board has two USB-C ports. They are not interchangeable.

| Port | Chip | What it's for |
| ---- | ---- | ------------- |
| **UART / COM** | CH340 USB-to-serial bridge (some listings say CP2102 — same role) | Power, first-time flashing, serial debug over UART0. Enumerates as a USB-serial adapter even with blank flash (`/dev/cu.wchusbserial*` or `/dev/ttyUSB*` on Linux; vendor ID `1A86` for CH340). **Cannot** appear as a keyboard. |
| **USB** (native OTG) | ESP32-S3 USB D−/D+ on GPIO 19/20 | **Daily use.** After this firmware is on the chip, this port is a USB keyboard (HID) _and_ a CDC serial port for the helper. |

**Plug the cable your Mac uses for typing into the native USB port, not the CH340 port.** If macOS never shows Keyboard Setup Assistant and the helper never sees a `cu.usbmodem*` device, you're on the UART port.

How to tell them apart without silkscreen: the UART port sits next to the USB-serial chip (a small SOIC near one USB-C). The native USB port does not. With nothing programmed, only the UART port enumerates.

Do not power both ports from two hosts at once — both can feed 5 V onto the same rail.

### Wiring the R503

Same six coloured leads as upstream. GPIO numbers are the header labels on the N16R8 (`IO5`, `IO16`, …), not QT Py pad names.

| R503 wire | Meaning | ESP32-S3-N16R8 |
| --------- | ------- | -------------- |
| Red       | power (3.3 V) | `3V3` |
| Black     | ground | `GND` |
| Yellow    | sensor TXD (sensor talks) | **GPIO 16** (firmware RX) |
| Brown     | sensor RXD (sensor listens) | **GPIO 5** (firmware TX) |
| Blue      | touch / WAKEUP | **GPIO 8** (wired but unused by default; firmware polls the sensor instead) |
| **White** | **touch power (3.3VT)** | **`3V3` (same rail as red)** |

The sensor's own ring LED is driven over UART (`AuraLedConfig`); there is no extra LED wire to the MCU. The board's WS2812 is a separate status LED on **GPIO 48** (some board revisions use **GPIO 38** — change `DT_NEOPIXEL_PIN` in `firmware/dashtouch/config.h` if it never lights).

Pins to leave alone on this module: GPIO 19/20 (USB), GPIO 35–37 (OPI PSRAM; GPIO 33–34 are often tied to the same octal interface — don't use those either). GPIO 5 and 16 do not conflict with those.

| Function | GPIO |
| -------- | ---- |
| R503 UART TX (MCU → sensor RXD / brown) | 5 |
| R503 UART RX (sensor TXD / yellow → MCU) | 16 |
| R503 WAKEUP (blue, unused unless `DT_USE_WAKEUP_PIN`) | 8 |
| On-board WS2812 | 48 (some revisions: 38) |
| Native USB D− / D+ | 19 / 20 |
| BOOT button | 0 |

### Flashing

The helper compiles for this board by default (`--board n16r8`). Adafruit QT Py:

```sh
./setup --board qtpy
# or:  DASHTOUCH_BOARD=qtpy ./setup
```

A first flash usually needs **download mode** on the UART (CH340) port, because native USB CDC does not exist until firmware is on the chip:

1. Plug a data-capable USB-C cable into the **UART / COM** port.
2. Hold **BOOT** (IO0), tap **RST**, then release **BOOT**. The chip is now in the ROM bootloader.
3. Flash with `./setup`, `dashtouch setup`, or the `arduino-cli` commands below. On Linux the UART port is typically `/dev/ttyUSB0`; on macOS look for `cu.wchusbserial*` / `cu.usbserial*`.
4. Unplug, then plug the **native USB** port into the Mac. That's the HID keyboard + helper serial connection.

If `arduino-cli upload` says the port disappeared, enter download mode again and retry. After the first successful image with `CDCOnBoot=cdc`, you can often reflash over the native USB port (`cu.usbmodem*`) without BOOT/RST.

Manual compile (after `dashtouch pairing` has left `firmware/dashtouch/secrets.h` in place):

```sh
arduino-cli compile --fqbn esp32:esp32:esp32s3:USBMode=default,CDCOnBoot=cdc,FlashSize=16M,PSRAM=opi,PartitionScheme=app3M_fat9M_16MB firmware/dashtouch
arduino-cli upload  --fqbn esp32:esp32:esp32s3:USBMode=default,CDCOnBoot=cdc,FlashSize=16M,PSRAM=opi,PartitionScheme=app3M_fat9M_16MB -p <port> firmware/dashtouch
```

`USBMode=default` is USB-OTG / TinyUSB — that's what makes the keyboard work. Hardware CDC/JTAG (`USBMode=hwcdc`) cannot do HID.

This firmware has been **compiled** for that FQBN against Arduino-ESP32 **3.3.13**; it has **not** been tested on the N16R8 hardware yet. Arduino-ESP32 4.0.0 does not compile this sketch (`mbedtls/gcm.h` is no longer a public header). `./setup` pins the core at 3.3.13.

## Set it up

You'll need the code from this github repo to set everything up. There's a
script that should help, so you can just do:

```sh
git clone https://github.com/anildash/dashtouch
cd dashtouch
./setup
```

The script walks you through everything: it makes a pairing key, stores your
password in the macOS Keychain (this is the same secure way all your other apps
do it), and flashes the firmware onto the board. This fork flashes a generic
ESP32-S3-N16R8 by default; pass `--board qtpy` for an Adafruit QT Py ESP32-S3.

Once all of that is configured, you can use the dashtouch command-line tool to
do all of your key tasks:

```sh
.venv/bin/dashtouch run       # start the helper
.venv/bin/dashtouch enroll    # opens your browser — add a finger
.venv/bin/dashtouch           # prints the link to that page, if you'd
                              # rather open it yourself
.venv/bin/dashtouch doctor  # diagnose the current system setup
.venv/bin/dashtouch password  # change the password it types (no reflash)
.venv/bin/dashtouch pairing   # rotate the pairing key (needs a reflash)
.venv/bin/dashtouch install-agent   # configure the helper to run in the background automatically
.venv/bin/dashtouch setup --board qtpy   # flash an Adafruit QT Py instead of the N16R8 default
```

Both `run` and `install-agent` take an optional `--port` (see
[If you have other USB serial devices](#if-you-have-other-usb-serial-devices)
below), and so do `./setup` and `dashtouch pairing`.

### macOS will ask you about a keyboard

The first time you plug the board in after it's wired up and flashed, macOS will
pop open the Keyboard Setup Assistant. This is a good sign! It means your Mac has
noticed the board showing up as a USB keyboard, which is exactly what it's
supposed to be doing.

Just click **Quit** to dismiss it. The assistant is trying to work out what
layout your new keyboard has, and it does that by asking you to press a few
specific keys — but this "keyboard" only ever types one thing, so there's
nothing useful to tell it. Quitting doesn't break anything and doesn't skip any
setup step. Dashboard Touch works exactly the same afterward.

You may see the assistant again if you move the board to a different USB port,
because macOS counts that as meeting a new device. Same answer: Quit.

### Dashboard Touch helper

The "helper" is a little app that stays running in the background in order to
enable the Dashboard Touch system to do its tasks, but it also provides a
convenient user interface for you to configure or customize your setup right
from your web browser. The helper's page lives at IP address 127.0.0.1, and the
port number is 3274. (That's DASH on a phone keypad.)

### If you have other USB serial devices

By default the helper finds your board on its own, but it can only do that when
exactly one USB serial device (`/dev/cu.usbmodem...`) is plugged in. If you have
others, the helper will say "More than one board is plugged in" and wait. Tell it
which one is Dashboard Touch with `--port`:

```sh
ls /dev/cu.usbmodem*            # list the devices that are plugged in
.venv/bin/dashtouch run --port /dev/cu.usbmodem1101
.venv/bin/dashtouch install-agent --port /dev/cu.usbmodem1101   # for the background helper
```

Not sure which one is yours? Unplug the board, run `ls` again, and the one that
disappeared is it. The name can change if you move the board to a different USB
port, so if the helper stops finding it, find the new name and run the command
again.

`./setup` and `dashtouch pairing` handle this a little differently: they ask
which board should get the firmware when there's more than one. Add
`--port /dev/cu.usbmodem1101` to either one to skip the question. (Those two
only choose the board to flash. `run` and `install-agent` are what tell the
helper which board to talk to afterward.)

### Manually updating firmware

The `dashtouch` utility flashes the firmware to your board for you, but if you
want to do that manually yourself, you can do that with the Arduino CLI tools.

<details><summary>Flashing by hand (if setup couldn't see your board)</summary>

The firmware includes `firmware/dashtouch/secrets.h`, which holds your pairing
key. `dashtouch setup` and `dashtouch pairing` write that file right before
flashing and delete it immediately afterward, so the key isn't left sitting on
your disk in plaintext. That means it's normally *not* there, and a bare
`arduino-cli compile` will stop with `secrets.h: No such file or directory`.

So this is the flow when setup couldn't reach your board: run `dashtouch pairing`
and let it fail to find the board — it writes `secrets.h` and leaves it in place
when the flash doesn't happen. Then flash by hand:

```sh
arduino-cli board list   # find your board's port, e.g. /dev/cu.usbmodem1402
# Default (generic ESP32-S3-N16R8). QT Py: --board qtpy, or the FQBN in BOARD_PRESETS.
arduino-cli compile --fqbn esp32:esp32:esp32s3:USBMode=default,CDCOnBoot=cdc,FlashSize=16M,PSRAM=opi,PartitionScheme=app3M_fat9M_16MB firmware/dashtouch
arduino-cli upload --fqbn esp32:esp32:esp32s3:USBMode=default,CDCOnBoot=cdc,FlashSize=16M,PSRAM=opi,PartitionScheme=app3M_fat9M_16MB -p <your board's port> firmware/dashtouch
```

Check the port carefully if anything else is plugged in over USB — upload
will overwrite whatever board is on it.

Delete `firmware/dashtouch/secrets.h` when you're done — it's a plaintext copy
of the same key that's in your Keychain.

</details>

## Once you're set up

After Dashboard Touch is running, everything you can do is basically visible in
the helper tool's web page, and guided by the ring light on the fingerprint
sensor.

By default, the ring will be solid purple to indicate that the system is ready
(this is configurable, and you can turn the light off). Other colors and
blinking statuses make it clear when you can add a new fingerprint, whether an
existing fingerprint has been detected, or if there is any kind of error.

### Sensor ring colors

| Color              | Meaning                                                       |
| ------------------ | ------------------------------------------------------------- |
| Purple, steady     | Ready and waiting                                             |
| White              | Reading your finger                                           |
| Green flashes      | Matched — password typed                                      |
| Red flashes        | Not a finger it knows                                         |
| Yellow, steady     | Matched, but it can't reach your Mac — is the helper running? |
| Cyan               | Lift your finger (enrolling)                                  |
| Never turns purple | The sensor isn't talking — recheck all six wires              |

If you see some unexpected color, or get stuck,
[docs/troubleshooting.md](docs/troubleshooting.md) walks through most common
problems.

### Settings

I tried to make there be as few settings as possible so there isn't too much to
configure after you get it working, but there is a simple one-click way to
change which color the ring shows when it's at rest. (You have the option to
turn it off, or to make the light "breathe".)

And the other setting is whether or not the system hits "return" automatically
after typing in your password. You can switch that off if you want to verify
that you're ready to authenticate each time, or if you have any qualms about the
system submitting your password on its own when you register a fingerprint.

## Something not working?

Run `.venv/bin/dashtouch doctor` for a quick check-up, or read
[docs/troubleshooting.md](docs/troubleshooting.md), which walks through the
usual suspects symptom by symptom.

## Future directions

**Could it be wireless?** In theory, yes — the board has WiFi and Bluetooth LE,
and pads on the underside for a battery. It'd have to type over Bluetooth rather
than USB, since typing your password at the login screen is the whole point and
that only works if your Mac sees a real keyboard. I haven't explored it, so
consider it an open idea rather than a supported option.

## Credits and contributions

Dashboard Touch is an extensive refactoring of
[tinyTouch](https://github.com/ZimengXiong/tinyTouch) by Zimeng Xiong, which
defined this entire approach. It shares the same MIT license as the project
which inspired it.

Thanks to [Evan Siegel](https://github.com/vanev) for the first contributions
here: [asking which board to flash](https://github.com/anildash/dashtouch/pull/4)
when several are plugged in, and [fixing a crash loop](https://github.com/anildash/dashtouch/pull/5)
in the helper when there's more than one.

The protocol is documented in [docs/protocol.md](docs/protocol.md), and this is
my first attempt at sharing any of the code I've made for a hardware project, so
improvements, feedback, comments and pull requests are very welcome!
