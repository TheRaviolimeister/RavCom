# RavCom

*(formerly LR2021 Node)*


**A self-built LoRa mesh node with two Semtech LR2021 radios** (868 MHz + 433 MHz, both also 2.4 GHz).
It speaks **Meshtastic**, listens to **MeshCore** and has its own amateur-radio protocol for
text, images and files. Controlled by an app for Android, iOS, Windows and Linux – over Wi-Fi, Bluetooth,
USB or a serial cable.

![Wiring](docs/hardware/wiring.svg)

## Hardware

| Part | Role |
|---|---|
| Orange Pi Zero 2W | the brain: runs the node service, Wi-Fi hotspot, Bluetooth, web UI |
| 2× ESP32-S3 DevKitC-1 | radio modems, one per LR2021 |
| Waveshare Core2021-HF / -LF (LR2021) | 850–930 MHz and 410–510 MHz, plus 2.4 GHz |
| GPS L76X | position |
| CP2102 | serial console / cable connection to the PC app |

Full part list: [docs/hardware/parts-list.md](docs/hardware/parts-list.md) ·
assembly and wiring: [docs/hardware/assembly.md](docs/hardware/assembly.md) ·
carrier PCB: [hardware/carrier](hardware/carrier/README.md) (design files follow later)

## Software

| Folder | Content | Docs |
|---|---|---|
| `firmware/` | ESP32 modem firmware (Arduino, RadioLib) | [docs/firmware.md](docs/firmware.md) |
| `Node/` | SD card image for the Orange Pi (Armbian), node service `lr2021d` | [docs/node.md](docs/node.md) |
| `App/source/` | Flutter app (Android, iOS, Windows, Linux) | [docs/app.md](docs/app.md) |
| `host/`, `modem_tool.py` | Python tools for testing modems on a PC | [docs/firmware.md](docs/firmware.md) |
| `docs/modem-protocol.md` | serial protocol between node and modems | – |

## Download

Ready-to-use builds are in the [releases](../../releases/latest): app for Android, iOS, Windows and Linux,
both modem firmwares, the node update package, the SD card image and the **RavCom Flasher** for Windows.
The app updates itself from there, the node updates its ESP32 modems by itself.

## Quick start

1. Download **RavCom-Flasher.zip** from the [latest release](https://github.com/TheRaviolimeister/RavCom/releases/latest),
   unpack it and start `RavCom-Flasher.bat` (Windows asks for administrator rights).
2. Choose **Orange Pi – SD card**, pick the card, press *Flash*. The newest node software is downloaded and verified.
3. New ESP32 boards only: choose **ESP32 A – 868 MHz** or **ESP32 B – 433 MHz**, plug the USB cable into the
   DevKit's "COM"/"UART" socket, pick the COM port, press *Flash*. Later updates are done by the node itself.
   Tab **Update** brings an existing node (over the console cable or the network) or an ESP32 (over USB) to the
   newest version and keeps all settings; tab **Settings** has passwords, console speed and light/dark mode.
4. Install the app, connect to the node (Bluetooth or Wi-Fi "RavCom-xxxx", default password `lr2021node`) and open
   **Settings → Guide**. Set your own password under **Settings → Security**.

## Building a node

1. Get the parts ([part list](docs/hardware/parts-list.md)) and wire them ([assembly](docs/hardware/assembly.md)),
   or use the [carrier PCB](hardware/carrier/README.md).
2. Flash the SD card and the ESP32 modems with the **RavCom Flasher** (see *Quick start*).
3. Install the app and follow **Settings → Guide** ([app](docs/app.md)).

Transmitting on 70 cm with full power and the own LR protocol requires an amateur radio licence.
The app enforces the legal power limits for the license-free bands.

## Documentation

- Part list: [docs/hardware/parts-list.md](docs/hardware/parts-list.md)
- Assembly and wiring: [docs/hardware/assembly.md](docs/hardware/assembly.md)
- Carrier PCB: [hardware/carrier](hardware/carrier/README.md) (design files follow later)
- ESP32 firmware: [docs/firmware.md](docs/firmware.md)
- Node software (SD card): [docs/node.md](docs/node.md)
- App: [docs/app.md](docs/app.md)
- Modem protocol: [docs/modem-protocol.md](docs/modem-protocol.md)
- Transmit power and licence: [docs/tx-power.md](docs/tx-power.md)

## License

**Free for noncommercial use – build it, change it, reuse parts of it. Selling needs permission.**

- Software, firmware and app: **PolyForm Noncommercial 1.0.0** ([LICENSE](LICENSE))
- Hardware documentation and PCB files: **CC BY-NC-SA 4.0** ([LICENSE-HARDWARE](LICENSE-HARDWARE))
- **Attribution required:** "RavCom by Raviolimeister (RAV1805)" with a link to this project – see [NOTICE](NOTICE).
- "RavCom" is the name of this project; derived versions must use their own name ("based on RavCom" is fine).
- Versions up to 1.8.1 were released under GPL-3.0 / CERN-OHL-S-2.0 and keep that licence.

## Disclaimer

RavCom is a private hobby project, provided **as is, without any warranty or liability**. If you build or run a
node, you are responsible for following the radio regulations of your country (frequencies, power, duty
cycle, encryption). Transmitting on 70 cm / 13 cm needs an amateur radio licence and callsign. See [NOTICE](NOTICE).

© 2026 Raviolimeister (RAV1805)

