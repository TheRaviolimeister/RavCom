#!/usr/bin/env python3
"""Postfach der LR2021 Node: die Node arbeitet auch ohne verbundenes Handy weiter.

  * hört an beiden Modems mit und speichert jedes empfangene Paket (rx.jsonl) – die App holt beim nächsten
    Verbinden alles ab, was sie verpasst hat, und wertet es wie live Empfangenes aus
  * LR-Funk (das Modul mit lr_role): Textbestätigungen, Dateien vollständig empfangen (fehlende Teile
    nachfordern, Bestätigung), eigene Dateiaufträge senden (ankündigen, mit voller erlaubter Leistung, nachsenden
    bis alle Empfänger vollständig sind, vorher warten, bis der Kanal frei ist)
  * Suche nach der ruhigsten Frequenz (Belegung über eine einstellbare Zeit)
  * Chatverlauf und Einstellungen der Node: selbst gesendete Nachrichten der App (own.jsonl, mit Dateien), die
    Einstellungen der App, die zu dieser Node gehören („app“), Aufbewahrungsdauer („keep_days“)
  * Steuerkanal für die App: TCP 2024 (und Kanal 4 der Seriell-/Bluetooth-Brücke), eine JSON-Zeile je Nachricht

Das Protokoll der LR-Funk-Pakete entspricht App/source/lib/mesh/lr_radio.dart und lr_file.dart.
Nur Python-Standardbibliothek.
"""
import base64
import hashlib
import json
import logging
import os
import queue
import random
import re
import socket
import struct
import threading
import time

from lrmodem import LrModem, ModemError, build_frame
from i2cdev import I2cHub, clean_devices
from meshnode import MeshNode
import nodelang
from nodeclock import CLOCK, mono

log = logging.getLogger("lr2021d.postfach")

BOX_DIR = "/var/lib/lr2021/mailbox"
RX_KEEP = 100000               # höchstens so viele empfangene Pakete (sonst gilt die Aufbewahrungsdauer)
OWN_KEEP = 50000               # höchstens so viele selbst gesendete Nachrichten
CONTROL_PORT = 2024
MAX_LINE = 4 * 1024 * 1024     # größte Steuerzeile (Datei bis 1 MB als Base64)

LR_TEXT, LR_BEACON, LR_ACK, LR_FILE, LR_FILE_ACK, LR_OFFER, LR_ANNOUNCE = 1, 2, 3, 4, 5, 6, 7
CHUNK = 180
CHUNK_FAST = 200               # Dateiteil auf dem schnellen Kanal (Paket bleibt unter 255 B)
FAST_IDLE = 5.0                # Empfänger: so lange ohne Pakete auf dem schnellen Kanal, dann zurück
MAX_MISSING = 90
TXID_BASE = 0xC000             # tx_ids der Node (die App bleibt darunter)

SETTINGS_DEFAULT = {
    "callsign": "",            # ohne Rufzeichen sendet die Node nichts (Amateurfunk)
    "name": "",
    "num": 0,                  # eigene Knotennummer (wie in der App)
    "lr_role": "",             # Modul im LR-Funk-Betrieb ('A' oder 'B'), leer = Node beantwortet nichts
    "auto_ack": True,
    "twice": True,
    "clear": True,
    "loud_dbm": {},            # Rolle -> höchste erlaubte Leistung für Dateien (rechnet die App aus)
    "fast_dbm": {},            # Rolle -> {Bandbreite Hz: erlaubte Leistung} für schnelle Dateien (Datei-Tempo)
    "radio": {},               # Rolle -> zuletzt von der App eingestellte LoRa-Werte (nach ESP-Neustart wieder setzen)
    "keep_days": 0,            # Nachrichten und Dateien so viele Tage aufbewahren (0 = unbegrenzt)
    "app": {},                 # Einstellungen der App, die zu dieser Node gehören (Korrektur, Betriebsarten, Namen …)
    "lang": "",                # Sprache der Node (de/en) wie in der App, leer = noch nicht eingestellt
    "tz_min": 0,               # Abstand der Ortszeit zu UTC in Minuten (von der App, für die Anzeige)
    "i2c": [],                 # Geräte am I²C-Anschluss (i2cdev.py)
    "mesh": {},                # Meshtastic auf der Node (meshnode.py): Kanäle, Namen, Schlüssel, Weiterleiten …
}


# ============================================================== LR-Funk-Pakete
def lr_parse(raw):
    raw = bytes(raw)
    if len(raw) < 13 or raw[0] != 0x4C or raw[1] != 0x52 or raw[2] != 1:
        return None
    try:
        t = raw[3]
        frm, pid = struct.unpack_from("<II", raw, 4)
        i = 12
        cl = raw[i]
        i += 1
        call = raw[i:i + cl].decode("utf-8", "replace")
        if len(raw[i:i + cl]) != cl:
            return None
        i += cl
        nl = 0
        if i < len(raw):
            nl = raw[i]
            i += 1
        name = raw[i:i + nl].decode("utf-8", "replace")
        i += nl
        return {"type": t, "from": frm, "id": pid, "call": call, "name": name, "body": raw[i:]}
    except (IndexError, struct.error):
        return None


def lr_build(t, frm, pid, call, name, body):
    c, n = call.encode()[:12], name.encode()[:39]
    return b"LR\x01" + bytes([t]) + struct.pack("<II", frm & 0xFFFFFFFF, pid & 0xFFFFFFFF) + \
        bytes([len(c)]) + c + bytes([len(n)]) + n + bytes(body)


def chunk_parse(body):
    try:
        xfer, size, idx, count = struct.unpack_from("<IIHH", body, 0)
        if count == 0 or idx >= count:
            return None
        i, mime, name = 12, None, None
        if idx == 0:
            ml = body[i]
            mime = body[i + 1:i + 1 + ml].decode("utf-8", "replace")
            i += 1 + ml
            nl = body[i]
            name = body[i + 1:i + 1 + nl].decode("utf-8", "replace")
            i += 1 + nl
        data = bytes(body[i:])
        if not chunk_plausible(size, idx, count, len(data)):
            return None
        return {"xfer": xfer, "size": size, "idx": idx, "count": count, "mime": mime, "name": name, "data": data}
    except (IndexError, struct.error):
        return None


def chunk_plausible(size, idx, count, n):
    """Passt die Länge eines Stücks zur gemeldeten Dateigröße und Anzahl? Sonst ist das Paket verfälscht, und für
    eine Datei, die es gar nicht gibt, würden minutenlang fehlende Teile angefordert."""
    if not 0 < size <= 4 * 1024 * 1024 or n == 0 or n > size:
        return False
    if count == 1:
        return n == size
    if 0 < idx < count - 1:             # mittlere Stücke sind alle gleich lang, das erste kürzer (mind. 40 B)
        return (count - 2) * n + 40 < size <= count * n
    return (count - 2) * 40 < size <= count * 255


def chunk_build(xfer, size, idx, count, data, mime="", name=""):
    out = struct.pack("<IIHH", xfer, size, idx, count)
    if idx == 0:
        m = mime[:40].encode()
        n = name.encode()
        if len(n) > 60:
            n = n[-60:]
        out += bytes([len(m)]) + m + bytes([len(n)]) + n
    return out + bytes(data)


def chunk_split(data, mime, name, xfer, size=CHUNK):
    """Wie FileChunk.split der App (Stück 0 ist kürzer, weil Name und Typ mitgehen)."""
    first = max(40, min(size, size - 2 - len(mime.encode()) - len(name.encode())))
    pieces = [data[:first]]
    o = len(pieces[0])
    while o < len(data):
        pieces.append(data[o:o + size])
        o += size
    n = len(pieces)
    return [chunk_build(xfer, len(data), i, n, pieces[i], mime, name) for i in range(n)]


def ack_parse(body):
    try:
        xfer, done, n = struct.unpack_from("<IBB", body, 0)
        miss = []
        i = 6
        for _ in range(n):
            if i + 2 > len(body):
                break
            miss.append(struct.unpack_from("<H", body, i)[0])
            i += 2
        total = struct.unpack_from("<H", body, i)[0] if i + 2 <= len(body) else len(miss)
        return {"xfer": xfer, "done": bool(done), "missing": miss, "total": max(total, len(miss))}
    except struct.error:
        return None


def ack_build(xfer, done, missing):
    m = list(missing)[:MAX_MISSING]
    return struct.pack("<IBB", xfer, 1 if done else 0, len(m)) + b"".join(struct.pack("<H", i) for i in m) + \
        struct.pack("<H", min(len(missing), 0xFFFF))


def chan_label(cfg):
    """Kurzname der Funkwerte für die Anzeige, z. B. „SF7 · 250 kHz“."""
    try:
        khz = cfg["bw_hz"] / 1000 if "bw_hz" in cfg else cfg["bw_khz"]   # Auftrag: bw_hz, Modem-config(): bw_khz
        return "SF%d · %s kHz" % (cfg["sf"], ("%g" % khz).replace(".", ","))
    except (KeyError, TypeError):
        return ""


def offer_parse(body):
    """Angebot (Typ 6): xfer u32 | frequenz u32 | bandbreite u32 | sf u8 | cr u8 | anzahl u16 | gesamtgröße u32"""
    try:
        xfer, freq, bw, sf, cr, count, size = struct.unpack_from("<IIIBBHI", body, 0)
        return {"xfer": xfer, "freq": freq, "bw": bw, "sf": sf, "cr": cr, "count": count, "size": size}
    except struct.error:
        return None


def offer_build(xfer, freq, bw, sf, cr, count, size):
    return struct.pack("<IIIBBHI", xfer, int(freq), int(bw), sf, cr, count, size)


def announce_parse(body):
    try:
        xfer, size, count, air = struct.unpack_from("<IIHH", body, 0)
        i = 12
        ml = body[i]
        mime = body[i + 1:i + 1 + ml].decode("utf-8", "replace")
        i += 1 + ml
        nl = body[i]
        name = body[i + 1:i + 1 + nl].decode("utf-8", "replace")
        if count == 0:
            return None
        return {"xfer": xfer, "size": size, "count": count, "air": air, "mime": mime, "name": name}
    except (IndexError, struct.error):
        return None


def announce_build(xfer, size, count, air, mime, name):
    m = mime[:40].encode()
    n = name.encode()
    if len(n) > 60:
        n = n[-60:]
    return struct.pack("<IIHH", xfer, size, count, max(0, min(int(air), 0xFFFF))) + bytes([len(m)]) + m + \
        bytes([len(n)]) + n


def send_order(n, lag=8):
    """Wie fileSendOrder der App: jedes Teil zweimal, die zweite Kopie [lag] Teile später, das letzte einmal am Ende."""
    if n < 2:
        return list(range(n))
    out = []
    for i in range(n - 1):
        out.append(i)
        if i >= lag:
            out.append(i - lag)
    for i in range(max(0, n - 1 - lag), n - 1):
        out.append(i)
    out.append(n - 1)
    return out


class ResendPolicy:
    """Weiter nachsenden, solange es besser wird (wie ResendPolicy der App)."""

    def __init__(self, max_stall=4, max_rounds=80):
        self.max_stall, self.max_rounds = max_stall, max_rounds
        self.rounds = self.stall = 0
        self.best = None

    def next(self, missing):
        self.rounds += 1
        if self.best is None or missing < self.best:
            self.best, self.stall = missing, 0
        else:
            self.stall += 1
        return missing > 0 and self.stall < self.max_stall and self.rounds <= self.max_rounds


RSSI_MIN = -140.0       # darunter meldet der Chip „ungültig“ (-255,5 dBm, mit Endstufe noch weniger)


class ChannelWatch:
    """Grundrauschen merken; „belegt“, wenn der Pegel deutlich darüber liegt (auch Fremdsender ohne LoRa)."""

    def __init__(self, margin=12.0):
        self.margin = margin
        self.quiet = []

    @property
    def floor(self):
        if not self.quiet:
            return None
        s = sorted(self.quiet)
        return s[min(len(s) - 1, int(len(s) * 0.2))]

    def busy(self, rssi):
        if rssi < RSSI_MIN:          # kein Messwert (kurz nach dem Senden): weder belegt noch Grundrauschen
            return False
        f = self.floor
        b = rssi > f + self.margin if f is not None else rssi > -85
        if not b:
            self.quiet.append(rssi)
            if len(self.quiet) > 40:
                self.quiet.pop(0)
        return b


def quiet_windows(channels, width_khz, step_khz, n=10):
    """Ruhigste Fenster aus der Kanalliste (je Fenster: höchste Belegung und stärkstes Signal darin)."""
    k = max(1, int(round(width_khz / step_khz)))
    res = []
    for s in range(0, len(channels) - k + 1):
        part = channels[s:s + k]
        mid = (part[0]["mhz"] + part[-1]["mhz"]) / 2
        res.append((max(c["busy"] for c in part), max(c["max_db"] for c in part), round(mid, 4)))
    res.sort()
    out = []
    for r in res:
        if all(abs(r[2] - o[2]) * 1000 >= width_khz for o in out):
            out.append(r)
        if len(out) >= n:
            break
    return [{"mhz": m, "busy": b, "max_db": d} for b, d, m in out]


# ============================================================== Modem-Anbindung
class TapPort:
    """Tut für LrModem so, als wäre es ein serieller Anschluss – hängt aber als zusätzlicher Client am ModemLink
    von lr2021d (sieht alles, was das ESP32 sendet; Schreiben geht an das ESP32)."""

    def __init__(self, link):
        self.link = link
        self.q = queue.Queue()
        self._closed = False
        link.add_client(self, "Postfach")

    def sendall(self, data):            # vom ModemLink (broadcast)
        if not self._closed:
            self.q.put(bytes(data))

    def read(self, n):
        try:
            return self.q.get(timeout=0.5)
        except queue.Empty:
            return b""

    def write(self, data):
        self.link.write(data)

    def close(self):
        if self._closed:
            return
        self._closed = True
        self.link.remove_client(self)


class NodeModem(LrModem):
    """LrModem mit eigenem Bereich für Folgenummern (128–255), damit sich Antworten nicht mit denen der App
    (1–127) vermischen, die am selben ESP32 hängt."""

    def __init__(self, port, timeout=3.0):
        super().__init__(port, timeout=timeout)
        self._nseq = 127
        self._txid = 0

    def request(self, cmd, payload=b"", timeout=None):
        with self._lock:
            self._nseq = 128 if self._nseq >= 255 else self._nseq + 1
            seq = self._nseq
            slot = queue.Queue()
            self._pending[(cmd, seq)] = slot
        try:
            self.ser.write(build_frame(cmd, seq, payload))
            try:
                resp = slot.get(timeout=timeout or self.timeout)
            except queue.Empty:
                raise TimeoutError("keine Antwort vom Modem (Befehl 0x%02X)" % cmd)
        finally:
            with self._lock:
                self._pending.pop((cmd, seq), None)
        status = struct.unpack("<h", resp[:2])[0]
        if status != 0:
            raise ModemError(status, None, resp[2:])
        return resp[2:]

    def next_txid(self):
        self._txid = (self._txid + 1) % 0x4000
        return TXID_BASE + self._txid


def apply_cfg(m, c, power=None, freq_mhz=None):
    """LoRa-Einstellung setzen. Solange das Modul selbst oder das Modul daneben sendet, lehnt der Funkchip das ab
    (beschäftigt bzw. Kalibrierung gescheitert) – dann kurz warten und noch einmal."""
    for attempt in range(10):
        try:
            _apply_cfg(m, c, power, freq_mhz)
            return
        except ModemError as e:
            if e.status not in (-4, -8) or attempt == 9:
                raise
            time.sleep(0.5 + random.random() * 0.5)


def _apply_cfg(m, c, power=None, freq_mhz=None):
    """LoRa-Einstellung aus einem config()-Ergebnis (oder den von der App gemeldeten Werten) setzen."""
    if "freq_hz" in c:                  # Format der App
        m.set_lora((freq_mhz or c["freq_hz"] / 1e6), c["bw_hz"] / 1e3, c["sf"], c["cr"], c["sync"],
                   c["power"] if power is None else power, c["preamble"], iq_inverted=bool(c.get("iq", False)))
    else:
        m.set_lora(freq_mhz or c["freq_mhz"], c["bw_khz"], c["sf"], int(str(c["cr"])[2:]), int(c["sync"], 16),
                   c["power_dbm"] if power is None else power, c["preamble"], crc=c.get("crc", True),
                   iq_inverted=c.get("iq_inverted", False), implicit_len=c.get("implicit_len") or 0)
    m.rx_start()


def cfg_matches(cfg, c):
    """Entspricht die Einstellung des Modems (config()) den von der App gemeldeten Werten?"""
    if "bw_khz" not in cfg:             # steht nicht auf LoRa
        return False
    return (abs(cfg["freq_mhz"] * 1e6 - c["freq_hz"]) < 2 and abs(cfg["bw_khz"] * 1e3 - c["bw_hz"]) < 100
            and cfg["sf"] == c["sf"] and int(str(cfg["cr"])[2:]) == c["cr"] and int(cfg["sync"], 16) == c["sync"]
            and cfg["power_dbm"] == c["power"] and cfg["preamble"] == c["preamble"]
            and bool(cfg["iq_inverted"]) == bool(c.get("iq", False)))


# ============================================================== Aufträge
class Job:
    _seq = 0

    def __init__(self, kind, role, **kw):
        Job._seq += 1
        self.id = "%d-%d" % (int(time.time()), Job._seq)
        self.kind, self.role = kind, role
        self.state, self.info, self.progress = "wartet", "", 0.0
        self.created = time.time()
        self.finished_at = None
        self.cancelled = False
        self.params = kw
        # Datei
        self.data = b""
        self.chunks = []
        self.sent = set()
        self.pending = set()
        self.missing_by = {}
        self.acked_by = []
        self.policy = ResendPolicy()
        self.round = self.probes = 0
        self.resume = False
        self.last_ack = 0.0
        self.result = None
        self.chan = ""                  # Funkwerte, mit denen gerade gesendet wird (Anzeige in der App)
        self.eta = None                 # geschätzte Restzeit der ersten Runde in s
        self.started = None             # mono() bei Beginn des Sendens (Anzeige)
        self.ended = None               # mono() bei Ende
        self.radio = {}                 # Sendewerte für die Anzeige: mhz, dbm, sf, bw_khz
        self.txlog = []                 # (mono, Luftzeit in ms) je gesendetem Teil
        self.last_air = None

    def public(self):
        d = {"id": self.id, "kind": self.kind, "role": self.role, "state": self.state, "info": self.info,
             "progress": round(self.progress, 3), "created": self.created, "finished": self.finished_at}
        if self.kind == "file":
            d.update(xfer=self.params.get("xfer"), name=self.params.get("name"), size=len(self.data),
                     parts=len(self.chunks), acked_by=list(self.acked_by),
                     missing_by=dict(self.missing_by), round=self.round, chan=self.chan, eta=self.eta)
        if self.kind == "scan":
            d.update(params={k: self.params.get(k) for k in ("from_mhz", "to_mhz", "bw_khz", "minutes")})
        return d


# ============================================================== Postfach
class Mailbox:
    def __init__(self, hub, cfg, box_dir=BOX_DIR):
        self.hub, self.cfg, self.dir = hub, cfg, box_dir
        self.node_id = ""              # setzt lr2021d (Kennung der Node, z. B. 6AEC)
        self.node = None               # setzt lr2021d (Passwort, Bluetooth); None im Test
        os.makedirs(os.path.join(box_dir, "files"), exist_ok=True)
        os.makedirs(os.path.join(box_dir, "jobs"), exist_ok=True)
        self.lock = threading.RLock()
        self.settings = dict(SETTINGS_DEFAULT)
        self.settings.update(cfg["mailbox"] or {})
        self.rx_path = os.path.join(box_dir, "rx.jsonl")
        self.last_id, self.rx_lines = self._scan(self.rx_path)
        self.own_path = os.path.join(box_dir, "own.jsonl")
        self.own_last, self.own_lines = self._scan(self.own_path)
        self.rxq = queue.Queue()
        self.resp = {r: queue.Queue() for r in hub.links}
        self.jobs = []
        self.inx = {}
        self.in_done = []               # zuletzt vollständig empfangene Dateien (Anzeige)
        self.done_x = {}
        self.seen = {}
        self.quiet_until = {r: 0.0 for r in hub.links}
        self.watch = {r: ChannelWatch() for r in hub.links}
        self.clients = []
        self.scanning = set()
        self.scan_result = self._load_json("scan.json")
        self.busy = set()              # Rollen, auf denen gerade ein Auftrag läuft
        self.fast_rx = {}              # Rolle -> Empfang einer schnellen Datei läuft (Datei-Tempo)
        self.modems = {}
        for role, link in hub.links.items():
            m = NodeModem(TapPort(link))
            m.on_rx = (lambda ev, r=role: self.rxq.put((r, ev)))
            m.on_boot = (lambda ev, r=role: threading.Thread(target=self._on_boot, args=(r,), daemon=True).start())
            self.modems[role] = m
        self._load_jobs()
        self.mesh = MeshNode(self)
        self.i2c = I2cHub(self)
        self.mesh.listeners.append(self._on_mesh_text)
        self._boot_ids = (self.last_id, self.own_last)      # was danach kommt, trägt evtl. noch eine falsche Zeit
        CLOCK.listeners.append(self._clock_stepped)

    def _clock_stepped(self, delta, old):
        """Uhr zum ersten Mal gestellt: seit dem Start gespeicherte Einträge auf die richtige Zeit bringen."""
        def fix(path, first):
            out, n = [], 0
            try:
                with open(path) as f:
                    for line in f:
                        try:
                            it = json.loads(line)
                            if it["id"] > first:
                                it["t"] = round(it["t"] + delta, 3)
                                msg = it.get("msg")
                                if isinstance(msg, dict) and msg.get("i") == "Meshtastic-App" and "at" in msg:
                                    msg["at"] = int(msg["at"] + delta * 1000)
                                line = json.dumps(it, ensure_ascii=False, separators=(",", ":")) + "\n"
                                n += 1
                        except (ValueError, KeyError, TypeError):
                            pass
                        out.append(line)
            except OSError:
                return 0
            if n:
                with open(path + ".neu", "w") as f:
                    f.writelines(out)
                os.replace(path + ".neu", path)
            return n
        with self.lock:
            n = fix(self.rx_path, self._boot_ids[0]) + fix(self.own_path, self._boot_ids[1])
            self.mesh.clock_stepped(delta, old)
        if n:
            log.info("Postfach: Zeit von %d Einträgen berichtigt", n)

    # ---------------------------------------------------------------- Start
    def start(self, port=CONTROL_PORT):
        threading.Thread(target=self._rx_loop, daemon=True).start()
        for role in self.modems:
            threading.Thread(target=self._worker, args=(role,), daemon=True).start()
        threading.Thread(target=self._serve_tcp, args=(port,), daemon=True).start()
        threading.Thread(target=self._housekeeping, daemon=True).start()
        threading.Thread(target=self._rx_guard, daemon=True).start()
        threading.Thread(target=self._mesh_loop, daemon=True).start()
        self.i2c.start()
        log.info("Postfach bereit (%d gespeicherte Pakete, Steuerkanal TCP %d)", self.rx_lines, port)

    def status(self):
        with self.lock:
            return {"pakete": self.rx_lines, "letzte_id": self.last_id,
                    "auftraege": [nodelang.tr_fields(j.public()) for j in self.jobs if j.finished_at is None],
                    "lr_modul": self.settings.get("lr_role"), "rufzeichen": self.settings.get("callsign"),
                    "app_verbunden": len(self.clients), "suche": bool(self.scanning),
                    "meshtastic": self.mesh.status()}

    # ---------------------------------------------------------------- Speicher
    def _scan(self, path):
        last, n = 0, 0
        try:
            with open(path) as f:
                for line in f:
                    n += 1
                    try:
                        last = max(last, json.loads(line)["id"])
                    except (ValueError, KeyError):
                        pass
        except OSError:
            pass
        return last, n

    def _load_json(self, name):
        try:
            with open(os.path.join(self.dir, name)) as f:
                return json.load(f)
        except (OSError, ValueError):
            return None

    def _save_json(self, name, obj):
        tmp = os.path.join(self.dir, name + ".neu")
        with open(tmp, "w") as f:
            json.dump(obj, f, ensure_ascii=False)
        os.replace(tmp, os.path.join(self.dir, name))

    def _gps_pos(self):
        """Aktuelle GPS-Position der Node (höchstens 2 min alt) oder None."""
        fix = getattr(getattr(self.hub, "gps", None), "fix", None) or {}
        if fix.get("valid") and "lat" in fix and mono() - fix.get("_mono", -1e9) < 120:
            return fix["lat"], fix["lon"]
        return None

    def _store(self, role, ev):
        with self.lock:
            self.last_id += 1
            item = {"id": self.last_id, "t": round(time.time(), 3), "role": role, "rssi": ev["rssi"],
                    "snr": ev["snr"], "fe": ev["freq_error"], "crc": ev["crc_error"], "d": ev["data"].hex()}
            pos = self._gps_pos()
            if pos:                    # für die Abdeckungskarte der App
                item["lat"], item["lon"] = round(pos[0], 6), round(pos[1], 6)
            with open(self.rx_path, "a") as f:
                f.write(json.dumps(item, separators=(",", ":")) + "\n")
            self.rx_lines += 1
            if self.rx_lines > RX_KEEP + 1000:
                self._trim_rx()
        self._push({"op": "cursor", "last": item["id"], "role": role})
        return item

    def _trim_rx(self):
        with open(self.rx_path) as f:
            lines = f.readlines()[-RX_KEEP:]
        tmp = self.rx_path + ".neu"
        with open(tmp, "w") as f:
            f.writelines(lines)
        os.replace(tmp, self.rx_path)
        self.rx_lines = len(lines)

    def sync(self, since, limit=150, path=None, head=None):
        items, more = [], False
        try:
            with open(path or self.rx_path) as f:
                for line in f:
                    try:
                        it = json.loads(line)
                    except ValueError:
                        continue
                    if it.get("id", 0) <= since:
                        continue
                    if len(items) >= limit:
                        more = True
                        break
                    items.append(it)
        except OSError:
            pass
        return {"items": items, "more": more, "last": items[-1]["id"] if items else since,
                "head": self.last_id if head is None else head}

    # ---------------------------------------------------------------- Chatverlauf der App
    def add_own(self, msg, data=None):
        """Selbst gesendete Nachricht der App merken, damit jedes Gerät an dieser Node den ganzen Verlauf sieht.
        Gleiche Nachricht später noch einmal (neuer Status) = neuer Eintrag, die App nimmt den letzten."""
        if not isinstance(msg, dict) or "c" not in msg:
            raise ValueError("Nachricht fehlt")
        fname = None
        if data:
            raw = base64.b64decode(data)
            if len(raw) > 1024 * 1024:
                raise ValueError("Datei größer als 1 MB")
            base = os.path.basename(str(msg.get("file") or "datei").replace("\\", "/"))
            fname = "own_%d_%s" % (int(time.time() * 1000), re.sub(r"[^A-Za-z0-9._-]", "_", base)[-60:])
            with open(os.path.join(self.dir, "files", fname), "wb") as f:
                f.write(raw)
        with self.lock:
            self.own_last += 1
            item = {"id": self.own_last, "t": round(time.time(), 3), "msg": msg}
            if fname:
                item["fname"] = fname
            with open(self.own_path, "a") as f:
                f.write(json.dumps(item, ensure_ascii=False, separators=(",", ":")) + "\n")
            self.own_lines += 1
            if self.own_lines > OWN_KEEP + 1000:
                self.own_lines = self._keep_lines(self.own_path, lambda it: True, OWN_KEEP)
        return item["id"], fname

    def file_get(self, name):
        name = os.path.basename(str(name))
        path = os.path.join(self.dir, "files", name)
        if not name or not os.path.isfile(path):
            raise ValueError("Datei nicht (mehr) auf der Node")
        with open(path, "rb") as f:
            return {"name": name, "data": base64.b64encode(f.read()).decode()}

    def file_find(self, xfer=None, name=None, size=None):
        """Empfangene Datei suchen (für Geräte, die sie nicht selbst gespeichert haben, z. B. die Web-App nach dem
        Neuladen): nach Übertragungsnummer, sonst nach Name und Größe; die neueste passende."""
        hit = None
        try:
            with open(os.path.join(self.dir, "files.jsonl")) as f:
                for line in f:
                    try:
                        it = json.loads(line)
                    except ValueError:
                        continue
                    if xfer is not None and it.get("xfer") == xfer:
                        hit = it
                    elif it.get("xfer") is None and name and it.get("name") == name and \
                            (size is None or it.get("size") == size):
                        hit = it
        except OSError:
            pass
        if not hit:
            raise ValueError("Datei nicht (mehr) auf der Node")
        return self.file_get(hit["file"])

    def _update_op(self, op, req):
        """Node-Update von der App: Paket stückweise hochladen, Prüfsumme vergleichen, dann einspielen (wie die
        Web-Oberfläche). Der Dienst startet danach neu."""
        part = os.path.join(os.path.dirname(self.dir.rstrip("/")) or self.dir, "app-update.part")
        if op == "update_begin":
            size = int(req.get("size", 0))
            if not 0 < size <= 64 * 1024 * 1024:
                raise ValueError("Paketgröße ungültig")
            self._upd = {"size": size, "sha": str(req.get("sha256", "")).lower(), "got": 0}
            open(part, "wb").close()
            return {"ok": True}
        u = getattr(self, "_upd", None)
        if not u:
            raise ValueError("Kein Update begonnen")
        if op == "update_chunk":
            off = int(req.get("off", -1))
            if off != u["got"]:
                return {"ok": False, "got": u["got"]}      # App setzt an dieser Stelle fort
            raw = base64.b64decode(req.get("data", ""))
            if u["got"] + len(raw) > u["size"]:
                raise ValueError("Paket größer als angekündigt")
            with open(part, "ab") as f:
                f.write(raw)
            u["got"] += len(raw)
            return {"ok": True, "got": u["got"]}
        # update_end
        self._upd = None
        with open(part, "rb") as f:
            data = f.read()
        try:
            os.remove(part)
        except OSError:
            pass
        if len(data) != u["size"]:
            raise ValueError("Paket unvollständig (%d von %d Byte)" % (len(data), u["size"]))
        if u["sha"] and hashlib.sha256(data).hexdigest() != u["sha"]:
            raise ValueError("Prüfsumme des Pakets stimmt nicht")
        return self.node.apply_update(data)

    def _keep_lines(self, path, keep, last=None):
        """Datei zeilenweise filtern (und auf die letzten `last` Zeilen kürzen). Gibt die Zeilenzahl zurück."""
        try:
            with open(path) as f:
                lines = f.readlines()
        except OSError:
            return 0
        out = []
        for line in lines:
            try:
                if keep(json.loads(line)):
                    out.append(line)
            except ValueError:
                pass
        if last is not None:
            out = out[-last:]
        if len(out) != len(lines):
            tmp = path + ".neu"
            with open(tmp, "w") as f:
                f.writelines(out)
            os.replace(tmp, path)
        return len(out)

    def prune(self):
        """Alles löschen, was älter als die Aufbewahrungsdauer ist (Pakete, eigene Nachrichten, Dateien)."""
        days = float(self.settings.get("keep_days") or 0)
        if days <= 0:
            return 0
        cut = time.time() - days * 86400
        with self.lock:
            before = self.rx_lines + self.own_lines
            self.rx_lines = self._keep_lines(self.rx_path, lambda it: it.get("t", 0) >= cut)
            self.own_lines = self._keep_lines(self.own_path, lambda it: it.get("t", 0) >= cut)
            gone = before - self.rx_lines - self.own_lines
        fdir = os.path.join(self.dir, "files")
        for fn in os.listdir(fdir):
            p = os.path.join(fdir, fn)
            try:
                if os.path.isfile(p) and os.path.getmtime(p) < cut:
                    os.remove(p)
                    gone += 1
            except OSError:
                pass
        if gone:
            log.info("Postfach: %d alte Einträge gelöscht (Aufbewahrung %g Tage)", gone, days)
        return gone

    def update_settings(self, new):
        with self.lock:
            for k in SETTINGS_DEFAULT:
                if k in new:
                    if k == "app" and isinstance(new[k], dict):
                        merged = dict(self.settings.get(k) or {})
                        merged.update(new[k])
                        self.settings[k] = merged
                    elif k == "mesh" and isinstance(new[k], dict):
                        # der Meshtastic-Schlüssel gehört der Node: ein vorhandener wird nicht ersetzt
                        merged = dict(new[k])
                        old = (self.settings.get(k) or {}).get("priv")
                        if old:
                            merged["priv"] = old
                        self.settings[k] = merged
                    elif k in ("radio", "loud_dbm", "fast_dbm") and isinstance(new[k], dict):
                        # je Modul: Werte eines gerade nicht verbundenen Moduls behalten
                        merged = dict(self.settings.get(k) or {})
                        merged.update(new[k])
                        if k in ("loud_dbm", "fast_dbm"):
                            merged = {r: v for r, v in merged.items() if r in new[k]}
                        self.settings[k] = merged
                    else:
                        self.settings[k] = new[k]
            self.cfg.update(mailbox=self.settings)
        nodelang.set_lang(self.settings.get("lang"))
        return dict(self.settings)

    # ---------------------------------------------------------------- Empfang
    def _rx_loop(self):
        while True:
            role, ev = self.rxq.get()
            try:
                self._store(role, ev)
                if not ev["crc_error"]:
                    self.i2c.on_rx(role, ev)
                if not ev["crc_error"] and role == self.settings.get("lr_role"):
                    self._on_lr(role, ev)
                elif not ev["crc_error"]:
                    self.mesh.on_rx(role, ev)
            except Exception:
                log.exception("Postfach: Paket von %s", role)

    def _on_mesh_text(self, role, p, ev):
        if p.port == 1 and p.payload:
            n = self.mesh.nodes.get("%08x" % p.frm) or {}
            self.i2c.on_text(n.get("long") or "!%08x" % p.frm, p.payload.decode("utf-8", "replace"), dm=p.dest == self.me)

    def _mesh_loop(self):
        while True:
            time.sleep(10)
            try:
                self.mesh.tick()
            except Exception:
                log.exception("Postfach: Meshtastic")

    def queue_tx(self, role, pkt, delay=0.0):
        """Paket (z. B. Meshtastic) über die Warteschlange des Moduls senden, auf Wunsch verzögert."""
        if role not in self.resp:
            return
        if delay:
            t = threading.Timer(delay, lambda: self.resp[role].put(pkt))
            t.daemon = True
            t.start()
        else:
            self.resp[role].put(pkt)

    def _on_boot(self, role):
        """ESP32 neu gestartet: die zuletzt von der App gesetzten Funkwerte wieder einstellen."""
        c = (self.settings.get("radio") or {}).get(role)
        if not c:
            return
        time.sleep(1.5)
        try:
            apply_cfg(self.modems[role], c)
            log.info("ESP32 %s neu gestartet – Funkwerte wieder gesetzt (%.3f MHz)", role, c["freq_hz"] / 1e6)
        except Exception as e:
            log.warning("ESP32 %s: Funkwerte setzen fehlgeschlagen: %s", role, e)

    @property
    def me(self):
        return self.settings.get("num") or 0x4C520000

    @property
    def call(self):
        return (self.settings.get("callsign") or "").strip().upper()[:12]

    def _on_lr(self, role, ev):
        st = self.fast_rx.get(role)
        if st:
            st["last"] = mono()
        p = lr_parse(ev["data"])
        if p is None or p["from"] == self.me:
            return
        key = "%08x" % p["from"]
        dup = "%s:%d" % (key, p["id"])
        now = mono()
        if dup in self.seen:
            return
        self.seen[dup] = now
        who = p["call"] or key
        t = p["type"]
        if t == LR_TEXT:
            self.i2c.on_text(who, p["body"].decode("utf-8", "replace"), lr=True)
            if self.settings.get("auto_ack") and self.call:
                ack = lr_build(LR_ACK, self.me, random.getrandbits(32), self.call, self.settings.get("name", ""),
                               struct.pack("<I", p["id"]))
                self._respond(role, ack, 0.3 + random.random() * 1.2)
        elif t == LR_FILE:
            c = chunk_parse(p["body"])
            if c:
                self._on_chunk(role, key, who, c, ev)
        elif t == LR_ANNOUNCE:
            a = announce_parse(p["body"])
            if a:
                self._on_announce(role, key, who, a)
        elif t == LR_FILE_ACK:
            a = ack_parse(p["body"])
            if a:
                self._on_file_ack(who, a)
        elif t == LR_OFFER:
            o = offer_parse(p["body"])
            if o:
                self._on_offer(role, key, who, o)

    def _on_offer(self, role, key, who, o):
        """Schnelle Datei angekündigt (Datei-Tempo: gleiche Frequenz, andere Bandbreite/SF): für die Übertragung auf
        diese Werte wechseln, nach FAST_IDLE s ohne Pakete zurück. Den 2,4-GHz-Kanal macht nur die App."""
        if "%s:%d" % (key, o["xfer"]) in self.done_x or role in self.busy or role in self.scanning:
            return
        radio = (self.settings.get("radio") or {}).get(role)
        dbm = ((self.settings.get("fast_dbm") or {}).get(role) or {}).get(str(o["bw"]))
        if not radio or dbm is None or not 400e6 < o["freq"] < 1e9 or not 5 <= o["sf"] <= 12 or o["bw"] > 500000:
            return
        # die eigene Frequenz enthält die Quarzkorrektur, das Angebot die Nennfrequenz
        if abs(radio["freq_hz"] - o["freq"]) > 60000:
            return
        cfg = dict(radio, bw_hz=o["bw"], sf=o["sf"], cr=max(5, min(8, o["cr"])), preamble=12, power=int(dbm))
        with self.lock:
            if role in self.fast_rx:
                self.fast_rx[role]["last"] = mono()
                return
            self.fast_rx[role] = {"last": mono(), "start": mono(), "cfg": cfg}
            self._hold(role, 30)
        threading.Thread(target=self._fast_rx_run, args=(role, cfg, who, o), daemon=True).start()

    def _fast_rx_run(self, role, cfg, who, o):
        m = self.modems[role]
        try:
            cfg0 = m.config()
            apply_cfg(m, cfg)
        except Exception as e:
            log.warning("Schnelle Datei von %s: Umschalten fehlgeschlagen: %s", who, e)
            with self.lock:
                self.fast_rx.pop(role, None)
            return
        log.info("%s sendet %d Teile schnell (SF%d, %d kHz) – wechsle dorthin", who, o["count"], o["sf"],
                 o["bw"] // 1000)
        try:
            while True:
                time.sleep(0.5)
                st = self.fast_rx.get(role) or {}
                if mono() - st.get("last", 0) > FAST_IDLE or mono() - st.get("start", 0) > 1800:
                    break
            self._drain(role)                   # letzte Rückmeldung noch auf dem schnellen Kanal
        finally:
            try:
                apply_cfg(m, cfg0)
                log.info("zurück auf dem normalen LR-Kanal")
            except Exception as e:
                log.warning("Zurückschalten auf den normalen LR-Kanal fehlgeschlagen: %s", e)
            with self.lock:
                self.fast_rx.pop(role, None)

    def _hold(self, role, seconds):
        with self.lock:
            self.quiet_until[role] = max(self.quiet_until[role], mono() + min(seconds, 1800))

    def _in_for(self, role, key, who, xfer, count, size):
        xkey = "%s:%d" % (key, xfer)
        x = self.inx.get(xkey)
        if x is None:
            x = {"xkey": xkey, "role": role, "key": key, "who": who, "xfer": xfer, "count": count, "size": size,
                 "parts": {}, "name": "", "mime": "", "nacks": 0, "timer": None, "announced": False,
                 "started": mono(), "last": mono(), "first": None, "sig": [], "seen": []}
            self.inx[xkey] = x
        return x

    def _timer(self, x, seconds, fn):
        if x.get("timer"):
            x["timer"].cancel()
        t = threading.Timer(seconds, fn)
        t.daemon = True
        x["timer"] = t
        t.start()

    def _on_announce(self, role, key, who, a):
        xkey = "%s:%d" % (key, a["xfer"])
        if xkey in self.done_x:
            return
        with self.lock:
            x = self._in_for(role, key, who, a["xfer"], a["count"], a["size"])
            if not x["name"]:
                x["name"], x["mime"] = a["name"], a["mime"]
            self._hold(role, a["air"] * 1.5 + 20)
            if not x["announced"]:
                x["announced"] = True
                log.info("%s kündigt eine Datei an: %s (%d B, %d Teile)", who, a["name"], a["size"], a["count"])
            if not x["parts"]:
                self._timer(x, a["air"] + 15, lambda: self._nack(xkey))

    def _on_chunk(self, role, key, who, c, ev=None):
        xkey = "%s:%d" % (key, c["xfer"])
        if xkey in self.done_x:
            if c["idx"] == c["count"] - 1:
                self._respond(role, self._ack_pkt(c["xfer"], True, []))
            return
        with self.lock:
            x = self._in_for(role, key, who, c["xfer"], c["count"], c["size"])
            if c["idx"] == 0:
                x["name"], x["mime"] = c["name"] or "", c["mime"] or ""
            x["parts"][c["idx"]] = c["data"]
            x["last"] = mono()
            if ev is not None:
                x["sig"].append((mono(), ev.get("rssi"), ev.get("snr")))
                del x["sig"][:-400]
            x["seen"].append(mono())
            del x["seen"][:-400]
            x["first"] = x["first"] or mono()
            x["nacks"] = 0
            self._hold(role, 15)
            if len(x["parts"]) >= x["count"]:
                if x.get("timer"):
                    x["timer"].cancel()
                self._finish_in(x)
                return
            last = c["idx"] == c["count"] - 1
            self._timer(x, (0.6 + random.random() * 0.9) if last else 4.0, lambda: self._nack(xkey))

    def _nack(self, xkey):
        with self.lock:
            x = self.inx.get(xkey)
            if x is None:
                return
            miss = [i for i in range(x["count"]) if i not in x["parts"]]
            if not miss or x["nacks"] >= 8:
                return
            x["nacks"] += 1
            self._respond(x["role"], self._ack_pkt(x["xfer"], False, miss))
            self._timer(x, 10 + random.random() * 6 + (10 if len(miss) > 30 else 0), lambda: self._nack(xkey))

    def _finish_in(self, x):
        data = b"".join(x["parts"][i] for i in range(x["count"]))
        self.inx.pop(x["xkey"], None)
        self.done_x[x["xkey"]] = mono()
        name = "".join(ch if ch.isalnum() or ch in "._-" else "_" for ch in (x["name"] or "datei"))[:60]
        fn = "%s_%s_%s" % (time.strftime("%Y%m%d-%H%M%S"), x["who"].replace("/", "_")[:12], name)
        path = os.path.join(self.dir, "files", fn)
        try:
            with open(path, "wb") as f:
                f.write(data)
            with open(os.path.join(self.dir, "files.jsonl"), "a") as f:
                f.write(json.dumps({"t": time.time(), "from": x["key"], "who": x["who"], "xfer": x["xfer"], "name": x["name"],
                                    "mime": x["mime"], "size": len(data), "file": fn}) + "\n")
        except OSError as e:
            log.warning("Datei speichern: %s", e)
        log.info("Datei von %s vollständig: %s (%d B)", x["who"], x["name"], len(data))
        with self.lock:
            self.in_done = [d for d in self.in_done if mono() - d["end"] < 60][-3:] + [
                {"who": x["who"], "name": x["name"], "size": len(data), "count": x["count"], "start": x["started"],
                 "end": mono(), "sig": [(r, n) for _, r, n in x.get("sig", [])],
                 "mime": x.get("mime") or ""}]
        self._respond(x["role"], self._ack_pkt(x["xfer"], True, []))
        with self.lock:
            if not any(o["role"] == x["role"] for o in self.inx.values()):
                self.quiet_until[x["role"]] = min(self.quiet_until[x["role"]], mono() + 5)
        self._push({"op": "file", "from": x["key"], "who": x["who"], "name": x["name"], "size": len(data)})

    def _ack_pkt(self, xfer, done, missing):
        return lr_build(LR_FILE_ACK, self.me, random.getrandbits(32), self.call, "", ack_build(xfer, done, missing))

    def _respond(self, role, pkt, delay=0.0):
        """Antwort im Protokoll (Bestätigung, fehlende Teile) – nur mit Rufzeichen."""
        if not self.call:
            return
        if delay:
            t = threading.Timer(delay, lambda: self.resp[role].put(pkt))
            t.daemon = True
            t.start()
        else:
            self.resp[role].put(pkt)

    def _on_file_ack(self, who, a):
        with self.lock:
            job = next((j for j in self.jobs if j.kind == "file" and j.params.get("xfer") == a["xfer"]), None)
            if job is None:
                return
            job.last_ack = mono()
            if a["done"]:
                if who not in job.acked_by:
                    job.acked_by.append(who)
                job.missing_by.pop(who, None)
            elif a["missing"]:
                job.missing_by[who] = a["total"]
                job.pending.update(i for i in a["missing"] if i < len(job.chunks))
                if job.finished_at is not None and time.time() - job.finished_at < 120:
                    # meldet sich nach dem Ende noch mit Lücken: weitermachen
                    job.finished_at = None
                    job.state, job.resume = "wartet", True
                    job.policy.stall = 0
        self._push_job(job)

    # ---------------------------------------------------------------- Senden
    def _worker(self, role):
        while True:
            try:
                self._drain(role, block=0.2)
                job = self._next_job(role)
                if job:
                    self.busy.add(role)
                    try:
                        if job.kind == "file":
                            job.started = mono()
                            self._run_file(job)
                        elif job.kind == "scan":
                            self._run_scan(job)
                    finally:
                        self.busy.discard(role)
            except Exception:
                log.exception("Postfach: Auftrag auf %s", role)
                time.sleep(1)

    def _drain(self, role, block=0.0):
        """Ausstehende Protokoll-Antworten senden."""
        q = self.resp[role]
        try:
            pkt = q.get(timeout=block) if block else q.get_nowait()
        except queue.Empty:
            return
        while True:
            if role not in self.scanning:
                self._send(role, pkt)
            try:
                pkt = q.get_nowait()
            except queue.Empty:
                return

    def _next_job(self, role):
        with self.lock:
            if mono() < self.quiet_until[role]:
                # fremde Übertragung angekündigt: eigene Aufträge warten (Suchläufe dürfen)
                return next((j for j in self.jobs if j.role == role and j.state == "wartet" and j.kind == "scan"
                             and not j.cancelled), None)
            return next((j for j in self.jobs if j.role == role and j.state == "wartet" and not j.cancelled), None)

    def _wait_clear(self, role, max_s=60):
        m, w = self.modems[role], self.watch[role]
        t0 = mono()
        waited = False
        while mono() - t0 < max_s:
            try:
                v = m.rssi()
            except Exception:
                return
            if not w.busy(v):
                return
            if not waited:
                waited = True
                log.info("Kanal belegt (%.0f dBm, Rauschen %.0f dBm) – warte", v, w.floor or 0)
            time.sleep(0.25 + random.random() * 0.5)
        w.quiet.clear()              # so lange sendet niemand: das Grundrauschen ist gestiegen, neu lernen

    def _send(self, role, pkt, careful=None, job=None):
        """Ein Paket senden; bei belegtem Kanal (CAD) später noch einmal. Gibt True bei Erfolg zurück."""
        m = self.modems[role]
        careful = self.settings.get("clear", True) if careful is None else careful
        for attempt in range(10):
            if job is not None and job.cancelled:
                return False
            if careful:
                self._wait_clear(role)
            try:
                ev = m.tx_wait(pkt, tx_id=m.next_txid(), lbt=careful, timeout=15)
            except Exception as e:
                log.warning("Senden auf %s: %s", role, e)
                time.sleep(1)
                continue
            st = ev.get("status", -12)
            if st == -10:                       # Kanal belegt (anderes LoRa-Signal)
                time.sleep(1 + random.random() * 2)
                continue
            if job is not None and st == 0:
                job.last_air = (ev.get("airtime_us") or 0) / 1000
            return st == 0
        return False

    def add_file_job(self, role, data, name, mime, opts):
        job = Job("file", role, name=name, mime=mime, xfer=opts.get("xfer") or random.getrandbits(32),
                  twice=opts.get("twice", self.settings.get("twice", True)),
                  loud_dbm=opts.get("loud_dbm"), announce=opts.get("announce", True),
                  air_s=opts.get("air_s", 0), fast=opts.get("fast"))
        job.data = data
        job.chunks = chunk_split(data, mime, name, job.params["xfer"], CHUNK_FAST if job.params["fast"] else CHUNK)
        with self.lock:
            self.jobs.append(job)
        self._persist(job)
        log.info("Auftrag %s: Datei %s (%d B, %d Teile) auf %s", job.id, name, len(data), len(job.chunks), role)
        self._push_job(job)
        return job

    def _persist(self, job):
        base = os.path.join(self.dir, "jobs", job.id)
        if job.finished_at is not None:
            for ext in (".json", ".bin"):
                try:
                    os.remove(base + ext)
                except OSError:
                    pass
            return
        try:
            with open(base + ".bin", "wb") as f:
                f.write(job.data)
            with open(base + ".json", "w") as f:
                json.dump({"id": job.id, "role": job.role, "params": job.params}, f)
        except OSError as e:
            log.warning("Auftrag speichern: %s", e)

    def _load_jobs(self):
        d = os.path.join(self.dir, "jobs")
        for fn in sorted(os.listdir(d)):
            if not fn.endswith(".json"):
                continue
            try:
                with open(os.path.join(d, fn)) as f:
                    meta = json.load(f)
                with open(os.path.join(d, fn[:-5] + ".bin"), "rb") as f:
                    data = f.read()
            except (OSError, ValueError):
                continue
            p = meta["params"]
            job = Job("file", meta["role"], **p)
            job.id = meta["id"]
            job.data = data
            job.chunks = chunk_split(data, p.get("mime", ""), p.get("name", ""), p["xfer"],
                                     CHUNK_FAST if p.get("fast") else CHUNK)
            job.info = "nach Neustart fortgesetzt"
            self.jobs.append(job)
            log.info("Auftrag %s (%s) nach Neustart wieder aufgenommen", job.id, p.get("name"))

    def _push_job(self, job, force=True):
        now = mono()
        if not force and now - getattr(job, "_pushed", 0) < 0.5:
            return
        job._pushed = now
        self._push({"op": "job", "job": nodelang.tr_fields(job.public())})

    def _set(self, job, state=None, info=None, progress=None):
        if state is not None:
            job.state = state
        if info is not None:
            job.info = info
        if progress is not None:
            job.progress = progress
        self._push_job(job, force=state is not None)

    def _run_file(self, job):
        role, m = job.role, self.modems[job.role]
        if not self.call:
            self._finish_job(job, "fehler", "kein Rufzeichen auf der Node eingetragen")
            return
        n = len(job.chunks)
        cfg0, loud, want = None, False, None
        try:
            cfg0 = m.config()
            job.radio = {"mhz": cfg0.get("freq_mhz"), "dbm": cfg0.get("power_dbm"), "sf": cfg0.get("sf"),
                         "bw_khz": cfg0.get("bw_khz")}
            want = job.params.get("loud_dbm")
            if want and want > cfg0["power_dbm"]:
                apply_cfg(m, cfg0, power=int(want))
                loud = True
                job.radio["dbm"] = int(want)
                log.info("Auftrag %s: volle erlaubte Leistung %d dBm", job.id, want)
        except Exception as e:
            log.warning("Auftrag %s: Funkwerte lesen/setzen: %s", job.id, e)
        try:
            if not job.resume:
                if job.params.get("announce", True):
                    self._set(job, "kündigt an", "Ankündigung")
                    body = announce_build(job.params["xfer"], len(job.data), n, job.params.get("air_s", 0),
                                          job.params.get("mime", ""), job.params.get("name", ""))
                    for k in range(3):
                        self._send(role, lr_build(LR_ANNOUNCE, self.me, random.getrandbits(32), self.call, "", body),
                                   job=job)
                        time.sleep(0.7)
                fast = job.params.get("fast")
                if fast and cfg0 and not job.cancelled and self._run_fast(job, fast, cfg0, loud and want):
                    # wer den schnellen Kanal verpasst hat (zu weit weg, ältere Version), meldet sich auf das letzte
                    # Teil hin auf dem normalen Kanal mit seinen Lücken
                    self._send_chunks(job, [n - 1])
                    end = mono() + 4
                    while mono() < end and not job.cancelled:
                        self._drain(role, block=0.2)
                elif not job.cancelled:
                    order = send_order(n) if job.params.get("twice", True) else list(range(n))
                    if cfg0:
                        job.chan = chan_label(cfg0)
                    self._set(job, "sendet", "sende %d Teile" % n)
                    self._send_chunks(job, order)
            job.resume = False
            if not (job.acked_by and not job.missing_by):
                self._ack_loop(job)
        finally:
            if loud and cfg0:
                try:
                    apply_cfg(m, cfg0)
                except Exception as e:
                    log.warning("Auftrag %s: Leistung zurückstellen: %s", job.id, e)
        if job.cancelled:
            self._finish_job(job, "abgebrochen", "abgebrochen")
        elif job.acked_by:
            open_ = [w for w in job.missing_by if w not in job.acked_by]
            self._finish_job(job, "fertig", "vollständig bei %s" % ", ".join(job.acked_by) +
                             (", unvollständig bei %s" % ", ".join(open_) if open_ else ""))
        elif job.missing_by:
            self._finish_job(job, "unvollständig", "unvollständig bei %s" % ", ".join(job.missing_by))
        else:
            self._finish_job(job, "keine Antwort", "keine Bestätigung")

    def _run_fast(self, job, fast, cfg0, loud_dbm):
        """Datei-Tempo: Angebot auf dem normalen Kanal, dann alles auf den schnellen Werten senden und nachsenden,
        danach zurück. True = erledigt (alle vollständig, oder einige haben geantwortet – wer noch Lücken hat, meldet
        sie auf dem normalen Kanal); False = dort hat niemand geantwortet: normal senden."""
        role, m, n = job.role, self.modems[job.role], len(job.chunks)
        offer = offer_build(job.params["xfer"], fast["offer_hz"], fast["bw_hz"], fast["sf"], fast["cr"], n,
                            len(job.data))
        self._set(job, "kündigt an", "schnelle Übertragung (SF%d, %d kHz)" % (fast["sf"], fast["bw_hz"] // 1000))
        self._send(role, lr_build(LR_OFFER, self.me, random.getrandbits(32), self.call, "", offer), job=job)
        time.sleep(1.2)                         # Empfänger stellen in der Zeit um
        try:
            apply_cfg(m, fast)
        except Exception as e:
            log.warning("Auftrag %s: schneller Kanal: %s", job.id, e)
            return False
        log.info("Auftrag %s: schneller Kanal SF%d, %d kHz, %s dBm", job.id, fast["sf"], fast["bw_hz"] // 1000,
                 fast["power"])
        try:
            job.chan = chan_label(fast)
            radio0 = dict(job.radio)
            job.radio = dict(radio0, dbm=fast.get("power", radio0.get("dbm")), sf=fast.get("sf"),
                             bw_khz=fast.get("bw_hz", 0) / 1000 or radio0.get("bw_khz"))
            self._set(job, "sendet", "sende %d Teile schnell" % n)
            self._send_chunks(job, list(range(n)), fast=True)
            self._ack_loop(job, fast=True)
        finally:
            try:
                apply_cfg(m, cfg0, power=int(loud_dbm) if loud_dbm else None)
            except Exception as e:
                log.warning("Auftrag %s: zurück auf den normalen Kanal: %s", job.id, e)
        if job.acked_by or job.cancelled:
            job.probes = 0
            job.policy = ResendPolicy()         # Nachzügler auf dem normalen Kanal: Nachsenden neu zählen
            return True
        log.info("Auftrag %s: keine Antwort auf dem schnellen Kanal – sende mit den normalen Werten", job.id)
        job.chan = chan_label(cfg0)
        job.radio = radio0
        job.eta = None
        with self.lock:
            job.sent.clear()
            job.pending.clear()
            job.missing_by.clear()
            job.policy = ResendPolicy()
            job.round = job.probes = 0
        return False

    def _ack_loop(self, job, fast=False):
        """Rückmeldungen abwarten, Fehlendes nachsenden, nachfragen – bis alle fertig sind oder nichts mehr kommt."""
        n = len(job.chunks)
        while not job.cancelled:
            self._await_acks(job, fast)
            if job.pending:
                if not self._resend(job, fast):
                    break
                continue
            if job.acked_by and not job.missing_by:
                break
            if job.probes >= 5:
                break
            job.probes += 1
            self._set(job, "wartet auf Antwort", "frage nach (%d/5)" % job.probes)
            self._send_chunks(job, [n - 1], fast)

    def _send_chunks(self, job, idxs, fast=False):
        role = job.role
        t0 = mono()
        for k, i in enumerate(idxs):
            if job.cancelled:
                return
            self._drain(role)
            pkt = lr_build(LR_FILE, self.me, random.getrandbits(32), self.call, "", job.chunks[i])
            job.last_air = None
            self._send(role, pkt, careful=False if fast else None, job=job)
            job.sent.add(i)
            job.txlog.append((mono(), job.last_air))
            del job.txlog[:-400]
            if job.round == 0:
                job.progress = len(job.sent) / len(job.chunks)
                done = k + 1
                if done >= 2 and len(idxs) > 2:
                    job.eta = round((len(idxs) - done) * (mono() - t0) / done)
            self._push_job(job, force=False)
            time.sleep(0.01 if fast else 0.15)

    def _await_acks(self, job, fast=False):
        """Auf Rückmeldungen warten; kurz sammeln, wenn welche kommen."""
        role = job.role
        end = mono() + (2 if fast else 8 + job.probes * 2)
        first = None
        while mono() < end and not job.cancelled:
            self._drain(role, block=0.2)
            with self.lock:
                if job.pending:
                    first = first or mono()
                    if mono() - first > (0.3 if fast else 1.5):
                        return
                elif job.acked_by and not job.missing_by:
                    return

    def _resend(self, job, fast=False):
        with self.lock:
            miss = sorted(job.pending)
            job.pending.clear()
            total = sum(job.missing_by.values()) or len(miss)
        if not miss:
            return True
        if not job.policy.next(total):
            return False
        job.round += 1
        job.probes = 0
        self._set(job, "sendet nach", "Runde %d: %d fehlende Teile" % (job.round, len(miss)))
        self._send_chunks(job, miss, fast)
        return True

    def _finish_job(self, job, state, info):
        job.finished_at = time.time()
        job.ended = mono()
        if state == "fertig":
            job.progress = 1.0
        self._set(job, state, info)
        self._persist(job)
        log.info("Auftrag %s: %s – %s", job.id, state, info)

    def transfers(self, keep=12.0):
        """Laufende und gerade beendete Dateiübertragungen für die Anzeige (Display), neueste zuerst."""
        now, out = mono(), []
        with self.lock:
            for j in self.jobs:
                if j.kind != "file" or j.started is None or (j.ended is not None and now - j.ended > keep):
                    continue
                n = len(j.chunks) or 1
                out.append({
                    "dir": "out", "role": j.role, "name": j.params.get("name") or "", "size": len(j.data), "count": n,
                    "mime": j.params.get("mime") or "",
                    "have": sorted(j.sent), "done": len(j.sent), "progress": j.progress, "start": j.started,
                    "elapsed": (j.ended or now) - j.started, "eta": j.eta if j.round == 0 else None,
                    "state": j.state, "info": j.info, "round": j.round, "chan": j.chan,
                    "missing": sum(j.missing_by.values()), "peers": list(j.acked_by),
                    "end": j.ended, "ok": j.state == "fertig" if j.ended is not None else None,
                    "radio": dict(j.radio), "times": [t - j.started for t, _ in j.txlog],
                    "air": [a for _, a in j.txlog if a], "sig": []})
            for x in self.inx.values():
                if not x["parts"] or now - x["last"] > 45:
                    continue
                got = len(x["parts"])
                eta = None
                if x["first"] and got >= 3 and x["last"] > x["first"]:
                    rate = (got - 1) / (x["last"] - x["first"])
                    eta = max(0, (x["count"] - got) / rate - (now - x["last"]))
                out.append({
                    "dir": "in", "role": x["role"], "name": x["name"], "size": x["size"], "count": x["count"],
                    "mime": x.get("mime") or "",
                    "have": sorted(x["parts"]), "done": got, "progress": got / max(1, x["count"]), "start": x["started"],
                    "elapsed": now - x["started"], "eta": eta, "state": "", "info": "", "round": 0, "chan": "",
                    "missing": x["count"] - got, "peers": [x["who"]], "end": None, "ok": None,
                    "stalled": now - x["last"] > 12, "radio": self._rx_radio(x["role"]),
                    "times": [t - x["started"] for t in x["seen"]], "air": [],
                    "sig": [(r, n) for _, r, n in x["sig"]]})
            for d in self.in_done:
                if now - d["end"] <= keep:
                    out.append({"dir": "in", "role": "", "name": d["name"], "size": d["size"], "count": d["count"],
                                "mime": d.get("mime", ""),
                                "have": list(range(d["count"])), "done": d["count"], "progress": 1.0,
                                "start": d["start"], "elapsed": d["end"] - d["start"], "eta": 0, "state": "", "info": "",
                                "round": 0, "chan": "", "missing": 0, "peers": [d["who"]], "end": d["end"], "ok": True,
                                "radio": {}, "times": [], "air": [], "sig": d.get("sig", [])})
        out.sort(key=lambda t: (t["end"] is not None, -(t["end"] or t["start"])))
        return out

    def _rx_radio(self, role):
        """Empfangswerte für die Anzeige (schneller Kanal, falls gerade umgestellt)."""
        c = (self.fast_rx.get(role) or {}).get("cfg") or (self.settings.get("radio") or {}).get(role) or {}
        try:
            return {"mhz": c["freq_hz"] / 1e6 if c.get("freq_hz") else None, "sf": c.get("sf"),
                    "bw_khz": c["bw_hz"] / 1000 if c.get("bw_hz") else None, "dbm": None}
        except (TypeError, KeyError):
            return {}

    def cancel(self, job_id):
        with self.lock:
            for j in self.jobs:
                if j.id == job_id and j.finished_at is None:
                    j.cancelled = True
                    if j.state == "wartet":
                        self._finish_job(j, "abgebrochen", "abgebrochen")
                    return True
        return False

    # ---------------------------------------------------------------- Frequenzsuche
    def add_scan_job(self, role, from_mhz, to_mhz, bw_khz=125, minutes=5, step_khz=None):
        if not (150 <= from_mhz < to_mhz <= 2500) or to_mhz - from_mhz > 40:
            raise ValueError("Bereich ungültig")
        job = Job("scan", role, from_mhz=float(from_mhz), to_mhz=float(to_mhz), bw_khz=float(bw_khz),
                  minutes=max(0.2, min(float(minutes), 120)), step_khz=float(step_khz or bw_khz))
        with self.lock:
            self.jobs.append(job)
        self._push_job(job)
        return job

    def _run_scan(self, job):
        role, m, p = job.role, self.modems[job.role], job.params
        bw, step = p["bw_khz"], p["step_khz"]
        freqs = []
        f = p["from_mhz"] + bw / 2000
        while f <= p["to_mhz"] - bw / 2000 + 1e-9:
            freqs.append(round(f, 4))
            f += step / 1000
        if not freqs:
            self._finish_job(job, "fehler", "Bereich zu schmal")
            return
        try:
            cfg0 = m.config()
        except Exception as e:
            self._finish_job(job, "fehler", "Modem antwortet nicht: %s" % e)
            return
        stats = {fq: [0, 0, -99.0] for fq in freqs}     # Messungen, belegt, stärkstes Signal über Rauschen
        floors = []
        self.scanning.add(role)
        t0, total = mono(), p["minutes"] * 60
        sweeps = 0
        self._set(job, "sucht", "Suchlauf über %d Kanäle" % len(freqs), 0.0)
        try:
            while mono() - t0 < total and not job.cancelled:
                vals = {}
                for fq in freqs:
                    if job.cancelled:
                        break
                    try:
                        m.set_lora(fq, bw, cfg0["sf"], int(cfg0["cr"][2:]), int(cfg0["sync"], 16), 0, cfg0["preamble"])
                        m.rx_start()
                        time.sleep(0.01)
                        vs = [v for v in (m.rssi() for _ in range(4)) if v >= RSSI_MIN]
                        if vs:
                            vals[fq] = vs
                    except Exception as e:
                        log.warning("Suche %.3f MHz: %s", fq, e)
                if not vals:
                    break
                allv = sorted(v for vs in vals.values() for v in vs)
                floor = allv[int(len(allv) * 0.2)]
                floors.append(floor)
                for fq, vs in vals.items():
                    st = stats[fq]
                    for v in vs:
                        st[0] += 1
                        if v > floor + 8:
                            st[1] += 1
                        st[2] = max(st[2], v - floor)
                sweeps += 1
                self._set(job, progress=min(1.0, (mono() - t0) / total),
                          info="Durchgang %d, Rauschen %.0f dBm" % (sweeps, floor))
        finally:
            self.scanning.discard(role)
            try:
                c = (self.settings.get("radio") or {}).get(role)
                if c:
                    apply_cfg(m, c)
                else:
                    apply_cfg(m, cfg0)
            except Exception as e:
                log.warning("Suche: Funkwerte zurückstellen: %s", e)
        chans = [{"mhz": fq, "busy": round(st[1] / st[0], 4) if st[0] else 1.0, "max_db": round(st[2], 1)}
                 for fq, st in sorted(stats.items())]
        res = {"t": time.time(), "role": role, "from_mhz": p["from_mhz"], "to_mhz": p["to_mhz"], "bw_khz": bw,
               "step_khz": step, "minutes": round((mono() - t0) / 60, 1), "sweeps": sweeps,
               "floor_dbm": round(sorted(floors)[len(floors) // 2], 1) if floors else None,
               "channels": chans, "quiet": quiet_windows(chans, bw, step)}
        job.result = res
        self.scan_result = res
        try:
            self._save_json("scan.json", res)
        except OSError:
            pass
        self._push({"op": "scan", "result": res})
        self._finish_job(job, "fertig" if not job.cancelled else "abgebrochen",
                         "%d Durchgänge, ruhigste Frequenz %.4f MHz" % (sweeps, res["quiet"][0]["mhz"])
                         if res["quiet"] else "%d Durchgänge" % sweeps)

    # ---------------------------------------------------------------- Empfang überwachen
    def _rx_guard(self, period=20.0):
        """Ein Modem, das die App (oder das Postfach) auf Empfang gestellt hat, darf nicht still im Standby hängen
        bleiben – z. B. wenn nach einem ESP32-Neustart der Befehl „Empfang starten“ auf der Leitung verloren ging.
        Erst wenn es nach einer weiteren Runde (≥ 20 s) noch im Standby steht, wird der Empfang wieder gestartet.

        Sobald ein Modem zum ersten Mal (oder nach einer Unterbrechung wieder) antwortet, werden außerdem seine
        Funkwerte mit den gespeicherten verglichen: Nach dem Einschalten starten die ESP32 vor diesem Dienst, ihre
        Startmeldung hört dann niemand, und sie stehen auf ihren Grundwerten."""
        seen, checked = {}, set()
        while True:
            time.sleep(period if len(checked) == len(self.modems) else period / 5)
            for role, m in self.modems.items():
                c = (self.settings.get("radio") or {}).get(role)
                if role in self.busy or role in self.scanning or role in self.fast_rx or not c:
                    seen.pop(role, None)
                    continue
                try:
                    info = m.info()
                except Exception:
                    seen.pop(role, None)
                    checked.discard(role)
                    continue
                if not info.get("radio_ok"):
                    seen.pop(role, None)
                    continue
                if role not in checked and not self.clients:      # eine verbundene App stellt das Modem selbst ein
                    try:
                        if not cfg_matches(m.config(), c):
                            apply_cfg(m, c)
                            log.info("ESP32 %s: gespeicherte Funkwerte gesetzt (%.3f MHz)", role, c["freq_hz"] / 1e6)
                            info = {}
                        elif info.get("radio_state") == "standby":
                            m.rx_start()
                            info = {}
                        checked.add(role)
                    except Exception as e:
                        log.warning("ESP32 %s: Funkwerte setzen fehlgeschlagen: %s", role, e)
                        continue
                if info.get("radio_state") != "standby":
                    seen.pop(role, None)
                    continue
                if mono() - seen.setdefault(role, mono()) < period * 0.9:
                    continue
                seen.pop(role, None)
                try:
                    m.rx_start()
                    log.warning("ESP32 %s stand im Standby – Empfang wieder gestartet", role)
                except Exception as e:
                    log.warning("ESP32 %s: Empfang starten fehlgeschlagen: %s", role, e)

    # ---------------------------------------------------------------- Aufräumen
    def _housekeeping(self):
        last_prune = -1e9
        while True:
            time.sleep(60)
            now = mono()
            if now - last_prune > 3600:
                last_prune = now
                try:
                    self.prune()
                except Exception:
                    log.exception("Postfach: Aufräumen")
            self.i2c.refresh_noise()
            with self.lock:
                self.seen = {k: t for k, t in self.seen.items() if now - t < 1800}
                self.done_x = {k: t for k, t in self.done_x.items() if now - t < 3600}
                for k, x in list(self.inx.items()):
                    if now - x["started"] > 6 * 3600:
                        self.inx.pop(k, None)
                fin = [j for j in self.jobs if j.finished_at is not None]
                if len(fin) > 30:
                    old = sorted(fin, key=lambda j: j.finished_at)[:len(fin) - 30]
                    self.jobs = [j for j in self.jobs if j not in old]

    # ---------------------------------------------------------------- Steuerkanal
    def _push(self, obj):
        with self.lock:
            clients = list(self.clients)
        for c in clients:
            c.send(obj)

    def _serve_tcp(self, port):
        while True:
            try:
                srv = socket.socket(socket.AF_INET6, socket.SOCK_STREAM)
                srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                srv.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
                srv.bind(("::", port))
            except OSError:
                srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
                srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                srv.bind(("0.0.0.0", port))
            srv.listen(8)
            try:
                while True:
                    conn, addr = srv.accept()
                    conn.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
                    threading.Thread(target=self.serve, args=(conn, "TCP %s" % addr[0]), daemon=True).start()
            except OSError as e:
                log.warning("Steuerkanal: %s – neuer Versuch", e)
                time.sleep(5)

    def serve(self, conn, label):
        c = ControlConn(conn)
        with self.lock:
            self.clients.append(c)
        log.info("Postfach: App verbunden (%s)", label)
        buf = b""
        try:
            while True:
                d = conn.recv(65536)
                if not d:
                    break
                buf += d
                if len(buf) > MAX_LINE:
                    break
                while b"\n" in buf:
                    line, buf = buf.split(b"\n", 1)
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        req = json.loads(line)
                    except ValueError:
                        c.send(nodelang.tr_fields({"op": "error", "error": "kein JSON"}))
                        continue
                    try:
                        resp = self.handle(req)
                    except Exception as e:
                        log.exception("Steuerbefehl %s", req.get("op"))
                        resp = {"error": str(e)}
                    resp.setdefault("op", req.get("op"))
                    if "rid" in req:
                        resp["rid"] = req["rid"]
                    c.send(nodelang.tr_fields(resp))
        except OSError:
            pass
        finally:
            with self.lock:
                if c in self.clients:
                    self.clients.remove(c)
            c.close()
            log.info("Postfach: App getrennt (%s)", label)

    def handle(self, req):
        op = req.get("op")
        if op == "hello" and req.get("lang") in ("de", "en") and req["lang"] != self.settings.get("lang"):
            self.update_settings({"lang": req["lang"]})
        if op in ("hello", "time") and isinstance(req.get("time"), (int, float)):
            CLOCK.offer("app", req["time"] / 1000.0)          # Uhrzeit des Handys/PCs in ms
            tz = req.get("tz")
            if isinstance(tz, int) and -840 <= tz <= 840 and tz != self.settings.get("tz_min"):
                self.update_settings({"tz_min": tz})
        if op == "time":
            return {"t": time.time(), "source": CLOCK.source}
        if op == "hello":
            return {"version": 1, "caps": ["sync", "lrfile", "lrfast", "scan", "own", "keep", "app", "security", "mesh", "i2c", "lang", "filefind"] +
                    (["update"] if self.node else []), "head": self.last_id,
                    "own_head": self.own_last, "node": self.node_id, "sw": self.node.sw_info() if self.node else None,
                    "settings": self.settings, "jobs": [nodelang.tr_fields(j.public()) for j in self.jobs],
                    "scan": self.scan_result, "status": self.status(),
                    "security": self.node.security() if self.node else None}
        if op == "settings":
            st = self.update_settings(req.get("settings") or {})
            if "keep_days" in (req.get("settings") or {}):
                threading.Thread(target=self.prune, daemon=True).start()
            return {"settings": st}
        if op == "security":
            return self.node.security() if self.node else {"default_password": False}
        if op == "set_password":
            if not self.node:
                return {"ok": False, "meldung": "nicht verfügbar"}
            return self.node.set_password(req.get("password", ""))
        if op == "bt_pairable":
            if not self.node:
                return {"ok": False}
            return self.node.set_bt_pairable(req.get("on", True))
        if op == "own":
            oid, fname = self.add_own(req.get("msg"), req.get("data"))
            return {"id": oid, "fname": fname}
        if op == "own_sync":
            return self.sync(int(req.get("since", 0)), int(req.get("limit", 100)), self.own_path, self.own_last)
        if op == "file_get":
            return self.file_get(req.get("name"))
        if op in ("update_begin", "update_chunk", "update_end"):
            if not self.node:
                raise ValueError("Update über das Postfach geht hier nicht")
            return self._update_op(op, req)
        if op == "file_find":
            return self.file_find(req.get("xfer"), req.get("name"), req.get("size"))
        if op == "sync":
            return self.sync(int(req.get("since", 0)), int(req.get("limit", 150)))
        if op == "send_file":
            data = base64.b64decode(req["data"])
            if not data or len(data) > 1024 * 1024:
                return {"error": "Datei leer oder größer als 1 MB"}
            role = req.get("role") or self.settings.get("lr_role") or "B"
            job = self.add_file_job(role, data, req.get("name", "datei"), req.get("mime", ""), req.get("opts") or {})
            return {"job": job.public()}
        if op == "jobs":
            return {"jobs": [nodelang.tr_fields(j.public()) for j in self.jobs]}
        if op == "cancel":
            return {"ok": self.cancel(req.get("id"))}
        if op == "scan":
            role = req.get("role") or self.settings.get("lr_role") or "B"
            job = self.add_scan_job(role, float(req["from_mhz"]), float(req["to_mhz"]), float(req.get("bw_khz", 125)),
                                    float(req.get("minutes", 5)), req.get("step_khz"))
            return {"job": job.public()}
        if op == "scan_result":
            return {"result": self.scan_result}
        if op == "i2c":
            return self.i2c.status()
        if op == "i2c_scan":
            return {"found": self.i2c.scan()}
        if op == "i2c_set":
            self.update_settings({"i2c": clean_devices(req.get("devices"))})
            if self.i2c.open():
                self.i2c.apply()
            return self.i2c.status()
        if op == "i2c_test":
            return {"ok": self.i2c.identify_dev(int(req.get("addr", 0)))}
        if op == "ping":
            return {"t": time.time()}
        return {"error": "unbekannter Befehl %s" % op}


class ControlConn:
    def __init__(self, sock):
        self.sock = sock
        self.wlock = threading.Lock()
        self.dead = False

    def send(self, obj):
        if self.dead:
            return
        data = (json.dumps(obj, ensure_ascii=False, separators=(",", ":")) + "\n").encode()
        with self.wlock:
            try:
                self.sock.sendall(data)
            except OSError:
                self.dead = True

    def close(self):
        self.dead = True
        try:
            self.sock.close()
        except OSError:
            pass
