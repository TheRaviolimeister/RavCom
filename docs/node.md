# Node software (Orange Pi Zero 2W)

A ready-made SD card image based on Armbian (Debian 13 “trixie”). The service `lr2021d` connects the
two radio modems, the GPS, Wi-Fi, Bluetooth and USB and makes everything available on the network.

## First start

0. Write the SD card with the **RavCom Flasher** (Windows, `RavCom-Flasher.zip` in the release): choose
   "Orange Pi – SD card", pick the card, *Flash*. It downloads the newest image and verifies the card.
1. Insert the SD card and connect power. The first start takes 2–4 minutes.
2. The node gets a 4-character ID (e.g. `1A2B`): Wi-Fi and Bluetooth `RavCom-1A2B`, hostname `lr2021-1a2b.local`.
3. The node brings both ESP32 modems to the firmware that came with the node software (over the radio link,
   for modems with firmware 1.2.0 or later). Brand-new ESP32 boards are flashed once with the flasher over USB.

## Updating

- **From the app:** Settings → Updates → *Update node* (node software 1.12 or later).
- **RavCom Flasher, tab Update:** *Node software*, then either the console cable (USB cable at the console socket;
  the package is sent at up to 1.5 MBaud, about 1–2 minutes, checked with its checksum and sent again more slowly if
  the line is not clean) or the network (`192.168.7.1` over the Pi's USB-C socket, `10.42.0.1` over the hotspot).
  The same tab updates an ESP32 over USB without erasing its saved settings.
- **Web interface:** upload `LR2021-Node-update-….tar.gz` under *Update*.

## Connecting

| Way | Address | Note |
|---|---|---|
| Node Wi-Fi hotspot | `10.42.0.1` | network `RavCom-xxxx`, password `lr2021node` |
| Home Wi-Fi | via mDNS `lr2021-xxxx.local` | enter it in the web interface |
| USB-C to a PC (data cable) | `192.168.7.1` | network + serial console |
| Bluetooth | `RavCom-xxxx`, no PIN | the app (Android) connects to the serial port profile (SPP): everything over one connection |
| Bluetooth Low Energy | service `52415643-0000-4c52-8021-4e4f44450000` | the app (iPhone, Android) – the same bridge over BLE: write to `…0001…`, notifications from `…0002…`; writing needs pairing |
| CP2102 (serial console) | COM port, 115200 | login console; the app uses it as “node cable” |

## Services and ports

| Port | Service |
|---|---|
| 22 | SSH |
| 80 | web interface (status, Wi-Fi, password, flash ESP32, update, reboot) |
| 2021 | ESP32 A (HF 868) – modem protocol |
| 2022 | ESP32 B (LF 433) – modem protocol |
| 2023 | GPS (NMEA) |
| 2024 | mailbox – control channel for the app (one JSON line per message) |
| 4403 | Meshtastic device API (official Meshtastic app / CLI, TCP), can be switched off in the app |
| 80 `/app/` | web app (when switched on); `/ws/2021…2024` passes the ports above to the browser as WebSocket |

Over the serial console the app starts `/opt/lr2021/serialbridge.py`. After that both modems, the GPS
and the mailbox run over this one cable (frames `[channel][data]0x00`, channel 1 = A, 2 = B, 3 = GPS,
4 = mailbox, 0x7F = control). Bluetooth RFCOMM channel 5 runs the same bridge without a login; it is
the one registered as serial port (SPP), so phones end up there. Channels 1/2/3 (A, B, GPS on their
own) can still be reached by number. Bluetooth Low Energy (`blelink.py`, for iPhones) carries the same
byte stream: the app writes it in pieces of up to MTU−3 bytes, the node answers with notifications; one
app at a time.

## Mailbox (the node works without the phone)

`/opt/lr2021/postbox.py`, part of `lr2021d` from version 1.2:

- **Everything received is stored** (`/var/lib/lr2021/mailbox/rx.jsonl`, the last 5000 packets, Meshtastic
  and LR radio). When the app connects – the first time or again after a break – it fetches what it
  missed and shows it as if it had been there.
- **LR radio without the phone:** the node acknowledges text messages, receives files completely (asks
  for missing parts, confirms) and stores them in `/var/lib/lr2021/mailbox/files/`. It needs the
  callsign, which the app hands over.
- **Sending jobs:** a picture or file sent from the app over the node is stored on the node and sent by
  it – announced three times, at the highest permitted power, resent until every receiver has it
  complete, waiting while someone else transmits loudly on the channel. The phone can disconnect
  meanwhile; unfinished jobs continue after a restart of the node.
- **Clock:** the Pi has no battery-backed clock. The node takes the time from the internet (NTP), otherwise from GPS,
  otherwise from the app when it connects. The web page shows the time and where it came from.
- **Quietest frequency:** the node scans a range (e.g. 430–440 MHz) with ESP32 B for a chosen time and
  reports how often each 125 kHz channel was busy; the app shows the quietest ones and applies one.
- After a restart of an ESP32 the node sets the radio values the app used last.
- **Meshtastic without the phone** (`meshnode.py`, from lr2021d 1.5): with the settings handed over by the app the
  node decrypts Meshtastic packets itself, relays them (managed flooding: cancelled when another node was
  faster), acknowledges direct messages (also PKI), answers node info / position / telemetry requests and sends
  its own every few hours. Known nodes are kept in `/var/lib/lr2021/mailbox/nodes.json`. With the band bridge
  switched on, packets heard on one band are repeated on the other (hop limit − 1; not in amateur radio mode).
- **Meshtastic device API** (`meshapi.py`, TCP 4403): the official Meshtastic apps and the Meshtastic Python
  CLI (`meshtastic --host 10.42.0.1`) see the node as a Meshtastic device: node list, channels, sending text
  and direct messages. Settings of the node are made in the RavCom app; texts sent from a Meshtastic app appear
  in the RavCom chat history too.

## Credentials (please change after the first start)

Set your own password in the app under **Settings → Security**: one password for the Wi-Fi hotspot, the web
interface and the console (users `lr2021` and `root`). There you can also stop new Bluetooth pairings.
Forgot the password? Rewrite the SD card with the flasher – the defaults below apply again.

| What | Default |
|---|---|
| Login SSH/console | `lr2021` / `lr2021node` (root the same) |
| Web interface | password `lr2021node` |
| Wi-Fi hotspot | `lr2021node` |

## Updates

- Releases contain `LR2021-Node-update-<version>.tar.gz`.
- Install it in the web interface (Update) or via SSH:
  `sudo lr2021-update LR2021-Node-update-<version>.tar.gz`, revert with `sudo lr2021-update --rollback`.
- On Windows: `Node\Update_Node.bat` (finds the node and installs the newest package).

## Building the image yourself

Requirement: Windows with WSL2/Ubuntu (virtualisation enabled in the BIOS).

```
Node\1_Download.bat      download the Armbian base image
Node\Build_Image.bat     build the image (chroot + qemu), checks the result
Node\Write_SD.bat        write it to the SD card labelled “LR2021”
```

Sources of the image: `Node/source/` (services, configuration, device tree overlays, web interface),
build script `Node/build/build_image.sh`.

## I2C (Qwiic sockets of the carrier board)

The I2C/Qwiic sockets and the two 1×4 I2C headers of the carrier board share one bus on the Pi header:

| Pi pin | SoC pin | Signal |
|---|---|---|
| 3 | PI8 | SDA |
| 5 | PI7 | SCL |

The sockets get 3.3 V from Pi pins 1 and 17.

Devices are set up in the app (Settings → I²C devices): plug in, tap the plus, search, choose what it is for.
All sockets are one bus, so the node recognises a device by its address, not by its socket – two devices with the
same address cannot be used together.

| Type | Devices | Addresses |
|---|---|---|
| Display 128×64 | SSD1306, SSD1315, SH1106 | 0x3C, 0x3D |
| Climate | BME280, BMP280, BME680/688 | 0x76, 0x77 |
| Climate | SHT3x, SHT4x | 0x44–0x46 |
| Climate | AHT20/21 | 0x38 |
| Temperature | TMP117 | 0x48–0x4B |
| Light | BH1750 | 0x23, 0x5C |
| Voltage, current | INA219, INA226 | 0x40–0x4F |
| Battery | MAX17048 | 0x36 |
| Clock | DS3231 | 0x68 |
| Buttons, LEDs | PCF8574 | 0x20–0x27, 0x38–0x3F |
| Custom | any sensor with a readable register | any |

Buttons on the PCF8574 connect the pin to GND, LEDs go from 3.3 V through a resistor (330 Ω) to the pin.
The settings are stored on the node; the devices also work without an app.

The display, the web page and all messages of the node use the language set in the app (English or German).

- The overlay `lr2021-i2c1` switches on I2C1 at 100 kHz. The bus is always **`/dev/i2c-1`**
  (the overlay sets the device tree alias `i2c1`; other I2C buses such as the PMIC bus get numbers from 2 up).
- Scan the bus: `sudo i2cdetect -y 1` (package `i2c-tools`, included in the image).
- Pull-ups: 4.7 kΩ to 3.3 V on the carrier board, the internal pull-ups are off. Without the
  carrier board (no pull-ups) the bus does not work.
- 3.3 V logic only – do not connect 5 V I2C modules without a level shifter.
- 400 kHz: change `clock-frequency = <100000>` to `<400000>` in `Node/source/overlay/lr2021-i2c1.dts`,
  rebuild (image or update package) and reboot. Only if every device on the bus supports it.
- Nodes with an older image get the overlay with the update package (active after a reboot);
  install `i2c-tools` there once with `sudo apt install i2c-tools` (needs internet).

## Notes

- Own device tree overlays (`/boot/overlay-user`, listed in `user_overlays` of `/boot/armbianEnv.txt`):
  `lr2021-uart34` (UART3/UART4 for the ESP32), `lr2021-i2c1` (I2C on pins 3/5) and `lr2021-nothermal`
  (with this kernel the Zero 2W temperature sensor gives no valid readings and is disabled – provide
  cooling under continuous load). If one overlay fails to apply, U-Boot boots without all of them
  (the boot log on the serial console shows “Applying user provided DT overlay …”).
- Wi-Fi hotspot WPA2-PSK only, without PMF (a limitation of the Wi-Fi driver).
- Log: `journalctl -u lr2021d -f`, configuration: `/etc/lr2021/node.json`.
