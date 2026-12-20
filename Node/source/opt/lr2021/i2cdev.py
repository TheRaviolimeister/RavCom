"""I²C-Geräte an der Node (Qwiic-Buchsen und I²C-Leisten der Trägerplatine, /dev/i2c-1).

Alle Buchsen hängen an derselben Leitung: Geräte unterscheiden sich nur durch ihre Adresse, nicht durch die Buchse.
Die App sucht (op i2c_scan), schlägt den Typ vor und speichert die Liste (op i2c_set) in den Postfach-Einstellungen
unter „i2c“. Jeder Eintrag: {"addr": 60, "type": "ssd1306", "name": "Display", "opts": {...}}.
Anzeige: oled.py. Nur Python-Standardbibliothek (das Display braucht zusätzlich python3-pil).
"""
import ctypes
import errno
import fcntl
import json
import logging
import os
import threading
import time

from nodeclock import CLOCK, mono

log = logging.getLogger("lr2021d.i2c")

BUS_PATH = "/dev/i2c-1"
I2C_RDWR = 0x0707
I2C_M_RD = 0x0001
READ_S = 30.0                  # Messabstand der Sensoren
RTC_WRITE_S = 24 * 3600        # Uhrenbaustein so oft nachstellen


class _Msg(ctypes.Structure):
    _fields_ = [("addr", ctypes.c_uint16), ("flags", ctypes.c_uint16), ("len", ctypes.c_uint16),
                ("buf", ctypes.POINTER(ctypes.c_uint8))]


class _Rdwr(ctypes.Structure):
    _fields_ = [("msgs", ctypes.POINTER(_Msg)), ("nmsgs", ctypes.c_uint32)]


class BusDead(OSError):
    """Der Bus selbst reagiert nicht (keine Pull-ups, Kurzschluss)."""


class Bus:
    def __init__(self, path=BUS_PATH):
        self.fd = os.open(path, os.O_RDWR)
        self.lock = threading.RLock()

    def xfer(self, addr, out=b"", n=0):
        """out schreiben, danach (ohne Stopp dazwischen) n Bytes lesen."""
        msgs, keep = [], []
        if out or not n:
            b = (ctypes.c_uint8 * max(1, len(out)))(*(out or b"\0"))
            keep.append(b)
            msgs.append(_Msg(addr, 0, len(out), b))
        if n:
            r = (ctypes.c_uint8 * n)()
            keep.append(r)
            msgs.append(_Msg(addr, I2C_M_RD, n, r))
        arr = (_Msg * len(msgs))(*msgs)
        with self.lock:
            try:
                fcntl.ioctl(self.fd, I2C_RDWR, _Rdwr(arr, len(msgs)))
            except OSError as e:
                if e.errno in (errno.ETIMEDOUT, errno.EAGAIN, errno.EBUSY):
                    raise BusDead(e.errno, "I²C-Leitung reagiert nicht")
                raise
        return bytes(keep[-1]) if n else b""

    def write(self, addr, *data):
        self.xfer(addr, bytes(data))

    def reg(self, addr, reg, n=1):
        return self.xfer(addr, bytes([reg]), n)

    def close(self):
        os.close(self.fd)


def crc8(d):
    c = 0xFF
    for b in d:
        c ^= b
        for _ in range(8):
            c = ((c << 1) ^ 0x31) & 0xFF if c & 0x80 else (c << 1) & 0xFF
    return c


def _u16(b, i=0):
    return b[i] << 8 | b[i + 1]


def _s16(b, i=0):
    v = _u16(b, i)
    return v - 0x10000 if v & 0x8000 else v


def _le(b, i, signed=False):
    v = b[i] | b[i + 1] << 8
    return v - 0x10000 if signed and v & 0x8000 else v


def _s8(v):
    return v - 256 if v & 0x80 else v


# ============================================================== Sensoren
# Ein Treiber: init() einmal (auch nach einem Wackelkontakt), read() -> {Größe: Wert}.
# Größen: temp °C, hum %, press hPa, lux, volt V, curr mA, pct %, value (frei, Einheit aus den Einstellungen)
class Driver:
    def __init__(self, bus, addr, opts):
        self.bus, self.a, self.o = bus, addr, opts

    def init(self):
        pass

    def read(self):
        return {}


class Bmx280(Driver):
    """BMP280 (Temperatur, Luftdruck) und BME280 (zusätzlich Feuchte)."""
    HUM = False

    def init(self):
        c = self.bus.reg(self.a, 0x88, 26)
        self.t = [_le(c, 0)] + [_le(c, i, True) for i in (2, 4)]
        self.p = [_le(c, 6)] + [_le(c, i, True) for i in range(8, 24, 2)]
        if self.HUM:
            e = self.bus.reg(self.a, 0xE1, 7)
            h4, h5 = e[3] << 4 | e[4] & 0xF, e[5] << 4 | e[4] >> 4
            self.h = [c[25], _le(e, 0, True), e[2], h4 - 4096 if h4 & 0x800 else h4, h5 - 4096 if h5 & 0x800 else h5,
                      _s8(e[6])]

    def compensate(self, at, ap, ah=None):
        t, p = self.t, self.p
        v1 = (at / 16384 - t[0] / 1024) * t[1]
        v2 = (at / 131072 - t[0] / 8192) ** 2 * t[2]
        fine = v1 + v2
        out = {"temp": fine / 5120}
        v1 = fine / 2 - 64000
        v2 = v1 * v1 * p[5] / 32768
        v2 += v1 * p[4] * 2
        v2 = v2 / 4 + p[3] * 65536
        v1 = (p[2] * v1 * v1 / 524288 + p[1] * v1) / 524288
        v1 = (1 + v1 / 32768) * p[0]
        if v1:
            x = (1048576 - ap - v2 / 4096) * 6250 / v1
            x += (p[8] * x * x / 2147483648 + x * p[7] / 32768 + p[6]) / 16
            out["press"] = x / 100
        if ah is not None:
            h = self.h
            x = fine - 76800
            x = (ah - (h[3] * 64 + h[4] / 16384 * x)) * (
                h[1] / 65536 * (1 + h[5] / 67108864 * x * (1 + h[2] / 67108864 * x)))
            x *= 1 - h[0] * x / 524288
            out["hum"] = max(0.0, min(100.0, x))
        return out

    def read(self):
        if self.HUM:
            self.bus.write(self.a, 0xF2, 1)
        self.bus.write(self.a, 0xF4, 1 << 5 | 3 << 2 | 1)          # eine Messung, dann wieder schlafen
        time.sleep(0.025)
        d = self.bus.reg(self.a, 0xF7, 8 if self.HUM else 6)
        ap, at = d[0] << 12 | d[1] << 4 | d[2] >> 4, d[3] << 12 | d[4] << 4 | d[5] >> 4
        return self.compensate(at, ap, _u16(d, 6) if self.HUM else None)


class Bme280(Bmx280):
    HUM = True


class Bme680(Driver):
    """Temperatur, Feuchte, Luftdruck (der Gassensor bleibt aus: er heizt und verfälscht die Temperatur)."""

    def init(self):
        self.calib(self.bus.reg(self.a, 0x89, 25) + self.bus.reg(self.a, 0xE1, 16))

    def calib(self, c):
        self.t = [_le(c, 33), _le(c, 1, True), _s8(c[3])]
        self.p = [_le(c, 5), _le(c, 7, True), _s8(c[9]), _le(c, 11, True), _le(c, 13, True), _s8(c[16]), _s8(c[15]),
                  _le(c, 19, True), _le(c, 21, True), c[23]]
        self.h = [c[27] << 4 | c[26] & 0xF, c[25] << 4 | c[26] >> 4, _s8(c[28]), _s8(c[29]), _s8(c[30]), c[31],
                  _s8(c[32])]

    def compensate(self, at, ap, ah):
        t, p, h = self.t, self.p, self.h
        fine = (at / 16384 - t[0] / 1024) * t[1] + (at / 131072 - t[0] / 8192) ** 2 * t[2] * 16
        temp = fine / 5120
        v1 = fine / 2 - 64000
        v2 = v1 * v1 * p[5] / 131072
        v2 += v1 * p[4] * 2
        v2 = v2 / 4 + p[3] * 65536
        v1 = (p[2] * v1 * v1 / 16384 + p[1] * v1) / 524288
        v1 = (1 + v1 / 32768) * p[0]
        out = {"temp": temp}
        if v1:
            x = (1048576 - ap - v2 / 4096) * 6250 / v1
            x += (p[8] * x * x / 2147483648 + x * p[7] / 32768 + (x / 256) ** 3 * p[9] / 131072 + p[6] * 128) / 16
            out["press"] = x / 100
        v1 = ah - (h[0] * 16 + h[2] / 2 * temp)
        v2 = v1 * (h[1] / 262144 * (1 + h[3] / 16384 * temp + h[4] / 1048576 * temp * temp))
        x = v2 + (h[5] / 16384 + h[6] / 2097152 * temp) * v2 * v2
        out["hum"] = max(0.0, min(100.0, x))
        return out

    def read(self):
        self.bus.write(self.a, 0x71, 0)
        self.bus.write(self.a, 0x72, 1)
        self.bus.write(self.a, 0x74, 2 << 5 | 3 << 2 | 1)
        for _ in range(20):
            time.sleep(0.01)
            if self.bus.reg(self.a, 0x1D)[0] & 0x80:
                break
        else:
            raise OSError(errno.EIO, "keine Messung")
        d = self.bus.reg(self.a, 0x1F, 8)
        return self.compensate(d[3] << 12 | d[4] << 4 | d[5] >> 4, d[0] << 12 | d[1] << 4 | d[2] >> 4, _u16(d, 6))


class Sht3x(Driver):
    CMD, WAIT, HUM0, HUM1 = b"\x24\x00", 0.02, 0.0, 100.0

    def read(self):
        self.bus.xfer(self.a, self.CMD)
        time.sleep(self.WAIT)
        d = self.bus.xfer(self.a, n=6)
        if crc8(d[0:2]) != d[2] or crc8(d[3:5]) != d[5]:
            raise OSError(errno.EIO, "Prüfsumme falsch")
        return {"temp": -45 + 175 * _u16(d) / 65535,
                "hum": max(0.0, min(100.0, self.HUM0 + (self.HUM1 - self.HUM0) * _u16(d, 3) / 65535))}


class Sht4x(Sht3x):
    CMD, WAIT, HUM0, HUM1 = b"\xFD", 0.012, -6.0, 119.0


class Aht20(Driver):
    def init(self):
        if self.bus.xfer(self.a, n=1)[0] & 0x18 != 0x18:
            self.bus.write(self.a, 0xBE, 0x08, 0x00)
            time.sleep(0.02)

    def read(self):
        self.bus.write(self.a, 0xAC, 0x33, 0x00)
        for _ in range(10):
            time.sleep(0.04)
            d = self.bus.xfer(self.a, n=7)
            if not d[0] & 0x80:
                break
        if d[0] & 0x80 or crc8(d[:6]) != d[6]:
            raise OSError(errno.EIO, "keine gültige Messung")
        h = d[1] << 12 | d[2] << 4 | d[3] >> 4
        t = (d[3] & 0xF) << 16 | d[4] << 8 | d[5]
        return {"temp": t * 200 / 1048576 - 50, "hum": h * 100 / 1048576}


class Bh1750(Driver):
    def read(self):
        self.bus.write(self.a, 0x01)
        self.bus.write(self.a, 0x20)
        time.sleep(0.18)
        return {"lux": _u16(self.bus.xfer(self.a, n=2)) / 1.2}


class Tmp117(Driver):
    def read(self):
        return {"temp": _s16(self.bus.reg(self.a, 0, 2)) * 0.0078125}


class Ina219(Driver):
    SHUNT_V, BUS = 10e-6, staticmethod(lambda v: (v >> 3) * 0.004)

    def read(self):
        r = float(self.o.get("shunt") or 0.1)
        return {"volt": self.BUS(_u16(self.bus.reg(self.a, 2, 2))),
                "curr": _s16(self.bus.reg(self.a, 1, 2)) * self.SHUNT_V / r * 1000}


class Ina226(Ina219):
    SHUNT_V, BUS = 2.5e-6, staticmethod(lambda v: v * 0.00125)


class Max17048(Driver):
    def read(self):
        return {"volt": _u16(self.bus.reg(self.a, 2, 2)) * 78.125e-6,
                "pct": max(0.0, min(100.0, _u16(self.bus.reg(self.a, 4, 2)) / 256))}


class Custom(Driver):
    """Frei beschriebener Sensor: Register lesen, Zahl umrechnen."""

    def read(self):
        o = self.o
        n = max(1, min(4, int(o.get("len") or 2)))
        d = self.bus.reg(self.a, int(o.get("reg") or 0) & 0xFF, n)
        v = int.from_bytes(d, "little" if o.get("le") else "big", signed=bool(o.get("signed")))
        return {"value": v * float(o.get("factor") if o.get("factor") is not None else 1) + float(o.get("offset") or 0)}


class Ds3231(Driver):
    """Uhrenbaustein mit Batterie. Läuft in UTC."""

    @staticmethod
    def decode(d):
        """7 Zeitregister -> Unix-Zeit (None, wenn unsinnig)."""
        import calendar
        try:
            n = [(b >> 4) * 10 + (b & 0xF) for b in (d[0] & 0x7F, d[1] & 0x7F, d[2] & 0x3F, d[4] & 0x3F, d[5] & 0x1F, d[6])]
            if n[0] > 59 or n[1] > 59 or n[2] > 23 or not 1 <= n[3] <= 31 or not 1 <= n[4] <= 12 or d[2] & 0x40:
                return None
            return calendar.timegm((2000 + n[5], n[4], n[3], n[2], n[1], n[0]))
        except (ValueError, OverflowError):
            return None

    @staticmethod
    def encode(t):
        g = time.gmtime(t)
        b = lambda v: v // 10 << 4 | v % 10       # noqa: E731
        return bytes([b(g.tm_sec), b(g.tm_min), b(g.tm_hour), g.tm_wday + 1, b(g.tm_mday), b(g.tm_mon), b(g.tm_year % 100)])

    def get_time(self):
        if self.bus.reg(self.a, 0x0F)[0] & 0x80:          # OSF: die Uhr stand (Batterie leer)
            return None
        return self.decode(self.bus.reg(self.a, 0, 7))

    def set_time(self, t):
        self.bus.xfer(self.a, b"\0" + self.encode(t))
        self.bus.write(self.a, 0x0F, self.bus.reg(self.a, 0x0F)[0] & 0x7F)

    def read(self):
        return {"temp": _s16(self.bus.reg(self.a, 0x11, 2)) / 256}


class Pcf8574(Driver):
    """8 Ein-/Ausgänge. Eingänge: Taster nach GND. Ausgänge: LED gegen 3,3 V (leuchtet bei Low)."""

    def init(self):
        self.out = 0xFF
        self.last = 0xFF
        self.bus.write(self.a, 0xFF)

    def pins(self):
        p = self.o.get("pins") or []
        return [(p[i] if i < len(p) else "") or "" for i in range(8)]

    def poll(self, led_on):
        """Liefert die Funktionen der gerade gedrückten Taster und stellt die LEDs."""
        pins = self.pins()
        out = 0xFF
        for i, f in enumerate(pins):
            if f == "led_msg" and led_on:
                out &= ~(1 << i)
        if out != self.out:
            self.bus.write(self.a, out)
            self.out = out
        v = self.bus.xfer(self.a, n=1)[0]
        hit = [f for i, f in enumerate(pins) if f.startswith("btn_") and self.last >> i & 1 and not v >> i & 1]
        self.last = v
        return hit


TYPES = {
    # Schlüssel: (Art, Treiber, Adressen)
    "ssd1306": ("display", None, (0x3C, 0x3D)),
    "sh1106": ("display", None, (0x3C, 0x3D)),
    "bme280": ("sensor", Bme280, (0x76, 0x77)),
    "bmp280": ("sensor", Bmx280, (0x76, 0x77)),
    "bme680": ("sensor", Bme680, (0x76, 0x77)),
    "sht3x": ("sensor", Sht3x, (0x44, 0x45)),
    "sht4x": ("sensor", Sht4x, (0x44, 0x45, 0x46)),
    "aht20": ("sensor", Aht20, (0x38,)),
    "tmp117": ("sensor", Tmp117, (0x48, 0x49, 0x4A, 0x4B)),
    "bh1750": ("light", Bh1750, (0x23, 0x5C)),
    "ina219": ("power", Ina219, tuple(range(0x40, 0x50))),
    "ina226": ("power", Ina226, tuple(range(0x40, 0x50))),
    "max17048": ("power", Max17048, (0x36,)),
    "ds3231": ("clock", Ds3231, (0x68,)),
    "pcf8574": ("io", Pcf8574, tuple(range(0x20, 0x28)) + tuple(range(0x38, 0x40))),
    "custom": ("sensor", Custom, ()),                       # jede Adresse
}


def identify(bus, a):
    """Typ an Adresse a bestimmen -> (Typ oder None, sicher?). Liest nur, damit nichts verstellt wird."""
    def r(reg, n=1):
        try:
            return bus.reg(a, reg, n)
        except BusDead:
            raise
        except OSError:
            return b"\0" * n
    if a in (0x3C, 0x3D):
        s = bus.xfer(a, n=1)[0]
        return ("sh1106" if s & 0x0F == 0x08 else "ssd1306"), False
    if a in (0x76, 0x77):
        t = {0x60: "bme280", 0x58: "bmp280", 0x56: "bmp280", 0x57: "bmp280", 0x61: "bme680"}.get(r(0xD0)[0])
        return t, t is not None
    if a == 0x68:
        ok = Ds3231.decode(r(0, 7)) is not None and r(0x12)[0] & 0x3F == 0 and r(0x0F)[0] & 0x70 == 0
        return ("ds3231", True) if ok else (None, False)
    if a == 0x36:
        return ("max17048", True) if _u16(r(0x08, 2)) & 0xFFF0 == 0x0010 else (None, False)
    if 0x40 <= a <= 0x4F:
        if _u16(r(0xFE, 2)) == 0x5449:
            return "ina226", True
        if _u16(r(0x00, 2)) == 0x399F:
            return "ina219", True
        if 0x48 <= a <= 0x4B and _u16(r(0x0F, 2)) & 0x0FFF == 0x0117:
            return "tmp117", True
    if a in (0x44, 0x45, 0x46):
        for cmd, n, t in ((b"\xF3\x2D", 3, "sht3x"), (b"\x89", 6, "sht4x")):
            try:
                bus.xfer(a, cmd)
                time.sleep(0.003)
                d = bus.xfer(a, n=n)
                if crc8(d[:2]) == d[2]:
                    return t, True
            except BusDead:
                raise
            except OSError:
                pass
        return None, False
    if a == 0x38:
        s = bus.xfer(a, n=1)[0]
        return ("aht20" if s != 0xFF and s & 0x18 == 0x18 else "pcf8574"), False
    if a in (0x23, 0x5C):
        return "bh1750", False
    if 0x20 <= a <= 0x27 or 0x39 <= a <= 0x3F:
        return "pcf8574", False
    return None, False


def make_driver(bus, dev):
    cls = TYPES[dev["type"]][1]
    return cls(bus, dev["addr"], dev.get("opts") or {}) if cls else None


def clean_devices(lst):
    """Liste aus der App prüfen: je Adresse ein Gerät, bekannte Typen."""
    out, seen = [], set()
    for d in lst if isinstance(lst, list) else []:
        a, t = int(d.get("addr", 0)), d.get("type")
        if not 0x08 <= a <= 0x77:
            raise ValueError("Adresse 0x%02X ungültig" % a)
        if t not in TYPES:
            raise ValueError("Gerätetyp %s kennt diese Node-Version nicht" % t)
        if a in seen:
            raise ValueError("Adresse 0x%02X kommt doppelt vor" % a)
        seen.add(a)
        o = d.get("opts")
        out.append({"addr": a, "type": t, "name": str(d.get("name") or "")[:30], "opts": o if isinstance(o, dict) else {}})
    return out


class Slot:
    """Ein eingerichtetes Gerät im Betrieb."""

    def __init__(self, dev):
        self.dev, self.drv, self.ready = dev, None, False
        self.error, self.values, self.at, self.next = None, {}, None, 0.0

    @property
    def kind(self):
        return TYPES[self.dev["type"]][0]


class I2cHub:
    """Betreibt die eingerichteten Geräte. Läuft in einem eigenen Faden; ohne I²C-Anschluss tut er nichts."""

    def __init__(self, box, path=BUS_PATH, bus=None):
        self.box, self.path, self.bus = box, path, bus
        self.lock = threading.RLock()
        self.slots = []
        self.display = None
        self.msgs = []                 # letzte Nachrichten fürs Display: {"t","who","text","dm","lr"}
        self.unread = False
        self.rtc_file = os.path.join(box.dir, "i2c_rtc.json")
        self.rtc_next = 0.0
        self.mesh_next = None
        self.rx = {}                   # Rolle -> (RSSI, SNR, mono) des letzten Pakets
        self.noise = {}                # Rolle -> Rauschboden in dBm

    def on_rx(self, role, ev):
        self.rx[role] = (ev["rssi"], ev["snr"], mono())

    def refresh_noise(self):
        """Rauschboden der Module fürs Display (Firmware ab 1.2.4), etwa einmal je Minute."""
        if self.display is None:
            return
        for role, m in self.box.modems.items():
            link = self.box.hub.links.get(role)
            if role in self.box.busy or getattr(link, "port", None) is None:
                continue
            try:
                f = m.fe()
            except Exception:
                continue
            v = [x for x in ((f["noise_lna_dbm"], f["noise_bypass_dbm"]) if f["present"] else (f.get("noise_chip_dbm"),)) if x]
            if v:
                self.noise[role] = min(v)

    # ------------------------------------------------------------ Einrichtung
    def open(self):
        if self.bus is None:
            try:
                self.bus = Bus(self.path)
            except OSError:
                return False
        return True

    def apply(self):
        """Geräte nach den Einstellungen neu anlegen."""
        from oled import Display
        devs = []
        for d in self.box.settings.get("i2c") or []:
            try:
                devs += clean_devices([d])
            except (ValueError, TypeError, AttributeError) as e:
                log.warning("I²C: Eintrag übersprungen: %s", e)
        with self.lock:
            old = {s.dev["addr"]: s for s in self.slots}
            self.slots = []
            display = None
            for d in devs:
                s = old.get(d["addr"])
                if s is None or s.dev["type"] != d["type"]:
                    s = Slot(d)
                s.dev = d
                s.ready, s.next = False, 0.0
                if s.kind == "display":
                    if not isinstance(s.drv, Display):
                        s.drv = Display(self, d)
                    s.drv.configure(d)
                    display = display or s.drv
                else:
                    s.drv = make_driver(self.bus, d)
                self.slots.append(s)
            for a, s in old.items():
                if s.kind == "display" and s not in self.slots and s.drv:
                    s.drv.off()
            self.display = display
            self.mesh_next = None
            self.rtc_next = 0.0

    def start(self):
        if not self.open():
            log.info("Kein I²C-Anschluss (%s)", self.path)
            return
        self.apply()
        threading.Thread(target=self._loop, daemon=True).start()

    # ------------------------------------------------------------ Suche
    def probe(self, a):
        """Antwortet an Adresse a ein Gerät? Manche (SHT3x/SHT4x) lehnen Lesen ohne Befehl ab: dann leer schreiben."""
        for n in (1, 0):
            try:
                self.bus.xfer(a, n=n)
                return True
            except BusDead:
                raise
            except OSError:
                pass
        return False

    def scan(self):
        if not self.open():
            raise RuntimeError("Diese Node hat keinen I²C-Anschluss (Trägerplatine und Neustart nach dem Update nötig)")
        used = {d["addr"]: d for d in self.box.settings.get("i2c") or []}
        found = []
        with self.bus.lock:
            for a in range(0x08, 0x78):
                try:
                    if not self.probe(a):
                        continue
                except BusDead:
                    raise RuntimeError("Die I²C-Leitung reagiert nicht – Kurzschluss, falsch angeschlossenes Gerät "
                                       "oder keine Trägerplatine")
                try:
                    t, sure = identify(self.bus, a)
                except BusDead:
                    raise RuntimeError("Die I²C-Leitung ist beim Prüfen von 0x%02X hängen geblieben" % a)
                except OSError:
                    t, sure = None, False
                cand = [k for k, v in TYPES.items() if a in v[2]]
                if t in cand:
                    cand.remove(t)
                    cand.insert(0, t)
                found.append({"addr": a, "type": t, "sure": sure, "candidates": cand, "used": a in used})
        return found

    # ------------------------------------------------------------ Betrieb
    def _loop(self):
        while True:
            try:
                self.tick()
            except Exception:
                log.exception("I²C")
                time.sleep(5)
            time.sleep(0.08)

    def tick(self):
        now = mono()
        with self.lock:
            slots = list(self.slots)
        for s in slots:
            if now < s.next:
                continue
            try:
                if s.kind == "display":
                    s.next = now + (s.drv.tick(self.bus, not s.ready) or 0.2)    # beim Gleiten schneller
                else:
                    if not s.ready:
                        s.drv.init()
                    if s.kind == "io":
                        s.next = now + 0.05
                        for f in s.drv.poll(self.unread):
                            self.button(f)
                    else:
                        if s.kind == "clock":
                            self._clock(s.drv, now)
                        v = s.drv.read()
                        if "temp" in v:
                            v["temp"] += float(s.dev["opts"].get("t_off") or 0)
                        s.values, s.at, s.next = v, time.time(), now + READ_S
                if s.error:
                    log.info("I²C 0x%02X (%s) antwortet wieder", s.dev["addr"], s.dev["type"])
                s.ready, s.error = True, None
            except OSError as e:
                if not s.error:
                    log.warning("I²C 0x%02X (%s) antwortet nicht: %s", s.dev["addr"], s.dev["type"], e)
                s.ready, s.error, s.next = False, e.strerror or str(e), now + 5
            except Exception as e:
                if not s.error:
                    log.exception("I²C 0x%02X (%s)", s.dev["addr"], s.dev["type"])
                s.ready, s.error, s.next = False, str(e), now + 60
        self._mesh(now)

    def button(self, f):
        self.unread = False
        d = self.display
        if d and f == "btn_next":
            d.step(1)
        elif d and f == "btn_prev":
            d.step(-1)
        elif d and f == "btn_display":
            d.toggle()

    def _clock(self, drv, now):
        """Uhrenbaustein: Node danach stellen, sonst den Baustein nach der besseren Quelle."""
        src = CLOCK.source
        if src in ("internet", "gps") or src == "app":
            if now >= self.rtc_next:
                drv.set_time(time.time() + 0.5)
                self.rtc_next = now + RTC_WRITE_S
                with open(self.rtc_file, "w") as f:
                    json.dump({"t": int(time.time()), "src": src}, f)
                log.info("Uhrenbaustein nach %s gestellt", src)
            return
        # nur glauben, wenn die Node ihn selbst einmal gestellt hat (ab Werk steht irgendetwas drin)
        try:
            with open(self.rtc_file) as f:
                set_at = json.load(f)["t"]
        except (OSError, ValueError, KeyError):
            return
        t = drv.get_time()
        if t and t >= set_at - 60:
            CLOCK.offer("rtc", t)

    # ------------------------------------------------------------ Werte für andere
    def sensors(self, flag=None):
        """(Slot, Werte) aller Geräte mit frischen Messwerten, flag = nur mit dieser Einstellung."""
        with self.lock:
            return [(s, s.values) for s in self.slots
                    if s.values and not s.error and (flag is None or s.dev["opts"].get(flag))]

    def environment(self):
        """Messwerte fürs Mesh: der erste Sensor je Größe gewinnt."""
        out = {}
        for s, v in self.sensors("mesh"):
            if s.kind in ("sensor", "light", "clock"):
                for k in ("temp", "hum", "press", "lux"):
                    if k in v:
                        out.setdefault(k, v[k])
        return out

    def battery(self):
        """(Ladung in % oder None, Spannung in V) vom Gerät mit der Einstellung „Akku der Node“, sonst None."""
        for s, v in self.sensors("battery"):
            if "volt" in v:
                return v.get("pct"), v["volt"]
        return None

    def lux(self):
        for s, v in self.sensors():
            if "lux" in v:
                return v["lux"]
        return None

    def _mesh(self, now):
        mins = [int(s.dev["opts"].get("mesh_min") or 30) for s, _ in self.sensors("mesh")]
        if not mins:
            self.mesh_next = None
            return
        if self.mesh_next is None:
            self.mesh_next = now + 60
        if now >= self.mesh_next:
            self.mesh_next = now + max(5, min(mins)) * 60
            env = self.environment()
            if env:
                self.box.mesh.send_environment(env)

    def on_text(self, who, text, dm=False, lr=False):
        """Neue Textnachricht (Meshtastic oder LR-Funk)."""
        with self.lock:
            self.msgs.append({"t": time.time(), "who": who, "text": text, "dm": dm, "lr": lr})
            del self.msgs[:-20]
        self.unread = True
        if self.display:
            self.display.on_message()

    def identify_dev(self, addr):
        """Testbild auf dem Display an addr."""
        with self.lock:
            for s in self.slots:
                if s.dev["addr"] == addr and s.kind == "display":
                    s.drv.test()
                    return True
        return False

    def status(self):
        with self.lock:
            return {"available": self.bus is not None or os.path.exists(self.path),
                    "types": {k: {"kind": v[0], "addrs": list(v[2])} for k, v in TYPES.items()},
                    "devices": [dict(s.dev, ok=s.ready and not s.error, error=s.error, at=s.at,
                                     values={k: round(v, 3) for k, v in s.values.items()}) for s in self.slots]}
