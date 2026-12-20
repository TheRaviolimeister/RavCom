# Changelog

## 1.12.2

- **Display shows file transfers:** while the node sends or receives a file over LR radio, the I²C display stops
  changing pages and shows the progress: percent, a bar with one box per part (missing parts stay empty), parts done,
  time so far and time left, the radio settings and, for resends, the round and the missing parts. Afterwards it shows
  the result for a few seconds (sent to / received from whom, size, time). Switch: Settings → I²C devices → display →
  *Show file transfers* (on by default). Node software 1.8.1.
- **Transfer screens:** the display says what is on its way (picture, voice message, video, text or file) with a
  matching symbol, packets fly between the symbol and an antenna, and it switches between three views: progress,
  a progress curve with forecast and speed, and the transmit power (dBm, mW, airtime per part) or the received
  signal (dBm, SNR, bars and a level per received part). The result screen draws its check mark.
- **Display pages your way:** Settings → I²C devices → display → *Pages and sequence*: tick the pages, drag them
  into your order and give each page its own time. *During a transfer* has its own list (progress, history, radio)
  with order and times, plus how long the result stays. *Advanced*: sliding page changes, the time line under the
  title and the speed of scrolling text (or off).
- **New look for all display pages:** small symbols (antenna, signal bars, battery, envelope, Wi-Fi, GPS satellite,
  sensor icons) and gentle motion: a packet travelling through a little mesh on the overview, a blinking colon and a
  seconds bar on the clock, a "listening" wave per modem on the radio page that jumps when a packet comes in, long
  messages scroll, and pages slide in from the side. A dotted line under the title fills up until the next page.

## 1.12.1

- **RavCom Flasher 2.0** with tabs *Flash*, *Update* and *Settings* and a light and dark mode (or like Windows).
  *Update* brings an existing node to the newest node software over the console cable or the network, and an ESP32
  over USB to the newest firmware while keeping its saved settings (*Flash* writes everything and resets them).
  Over the console cable the package goes at up to 1.5 MBaud as raw data instead of text: about 1–2 minutes instead
  of about 15, checked with its checksum and sent again more slowly if the line is not clean. *Settings* holds the
  node login, the web admin password, the console speed and an own node address.
- **Node cable:** the app connects again when the bridge on the node was left running by an app that was closed in
  the middle of a transfer (before, every new attempt kept it alive and the connection never came up). Modems A and B
  no longer open the cable at the same time ("access denied").

## 1.12.0

- **File speed for LR radio 70 cm** (Settings → LR radio 70 cm → File speed): pictures and files can go
  out about 6× (SF7, 250 kHz) or 20× faster (SF6, 500 kHz) on the same frequency, original quality
  included. The file is announced on the normal channel, the sender and the receivers switch to the fast
  settings for the transfer and come back afterwards. Stations that do not answer there (too far away, older
  version) get the file with the normal settings. *Automatic* (default) chooses by the signal of the stations
  heard recently. Works with the app alone and through the node (node software 1.7.0).
- **App name RavCom everywhere:** the Windows program is now `RavCom.exe` (was `lr2021_app.exe`) and gets a Start
  menu entry *RavCom*, so Windows search finds it by name; the old file is removed after the update. Window titles,
  program details, the Linux program and the web app title are RavCom as well.
- **New logo:** a ravioli with the four antennas of the node (868 MHz, 2× 2.4 GHz, 433 MHz) as app icon on all
  systems, in the web app and on the node web page; the RavCom lettering with the ravioli as "o" in the settings.
- **Update the node from the app** (Settings → Updates): the app downloads the newest node software from GitHub and
  sends it to the node over the existing connection (WLAN, cable or Bluetooth), with checksum check and progress.
  The app reports when new node software is available. Needs node software 1.12 once (install it through the web
  interface one last time).
- **File speed: custom values.** Besides *automatic*, *fast* and *faster* you can choose spreading factor and
  bandwidth for files yourself. The receivers switch to the announced values for the transfer and back afterwards,
  their own channel stays unchanged. A warning appears when the LR channel itself is set to non-standard values.
- **Speed and time left in the chat:** while a file is sent, the chat shows the radio values in use and about how
  long it will still take (also for files sent by the node).
- **Drag and drop:** on the PC and in the web app a file can be dragged into the LR radio chat to send it.
- **Web app: pictures after reloading.** The web app fetches sent and received pictures from the node again after the
  page was reloaded; *Load from the node* fetches any other file.
- **Guide:** Settings → Guide now explains all features, each with a link to its settings.
- **Radio page tidied up:** the Radio page now only shows what is needed to connect plus a short status per module.
  Mode, channel values, live level, modem details and tools moved to Settings → Radio and TX power.
- **Frequency correction:** new button *Measure now* – asks the neighbours for their node info and measures the
  crystal offset from their replies (up to 90 s). The switch *Adjust automatically* (and several other switches in
  the settings) could not be turned off visibly; fixed. The correction field now follows measured values.
- **Web app: pictures and files.** Sending pictures and files works in the web app (the picture is prepared once
  with a progress note instead of seemingly doing nothing). Sent and received pictures are shown in the chat and
  can be downloaded. In the web app some settings categories showed the wrong content; fixed.
- **Desktop app no longer freezes when sending a picture over the node cable:** data is written to the serial port
  in small pieces, so the window stays responsive; several transfers at once can no longer mix up and crash.
- **Windows app starts on PCs without the Visual C++ runtime:** the three Microsoft runtime files
  (vcruntime140.dll, vcruntime140_1.dll, msvcp140.dll) now come with the app. Before, a fresh Windows (for example a
  tablet) reported them as missing.
- **Node web app kept on updates:** an update package without the web app or the ESP32 firmware no longer removes
  them from the node; the existing ones stay.
- **Smaller node update package:** the web app is stored compressed only (about 8 MB instead of 27 MB), so the update
  is also practical over the USB console.
- The message shown when the web app is switched off now points to the right place (app: Settings → Connection, or
  the start page of the node's admin interface).
- **SD card image with every release:** each release now carries a fresh SD card image with the newest node
  software, firmware and web app. The RavCom Flasher always writes the newest one, so a freshly flashed node
  needs no update afterwards.
- **RavCom Flasher:** the write button stays usable when exactly one SD card or COM port is connected (before it
  stayed grey); the flasher is now English only; after writing and verifying, the SD card is ejected automatically.

## 1.11.0

- **iPhone: Bluetooth to the node.** The node now also offers Bluetooth Low Energy, which iPhones can use (they do
  not allow classic serial Bluetooth). On the iPhone: Radio → Bluetooth (node) → Search, select the node, confirm the
  pairing request once. Everything runs over this one connection like on Android: both modules, GPS and the node's
  mailbox. Android shows nearby nodes over Bluetooth Low Energy too (marked “BLE”); classic Bluetooth stays as before.
  Needs node software 1.6.1.
- **iPhone app through TestFlight** (when set up for the repository): install the TestFlight app, open the invitation
  link, install RavCom; updates then come through TestFlight. The unsigned app for AltStore/SideStore stays available.
- **I²C devices on the node (carrier board):** Settings → I²C devices. Plug in a device, tap the plus, search, done:
  the node finds it and suggests what it is; unknown sensors can be described by hand (register, factor, unit).
  Supported: displays 128×64 (SSD1306, SSD1315, SH1106), climate sensors (BME280, BMP280, BME680/688, SHT3x, SHT4x,
  AHT20/21, TMP117), light (BH1750), voltage/current/battery (INA219, INA226, MAX17048), clock (DS3231) and an
  8-pin expander for buttons and LEDs (PCF8574). Needs node software 1.6.
- **Display on the node:** overview, clock, last message, radio, readings and connection. Pages, brightness, night
  hours, switching off when idle and rotation are set in the app.
- **One language everywhere:** the display, the node's web page, its messages, log and update output now follow the
  language set in the app (English or German). Messages from the ESP32 firmware are shown in that language, too.
- **Use of the readings:** show on the display, send to the mesh (off by default), report the battery of the node;
  a DS3231 keeps the time while the node is switched off.
- **Node fixed:** after switching the node on (or a power cut) the radio modules kept their factory settings until an
  app connected – lower power, no frequency correction, default 433 MHz channel. The node now restores the last radio
  settings by itself within a few seconds.
- **Receiver adapts to the noise floor (ESP32 firmware 1.2.4):** the noise is measured every minute instead of every
  5 minutes, averaged, and the LNA of the carrier board is switched with finer thresholds. On both modules the
  receive boost of the radio chip (about 1 dB) is switched on at quiet locations and off in noisy ones.
- **Noise at the location** is shown for both modules (Radio → Modem) – useful for finding a good antenna position.
- **Firmware update fixed:** on nodes without a GPS receiver the search for one disturbed the firmware update of the
  ESP32, which then failed.
- LR radio packets are never relayed as Meshtastic packets any more.
- Radio page: the live channel box fits on narrow phones; “receiving/transmitting” is translated.
- Damaged file parts are discarded; they could make a node request parts of a file that does not exist for several minutes.
- Changing the radio settings is repeated when the module next to it is transmitting (the calibration of the radio chip fails during that time).

## 1.10.1

- **Node clock:** the node has no battery-backed clock. Without internet it now takes the time from GPS, or from the
  RavCom or Meshtastic app when it connects (internet before GPS before app). Entries stored before that are corrected,
  and no wrong time is sent into the mesh. The node's web page shows the time and its source.
- **Node fixed:** without a GPS receiver the node service stopped answering after a few hours (web page, new
  connections).
- **Sending fixed:** an invalid signal reading right after a transmission could make the node or the app wait up to
  60 seconds before every packet.

## 1.10.0

- **The node works on its own:** with Meshtastic it now relays packets, answers requests (node info, position,
  telemetry), acknowledges direct messages and sends its own node info, position and telemetry – also while no app
  is connected. The app hands this over to the node automatically and keeps the same node key.
- **Meshtastic apps on the node:** the official Meshtastic app and the Meshtastic CLI can connect to the node over
  Wi-Fi/USB (TCP port 4403). The RavCom app keeps working at the same time; messages sent from a Meshtastic app also
  appear in the RavCom chat. Can be switched off (Settings → Meshtastic).
- **Band bridge 868 ↔ 433 MHz** (Settings → Meshtastic, off by default): the node passes Meshtastic packets between
  both bands, so two meshes become one. Not in amateur radio mode.
- **LoRa-APRS** (433.775 MHz, licensed radio amateurs): new operating mode for module B with position beacons,
  APRS stations on the map and in the node list, APRS messages with acknowledgement, optional digipeater and
  internet gateway (iGate). Settings → LR radio → LoRa-APRS.
- **Coverage map:** every received packet is stored with your position and signal quality; the map shows where
  reception was good (green) or weak (red). Can be switched off and cleared (Settings → Map).
- **Web app:** the node can serve the RavCom app as a web page – open http://NODE/app/ in any browser, nothing to
  install. Switch it on in the app (Settings → Connection) or in the node's web interface.
- **Codec2 voice messages:** voice messages over LR radio now use Codec2, the speech codec of amateur radio
  (1600 bit/s by default; 3200, 1200 and 700 bit/s selectable). Two minutes of speech are about 24 KB instead of
  360 KB, so they arrive much faster. AAC can still be chosen (Settings → Chat). Not available in the web app.
- On the PC the map no longer shows a rough location from the internet as your own position; "automatic" now uses
  the node's GPS only.
- Node software lr2021d 1.5.0.

## 1.9.0

- **Licence:** from this version on RavCom is free for **noncommercial** use – build it, change it and reuse parts
  of it, with attribution ("RavCom by Raviolimeister"). Software: PolyForm Noncommercial 1.0.0, hardware
  documentation: CC BY-NC-SA 4.0. Selling needs permission. Disclaimer added (no warranty; radio regulations
  are the operator's responsibility). See NOTICE.
- **Guide in the app:** Settings → Guide shows the first steps (connect, name, mode, channel, password, position,
  power, offline map) with blue links that jump straight to the matching setting.
- **Easy first setup:** a new node gets a random name like "RavCom V1 3f2a" until you set your own.
- **Security:** Settings → Security sets one password for the node's Wi-Fi hotspot, web interface and console, and
  can stop new Bluetooth pairings. The app reminds you while the default password is still active. Forgot it?
  Rewrite the SD card.
- **RavCom Flasher** (Windows, `RavCom-Flasher.zip` in the release): writes the node SD card or flashes ESP32 A
  (868 MHz) / ESP32 B (433 MHz), always with the newest release, verified by checksum.
- **Node 1.4.0:** the node package now contains the ESP32 firmware; the node updates both modems automatically
  over the radio link when they run older firmware (1.2.0 or later).

## 1.8.1

- The project is now called **RavCom**. The app is named "RavCom", the node announces itself as "RavCom V1"
  (short name RAVC; the hand-wired prototype as "RavCom Proto", RAVP). Old default names are replaced
  automatically, names you chose yourself stay.
- Node software lr2021d 1.3.1: Wi-Fi hotspot and Bluetooth are now called "RavCom-xxxx" (the Wi-Fi password
  stays the same – connect your phone to the new network name once), web interface "RavCom".

## 1.8.0

- Everything that belongs to a node is stored on the node: names, callsign, operating modes, radio values,
  power, channels and the frequency correction of its modems. Every phone or PC that connects to the node gets
  the same settings; changes are written back to the node right away. A device that is connected to another
  node for the first time gives it its own name instead of copying the previous node's name.
- Complete chat history on the node: besides everything it receives, the node now also stores the messages
  sent from the app (with pictures, videos, voice messages and files). A second device connected to the same
  node fetches the whole conversation, including the files.
- New setting "Keep chat history and files" (Settings → Appearance and data): 1 day, 7, 30, 90 days, 1 year or
  forever (default). Applies to all chats and files in the app and on the connected node.
- The chat history of the app is stored in its own file and is no longer limited to the last 2000 messages.
- Node software lr2021d 1.3.0 (mailbox: own messages, node settings, retention).

## 1.7.9

- Every node keeps its own identity and frequency correction. The node ID now always follows the connected
  node (chip of ESP32 A); before, an app that had been used with one node sent with that node's ID when it was
  connected to another one, and the first node dropped those messages as its own.
- The frequency correction is stored per modem (chip ID), because every node has its own crystal.
- Automatic frequency correction no longer runs away: packets fetched from the node's mailbox and packets sent
  or relayed by other LR2021 nodes (which may correct themselves) are not measured any more, and a correction
  beyond ±50 ppm is refused. Stored implausible values are reset.

## 1.7.8

- A modem can no longer stay deaf in standby. After a restart of the ESP32 the radio is set up again and
  reception is started; if that last command got lost on the line, the modem kept transmitting but heard
  nothing (messages and files from other nodes never arrived). Now:
  - App: reception is started again until the modem reports that it listens, and every 15 s the app checks
    it (except after the "Standby" button in Radio → Tools)
  - Node software lr2021d 1.2.2: the mailbox checks every 20 s that the modems set up by the app are
    listening and restarts reception if one is stuck in standby (not during file jobs or a frequency scan)

## 1.7.7

- App: connecting over the node, ESP32 B was started twice at the same time (once automatically with A,
  once by "Connect node"); the second attempt closed the channel of the first and both failed with
  "Modem does not answer". Fixed, and a failed connection over the node is retried by itself
- App: while a modem is being configured nothing is sent, and "busy" (a packet still on air) is retried –
  before, ESP32 A could stay on the calibration frequency 30 MHz above the channel

## 1.7.6

- App: Bluetooth to the node asks for the Android permission "Nearby devices" (scan and connect) before
  connecting – before, Android refused the connection with "Need BLUETOOTH_SCAN permission"
- App: over the node (Bluetooth, network, node cable) both modems share one connection – one button
  "Connect node" / "Disconnect node", the connection type and node apply to both
- Node software lr2021d 1.2.1: pairing over Bluetooth is confirmed by the node itself (no PIN); before,
  the confirmation prompt of the phone was not answered

## 1.7.5

- Node software lr2021d 1.2.0 with a **mailbox**: the node keeps working without the phone
  - Everything received (Meshtastic and LR radio) is stored on the node; when the app connects – also for
    the first time – it fetches what it missed and shows it
  - On LR radio the node itself acknowledges messages and receives files completely (asks for missing
    parts, confirms)
  - Pictures and files sent from the app over the node are stored there and sent by the node – the phone
    can disconnect meanwhile; unfinished jobs continue after a restart
  - After an ESP32 restart the node sets the last radio values again
- App: **Bluetooth connection to the node** (Android). Pair the node once; both modems, GPS and the
  mailbox run over one Bluetooth connection, so the phone's Wi-Fi and mobile data stay free
- App + node: **find the quietest frequency** (Radio → LR radio). The node measures for a chosen time
  (1–60 minutes) how often each channel in the 70 cm band or the licence-free range is busy; the app
  lists the quietest with band plan notes and applies one, or an own frequency

- App: safer file and picture transfer over LR radio, node to node
  - The sender announces a file three times first (name, size, number of parts, airtime) and sends it
    with the highest permitted power for the frequency; afterwards the power goes back to the setting.
    Other nodes that hear the announcement hold back their own transmissions on that channel (beacons,
    messages) until the transfer is over
  - The sender keeps resending missing parts until every receiver reports the file complete. It only
    gives up when several rounds in a row bring no progress or nobody answers any more. Receivers keep
    asking for missing parts when nothing arrives, also if they heard only the announcement. Reports
    now carry the total number of missing parts (older versions read them as before)
  - Before every file part the node measures the signal level and waits while someone else is
    transmitting loudly on the frequency – also non-LoRa transmitters such as remote keys or FM
    voice, which the LoRa channel check (CAD) does not see. Parts that hit a busy channel are repeated
    later instead of being lost
  - Both can be switched under Settings → LR radio 70 cm ("Announce files and send them loud", "Wait
    for a free channel when sending files"), both on by default
- App: the LR radio channel moves from 433.875 MHz to **433.650 MHz** (125 kHz). It lies in the digital
  segment of the IARU band plan, away from the licence-free devices on 433.92 MHz and below LoRa APRS
  (433.775 MHz); an occupancy scan of 430–440 MHz found it free. Apps that still use the old default
  switch over once by themselves; a frequency you set yourself stays. Update every node, otherwise old
  and new versions do not hear each other on LR radio (Meshtastic EU_433 stays on 433.875 MHz)

## 1.7.4

- ESP32 firmware 1.2.2: new sub-GHz PA settings. 16–22 dBm use Semtech's recommended values (LR20xx
  datasheet, 915 MHz and 490 MHz tables), lower levels the 16 dBm setting with reduced drive. Before,
  low settings came out about 5 dB too strong and the output flattened out above about 12 dBm, so
  16–22 dBm delivered hardly more. Now the output follows the setting over the whole range (measured on
  868 and 433 MHz); on 433 MHz the maximum is about 21 dBm

## 1.7.3

- App: new setting "Files over 2.4 GHz (fast)" (Settings → LR radio 70 cm, off by default): pictures and
  files go out on 2425 MHz with SF5 / 812 kHz – a 15 KB photo takes seconds instead of minutes. The file is
  announced on 70 cm, receivers with the setting switch to 2.4 GHz and return after the transfer; if nobody
  answers there, it is sent on 70 cm as before. Needs 2.4 GHz antennas on both nodes
- ESP32 firmware 1.2.1: the end of a transmission is reported right after the airtime instead of up to
  80 ms later (matters for short packets, for example on 2.4 GHz)

## 1.7.2

- App: every part of a file or picture is sent twice over LR radio (the second copy eight parts later,
  so a short disturbance – for example a 433.92 MHz weather station or remote key – does not hit both).
  Receivers keep one copy of each part. Can be switched off under Settings → LR radio 70 cm

## 1.7.1

- App: the paperclip in the chat opens a menu – send your position (from the node's GPS), take a
  photo, pick a picture or video from the gallery, record a voice message (up to 2 minutes, about
  3 KB per second) or choose a file. Position works in every chat (Meshtastic also sends it as a
  position packet, so it appears on the map of the others); pictures, voice messages and files go
  over LR radio
- App: pictures can be sent in three sizes (small 480 px, medium 800 px – the new default – and large
  1280 px) or as the original; the dialog shows size and airtime of each. Files up to 1 MB (before
  200 KB); photos keep their orientation
- Node 1.1.1: an ESP32 with firmware older than 1.2.0 (for example on a perfboard build) can be brought
  to 1.2.0 through the node – connect it with a USB cable to a USB port of the node and upload the
  firmware in the web interface; the node finds the same modem on USB and flashes it. All later
  updates go over the modem line
- App: plain-text messages for the firmware-update status codes
- Documentation: perfboard builds stay supported by all firmware, node and app versions

## 1.7.0

- Carrier board 1.3: 868 MHz front end (Skyworks SE2435L, up to 1 W, LNA with bypass), a socket for a
  plug-in 868 MHz filter module (`hardware/filter868`), ESD shunt inductors at all four antenna
  connectors (< 0.05 dB), control lines to the front end as straight lanes
- ESP32 firmware 1.2.0 (the step from 1.1.0 or older to 1.2.0 must be flashed once over USB):
  - detects the 868 MHz front end, converts the transmit power to the drive level of the LR2021 and
    enforces the legal limits of the frequency (27 dBm in 869.4–869.65 MHz, otherwise 14 dBm), whatever
    is requested; switches the LNA automatically by the measured noise floor (or fixed on/off); RSSI
    refers to the antenna connector; new commands FE_GET / FE_SET
  - measured PA gain, filter loss, LNA gain and bypass loss can be stored (`lrmodem.py fe --pa-gain …`)
  - both modems can be updated over the modem link (node web interface or `lrmodem.py ota`); every
    update is checked (SHA-256, image check, correct modem A/B, version) before switching, and the
    modem goes back to the previous firmware if the new one does not come up. The radio pauses during
    an update (front end asleep, violet LED); stored settings are kept
- Node 1.1.0: ESP32 updates over the modem link (esptool only for an ESP32 on USB); I2C bus on header
  pins 3/5 for the carrier board's Qwiic/I2C sockets – always `/dev/i2c-1`, 100 kHz (overlay
  `lr2021-i2c1`, installed by the node update, reboot required); the node image includes i2c-tools
- App: recognises the front end and then allows the full 27 dBm in 869.4–869.65 MHz; Radio → Modem
  shows the front end (PA/bypass, power, noise floor) and switches the LNA (automatic / on / off)

## 1.6.6

- Maintenance release (no functional changes)

## 1.6.5

- Android: app update is downloaded to the app's own storage instead of the cache folder (the system
  could remove the file during the download)
- If an update download fails on Android, the download is opened in the browser instead

## 1.6.4

- Settings → App update shows where the update information came from (GitHub or mirror)

## 1.6.3

- Updates keep working when the GitHub API or the release downloads are disturbed: every release is
  also published in the branch `dist` (reachable via raw.githubusercontent.com and jsDelivr); the app
  falls back to it automatically and verifies every download with SHA-256
- The AltStore/SideStore source moved to
  `https://raw.githubusercontent.com/TheRaviolimeister/RavCom/dist/altstore-source.json`

## 1.6.2

- Radio: the receiver front-end calibration is now forced every time a modem is configured. Before, the
  LR2021 could receive without calibration (chip error 0x0200), which costs sensitivity and SNR.
  Firmware 1.0.16 does the same on its own; with app 1.6.2 the fix also works with firmware 1.0.15.
- Frequency correction is measured on every received packet (including relays of your own messages), so
  the crystal offset of the radio module is corrected automatically after a few packets.
- Data from the demo modem is no longer stored; demo nodes and messages from earlier versions are removed.
- ESP32 firmware 1.0.16

## 1.6.1

- iOS app (iPhone/iPad), installable with AltStore, SideStore or Sideloadly; the release contains an
  AltStore/SideStore source, so the app is updated automatically from there
- On iOS the app connects to the node over Wi-Fi (USB is not available on iOS)

## 1.6.0

First public release.

- App for Android, Windows and Linux, English and German, with automatic updates from the GitHub releases
- Meshtastic: channels, end-to-end encrypted direct messages (PKI), node info, position and telemetry requests, traceroute, waypoints
- LR radio (70 cm, amateur radio): text, beacon, images and files with selective retransmission
- Map (topo, satellite, hybrid, street; offline areas), radar and compass navigation to nodes and waypoints
- Connection to the node via Wi-Fi, USB network, Bluetooth or the serial console cable
- ESP32 modem firmware 1.0.15, node software with web interface, update packages
- Automatic crystal frequency correction from received packets
