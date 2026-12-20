"""Anzeige auf einem kleinen OLED am I²C-Anschluss der Node (SSD1306/SSD1315 oder SH1106, 128×64).

Seiten (Einstellung „pages“ des Geräts): over Übersicht, clock Uhr, msg letzte Nachricht, radio Funk,
sens Messwerte, conn Verbindung. Während einer Dateiübertragung über LR-Funk (Einstellung „xfer“, Standard an)
steht der Wechsel still und das Display zeigt den Fortschritt, danach kurz das Ergebnis. Braucht python3-pil und die DejaVu-Schriften (im Node-Image enthalten).
"""
import logging
import time

import nodelang
from nodeclock import CLOCK, mono

log = logging.getLogger("lr2021d.oled")

W, H = 128, 64
PAGES = ("over", "clock", "msg", "radio", "sens", "conn")
XPAGES = ("prog", "graph", "power")          # Seiten während einer Übertragung: Fortschritt, Verlauf, Leistung/Signal
FONT_DIR = "/usr/share/fonts/truetype/dejavu/"
# Takt, Zeilen, Versatz, Startzeile, Ladungspumpe, (Seitenmodus,) COM-Pins, Vorladung, VCOMH, Bild aus dem Speicher, normal
INIT_1306 = (0xD5, 0x80, 0xA8, 0x3F, 0xD3, 0x00, 0x40, 0x8D, 0x14, 0x20, 0x02, 0xDA, 0x12, 0xD9, 0xF1, 0xDB, 0x40,
             0xA4, 0xA6, 0x2E)
INIT_1106 = (0xD5, 0x80, 0xA8, 0x3F, 0xD3, 0x00, 0x40, 0xAD, 0x8B, 0xDA, 0x12, 0xD9, 0xF1, 0xDB, 0x40, 0xA4, 0xA6)
BRIGHT = (0x01, 0x40, 0xCF)
SLIDE_S = 0.45                             # Dauer des Gleitens beim Seitenwechsel
MARQUEE = 14                               # Lauftext, Punkte je Sekunde
KIND_DE = {"image": "Bild", "voice": "Sprachnachricht", "video": "Video", "text": "Text", "file": "Datei"}
ANIM = ("over", "clock", "msg", "radio", "conn", "xfer")   # Seiten mit Bewegung: bis 3 Bilder je Sekunde

EN = {
    "Knoten": "nodes", "keine Nachricht": "no messages", "Uhr nicht gestellt": "clock not set", "Empfang": "received",
    "Rauschen": "noise", "nichts empfangen": "nothing received", "nicht verbunden": "not connected",
    "keine Messwerte": "no readings", "App verbunden": "app connected", "App nicht verbunden": "no app connected",
    "kein Signal": "no signal", "sucht": "searching", "Nachricht": "Message", "privat": "private",
    "Verbindung": "Connection", "Funk": "Radio", "Messwerte": "Sensors", "Anzeige ok": "Display OK",
    "Sende Bild": "Sending picture", "Sende Sprachnachricht": "Sending voice msg", "Sende Video": "Sending video",
    "Sende Text": "Sending text", "Sende Datei": "Sending file", "Empfange Bild": "Receiving picture",
    "Empfange Sprachnachricht": "Receiving voice msg", "Empfange Video": "Receiving video", "Empfange Text": "Receiving text",
    "Empfange Datei": "Receiving file", "Bild gesendet": "Picture sent", "Sprachnachricht gesendet": "Voice msg sent",
    "Video gesendet": "Video sent", "Text gesendet": "Text sent", "Datei gesendet": "File sent",
    "Bild empfangen": "Picture received", "Sprachnachricht empfangen": "Voice msg received",
    "Video empfangen": "Video received", "Text empfangen": "Text received", "Datei empfangen": "File received",
    "Bild": "Picture", "Sprachnachricht": "Voice message", "Datei": "File", "gesendet an %s": "sent to %s",
    "empfangen von %s": "received from %s", "gesendet": "sent", "empfangen": "received",
    "R": "N", "Verlauf": "Progress", "alle Teile da": "all parts there", "Leistung": "TX power", "an": "to",
    "Luftzeit": "airtime", "Teil": "part", "Signal": "Signal", "Senden": "Sending", "Empfange": "Receiving", "Teile": "parts", "noch": "left",
    "Gesendet": "Sent", "Empfangen": "Received", "bei": "at", "von": "from", "Dauer": "Time", "Runde": "Round",
    "fehlen": "missing", "warte auf OK": "awaiting OK", "Ankündigung": "announcing",
    "Verbindung abgerissen?": "connection lost?", "Nicht angekommen": "Not delivered", "an alle": "to all",
    "unvollständig": "incomplete", "keine Antwort": "no answer", "abgebrochen": "cancelled", "fehler": "error",
    "Mo": "Mon", "Di": "Tue", "Mi": "Wed", "Do": "Thu", "Fr": "Fri", "Sa": "Sat", "So": "Sun",
}
UNITS = {"temp": ("%.1f °C", 1), "hum": ("%.0f %%", 1), "press": ("%.0f hPa", 1), "lux": ("%.0f lx", 1),
         "volt": ("%.2f V", 1), "curr": ("%.0f mA", 1), "pct": ("%.0f %%", 1)}


class Display:
    def __init__(self, hub, dev):
        self.hub, self.dev, self.o = hub, dev, {}
        self.frame = None                  # zuletzt geschriebenes Bild (8 Seiten à 128 Byte), None = alles neu
        self.drawn = None
        self.lit = False
        self.page, self.sub = 0, 0
        self.page_at = -1e9
        self.active = mono()               # letzter Anlass, das Display anzulassen
        self.manual_off = False
        self.wake_until = 0.0
        self.test_until = 0.0
        self.msg_until = 0.0
        self.init_at = -1e9
        self.contrast = None
        self.bus = None
        self.fonts = {}
        self.subs = 1
        self.xfer = None                   # Übertragung, die gerade gezeigt wird
        self.xfer_more = 0
        self.xfer_key = None
        self.xfer_t0 = 0.0
        self.xsub = 0                      # Nummer in self.xpages
        self.xpages = list(XPAGES)
        self.frac = None                   # Anteil bis zum nächsten Seitenwechsel (Linie unter der Kopfzeile)
        self.view = None
        self.last_im = None
        self.trans = None                  # (altes Bild, Beginn) während des Gleitens
        self.im = None

    def configure(self, dev):
        self.dev, self.o = dev, dev.get("opts") or {}
        self.sh = dev["type"] == "sh1106"
        pages = [p for p in (self.o.get("pages") or PAGES) if p in PAGES]
        self.pages = list(dict.fromkeys(pages)) or ["over"]               # Reihenfolge = Ablauf
        xp = [p for p in (self.o.get("xpages") or XPAGES) if p in XPAGES]
        self.xpages = list(dict.fromkeys(xp)) or ["prog"]
        self.page = min(self.page, len(self.pages) - 1)
        self.frame, self.contrast = None, None
        self.active = mono()
        self.manual_off = False

    # ------------------------------------------------------------ Bedienung
    def step(self, n):
        was = self.lit
        self.wake()
        if was:
            self.msg_until = 0
            self.page, self.sub, self.page_at = (self.page + n) % len(self.pages), 0, mono()

    def wake(self):
        self.manual_off = False
        self.active = mono()
        self.wake_until = mono() + 60

    def toggle(self):
        if self.lit:
            self.manual_off = True
        else:
            self.wake()

    def on_message(self):
        self.active = mono()
        if self.o.get("msg_now", True):
            self.msg_until, self.sub, self.page_at = mono() + self.num("msg_s", 25, 3, 600), 0, mono()

    def num(self, key, default, lo, hi, src=None):
        """Zahl aus den Einstellungen, begrenzt; ungültig → Standard."""
        try:
            v = float((src if src is not None else self.o).get(key))
        except (TypeError, ValueError):
            return default
        return max(lo, min(hi, v))

    def dur(self, page):
        """Anzeigedauer einer Seite in Sekunden (eigene Dauer oder allgemeine)."""
        base = self.num("page_s", 6, 2, 3600)
        return self.num(page, base, 2, 3600, self.o.get("page_dur") or {})

    def xdur(self, page):
        base = self.num("xfer_s", max(4, self.num("page_s", 6, 2, 3600)), 2, 3600)
        return self.num(page, base, 2, 3600, self.o.get("xpage_dur") or {})

    def test(self):
        self.test_until = mono() + 8
        self.frame = None

    # ------------------------------------------------------------ Hardware
    def cmd(self, *c):
        self.bus.xfer(self.dev["addr"], bytes((0,) + c))

    def off(self):
        if self.bus:
            try:
                self.cmd(0xAE)
            except OSError:
                pass
        self.lit = False

    def _init(self):
        self.cmd(*(INIT_1106 if self.sh else INIT_1306))
        self.cmd(*((0xA0, 0xC0) if self.o.get("rotate") else (0xA1, 0xC8)))
        self.contrast = None
        self.init_at = mono()

    def _bright(self):
        b = int(self.o.get("bright", 1))
        if self.o.get("auto_dim"):
            lux = self.hub.lux()
            if lux is not None:
                b = 0 if lux < 5 else min(b, 1) if lux < 100 else b
        c = BRIGHT[max(0, min(2, b))]
        if c != self.contrast:
            self.cmd(0x81, c)
            self.contrast = c

    def show(self, im):
        from PIL import Image
        b = im.transpose(Image.Transpose.TRANSPOSE).tobytes("raw", "1;R")      # je Spalte 8 Byte, oberster Punkt = Bit 0
        new = [b[pg::8] for pg in range(8)]
        col = 2 if self.sh else 0
        for pg in range(8):
            if self.frame is None or self.frame[pg] != new[pg]:
                self.cmd(0xB0 | pg, col & 0xF, 0x10 | col >> 4)
                self.bus.xfer(self.dev["addr"], b"\x40" + new[pg])
        self.frame = new

    # ------------------------------------------------------------ Ablauf
    def want_on(self, now):
        if now < self.test_until:
            return True
        if self.manual_off:
            return False
        if now < self.wake_until:
            return True
        if self.xfer is not None:
            self.active = now                  # während einer Übertragung nicht ausschalten (nachts schon)
        a, b = self.o.get("night_from"), self.o.get("night_to")
        if a is not None and b is not None and a != b and CLOCK.trusted:
            h = self.local().tm_hour
            if (a <= h < b) if a < b else (h >= a or h < b):
                return False
        mins = int(self.o.get("sleep_min") or 0)
        return not mins or now - self.active < mins * 60

    def local(self):
        tz = self.hub.box.settings.get("tz_min") or 0
        return time.gmtime(time.time() + tz * 60)

    def tick(self, bus, fresh):
        self.bus = bus
        now = mono()
        if fresh or now - self.init_at > 60:
            # regelmäßig alles neu: nach einem kurzen Aussetzer bliebe das Display sonst dunkel oder zeigte Unsinn
            self.frame = None
            if fresh:
                self.lit = False
            self._init()
            if self.lit:
                self.cmd(0xAF)
        else:
            self.cmd(0xE3)                           # NOP: antwortet es noch?
        self.xfer = None
        if self.o.get("xfer", True):
            try:
                tl = self.hub.box.transfers(keep=self.num("xfer_done_s", 12, 0, 60))
            except Exception:
                tl = []
            self.xfer = tl[0] if tl else None
            self.xfer_more = len([t for t in tl if t["end"] is None]) - 1
        if not self.want_on(now):
            if self.lit:
                self.cmd(0xAE)
                self.lit = False
            self.view = self.trans = None
            return None
        self._bright()
        if now < self.test_until:
            name = "test"
        elif self.xfer is not None:
            # eigene Seiten während der Übertragung: Fortschritt, Verlauf, Funk – im Wechsel
            name = "xfer"
            self.page_at = now
            key = (self.xfer["dir"], self.xfer["start"])
            if key != self.xfer_key:
                self.xfer_key, self.xfer_t0 = key, now
            self.xsub, self.frac = 0, None
            if self.xfer["end"] is None and len(self.xpages) > 1:
                ds = [self.xdur(p) for p in self.xpages]
                x = (now - self.xfer_t0) % sum(ds)
                for i, dd in enumerate(ds):
                    if x < dd:
                        self.xsub, self.frac = i, x / dd
                        break
                    x -= dd
        elif now < self.msg_until:
            name = "msg"
            dwell = self.dur("msg")
            if now - self.page_at >= dwell and self.subs > 1:
                self.page_at, self.sub = now, (self.sub + 1) % self.subs
        else:
            dwell = self.dur(self.pages[self.page])
            if now - self.page_at >= dwell:
                self.page_at = now
                if self.sub + 1 < self.subs and self.pages[self.page] in ("msg", "sens"):
                    self.sub += 1
                else:
                    self.page, self.sub = (self.page + 1) % len(self.pages), 0
            name = self.pages[self.page]
            dwell = self.dur(name)
        rotating = name in self.pages and now >= self.msg_until and (len(self.pages) > 1 or self.subs > 1)
        if name not in ("xfer", "test"):
            self.frac = (now - self.page_at) / dwell if rotating else None
        if self.o.get("line") is False:
            self.frac = None
        if name == "xfer":
            view = (name, self.xpages[self.xsub], self.xfer["end"] is not None)
        else:
            view = (name, self.page if name in self.pages else -1, self.sub)
        if (self.view is not None and view != self.view and self.lit and self.last_im is not None
                and name != "test" and self.o.get("slide", True)):
            self.trans = (self.last_im, now)
        self.view = view
        if self.trans:
            from PIL import Image
            old, t0 = self.trans
            k = min(1.0, (now - t0) / SLIDE_S)
            new = self.render(name)
            if k >= 1.0:
                self.trans = None
                im = new
            else:
                x = int(W * k * k * (3 - 2 * k))
                im = Image.new("1", (W, H), 0)
                im.paste(old, (-x, 0))
                im.paste(new, (W - x, 0))
            self.drawn = None
            self.show(im)
            self.last_im = new
        else:
            tick = int(now * (5 if name == "xfer" else 3)) if name in ANIM else int(now)
            key = (nodelang.lang(), name, self.page, self.sub, tick, len(self.hub.msgs), int(self.frac * 32)
                   if self.frac is not None else -1)
            if key != self.drawn or self.frame is None:
                self.drawn = key
                self.last_im = self.render(name)
                self.show(self.last_im)
        if not self.lit:
            self.cmd(0xAF)
            self.lit = True
        return 0.03 if self.trans else None

    # ------------------------------------------------------------ Zeichnen
    def tr(self, s):
        return s if nodelang.lang() == "de" else EN.get(s, s)

    def font(self, size, bold=False):
        k = (size, bold)
        if k not in self.fonts:
            from PIL import ImageFont
            try:
                self.fonts[k] = ImageFont.truetype(FONT_DIR + ("DejaVuSans-Bold.ttf" if bold else "DejaVuSans.ttf"), size)
            except OSError:
                self.fonts[k] = ImageFont.load_default(size)
        return self.fonts[k]

    def render(self, name):
        from PIL import Image, ImageDraw
        im = Image.new("1", (W, H), 0)
        d = ImageDraw.Draw(im)
        d.fontmode = "1"
        self.im = im
        self.subs = 1
        getattr(self, "_p_" + name)(d)
        return im

    def fit(self, d, s, font, w=W):
        s = "".join(c for c in str(s) if ord(c) < 0x2500 and c >= " ")      # Emojis kann die Schrift nicht
        if d.textlength(s, font=font) <= w:
            return s
        while s and d.textlength(s + "…", font=font) > w:
            s = s[:-1]
        return s.rstrip() + "…"

    def wrap(self, d, s, font, w=W):
        lines = []
        for part in str(s).replace("\r", "").split("\n"):
            cur = ""
            for word in "".join(c for c in part if ord(c) < 0x2500 and c >= " ").split(" "):
                while d.textlength(word, font=font) > w:          # sehr langes Wort (Link) hart trennen
                    n = len(word)
                    while n > 1 and d.textlength((cur + " " if cur else "") + word[:n], font=font) > w:
                        n -= 1
                    if n <= 1 and cur:
                        lines.append(cur)
                        cur = ""
                        continue
                    lines.append((cur + " " if cur else "") + word[:n])
                    cur, word = "", word[n:]
                t = (cur + " " if cur else "") + word
                if d.textlength(t, font=font) <= w:
                    cur = t
                else:
                    lines.append(cur)
                    cur = word
            lines.append(cur)
        return lines or [""]

    def marquee(self, d, x, y, s, font, w):
        """Zu langer Text läuft langsam durch (Pause am Anfang und am Ende), sonst normal."""
        s = "".join(c for c in str(s).replace("\n", " ") if ord(c) < 0x2500 and c >= " ")
        tw = d.textlength(s, font=font)
        if tw <= w:
            d.text((x, y), s, font=font, fill=1)
            return
        from PIL import Image, ImageDraw
        span = tw - w + 2
        sp = self.num("marquee", MARQUEE, 0, 100)
        if sp <= 0:                                  # Lauftext aus: abgeschnitten mit …
            d.text((x, y), self.fit(d, s, font, w), font=font, fill=1)
            return
        t = mono() % (2.0 + span / sp + 1.5)
        off = 0 if t < 2.0 else min(span, (t - 2.0) * sp)
        strip = Image.new("1", (w, 14), 0)
        sd = ImageDraw.Draw(strip)
        sd.fontmode = "1"
        sd.text((-int(off), 0), s, font=font, fill=1)
        self.im.paste(strip, (x, y))

    def head(self, d, title, right="", icon=None, reserve=0):
        f = self.font(10, True)
        x = 0
        if icon:
            icon(d, 0, 1)
            x = 13
        rw = d.textlength(right, font=self.font(10)) if right else 0
        d.text((x, -1), self.fit(d, title, f, W - rw - 4 - x - reserve), font=f, fill=1)
        if right:
            d.text((W - rw, -1), right, font=self.font(10), fill=1)
        if self.frac is None:
            d.line((0, 12, W - 1, 12), fill=1)
        else:
            # bis zum nächsten Seitenwechsel füllt sich die gepunktete Linie unter der Kopfzeile
            n = int(W * max(0.0, min(1.0, self.frac)))
            for px in range(n, W, 2):
                d.point((px, 12), fill=1)
            if n:
                d.line((0, 12, n - 1, 12), fill=1)
        return rw

    def dots(self, d, right_w):
        """Unterseiten als Punkte in der Kopfzeile, links neben der Uhrzeit."""
        if self.subs < 2:
            return
        n = min(self.subs, 6)
        x0 = W - right_w - 4 - n * 5
        for i in range(n):
            x = x0 + i * 5
            if i == min(self.sub, n - 1):
                d.rectangle((x, 4, x + 2, 6), fill=1)
            else:
                d.point((x + 1, 5), fill=1)

    def hm(self, t=None):
        if t is None and not CLOCK.trusted:
            return "--:--"
        tz = self.hub.box.settings.get("tz_min") or 0
        return time.strftime("%H:%M", time.gmtime((time.time() if t is None else t) + tz * 60))

    def name(self):
        s = self.hub.box.settings
        return (s.get("mesh") or {}).get("long") or s.get("name") or "RavCom"

    def ago(self, t):
        s = max(0, int(mono() - t))
        return "%d s" % s if s < 60 else "%d min" % (s // 60) if s < 3600 else "%d h" % (s // 3600)

    @staticmethod
    def level(rssi):
        return sum(1 for th in (-122, -112, -102, -90, -75) if rssi >= th)

    # ------------------------------------------------------------ Symbole (je etwa 10 × 10 Punkte)
    def ic_antenna(self, d, x, y):
        d.line((x + 4, y + 3, x + 4, y + 10), fill=1)
        d.polygon([(x + 1, y + 10), (x + 7, y + 10), (x + 4, y + 6)], outline=1)
        a = int(mono() * 2) % 3                         # Wellen pulsieren
        for i in range(a + 1):
            r = 2 + i * 2
            d.arc((x + 4 - r, y + 3 - r, x + 4 + r, y + 3 + r), 210, 330, fill=1)

    def ic_env(self, d, x, y, inv=False):
        if inv:
            d.rectangle((x, y + 1, x + 10, y + 9), fill=1)
            d.line([(x, y + 1), (x + 5, y + 6), (x + 10, y + 1)], fill=0)
        else:
            d.rectangle((x, y + 1, x + 10, y + 9), outline=1)
            d.line([(x, y + 1), (x + 5, y + 6), (x + 10, y + 1)], fill=1)

    def ic_signal(self, d, x, y, lvl):
        for i in range(5):
            h = 2 + i * 2
            bx = x + i * 3
            if i < lvl:
                d.rectangle((bx, y + 10 - h, bx + 1, y + 10), fill=1)
            else:
                d.point((bx, y + 10), fill=1)

    def ic_batt(self, d, x, y, pct):
        d.rectangle((x, y + 2, x + 14, y + 9), outline=1)
        d.rectangle((x + 15, y + 4, x + 16, y + 7), fill=1)
        if pct is not None:
            n = int(12 * max(0, min(100, pct)) / 100 + 0.5)
            if n:
                d.rectangle((x + 2, y + 4, x + 1 + n, y + 7), fill=1)

    def ic_clock(self, d, x, y):
        d.ellipse((x, y, x + 10, y + 10), outline=1)
        a = time.time() % 60 / 60 * 6.2832               # Sekundenzeiger
        import math
        d.line((x + 5, y + 5, x + 5 + round(4 * math.sin(a)), y + 5 - round(4 * math.cos(a))), fill=1)

    def ic_wifi(self, d, x, y, animate=True):
        d.rectangle((x + 4, y + 9, x + 5, y + 10), fill=1)
        a = 1 + int(mono() * 2) % 3 if animate else 3
        for i in range(1, 4):
            if i <= a:
                r = i * 3
                d.arc((x + 5 - r, y + 10 - r, x + 5 + r, y + 10 + r), 225, 315, fill=1)

    def ic_globe(self, d, x, y):
        d.ellipse((x, y, x + 10, y + 10), outline=1)
        d.ellipse((x + 3, y, x + 7, y + 10), outline=1)
        d.line((x, y + 5, x + 10, y + 5), fill=1)

    def ic_sat(self, d, x, y, on=True):
        if not on:
            return
        d.rectangle((x + 3, y + 3, x + 7, y + 7), fill=1)
        d.rectangle((x, y + 4, x + 2, y + 6), outline=1)
        d.rectangle((x + 8, y + 4, x + 10, y + 6), outline=1)
        d.line((x + 5, y + 8, x + 5, y + 10), fill=1)

    def ic_phone(self, d, x, y):
        d.rounded_rectangle((x + 2, y, x + 8, y + 10), radius=1, outline=1)
        d.point((x + 5, y + 8), fill=1)

    def ic_sensor(self, d, x, y, k):
        if k == "temp":
            d.ellipse((x + 2, y + 6, x + 6, y + 10), fill=1)
            d.rectangle((x + 3, y, x + 5, y + 7), outline=1)
        elif k == "hum":
            d.polygon([(x + 4, y), (x, y + 6), (x + 4, y + 10), (x + 8, y + 6)], fill=1)
        elif k == "press":
            d.arc((x, y + 1, x + 10, y + 11), 180, 360, fill=1)
            d.line((x + 5, y + 6, x + 8, y + 2), fill=1)
        elif k == "lux":
            d.ellipse((x + 3, y + 3, x + 7, y + 7), fill=1)
            for a, b, c, e in ((5, 0, 5, 1), (5, 9, 5, 10), (0, 5, 1, 5), (9, 5, 10, 5)):
                d.line((x + a, y + b, x + c, y + e), fill=1)
        elif k in ("volt", "curr"):
            d.polygon([(x + 6, y), (x + 1, y + 6), (x + 5, y + 6), (x + 3, y + 10), (x + 9, y + 4), (x + 5, y + 4)],
                      fill=1)
        elif k == "pct":
            self.ic_batt(d, x - 2, y, None)
        else:
            d.ellipse((x + 2, y + 2, x + 8, y + 8), outline=1)
            d.point((x + 5, y + 5), fill=1)

    # ------------------------------------------------------------ Seiten
    def _p_test(self, d):
        d.rectangle((0, 0, W - 1, H - 1), outline=1)
        d.text((W // 2, 20), "RavCom", font=self.font(20, True), fill=1, anchor="mm")
        d.text((W // 2, 42), self.tr("Anzeige ok"), font=self.font(12), fill=1, anchor="mm")
        d.text((W // 2, 55), "I²C 0x%02X" % self.dev["addr"], font=self.font(9), fill=1, anchor="mm")

    def _mesh_art(self, d, x, y):
        """Kleines Netz rechts oben: ein Paket wandert von Knoten zu Knoten."""
        pts = [(x + 3, y + 15), (x + 12, y + 3), (x + 27, y + 7), (x + 22, y + 19), (x + 12, y + 13)]
        edges = [(0, 1), (1, 2), (2, 3), (3, 4), (4, 0), (1, 4), (4, 2)]
        for a, b in edges:
            d.line((pts[a], pts[b]), fill=1)
        path = [0, 1, 4, 2, 3, 4]
        t = mono() * 1.2 % len(path)
        i, f = int(t), t - int(t)
        a, b = pts[path[i]], pts[path[(i + 1) % len(path)]]
        px, py = a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f
        for k, (nx, ny) in enumerate(pts):
            d.ellipse((nx - 2, ny - 2, nx + 2, ny + 2), fill=0, outline=1)
        hot = pts[path[i]]
        d.ellipse((hot[0] - 2, hot[1] - 2, hot[0] + 2, hot[1] + 2), fill=1)
        d.ellipse((px - 1.5, py - 1.5, px + 1.5, py + 1.5), fill=1)

    def _p_over(self, d):
        self.head(d, self.name(), self.hm(), icon=self.ic_antenna)
        st = self.hub.box.mesh.status()
        n = "%d" % st["nodes"]
        big = self.font(22, True)
        d.text((0, 14), n, font=big, fill=1)
        d.text((d.textlength(n, font=big) + 4, 25), self.tr("Knoten"), font=self.font(10), fill=1)
        self._mesh_art(d, 96, 14)
        f = self.font(9)
        last = [v for v in self.hub.rx.values() if v]
        b = self.hub.battery()
        bw = 0
        if b:
            s = "%.0f%%" % b[0] if b[0] is not None else "%.2fV" % b[1]
            bw = d.textlength(s, font=f) + 21
            self.ic_batt(d, W - bw + 1, 39, b[0])
            d.text((W, 39), s, font=f, fill=1, anchor="ra")
        if last:
            rssi, snr, t = max(last, key=lambda v: v[2])
            self.ic_signal(d, 0, 38, self.level(rssi))
            s = "%.0f dBm · %s" % (rssi, self.ago(t))
        else:
            self.ic_signal(d, 0, 38, 0)
            s = self.tr("nichts empfangen")
        d.text((17, 39), self.fit(d, s, f, W - 19 - bw), font=f, fill=1)
        m = self.hub.msgs[-1] if self.hub.msgs else None
        self.ic_env(d, 0, 52)
        s = "%s: %s" % (m["who"], m["text"]) if m and self._may(m) else self.tr("keine Nachricht")
        self.marquee(d, 15, 51, s, f, W - 15)

    def _p_clock(self, d):
        if not CLOCK.trusted:
            d.text((W // 2, 24), "--:--", font=self.font(30, True), fill=1, anchor="mm")
            d.text((W // 2, 54), self.tr("Uhr nicht gestellt"), font=self.font(10), fill=1, anchor="mm")
            return
        t = self.local()
        big = self.font(36, True)
        hh, mm = time.strftime("%H", t), time.strftime("%M", t)
        cw = d.textlength(":", font=big)
        tw = d.textlength(hh, font=big) + cw + d.textlength(mm, font=big)
        x = (W - tw) / 2
        d.text((x, 22), hh, font=big, fill=1, anchor="lm")
        x += d.textlength(hh, font=big)
        if t.tm_sec % 2 == 0:                            # Doppelpunkt blinkt im Sekundentakt
            d.text((x, 22), ":", font=big, fill=1, anchor="lm")
        d.text((x + cw, 22), mm, font=big, fill=1, anchor="lm")
        # Sekunden: Punktreihe, die sich füllt
        n = int((W - 2) * (t.tm_sec + time.time() % 1) / 60)
        for px in range(0, W, 4):
            d.point((px, 45), fill=1)
        d.rectangle((0, 44, n, 46), fill=1)
        wd = self.tr(("Mo", "Di", "Mi", "Do", "Fr", "Sa", "So")[t.tm_wday])
        d.text((W // 2, 57), "%s  %s" % (wd, time.strftime("%d.%m.%Y", t)), font=self.font(10), fill=1, anchor="mm")

    def _may(self, m):
        return not m["dm"] or self.o.get("show_dm", True)

    def _p_msg(self, d):
        ms = [m for m in self.hub.msgs if self._may(m)]
        new = mono() < self.msg_until and int(mono() * 2) % 2 == 0
        env = (lambda dd, x, y: self.ic_env(dd, x, y, inv=new))
        if not ms:
            self.head(d, self.tr("Nachricht"), self.hm(), icon=env)
            d.text((W // 2, 38), self.tr("keine Nachricht"), font=self.font(10), fill=1, anchor="mm")
            return
        m = ms[-1]
        f = self.font(10)
        lines = self.wrap(d, m["text"], f)
        per = 4
        self.subs = (len(lines) + per - 1) // per
        self.sub = min(self.sub, self.subs - 1)
        who = m["who"] + (" (%s)" % self.tr("privat") if m["dm"] else "")
        rw = self.head(d, who, self.hm(m["t"]) if CLOCK.trusted else "", icon=env,
                       reserve=min(self.subs, 6) * 5 + 2 if self.subs > 1 else 0)
        self.dots(d, rw)
        for i, ln in enumerate(lines[self.sub * per:(self.sub + 1) * per]):
            d.text((0, 14 + i * 12), ln, font=f, fill=1)

    def _wave(self, d, x0, x1, yc, amp, speed):
        import math
        ph = mono() * speed
        prev = None
        for x in range(x0, x1):
            y = yc + amp * math.sin((x - x0) * 0.55 - ph) * math.sin(math.pi * (x - x0) / max(1, x1 - x0))
            p = (x, round(y))
            if prev:
                d.line((prev, p), fill=1)
            prev = p

    def _p_radio(self, d):
        self.head(d, self.tr("Funk"), self.hm(), icon=self.ic_antenna)
        f, fb = self.font(9), self.font(10, True)
        radio = self.hub.box.settings.get("radio") or {}
        for i, role in enumerate(("A", "B")):
            y = 15 + i * 25
            d.rectangle((0, y, 10, y + 10), fill=1)
            d.text((5, y + 5), role, font=self.font(9, True), fill=0, anchor="mm")
            link = self.hub.box.hub.links.get(role)
            if link is None or getattr(link, "port", None) is None:
                d.text((15, y), self.tr("nicht verbunden"), font=f, fill=1)
                continue
            c = radio.get(role) or {}
            mhz = "%.3f" % (c["freq_hz"] / 1e6) if c.get("freq_hz") else "–"
            d.text((15, y - 1), mhz, font=fb, fill=1)
            mx = 15 + d.textlength(mhz, font=fb) + 2
            d.text((mx, y + 1), "MHz", font=self.font(8), fill=1)
            v = self.hub.rx.get(role)
            self.ic_signal(d, W - 14, y, self.level(v[0]) if v else 0)
            # Empfänger hört: ruhige Welle, kurz nach einem Paket ausschlagend
            wx = int(mx + d.textlength("MHz", font=self.font(8)) + 5)
            fresh = v and mono() - v[2] < 3
            if W - 18 - wx > 8:
                self._wave(d, wx, W - 18, y + 5, 4 if fresh else 1.5, 9 if fresh else 4)
            n = self.hub.noise.get(role)
            nw = 0
            if n is not None:                            # Grundrauschen rechts
                ns = "%s %.0f" % (self.tr("R"), n)
                nw = d.textlength(ns, font=f) + 4
                d.text((W, y + 11), ns, font=f, fill=1, anchor="ra")
            s = "%.0f dBm" % v[0] if v else "–"
            if v and v[1] is not None:
                s += " · SNR %.0f" % v[1]
                if d.textlength(s, font=f) > W - 15 - nw:
                    s = "%.0f · SNR %.0f" % (v[0], v[1])
            d.text((15, y + 11), self.fit(d, s, f, W - 15 - nw), font=f, fill=1)

    def _p_sens(self, d):
        rows = []
        for s, v in self.hub.sensors():
            if s.dev["opts"].get("show", True) is False:
                continue
            for k, x in v.items():
                if s.kind == "clock" and not s.dev["opts"].get("mesh"):
                    continue                              # Temperatur des Uhrenbausteins interessiert kaum
                if k == "value":
                    t = ("%.*f %s" % (int(s.dev["opts"].get("digits", 1)), x, s.dev["opts"].get("unit") or "")).strip()
                else:
                    t = UNITS[k][0] % x
                rows.append((k, s.dev["name"] or s.dev["type"].upper(), t))
        per = 4
        self.subs = max(1, (len(rows) + per - 1) // per)
        self.sub = min(self.sub, self.subs - 1)
        rw = self.head(d, self.tr("Messwerte"), self.hm(), icon=lambda dd, x, y: self.ic_sensor(dd, x, y, "temp"),
                       reserve=min(self.subs, 6) * 5 + 2 if self.subs > 1 else 0)
        self.dots(d, rw)
        f, fb = self.font(10), self.font(10, True)
        if not rows:
            d.text((W // 2, 38), self.tr("keine Messwerte"), font=f, fill=1, anchor="mm")
            return
        for i, (k, n, t) in enumerate(rows[self.sub * per:(self.sub + 1) * per]):
            y = 14 + i * 12
            self.ic_sensor(d, 0, y + 1, k)
            tw = d.textlength(t, font=fb)
            d.text((13, y), self.fit(d, n, f, W - tw - 17), font=f, fill=1)
            d.text((W - tw, y), t, font=fb, fill=1)

    def _p_conn(self, d):
        self.head(d, self.tr("Verbindung"), self.hm(), icon=lambda dd, x, y: self.ic_wifi(dd, x, y - 1, False))
        box = self.hub.box
        f = self.font(10)
        gps = getattr(box.hub, "gps", None)
        fix = getattr(gps, "fix", None) or {}
        if gps is None or getattr(gps, "port", None) is None:
            g, sat = "GPS: " + self.tr("nicht verbunden"), False
        elif fix.get("valid"):
            g, sat = "GPS: ok" + (", %d Sat." % fix["sats"] if isinstance(fix.get("sats"), int) else ""), True
        else:
            g, sat = "GPS: " + self.tr("sucht"), int(mono() * 2) % 2 == 0      # blinkt, solange es sucht
        app = bool(box.clients)
        rows = [(lambda dd, x, y: self.ic_wifi(dd, x, y), "WLAN %s" % getattr(box.node, "ssid", "–")),
                (self.ic_globe, "10.42.0.1"),
                (lambda dd, x, y: self.ic_sat(dd, x, y, sat), g),
                (self.ic_phone, self.tr("App verbunden") if app else self.tr("App nicht verbunden"))]
        for i, (ic, s) in enumerate(rows):
            y = 14 + i * 12
            ic(d, 0, y + 1)
            d.text((14, y), self.fit(d, s, f, W - 14), font=f, fill=1)

    # ------------------------------------------------------------ Dateiübertragung
    @staticmethod
    def mmss(sec):
        sec = max(0, int(round(sec)))
        return "%d:%02d" % (sec // 60, sec % 60) if sec < 3600 else "%d:%02d h" % (sec // 3600, sec // 60 % 60)

    @staticmethod
    def size(n):
        if n < 1000:
            return "%d B" % n
        if n < 100000:
            return "%.1f KB" % (n / 1000)
        return "%.0f KB" % (n / 1000) if n < 1000000 else "%.1f MB" % (n / 1e6)

    def _arrow(self, d, x, up):
        if up:
            d.polygon([(x + 4, 1), (x, 6), (x + 8, 6)], fill=1)
            d.rectangle((x + 3, 6, x + 5, 10), fill=1)
        else:
            d.rectangle((x + 3, 1, x + 5, 5), fill=1)
            d.polygon([(x, 5), (x + 8, 5), (x + 4, 10)], fill=1)

    def _bar(self, d, t, y0, y1):
        """Balken mit einem Kästchen je Teil (bzw. je Pixelspalte), dazu ein wandernder Glanz im gefüllten Teil."""
        d.rectangle((0, y0, W - 1, y1), outline=1)
        n, have = max(1, t["count"]), set(t["have"])
        x0, w = 2, W - 4
        filled = []
        for px in range(w):
            a = px * n // w
            b = max(a + 1, (px + 1) * n // w)
            if sum(1 for i in range(a, b) if i in have) * 2 >= b - a:
                filled.append(px)
        for px in filled:
            d.line((x0 + px, y0 + 2, x0 + px, y1 - 2), fill=1)
        if n <= w // 3:                                   # wenige Teile: Trennstriche zwischen den Kästchen
            for i in range(1, n):
                x = x0 + i * w // n
                d.line((x, y0 + 2, x, y1 - 2), fill=0)
        if t["end"] is None and filled:
            k = int(mono() * 3) % (len(filled) + 8)
            for dx in range(3):
                j = k - dx
                if 0 <= j < len(filled):
                    d.line((x0 + filled[j], y0 + 3, x0 + filled[j], y1 - 3), fill=0)

    def _xhead(self, d, t, title):
        """Kopfzeile der Übertragungsseiten: Pfeil, Titel, Seitenpunkte, Laufzeit, Linie bis zum nächsten Wechsel."""
        f10, b10 = self.font(10), self.font(10, True)
        self._arrow(d, 0, t["dir"] == "out")
        right = self.mmss(t["elapsed"])
        rw = d.textlength(right, font=f10)
        d.text((12, -1), self.fit(d, title, b10, W - rw - 34), font=b10, fill=1)
        d.text((W - rw, -1), right, font=f10, fill=1)
        k = len(self.xpages)
        x0 = W - rw - 4 - k * 5
        for i in range(k if k > 1 else 0):
            x = x0 + i * 5
            if i == self.xsub:
                d.rectangle((x, 4, x + 2, 6), fill=1)
            else:
                d.point((x + 1, 5), fill=1)
        if self.frac is None:
            d.line((0, 12, W - 1, 12), fill=1)
            return
        n = int(W * max(0.0, min(1.0, self.frac)))
        for px in range(n, W, 2):
            d.point((px, 12), fill=1)
        if n:
            d.line((0, 12, n - 1, 12), fill=1)

    def _p_xfer(self, d):
        t = self.xfer
        out = t["dir"] == "out"
        f9 = self.font(9)
        if t["end"] is not None:
            self._xfer_done(d, t, out)
            return
        xp = self.xpages[min(self.xsub, len(self.xpages) - 1)]
        if xp == "graph":
            return self._xfer_graph(d, t, out)
        if xp == "power":
            return self._xfer_radio(d, t, out)
        peer = ", ".join(t["peers"]) if t["peers"] else ""
        kind = self.kind(t)
        self._xhead(d, t, self.tr("Senden" if out else "Empfange"))
        # Bühne: links die Art (Bild, Sprachnachricht …), rechts die Antenne, dazwischen fliegen Pakete
        self.ic_kind(d, 1, 15, kind)
        ax, ay = W - 11, 23
        d.line((ax, ay, ax, 35), fill=1)                               # Mast
        d.polygon([(ax - 5, 35), (ax + 5, 35), (ax, 27)], outline=1)
        d.ellipse((ax - 1, ay - 1, ax + 1, ay + 1), fill=1)
        ph = mono() * 2.5
        for i in range(3):                                            # Funkwellen: nach außen (Senden) oder innen
            f = (ph + i / 3) % 1
            r = 3 + (f if out else 1 - f) * 6
            d.arc((ax - r, ay - r, ax + r, ay + r), 300, 60, fill=1)
            d.arc((ax - r, ay - r, ax + r, ay + r), 120, 240, fill=1)
        lab = self.tr(KIND_DE[kind])
        for sz in (10, 9, 8):
            lf = self.font(sz, True)
            if d.textlength(lab, font=lf) <= ax - 37:
                break
        d.text((25, 13 + (10 - sz)), self.fit(d, lab, lf, ax - 37), font=lf, fill=1)
        x0, x1, y = 25, ax - 11, 30
        for px in range(x0, x1, 3):
            d.point((px, y), fill=1)
        span = x1 - x0
        stalled = t.get("stalled") or (out and t["state"] == "wartet auf Antwort")
        if not stalled:
            for k in range(4):                                        # Pakete, kleine Kästchen mit Bits
                f = (mono() * 0.9 + k / 4) % 1
                px = x0 + (f if out else 1 - f) * span
                d.rectangle((px - 3, y - 3, px + 3, y + 3), fill=1)
                d.point((px - 1, y - 1), fill=0)
                d.point((px + 1, y + 1), fill=0)
        else:                                                         # wartet: Punkte laufen langsam hin und her
            f = abs((mono() * 0.6) % 2 - 1)
            px = x0 + f * span
            d.ellipse((px - 2, y - 2, px + 2, y + 2), outline=1)
        self._bar(d, t, 38, 47)
        pct = "%d%%" % int(t["progress"] * 100 + 1e-6)
        b12 = self.font(12, True)
        d.text((0, 50), pct, font=b12, fill=1)
        room = W - d.textlength(pct, font=b12) - 6
        if t["round"]:
            s = "%s %d · %d %s" % (self.tr("Runde"), t["round"], t["missing"], self.tr("fehlen"))
        elif t.get("stalled"):
            s = self.tr("Verbindung abgerissen?")
        elif out and t["state"] == "wartet auf Antwort":
            s = self.tr("warte auf OK")
        elif out and t["state"] == "kündigt an":
            s = self.tr("Ankündigung")
        else:
            s = "%d/%d" % (t["done"], t["count"])
            if t["eta"] is not None and t["progress"] < 1:
                s += " · %s %s" % (self.tr("noch"), self.mmss(t["eta"]))
        more = " +%d" % self.xfer_more if self.xfer_more > 0 else ""
        d.text((W, 52), self.fit(d, s + more, f9, room), font=f9, fill=1, anchor="ra")

    def kind(self, t):
        m, n = (t.get("mime") or "").lower(), (t.get("name") or "").lower()
        if m.startswith("image/") or n.endswith((".jpg", ".jpeg", ".png", ".webp", ".gif")):
            return "image"
        if m.startswith("audio/") or n.endswith((".c2", ".m4a", ".aac", ".wav", ".ogg", ".opus")):
            return "voice"
        if m.startswith("video/") or n.endswith((".mp4", ".mov", ".webm")):
            return "video"
        if m.startswith("text/") or n.endswith(".txt"):
            return "text"
        return "file"

    def ic_kind(self, d, x, y, kind):
        """Großes Symbol (20 × 20) für die Art der Übertragung."""
        if kind == "image":                                           # Bild: Rahmen, Sonne, Berge
            d.rectangle((x, y + 2, x + 19, y + 17), outline=1)
            d.ellipse((x + 12, y + 4, x + 16, y + 8), fill=1)
            d.polygon([(x + 1, y + 16), (x + 7, y + 8), (x + 11, y + 13), (x + 14, y + 10), (x + 18, y + 16)], fill=1)
        elif kind == "voice":                                         # Mikrofon mit Pegel
            d.rounded_rectangle((x + 6, y, x + 13, y + 11), radius=3, fill=1)
            d.arc((x + 3, y + 4, x + 16, y + 15), 0, 180, fill=1)
            d.line((x + 9, y + 15, x + 9, y + 18), fill=1)
            d.line((x + 5, y + 19, x + 14, y + 19), fill=1)
            lv = int(mono() * 6) % 4                                  # Pegelstriche zappeln
            for i in range(lv):
                d.point((x + 17 + (i % 2), y + 9 - i * 2), fill=1)
        elif kind == "video":                                         # Filmstreifen mit Play
            d.rectangle((x, y + 3, x + 19, y + 16), outline=1)
            for i in range(4):
                d.point((x + 2 + i * 5, y + 5), fill=1)
                d.point((x + 2 + i * 5, y + 14), fill=1)
            d.polygon([(x + 7, y + 7), (x + 7, y + 13), (x + 13, y + 10)], fill=1)
        else:                                                         # Dokument mit Eselsohr und Zeilen
            d.polygon([(x + 3, y), (x + 12, y), (x + 17, y + 5), (x + 17, y + 19), (x + 3, y + 19)], outline=1)
            d.line((x + 12, y, x + 12, y + 5, x + 17, y + 5), fill=1)
            for i in range(4 if kind == "text" else 3):
                d.line((x + 6, y + 8 + i * 3, x + 14 - (i % 2) * 3, y + 8 + i * 3), fill=1)

    def _xfer_done(self, d, t, out):
        f9 = self.font(9)
        age = mono() - t["end"]
        if age < 0.9:                                     # Ring breitet sich einmal aus
            r = 4 + age * 30
            d.ellipse((13 - r, 19 - r, 13 + r, 19 + r), outline=1)
        if t["ok"]:                                       # Haken zeichnet sich
            f = max(0.0, min(1.0, age / 0.5))
            a = min(1.0, f / 0.35)
            d.line((3, 20, 3 + 7 * a, 20 + 8 * a), fill=1, width=3)
            if f > 0.35:
                b = (f - 0.35) / 0.65
                d.line((10, 28, 10 + 14 * b, 28 - 18 * b), fill=1, width=3)
            head = self.tr(KIND_DE[self.kind(t)])
        else:                                             # Kreuz
            d.line((5, 10, 22, 27), fill=1, width=3)
            d.line((22, 10, 5, 27), fill=1, width=3)
            head = self.tr(t["state"]) if t["state"] else self.tr("Nicht angekommen")
            head = head[:1].upper() + head[1:]
        for sz in (13, 11, 10, 9):
            hf = self.font(sz, True)
            if d.textlength(head, font=hf) <= W - 32:
                break
        d.text((32, 3), self.fit(d, head, hf, W - 32), font=hf, fill=1)
        peers = ", ".join(t["peers"])
        if t["ok"]:
            s = self.tr("gesendet an %s" if out else "empfangen von %s").replace("%s", peers) if peers else \
                self.tr("gesendet" if out else "empfangen")
            if peers and d.textlength(s, font=f9) > W - 32:
                s = "%s %s" % (self.tr("an" if out else "von"), peers)
        else:
            s = "%s %s" % (self.tr("bei" if out else "von"), peers) if peers else self.tr("an alle") if out else ""
        d.text((32, 21), self.fit(d, s, f9, W - 32), font=f9, fill=1)
        d.line((0, 36, W - 1, 36), fill=1)
        d.text((0, 40), self.fit(d, "%s · %s" % (t["name"] or "?", self.size(t["size"])), f9), font=f9, fill=1)
        d.text((0, 52), self.fit(d, "%s %s · %d %s" % (self.tr("Dauer"), self.mmss(t["elapsed"]), t["count"],
                                                        self.tr("Teile")), f9), font=f9, fill=1)

    def _rate(self, t):
        """Teile je Sekunde aus den letzten Zeitstempeln."""
        ts = t.get("times") or []
        if len(ts) >= 2 and ts[-1] > ts[0]:
            k = ts[-min(len(ts), 20):]
            return (len(k) - 1) / max(0.001, k[-1] - k[0])
        return None

    def _xfer_graph(self, d, t, out):
        """Verlauf: Teile über der Zeit, gestrichelt die Vorhersage bis zum Ende."""
        self._xhead(d, t, self.tr("Verlauf"))
        f9 = self.font(9)
        x0, y0, x1, y1 = 1, 15, W - 1, 49
        n = max(1, t["count"])
        ts = t.get("times") or []
        el = max(1.0, t["elapsed"])
        eta = t["eta"] if t["eta"] is not None else None
        total = el + (eta or 0) if eta is not None else max(el * 1.15, el + 5)
        sx = lambda tt: x0 + (x1 - x0) * min(1.0, tt / total)
        sy = lambda k: y1 - (y1 - y0) * min(1.0, k / n)
        # Achsen und Rasterpunkte
        d.line((x0, y0, x0, y1), fill=1)
        d.line((x0, y1, x1, y1), fill=1)
        for q in (0.25, 0.5, 0.75):
            for px in range(x0 + 2, x1, 4):
                d.point((px, round(sy(n * q))), fill=1)
        d.line((x0, round(sy(n)), x0 + 2, round(sy(n))), fill=1)
        # gemessener Verlauf (Stufen)
        pts = [(x0, y1)]
        for k, tt in enumerate(ts[-120:] if len(ts) > 120 else ts):
            kk = k + 1 + (len(ts) - 120 if len(ts) > 120 else 0)
            pts.append((round(sx(tt)), round(sy(kk if out else kk))))
        done = t["done"]
        pts.append((round(sx(el)), round(sy(done))))
        if len(pts) > 1:
            d.line(pts, fill=1, width=1)
        # Fläche unter der Kurve leicht gerastert
        for (ax, ay), (bx, by) in zip(pts, pts[1:]):
            for px in range(ax, bx + 1):
                yy = ay + (by - ay) * (px - ax) / max(1, bx - ax)
                for py in range(int(yy) + 2, y1, 3):
                    if (px + py) % 3 == 0:
                        d.point((px, py), fill=1)
        # Vorhersage gestrichelt bis 100 %
        if eta is not None and done < n:
            ax, ay, bx, by = sx(el), sy(done), sx(total), sy(n)
            steps = int(max(abs(bx - ax), abs(by - ay)))
            for i in range(0, steps, 4):
                f = i / max(1, steps)
                f2 = min(1.0, (i + 2) / max(1, steps))
                d.line((ax + (bx - ax) * f, ay + (by - ay) * f, ax + (bx - ax) * f2, ay + (by - ay) * f2), fill=1)
        # Jetzt-Punkt blinkt
        if int(mono() * 3) % 2 == 0:
            cx, cy = sx(el), sy(done)
            d.ellipse((cx - 2, cy - 2, cx + 2, cy + 2), fill=1)
        r = self._rate(t)
        parts = ["%s %d" % (self.tr("noch"), n - done) if done < n else self.tr("alle Teile da")]
        if r:
            parts.append("%.1f %s/s" % (r, self.tr("Teile")))
            parts.append("%.1f KB/s" % (r * t["size"] / n / 1000))
        d.text((0, 52), self.fit(d, " · ".join(parts), f9), font=f9, fill=1)

    def _xfer_radio(self, d, t, out):
        rd = t.get("radio") or {}
        f9 = self.font(9)
        chan = []
        if rd.get("mhz"):
            chan.append(("%.3f" % rd["mhz"]).replace(".", ","))
        if rd.get("sf"):
            chan.append("SF%d" % rd["sf"])
        if rd.get("bw_khz"):
            chan.append(("%g kHz" % rd["bw_khz"]).replace(".", ","))
        if out:
            self._xhead(d, t, self.tr("Leistung"))
            dbm = rd.get("dbm")
            big = self.font(20, True)
            s = "%d" % dbm if dbm is not None else "–"
            d.text((0, 14), s, font=big, fill=1)
            d.text((d.textlength(s, font=big) + 3, 22), "dBm", font=self.font(10), fill=1)
            if dbm is not None:
                mw = 10 ** (dbm / 10)
                d.text((W, 16), ("%.0f mW" % mw) if mw >= 10 else ("%.1f mW" % mw).replace(".", ","), font=f9, fill=1,
                       anchor="ra")
            # Pegel 0…30 dBm als Segmente; das aktuelle Segment pulsiert beim Senden
            segs, top = 15, (dbm or 0)
            on = int(max(0, min(30, top)) / 30 * segs + 0.5)
            for i in range(segs):
                x = 60 + i * 4
                h = 3 + i * 9 // segs
                if i < on - 1 or (i == on - 1 and int(mono() * 3) % 2 == 0):
                    d.rectangle((x, 37 - h, x + 2, 37), fill=1)
                else:
                    d.point((x + 1, 37), fill=1)
            d.line((0, 40, W - 1, 40), fill=1)
            d.text((0, 41), self.fit(d, " · ".join(chan) or "–", f9), font=f9, fill=1)
            air = t.get("air") or []
            s = "%s %.0f ms/%s" % (self.tr("Luftzeit"), sum(air[-20:]) / len(air[-20:]), self.tr("Teil")) if air else ""
            if t["peers"]:
                s = (s + " · " if s else "") + "OK: " + ", ".join(t["peers"])
            d.text((0, 52), self.fit(d, s or self.tr("warte auf OK"), f9), font=f9, fill=1)
            return
        self._xhead(d, t, self.tr("Signal"))
        sig = [v for v in t.get("sig") or [] if v[0] is not None]
        big = self.font(20, True)
        if sig:
            rssi, snr = sig[-1]
            s = "%.0f" % rssi
            d.text((0, 14), s, font=big, fill=1)
            d.text((d.textlength(s, font=big) + 3, 22), "dBm", font=self.font(10), fill=1)
            lvl = self.level(rssi)
            for i in range(5):                          # große Empfangsbalken
                x, h = W - 26 + i * 5, 4 + i * 4
                if i < lvl:
                    d.rectangle((x, 34 - h, x + 3, 34), fill=1)
                else:
                    d.rectangle((x, 34 - h, x + 3, 34), outline=1)
            if snr is not None:
                d.text((W - 30, 14), "SNR %.0f" % snr, font=f9, fill=1, anchor="ra")
            # Signal je empfangenem Teil (die letzten 60) als Säulen
            vals = [r for r, _ in sig[-60:]]
            lo, hi = min(vals) - 2, max(vals) + 2
            bw = max(1, min(4, (W - 2) // len(vals)))
            for i, v in enumerate(vals):
                x = 1 + i * bw
                h = 1 + int(10 * (v - lo) / max(1, hi - lo))
                d.rectangle((x, 49 - h, x + bw - 2 if bw > 1 else x, 49), fill=1)
            d.line((0, 50, W - 1, 50), fill=1)
        else:
            d.text((W // 2, 32), self.tr("kein Signal"), font=self.font(10), fill=1, anchor="mm")
        d.text((0, 52), self.fit(d, " · ".join(chan) or "–", f9), font=f9, fill=1)
