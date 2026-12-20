# App “RavCom”

An app for **Android, iOS, Windows and Linux** (Flutter). Language English or German
(Settings → Appearance and data).

## Installing

From the latest [release](https://github.com/TheRaviolimeister/RavCom/releases/latest):

| System | File | Installation |
|---|---|---|
| Android | `LR2021-Node-android.apk` | open it, allow installing from this source |
| Windows | `LR2021-Node-windows-x64.zip` | unzip, start `RavCom.exe` (older versions: `lr2021_app.exe`) |
| Linux (x64) | `LR2021-Node-linux-x64.tar.gz` | unpack, start `lr2021_app` |
| iPhone / iPad | TestFlight invitation link, or `LR2021-Node-ios.ipa` | see below |

**Updates:** the app checks for a new version on start and offers it (Settings → App update). Android
opens the installer; Windows and Linux replace the program files and restart.

### iPhone / iPad

**TestFlight (easiest, when the maintainer has set it up):** install Apple's free **TestFlight** app from the
App Store, open the RavCom invitation link on the iPhone and tap *Install*. Updates then appear in TestFlight.

**Without TestFlight** the iOS app is installed with a sideloading tool and your own Apple ID:

1. Install **AltStore** (https://altstore.io) or **SideStore** (https://sidestore.io) on the iPhone.
2. In AltStore/SideStore → Sources → **+**, add the source
   `https://raw.githubusercontent.com/TheRaviolimeister/RavCom/dist/altstore-source.json`
3. Install “LR2021 Node” from that source. New versions then appear there and are installed automatically.

Alternatively install `LR2021-Node-ios.ipa` from the release with Sideloadly. With a free Apple ID the
app has to be re-signed every 7 days (AltStore/SideStore does this in the background). On iOS the app
connects to the node over Bluetooth (“Bluetooth (node)”, Bluetooth Low Energy, node software 1.6.1 or newer)
or over Wi-Fi (“Network (Pi)”); USB connections are not available.

For maintainers – setting up TestFlight once: Apple Developer Program membership; in App Store Connect an app
with the bundle ID `de.lr2021.lr2021App` and an API key (role Admin); in the GitHub repository the variable
`APPLE_TEAM_ID` and the secrets `ASC_KEY_ID`, `ASC_ISSUER_ID` and `ASC_KEY_P8` (content of the `.p8` file).
Every release then also uploads a signed build to TestFlight; give an external test group a public link.

## Connecting (Radio → ESP32 A / B → Connection)

| Type | When |
|---|---|
| **Network (Pi)** | phone/PC in the node's Wi-Fi: address `10.42.0.1` (USB network: `192.168.7.1`) |
| **Node cable** | PC via USB on the node's CP2102; the app logs in to the console and connects A, B and GPS over the one cable |
| **ESP32 USB** | a single modem directly over USB (“COM” socket) |
| **Bluetooth (node)** | Android: pair the node once (“LR2021-xxxx”, no PIN), then everything – both modems, GPS, mailbox – runs over one Bluetooth connection; the phone's Wi-Fi and mobile data stay free. iPhone (and Android, entries marked “BLE”): Bluetooth Low Energy – Search, select the node, confirm the pairing request once |
| **Demo** | simulated modem for trying things out |

**Web app:** the node can also serve this app as a web page (Settings → Connection → “Web app on the node”, or
in the node's web interface). Open `http://10.42.0.1/app/` in any browser – it connects to both modems, GPS and
mailbox through the node. Not in the web app: offline maps, serial/Bluetooth connections, Codec2.

## First steps

**Settings → Guide** walks through the first setup – connect, name, mode (Meshtastic / MeshCore / LR radio),
channel, own password, position, transmit power, offline map. Blue links jump straight to the matching setting.
A new node is called e.g. "RavCom V1 3f2a" until you give it your own name.
**Settings → Security** sets the node password (Wi-Fi, web, console) and controls Bluetooth pairing; the app
reminds you while the default password is still active.

## Features

- **Chat:** Meshtastic channels (default key and own keys), end-to-end encrypted direct messages
  (Meshtastic PKI), delivery confirmation, quick messages, SOS with position (MGRS). The paperclip
  sends your position from the node's GPS into any chat (MGRS and degrees; on Meshtastic also as a
  position packet).
- **LR radio 70 cm:** own plain-text channel with callsign (default 433.650 MHz, 125 kHz, SF9 – away from
  the licence-free devices on 433.92 MHz and from LoRa APRS), automatic acknowledgement, **photos (camera
  or gallery), voice messages and files** up to 1 MB. Pictures in three sizes (480 / 800 / 1280 px) or
  the original, the dialog shows the airtime; voice messages up to 2 minutes with **Codec2** (the amateur radio speech codec, 1600 bit/s = 200 bytes per
  second; 3200/1200/700 bit/s or AAC selectable under Settings → Chat);
  missing parts are requested selectively. A file is announced three times before it is sent and goes
  out with the highest permitted power; other nodes hold back their own transmissions meanwhile. The
  sender resends missing parts until every receiver reports the file complete, and before every part
  it waits while someone else is transmitting loudly on the frequency (also non-LoRa signals).
  **File speed** (Settings → LR radio 70 cm): *Automatic*, *Range* (normal LR settings), *Fast*
  (SF7, 250 kHz, about 6× faster) or *Very fast* (SF6, 500 kHz, about 20× faster). The file is announced on
  the normal channel, then sender and receivers switch to the fast settings on the same frequency for the
  transfer and come back afterwards; whoever does not answer there (too far away, older version) gets the
  file with the normal settings. *Automatic* picks the fastest level the weakest station heard in the last
  30 minutes can still decode. The picture quality is not changed.
  Optionally files go over a **2.4 GHz file channel**
  (2425 MHz, SF5, 812 kHz, about ten times faster, shorter range): the sender announces the file on
  70 cm, both sides switch to 2.4 GHz for the transfer and come back afterwards; if nobody answers
  there, the file is sent on 70 cm. Needs 2.4 GHz antennas and the setting on both sides.
- **Node mailbox:** connected through the node (Bluetooth, network or node cable), the app hands pictures
  and files to the node, which sends them on even after the phone disconnects. The node keeps receiving
  without the phone; on the next connection the app fetches everything it missed. **Radio → LR radio →
  “Find the quietest frequency”** lets the node measure for 1–60 minutes how busy each channel is (70 cm
  amateur band or the licence-free range); one of the quietest – or an own frequency – becomes the LR
  radio frequency.
- **Meshtastic on the node:** connected through the node, the node itself relays, answers requests and sends
  node info, position and telemetry – also when the phone is gone. Optional **band bridge 868 ↔ 433 MHz**
  (Settings → Meshtastic) joins both meshes. The official Meshtastic app or CLI can connect to the node at the
  same time (TCP 4403).
- **LoRa-APRS** (licensed amateurs, module B, 433.775 MHz): position beacon, stations on the map and in the node
  list, messages with acknowledgement, optional digipeater and iGate (Settings → LR radio → LoRa-APRS).
- **I²C devices** (carrier board, Settings → I²C devices): display, sensors, clock, buttons. Plug in a device, tap the
  plus and search; then choose what the display shows or whether readings go to the display and into the mesh.
- **Nodes:** every station heard (Meshtastic, MeshCore, LR radio) with signal, hops, device, battery,
  position, distance; request node info, position and telemetry, trace route, favourites, ignore.
- **Map:** topo, satellite, hybrid (aerial imagery with street names), street; save areas for offline
  use, waypoints, measuring, MGRS/locator; the map can rotate with the device. **Coverage map:** every
  received packet is recorded with your position and signal quality (green = good, red = weak); can be
  switched off and cleared under Settings → Map.
- **Radar and navigation:** situation display without internet that rotates with the compass;
  “Navigate” to a node or waypoint – an arrow shows direction and distance.
- **Radio:** mode per modem (Meshtastic, MeshCore listen-only, LR radio, manual), LoRa settings, power,
  noise level, statistics.
- **Monitor:** every packet raw and decrypted, reception log as CSV for range tests.
- **Transmit power:** legal maximum per frequency automatically, amateur radio mode with callsign.

## Building it yourself

Windows: `App\1_Setup.bat` (downloads Flutter, JDK and the Android SDK to `%USERPROFILE%\LR2021-Tools`),
then `App\2_Build.bat`. Result in `App\output\`.

Linux: install Flutter, then in the folder `App/source`:
```
bash tools/ci_prepare.sh
flutter build linux --release
```

GitHub Actions builds releases automatically (`.github/workflows/release.yml`) as soon as a tag
`vX.Y.Z` is pushed.

## Translations

The source code contains the German texts inside `tr('…')`; the English texts are in
`lib/i18n_en.dart`. Always write new texts with `tr()` and add the translation there.
