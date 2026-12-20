"""Sprache der Node: Deutsch oder Englisch, wie in der App eingestellt (Postfach-Einstellung „lang“).

Der Quelltext enthält die deutschen Texte. Übersetzt wird erst dort, wo ein Text die Node verlässt (App, Web, Protokoll,
Konsole): tr() sucht den fertigen Text in EN, auch mit eingesetzten Werten (%s, %d …). So wirkt ein Wechsel sofort.
Neuer Text: hier die Übersetzung mit denselben Platzhaltern in derselben Reihenfolge eintragen.
"""
import functools
import json
import logging
import re

_lang = "en"


def set_lang(v):
    global _lang
    if v in ("de", "en"):
        _lang = v


def load_lang(path="/etc/lr2021/node.json"):
    """Sprache aus der Konfiguration lesen (für Programme neben dem Dienst)."""
    try:
        with open(path) as f:
            set_lang((json.load(f).get("mailbox") or {}).get("lang"))
    except (OSError, ValueError, AttributeError):
        pass


def lang():
    return _lang


EN = {
    # ---------------------------------------------------------------- Postfach, Aufträge
    "keine Antwort vom Modem (Befehl %s)": "no answer from the modem (command %s)",
    "Nachricht fehlt": "message missing",
    "Datei größer als 1 MB": "file larger than 1 MB",
    "Datei leer oder größer als 1 MB": "file empty or larger than 1 MB",
    "Datei nicht (mehr) auf der Node": "file not on the node (any more)",
    "Paketgröße ungültig": "invalid package size",
    "Kein Update begonnen": "no update started",
    "Paket größer als angekündigt": "package larger than announced",
    "Paket unvollständig (%d von %d Byte)": "package incomplete (%d of %d bytes)",
    "Prüfsumme des Pakets stimmt nicht": "package checksum does not match",
    "Update über das Postfach geht hier nicht": "update through the mailbox is not possible here",
    "Bereich ungültig": "invalid range",
    "Bereich zu schmal": "range too narrow",
    "kein JSON": "not JSON",
    "unbekannter Befehl %s": "unknown command %s",
    "nicht verfügbar": "not available",
    "Modem antwortet nicht: %s": "modem does not answer: %s",
    "kein Rufzeichen auf der Node eingetragen": "no callsign set on the node",
    "nach Neustart fortgesetzt": "resumed after restart",
    "kündigt an": "announcing",
    "Ankündigung": "announcement",
    "sende %d Teile": "sending %d parts",
    "sende %d Teile schnell": "sending %d parts fast",
    "schnelle Übertragung (SF%d, %d kHz)": "fast transfer (SF%d, %d kHz)",
    "frage nach (%d/5)": "asking again (%d/5)",
    "wartet auf Antwort": "waiting for an answer",
    "Runde %d: %d fehlende Teile": "round %d: %d missing parts",
    "abgebrochen": "cancelled",
    "unvollständig": "incomplete",
    "vollständig bei %s": "complete at %s",
    "vollständig bei %s, unvollständig bei %s": "complete at %s, incomplete at %s",
    "unvollständig bei %s": "incomplete at %s",
    "keine Antwort": "no answer",
    "keine Bestätigung": "no acknowledgement",
    "fertig": "done",
    "fehler": "error",
    "Suchlauf über %d Kanäle": "scanning %d channels",
    "Durchgang %d, Rauschen %.0f dBm": "pass %d, noise %.0f dBm",
    "%d Durchgänge, ruhigste Frequenz %.4f MHz": "%d passes, quietest frequency %.4f MHz",
    "%d Durchgänge": "%d passes",
    "Postfach: Zeit von %d Einträgen berichtigt": "Mailbox: time of %d entries corrected",
    "Postfach bereit (%d gespeicherte Pakete, Steuerkanal TCP %d)": "Mailbox ready (%d stored packets, control channel TCP %d)",
    "Postfach: %d alte Einträge gelöscht (Aufbewahrung %g Tage)": "Mailbox: %d old entries deleted (kept for %g days)",
    "Postfach: Paket von %s": "Mailbox: packet from %s",
    "Postfach": "mailbox",
    "Postfach: Meshtastic": "Mailbox: Meshtastic",
    "Postfach: Auftrag auf %s": "Mailbox: job on %s",
    "Postfach: Aufräumen": "Mailbox: cleaning up",
    "Postfach: App verbunden (%s)": "Mailbox: app connected (%s)",
    "Postfach: App getrennt (%s)": "Mailbox: app disconnected (%s)",
    "Postfach startet nicht": "Mailbox does not start",
    "Postfach läuft nicht": "The mailbox is not running",
    "ESP32 %s neu gestartet – Funkwerte wieder gesetzt (%.3f MHz)": "ESP32 %s restarted – radio settings restored (%.3f MHz)",
    "ESP32 %s: Funkwerte setzen fehlgeschlagen: %s": "ESP32 %s: setting the radio values failed: %s",
    "ESP32 %s: gespeicherte Funkwerte gesetzt (%.3f MHz)": "ESP32 %s: stored radio settings applied (%.3f MHz)",
    "ESP32 %s stand im Standby – Empfang wieder gestartet": "ESP32 %s was in standby – reception started again",
    "ESP32 %s: Empfang starten fehlgeschlagen: %s": "ESP32 %s: starting reception failed: %s",
    "%s kündigt eine Datei an: %s (%d B, %d Teile)": "%s announces a file: %s (%d B, %d parts)",
    "Datei speichern: %s": "Storing the file: %s",
    "Datei von %s vollständig: %s (%d B)": "File from %s complete: %s (%d B)",
    "Kanal belegt (%.0f dBm, Rauschen %.0f dBm) – warte": "Channel busy (%.0f dBm, noise %.0f dBm) – waiting",
    "Senden auf %s: %s": "Sending on %s: %s",
    "Auftrag %s: Datei %s (%d B, %d Teile) auf %s": "Job %s: file %s (%d B, %d parts) on %s",
    "Auftrag speichern: %s": "Storing the job: %s",
    "Auftrag %s (%s) nach Neustart wieder aufgenommen": "Job %s (%s) resumed after restart",
    "Auftrag %s: volle erlaubte Leistung %d dBm": "Job %s: full permitted power %d dBm",
    "Auftrag %s: schneller Kanal SF%d, %d kHz, %s dBm": "Job %s: fast channel SF%d, %d kHz, %s dBm",
    "Auftrag %s: schneller Kanal: %s": "Job %s: fast channel: %s",
    "Auftrag %s: zurück auf den normalen Kanal: %s": "Job %s: back to the normal channel: %s",
    "Auftrag %s: keine Antwort auf dem schnellen Kanal – sende mit den normalen Werten":
        "Job %s: no answer on the fast channel – sending with the normal settings",
    "%s sendet %d Teile schnell (SF%d, %d kHz) – wechsle dorthin": "%s is sending %d parts fast (SF%d, %d kHz) – switching there",
    "Schnelle Datei von %s: Umschalten fehlgeschlagen: %s": "Fast file from %s: switching failed: %s",
    "zurück auf dem normalen LR-Kanal": "back on the normal LR channel",
    "Zurückschalten auf den normalen LR-Kanal fehlgeschlagen: %s": "Switching back to the normal LR channel failed: %s",
    "Auftrag %s: Funkwerte lesen/setzen: %s": "Job %s: reading/setting the radio values: %s",
    "Auftrag %s: Leistung zurückstellen: %s": "Job %s: restoring the power: %s",
    "Auftrag %s: %s – %s": "Job %s: %s – %s",
    "Suche %.3f MHz: %s": "Scan %.3f MHz: %s",
    "Suche: Funkwerte zurückstellen: %s": "Scan: restoring the radio values: %s",
    "Steuerkanal: %s – neuer Versuch": "Control channel: %s – trying again",
    "Steuerbefehl %s": "Control command %s",
    # ---------------------------------------------------------------- I²C
    "I²C-Leitung reagiert nicht": "I²C bus does not respond",
    "keine Messung": "no measurement",
    "Prüfsumme falsch": "wrong checksum",
    "keine gültige Messung": "no valid measurement",
    "Adresse %s ungültig": "address %s is invalid",
    "Gerätetyp %s kennt diese Node-Version nicht": "this node version does not know the device type %s",
    "Adresse %s kommt doppelt vor": "address %s is used twice",
    "I²C: Eintrag übersprungen: %s": "I²C: entry skipped: %s",
    "Kein I²C-Anschluss (%s)": "No I²C port (%s)",
    "Diese Node hat keinen I²C-Anschluss (Trägerplatine und Neustart nach dem Update nötig)":
        "This node has no I²C port (needs the carrier board and a reboot after the update)",
    "Die I²C-Leitung reagiert nicht – Kurzschluss, falsch angeschlossenes Gerät oder keine Trägerplatine":
        "The I²C bus does not respond – short circuit, wrongly connected device or no carrier board",
    "Die I²C-Leitung ist beim Prüfen von %s hängen geblieben": "The I²C bus got stuck while checking %s",
    "I²C %s (%s) antwortet wieder": "I²C %s (%s) answers again",
    "I²C %s (%s) antwortet nicht: %s": "I²C %s (%s) does not answer: %s",
    "Uhrenbaustein nach %s gestellt": "Clock chip set from %s",
    # ---------------------------------------------------------------- Uhr, Meshtastic, Web-App
    "Uhrenbaustein": "clock chip",
    "Uhr lässt sich nicht stellen: %s": "The clock cannot be set: %s",
    "Uhr nach %s gestellt (%s s)": "Clock set from %s (%s s)",
    "Uhr: gespeicherte Zeiten berichtigen": "Clock: correcting stored times",
    "Meshtastic-Schnittstelle bereit (TCP %d)": "Meshtastic interface ready (TCP %d)",
    "Meshtastic-Schnittstelle (TCP 4403) nicht gestartet": "Meshtastic interface (TCP 4403) not started",
    "Meshtastic-Schnittstelle: Nachricht": "Meshtastic interface: message",
    "Meshtastic-Schnittstelle: Verlauf": "Meshtastic interface: history",
    "Meshtastic-Programm verbunden: %s": "Meshtastic client connected: %s",
    "Meshtastic-Programm getrennt: %s": "Meshtastic client disconnected: %s",
    "Meshtastic: Weitergabe": "Meshtastic: forwarding",
    "AES-Schlüssel muss 16, 24 oder 32 Byte lang sein": "an AES key must be 16, 24 or 32 bytes long",
    "ungültiger öffentlicher Schlüssel": "invalid public key",
    "WebSocket abgelehnt: Herkunft %s": "WebSocket refused: origin %s",
    "WebSocket: Port %d nicht erreichbar: %s": "WebSocket: port %d not reachable: %s",
    "Web-App %s verbunden mit Port %d": "Web app %s connected to port %d",
    "Web-App %s getrennt (Port %d)": "Web app %s disconnected (port %d)",
    "Web-App aus": "Web app off",
    "Web-App an: %s": "Web app on: %s",
    "Web-App ist auf dieser Node nicht installiert": "The web app is not installed on this node",
    "Die Web-App ist ausgeschaltet (App: Einstellungen → Verbindung, oder auf der Startseite der Verwaltung unter http://<Node>/).":
        "The web app is switched off (app: Settings → Connection, or on the start page of the admin interface at http://<node>/).",
    # ---------------------------------------------------------------- Dienst
    "RavCom %s (%s) bereit – Web-Oberfläche auf Port %d": "RavCom %s (%s) ready – web interface on port %d",
    "Konfiguration %s nicht lesbar: %s": "Configuration %s not readable: %s",
    "%s nicht installiert": "%s not installed",
    "Zeitüberschreitung": "timeout",
    "%s: %s verbunden": "%s: %s connected",
    "%s: %s getrennt": "%s: %s disconnected",
    "ESP32 %s an %s (Firmware %s)": "ESP32 %s on %s (firmware %s)",
    "ESP32 %s (%s) getrennt: %s": "ESP32 %s (%s) disconnected: %s",
    "Schreiben auf ESP32 %s: %s": "Writing to ESP32 %s: %s",
    "GPS an %s": "GPS on %s",
    "GPS getrennt: %s": "GPS disconnected: %s",
    "%s auf TCP %d": "%s on TCP %d",
    "nicht gefunden": "not found",
    "keiner": "none",
    "Datei fehlt oder ist zu groß": "file missing or too large",
    "mindestens 8 Zeichen": "at least 8 characters",
    "Passwort geändert": "Password changed",
    "Neustart …": "Rebooting …",
    "Dienst startet neu …": "Service is restarting …",
    "8 bis 63 Zeichen, ohne Doppelpunkt": "8 to 63 characters, no colon",
    "Konsolen-Passwort: %s": "Console password: %s",
    "Neues Passwort für WLAN, Web und Konsole gesetzt": "New password set for Wi-Fi, web and console",
    "Passwort gesetzt – der Hotspot startet neu, danach mit dem neuen Passwort verbinden.":
        "Password set – the hotspot restarts, then connect with the new password.",
    # ---------------------------------------------------------------- Bluetooth
    "Bluetooth: Python ohne Bluetooth-Unterstützung": "Bluetooth: Python without Bluetooth support",
    "%s per Bluetooth auf RFCOMM-Kanal %d": "%s via Bluetooth on RFCOMM channel %d",
    "Bluetooth-Kanal %d: %s – neuer Versuch in 30 s": "Bluetooth channel %d: %s – trying again in 30 s",
    "Bluetooth-Sammelkanal auf RFCOMM %d": "Combined Bluetooth channel on RFCOMM %d",
    "Bluetooth-Sammelkanal %d: %s – neuer Versuch in 30 s": "Combined Bluetooth channel %d: %s – trying again in 30 s",
    "Bluetooth: App %s verbunden (Sammelkanal)": "Bluetooth: app %s connected (combined channel)",
    "Bluetooth: App %s getrennt": "Bluetooth: app %s disconnected",
    "Bluetooth: bestätigt – %s": "Bluetooth: confirmed – %s",
    "Bluetooth: %s gekoppelt": "Bluetooth: %s paired",
    "Bluetooth-Agent: %s": "Bluetooth agent: %s",
    "BlueZ fehlt": "BlueZ is missing",
    "kein Bluetooth-Adapter": "no Bluetooth adapter",
    "sichtbar als „%s“": "visible as “%s”",
    "„%s“ – nur gekoppelte Geräte": "“%s” – paired devices only",
    "neu starten …": "restarting …",
    "startet": "starting",
    "aus": "off",
    "aktiv": "active",
    "Bluetooth LE: App %s verbunden": "Bluetooth LE: app %s connected",
    "Bluetooth LE: App %s getrennt (%s)": "Bluetooth LE: app %s disconnected (%s)",
    "Bluetooth LE: Anzeige mit Namen abgelehnt (%s) – ohne Namen": "Bluetooth LE: advertising with name refused (%s) – without name",
    "Bluetooth LE bereit (%s, %s)": "Bluetooth LE ready (%s, %s)",
    "Bluetooth LE: %s – neuer Versuch in 30 s": "Bluetooth LE: %s – trying again in 30 s",
    "Bluetooth LE: bluetoothd neu gestartet – melde neu an": "Bluetooth LE: bluetoothd restarted – registering again",
    "Bluetooth LE startet nicht: %s": "Bluetooth LE does not start: %s",
    "Node ist schon mit einer anderen App verbunden": "The node is already connected to another app",
    "kein BLE-Adapter": "no BLE adapter",
    "bereit („%s“)": "ready (“%s”)",
    "fehlt": "missing",
    "Brücke beendet": "bridge ended",
    "andere Verbindung": "other connection",
    "Verbindung getrennt": "connection lost",
    "Bluetooth neu gestartet": "Bluetooth restarted",
    # ---------------------------------------------------------------- WLAN
    "Hotspot %s eingerichtet – Node ist im WLAN „%s“": "Hotspot %s set up – the node is on the Wi-Fi “%s”",
    "Hotspot „%s“ eingerichtet (Node ist gerade im Heim-WLAN)": "Hotspot “%s” set up (the node is on the home Wi-Fi right now)",
    "Hotspot %s läuft": "Hotspot %s is running",
    "Hotspot %s: %s": "Hotspot %s: %s",
    "Hotspot „%s“ aktiv": "Hotspot “%s” active",
    "Hotspot „%s“ konnte nicht starten – siehe Protokoll": "Hotspot “%s” could not start – see the log",
    "startet nicht: %s": "does not start: %s",
    "Heim-WLAN %s verbunden": "Home Wi-Fi %s connected",
    "Heim-WLAN „%s“ verbunden": "Home Wi-Fi “%s” connected",
    "Heim-WLAN %s: %s – zurück zum Hotspot": "Home Wi-Fi %s: %s – back to the hotspot",
    "Heim-WLAN „%s“ nicht erreichbar – Hotspot aktiv": "Home Wi-Fi “%s” not reachable – hotspot active",
    "Heim-WLAN seit 2 min weg – Hotspot startet": "Home Wi-Fi gone for 2 min – starting the hotspot",
    "Heim-WLAN weg – Hotspot aktiv": "Home Wi-Fi gone – hotspot active",
    "Alten NetworkManager-Hotspot entfernen": "Removing the old NetworkManager hotspot",
    "NetworkManager fehlt": "NetworkManager is missing",
    "NetworkManager fehlt – WLAN-Verwaltung aus": "NetworkManager is missing – Wi-Fi management off",
    "Heim-WLAN entfernt – Hotspot startet.": "Home Wi-Fi removed – starting the hotspot.",
    "WLAN-Name: 1 bis 32 Zeichen": "Wi-Fi name: 1 to 32 characters",
    "WLAN-Passwort: 8 bis 63 Zeichen": "Wi-Fi password: 8 to 63 characters",
    "Heim-WLAN anlegen: %s": "Setting up the home Wi-Fi: %s",
    "Gespeichert. Die Node wechselt jetzt ins Heim-WLAN „%s“ – der Hotspot geht aus. Klappt die Verbindung nicht, "
    "kommt der Hotspot nach ca. 1 min zurück. Über USB bleibt die Node immer erreichbar.":
        "Saved. The node now switches to the home Wi-Fi “%s” – the hotspot goes off. If the connection fails, the hotspot "
        "returns after about 1 min. The node always stays reachable via USB.",
    "Gespeichert – der Hotspot startet mit den neuen Werten neu. Danach neu verbinden.":
        "Saved – the hotspot restarts with the new values. Then connect again.",
    "Hotspot-Konfiguration %s geschrieben (SSID %s)": "Hotspot configuration %s written (SSID %s)",
    # ---------------------------------------------------------------- ESP32 aktualisieren
    "ESP32 A oder B": "ESP32 A or B",
    "Keine ESP32-Firmware (.bin)": "Not an ESP32 firmware (.bin)",
    "Datei: Firmware %s für ESP32 %s, Programm %d Bytes, SHA-256 %s": "File: firmware %s for ESP32 %s, program %d bytes, SHA-256 %s",
    "Die Datei ist für ESP32 %s, nicht für ESP32 %s": "The file is for ESP32 %s, not for ESP32 %s",
    "Datei nicht als LR2021-Modem-Firmware erkannt: %s": "File not recognised as LR2021 modem firmware: %s",
    "Für ESP32 %s läuft schon ein Update": "An update is already running for ESP32 %s",
    "Keine LR2021-Modem-Firmware: %s": "Not an LR2021 modem firmware: %s",
    "ESP32 %s hat Firmware %s – das Update über die Modem-Verbindung gibt es erst ab %s. Einmalig per USB: den ESP32 %s mit "
    "einem USB-Kabel (Buchse „UART“/„COM“) an einen USB-Anschluss der Node stecken und das Update noch einmal starten "
    "(oder am PC %s).":
        "ESP32 %s has firmware %s – updating over the modem link needs %s or later. Once via USB: connect the ESP32 %s with a "
        "USB cable (socket “UART”/“COM”) to a USB port of the node and start the update again (or on the PC %s).",
    "ESP32 %s (Firmware %s) antwortet auch an %s: einmaliges Flashen per USB":
        "ESP32 %s (firmware %s) also answers on %s: flashing once via USB",
    "Für das Flashen per USB wird das komplette Abbild (%s) gebraucht": "Flashing via USB needs the complete image (%s)",
    "%s – das USB-Kabel kann wieder ab, weitere Updates laufen über die Modem-Verbindung":
        "%s – the USB cable can be removed, further updates run over the modem link",
    "ESP32 %s ist nicht mehr verbunden": "ESP32 %s is no longer connected",
    "Update über %s (%d Baud)": "Update via %s (%d baud)",
    "Update erfolgreich (%s s): ESP32 %s läuft mit Firmware %s": "Update successful (%s s): ESP32 %s runs firmware %s",
    "Update fehlgeschlagen: %s": "Update failed: %s",
    "ESP32 %s ist nicht verbunden und kein eindeutiger freier USB-Port gefunden (%s)":
        "ESP32 %s is not connected and no single free USB port was found (%s)",
    "Flashen erfolgreich": "Flashing successful",
    "Flashen fehlgeschlagen (Code %d)": "Flashing failed (code %d)",
    "Flashen fehlgeschlagen: %s": "Flashing failed: %s",
    "Fehler: %s": "Error: %s",
    "ESP32 %s: %s": "ESP32 %s: %s",
    "ESP32 %s: Firmware %s → %s (automatisch aus dem Node-Paket)": "ESP32 %s: firmware %s → %s (automatic, from the node package)",
    "ESP32 %s automatisch: %s": "ESP32 %s automatic: %s",
    # ---------------------------------------------------------------- Node aktualisieren
    "Update eingespielt": "Update installed",
    "Update eingespielt: %s": "Update installed: %s",
    "Update eingespielt, Dienst startet neu": "Update installed, the service is restarting",
    "Kein gültiges Update-Paket (.tar.gz): %s": "Not a valid update package (.tar.gz): %s",
    "Ungültiger Pfad im Paket: %s": "Invalid path in the package: %s",
    "Ungültiger Link im Paket: %s": "Invalid link in the package: %s",
    "Ungültiger Eintrag im Paket: %s": "Invalid entry in the package: %s",
    "Paket unvollständig: lr2021/lr2021d.py fehlt": "Package incomplete: lr2021/lr2021d.py is missing",
    "Paket enthält weder lr2021/ noch debs/ noch install.sh": "The package contains neither lr2021/ nor debs/ nor install.sh",
    "Software ersetzt (alte Version: %s)": "Software replaced (old version: %s)",
    "%s/ aus der bisherigen Version übernommen": "%s/ kept from the previous version",
    "Keine gesicherte Version in %s": "No saved version in %s",
    "Version getauscht: %s ↔ %s": "Version swapped: %s ↔ %s",
    "Bitte als root ausführen: sudo lr2021-update …": "Please run as root: sudo lr2021-update …",
    "Dienst lr2021d neu gestartet": "Service lr2021d restarted",
    "Dienst-Neustart: %s": "Service restart: %s",
    "FEHLER: %s": "ERROR: %s",
    "LR2021 Systemkorrekturen aus %s": "RavCom system files from %s",
    "  installiert: %s": "  installed: %s",
    "  FEHLER: %s": "  ERROR: %s",
    "  lr2021-hotspot aktiviert (startet mit dem Neustart von lr2021d)": "  lr2021-hotspot enabled (starts when lr2021d restarts)",
    "  Heim-WLAN: pmf=1": "  Home Wi-Fi: pmf=1",
    "  root-Autologin entfernt": "  root auto-login removed",
    "  Overlay %s eingetragen (wirkt nach Neustart)": "  Overlay %s registered (active after a reboot)",
    "  Hinweis: %s fehlt – für i2cdetect: %s (braucht Internet)": "  Note: %s is missing – for i2cdetect: %s (needs internet)",
    "  Hinweis: %s fehlt – für ein Display: %s (braucht Internet)": "  Note: %s is missing – for a display: %s (needs internet)",
    "Systemkorrekturen fertig. lr2021d startet gleich neu und schaltet auf den neuen Hotspot um":
        "System files done. lr2021d restarts in a moment and switches to the new hotspot",
    "(WLAN-Verbindung bricht dabei kurz ab). Für das Overlay einmal neu starten.":
        "(the Wi-Fi connection drops briefly). Reboot once for the overlay.",
    "Nur auf einer seriellen Konsole benutzbar.": "Only usable on a serial console.",
    # ---------------------------------------------------------------- Modem (lrmodem.py)
    "unbekannter Befehl": "unknown command",
    "falsche Länge": "wrong length",
    "ungültiger Parameter": "invalid parameter",
    "beschäftigt / Warteschlange voll": "busy / queue full",
    "Senden in diesem Band nicht freigegeben": "transmitting is not enabled in this band",
    "Sendeleistung über Grenzwert": "transmit power above the limit",
    "Sendezeit-Limit (Duty Cycle) erreicht": "airtime limit (duty cycle) reached",
    "Kanal belegt (LBT)": "channel busy (LBT)",
    "falsche Modulationsart": "wrong modulation",
    "Fehler vom Funkchip": "error from the radio chip",
    "Funkchip nicht bereit": "radio chip not ready",
    "Firmware-Datei ungültig (kein ESP32-S3-Programm, zu groß, zu alt oder ohne Kennung)":
        "invalid firmware file (no ESP32-S3 program, too large, too old or without identifier)",
    "Firmware für das andere Modem (A/B)": "firmware for the other modem (A/B)",
    "Prüfung der Firmware fehlgeschlagen (SHA-256)": "firmware check failed (SHA-256)",
    "Fehler beim Schreiben in den Flash": "error while writing to the flash",
    "kein Update begonnen": "no update started",
    "%s (RadioLib %d)": "%s (RadioLib %d)",
    "%s (esp_err %s)": "%s (esp_err %s)",
    "COBS: Null im Rahmen": "COBS: zero in the frame",
    "COBS: Rahmen zu kurz": "COBS: frame too short",
    "Rahmen zu kurz": "frame too short",
    "CRC falsch": "wrong CRC",
    "kein ESP-Programm an %s": "no ESP program at %s",
    "ESP-Programm: %d Segmente": "ESP program: %d segments",
    "ESP-Programm abgeschnitten": "ESP program truncated",
    "ESP-Programm: Prüfsumme falsch": "ESP program: wrong checksum",
    "ESP-Programm abgeschnitten (SHA-256)": "ESP program truncated (SHA-256)",
    "ESP-Programm: SHA-256 falsch": "ESP program: wrong SHA-256",
    "keine ESP32-Firmware (.bin)": "not an ESP32 firmware (.bin)",
    "weder ein ESP-Programm noch ein komplettes Abbild mit Partitionstabelle":
        "neither an ESP program nor a complete image with a partition table",
    "Programm im Abbild abgeschnitten": "program in the image truncated",
    "Programm ist nicht für den ESP32-S3": "the program is not for the ESP32-S3",
    "Programm ohne SHA-256": "program without SHA-256",
    "Kennung mehrfach": "identifier found several times",
    "keine LR2021-Modem-Firmware (Kennung fehlt)": "not an LR2021 modem firmware (identifier missing)",
    "Firmware %s in der Datei ist älter als %s und wird vom Modem nicht angenommen":
        "firmware %s in the file is older than %s and is not accepted by the modem",
    "Modem hat Firmware %s – Update über die Leitung erst ab %s. Einmal per USB flashen.":
        "the modem has firmware %s – updating over the link needs %s or later. Flash once via USB.",
    "Firmware ist für ESP32 %s, angeschlossen ist ESP32 %s": "the firmware is for ESP32 %s, but ESP32 %s is connected",
    "Modem meldet Offset %d (Datei %d Bytes)": "the modem reports offset %d (file %d bytes)",
    "Update kommt nicht voran (Offset %d)": "the update makes no progress (offset %d)",
    "Modem meldet sich nach dem Update nicht": "the modem does not answer after the update",
    "Modem läuft mit %s statt %s (zurückgefallen auf die vorherige Firmware?)":
        "the modem runs %s instead of %s (fell back to the previous firmware?)",
    # ---------------------------------------------------------------- Meldungen der ESP32-Firmware beim Update
    "Neue Firmware bestaetigt (%s)": "New firmware confirmed (%s)",
    "Neue Firmware nicht bestaetigt, zurueck zur vorherigen": "New firmware not confirmed, back to the previous one",
    "Firmware-Update: %s Bytes in den App-Slot (%s Bytes)": "Firmware update: %s bytes into the app slot (%s bytes)",
    "Firmware-Update geprueft, Neustart": "Firmware update checked, restarting",
    "Firmware-Update abgebrochen": "Firmware update cancelled",
    "Firmware-Update abgebrochen (keine Daten)": "Firmware update cancelled (no data)",
    "Firmware-Update abgebrochen (Status %s)": "Firmware update cancelled (status %s)",
    "Firmware-Update fehlgeschlagen (Status %s, Fehler %s)": "Firmware update failed (status %s, error %s)",
}

_SPEC = re.compile(r"%[-+ #0]*\d*(?:\.\d+)?[a-zA-Z]")


def _compile():
    out = []
    for k, v in EN.items():
        if _SPEC.search(k):
            lit = _SPEC.split(k)
            out.append((sum(map(len, lit)), re.compile("(.*?)".join(re.escape(x) for x in lit), re.S), _SPEC.split(v)))
    out.sort(key=lambda x: -x[0])             # der genaueste Text zuerst
    return [(a, b) for _, a, b in out]


_PATTERNS = _compile()


@functools.lru_cache(maxsize=512)
def _en(s):
    if s in EN:
        return EN[s]
    if len(s) < 600:
        for rx, parts in _PATTERNS:
            m = rx.fullmatch(s)
            if m:
                g = m.groups()
                return "".join(p + (_en(g[i]) if i < len(g) else "") for i, p in enumerate(parts))
    return s


def tr(s):
    """Fertigen deutschen Text in die eingestellte Sprache bringen (mehrere Zeilen: jede für sich)."""
    if _lang == "de" or not isinstance(s, str) or not s:
        return s
    if "\n" in s:
        return "\n".join(_en(x) for x in s.split("\n"))
    return _en(s)


def tr_log(text):
    """Ausgabe von journalctl: den Teil nach INFO/WARNING/ERROR übersetzen."""
    if _lang == "de":
        return text
    out = []
    for ln in text.split("\n"):
        m = re.match(r"(.*?\b(?:DEBUG|INFO|WARNING|ERROR) )(.*)", ln)
        out.append(m.group(1) + _en(m.group(2)) if m else ln)
    return "\n".join(out)


def tr_fields(d, keys=("error", "meldung", "fehler", "ausgabe", "info")):
    """Kopie von d, in der die Textfelder übersetzt sind."""
    return {k: tr(v) if k in keys else v for k, v in d.items()} if _lang != "de" else d


class LogFilter(logging.Filter):
    """Protokoll gleich in der eingestellten Sprache schreiben."""

    def filter(self, rec):
        if _lang != "de":
            try:
                rec.msg, rec.args = tr(rec.getMessage()), ()
            except Exception:
                pass
        return True
