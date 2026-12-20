import 'dart:async';

import 'package:flutter/material.dart';

import '../i18n.dart';
import '../state/app.dart';
import 'theme.dart';
import 'widgets.dart';

/// Bekannte Gerätetypen der Node (i2cdev.py): Name und Beschreibung (deutsch, wird bei der Anzeige übersetzt).
const i2cTypes = <String, (String, String)>{
  'ssd1306': ('Display 0,96″ (SSD1306, SSD1315)', 'OLED, 128×64 Punkte'),
  'sh1106': ('Display 1,3″ (SH1106)', 'OLED, 128×64 Punkte'),
  'bme280': ('BME280', 'Temperatur, Feuchte, Luftdruck'),
  'bmp280': ('BMP280', 'Temperatur, Luftdruck'),
  'bme680': ('BME680 / BME688', 'Temperatur, Feuchte, Luftdruck'),
  'sht3x': ('SHT30 / SHT31 / SHT35', 'Temperatur, Feuchte'),
  'sht4x': ('SHT40 / SHT41 / SHT45', 'Temperatur, Feuchte'),
  'aht20': ('AHT20 / AHT21', 'Temperatur, Feuchte'),
  'tmp117': ('TMP117', 'Temperatur'),
  'bh1750': ('BH1750', 'Helligkeit'),
  'ina219': ('INA219', 'Spannung, Strom'),
  'ina226': ('INA226', 'Spannung, Strom'),
  'max17048': ('MAX17048', 'Akku: Spannung, Ladung'),
  'ds3231': ('DS3231', 'Uhr mit Batterie'),
  'pcf8574': ('PCF8574', '8 Anschlüsse für Taster und LEDs'),
  'custom': ('Eigener Sensor', 'Register und Umrechnung selbst eintragen'),
};

const _kindIcons = <String, IconData>{
  'display': Icons.monitor_outlined,
  'sensor': Icons.thermostat,
  'light': Icons.light_mode_outlined,
  'power': Icons.battery_charging_full,
  'clock': Icons.schedule,
  'io': Icons.touch_app_outlined,
};

const _pages = <String, String>{
  'over': 'Übersicht (Name, Knoten, Empfang)',
  'clock': 'Uhr und Datum',
  'msg': 'Letzte Nachricht',
  'radio': 'Funk (Frequenz, Empfang, Rauschen)',
  'sens': 'Messwerte',
  'conn': 'Verbindung (WLAN, GPS, App)',
};

const _xpages = <String, String>{
  'prog': 'Fortschritt (Art, Animation, Balken, Restzeit)',
  'graph': 'Verlauf (Kurve, Tempo, fehlende Teile)',
  'power': 'Funk (Sendeleistung bzw. Empfangssignal)',
};

const _durs = [2, 3, 5, 8, 10, 15, 20, 30, 60, 120];

const _pinUses = <String, String>{
  '': 'nicht benutzt',
  'btn_next': 'Taster: nächste Seite',
  'btn_prev': 'Taster: vorherige Seite',
  'btn_display': 'Taster: Display an/aus',
  'led_msg': 'LED: neue Nachricht',
};

String i2cAddr(int a) => '0x${a.toRadixString(16).toUpperCase().padLeft(2, '0')}';

/// „0x3C“, „3c“ oder „60d“ lesen; null = ungültig. Ohne Zusatz gilt die Zahl als hexadezimal (so steht sie auf den Modulen).
int? parseI2cAddr(String s) {
  var t = s.trim().toLowerCase();
  if (t.startsWith('0x')) t = t.substring(2);
  final v = int.tryParse(t, radix: 16);
  return v == null || v < 0x08 || v > 0x77 ? null : v;
}

/// Messwerte eines Geräts als Text.
String i2cValues(Map values, Map opts) {
  String n(Object? v, int d) => (v as num).toStringAsFixed(d);
  final out = <String>[];
  for (final e in values.entries) {
    out.add(switch (e.key) {
      'temp' => '${n(e.value, 1)} °C',
      'hum' => '${n(e.value, 0)} %',
      'press' => '${n(e.value, 0)} hPa',
      'lux' => '${n(e.value, 0)} lx',
      'volt' => '${n(e.value, 2)} V',
      'curr' => '${n(e.value, 0)} mA',
      'pct' => '${n(e.value, 0)} %',
      _ => '${n(e.value, (opts['digits'] as num? ?? 1).toInt())} ${opts['unit'] ?? ''}'.trim(),
    });
  }
  return out.join(' · ');
}

String _label(String type) => tr((i2cTypes[type] ?? (type, '')).$1);

class I2cSection extends StatefulWidget {
  const I2cSection({super.key});
  @override
  State<I2cSection> createState() => _I2cSectionState();
}

class _I2cSectionState extends State<I2cSection> {
  Map<String, dynamic>? _st;
  String? _error;
  Timer? _timer;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  bool get _ready => app.box?.caps.contains('i2c') ?? false;

  Future<void> _load() async {
    if (!_ready || _loading) return;
    _loading = true;
    try {
      final r = await app.box!.call('i2c');
      if (mounted) {
        setState(() {
          _st = r;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      _loading = false;
    }
  }

  List<Map<String, dynamic>> get _devices =>
      [for (final d in ((_st?['devices'] as List?) ?? const [])) (d as Map).cast<String, dynamic>()];

  Map<String, dynamic> _kinds() => ((_st?['types'] as Map?) ?? const {}).cast<String, dynamic>();

  /// Liste auf der Node speichern. Gibt true zurück, wenn es geklappt hat.
  Future<bool> _save(List<Map<String, dynamic>> devices) async {
    final list = [
      for (final d in devices)
        {
          'addr': d['addr'],
          'type': d['type'],
          'name': d['name'],
          'opts': d['opts'] ?? const {},
        }
    ];
    try {
      final r = await app.box!.call('i2c_set', {'devices': list});
      if (mounted) setState(() => _st = r);
      return true;
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
      return false;
    }
  }

  Future<void> _add() async {
    final dev = await showDialog<Map<String, dynamic>>(
        context: context, builder: (_) => _AddDialog(types: _kinds(), used: {for (final d in _devices) d['addr'] as int}));
    if (dev != null && mounted) await _edit(dev, isNew: true);
  }

  Future<void> _edit(Map<String, dynamic> dev, {bool isNew = false}) async {
    final r = await Navigator.of(context).push<_EditResult>(MaterialPageRoute(
        builder: (_) => I2cEditPage(dev: dev, types: _kinds(), isNew: isNew, test: (d) async {
              final others = _devices.where((x) => x['addr'] != d['addr']);
              if (await _save([...others, d])) await app.box?.call('i2c_test', {'addr': d['addr']});
            })));
    if (r == null || !mounted) return;
    final list = [
      for (final d in _devices)
        if (d['addr'] != dev['addr']) d
    ];
    if (r.dev != null) list.add(r.dev!);
    if (await _save(list) && mounted) {
      toast(context, r.dev == null ? tr('Gerät entfernt') : tr('Gespeichert'));
      // die Node fragt das Gerät jetzt zum ersten Mal ab
      Timer(const Duration(milliseconds: 1500), () => mounted ? _load() : null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    if (!_ready || (_st == null && _error == null)) {
      return Section(
        title: tr('Geräte am I²C-Anschluss'),
        child: Text(
            app.box == null
                ? tr('Erst mit der Node verbinden (Funk → Node verbinden).')
                : _ready
                    ? tr('Lade …')
                    : tr('Die Node braucht dafür die Node-Software ab 1.6 (Einstellungen → App-Update).'),
            style: TextStyle(color: rc.muted)),
      );
    }
    final devices = _devices;
    final available = _st?['available'] != false;
    return Section(
      title: tr('Geräte am I²C-Anschluss'),
      trailing: IconButton(tooltip: tr('Gerät hinzufügen'), onPressed: available ? _add : null, icon: const Icon(Icons.add_circle_outline)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (!available)
          Text(tr('Diese Node hat keinen I²C-Anschluss. Es gibt ihn nur auf der Trägerplatine.'), style: TextStyle(color: rc.warn))
        else if (devices.isEmpty)
          Text(tr('Noch kein Gerät eingerichtet. Gerät anstecken, auf das Plus tippen und suchen lassen.'), style: TextStyle(color: rc.muted)),
        if (_error != null) Text(_error!, style: TextStyle(color: rc.crit)),
        for (final d in devices) _tile(context, d),
        const SizedBox(height: 8),
        if (available) FilledButton.icon(onPressed: _add, icon: const Icon(Icons.add), label: Text(tr('Gerät hinzufügen'))),
        const SizedBox(height: 12),
        Text(
            tr('Welche Buchse du nimmst, ist egal: Alle sind miteinander verbunden. Die Node unterscheidet die Geräte nur an ihrer Adresse, deshalb darf jede Adresse nur einmal vorkommen.'),
            style: TextStyle(color: rc.muted, fontSize: 12)),
      ]),
    );
  }

  Widget _tile(BuildContext context, Map<String, dynamic> d) {
    final rc = context.rc;
    final kind = (_kinds()[d['type']] as Map?)?['kind'] as String? ?? 'sensor';
    final ok = d['ok'] == true;
    final values = (d['values'] as Map?) ?? const {};
    final opts = (d['opts'] as Map?) ?? const {};
    final state = d['error'] != null
        ? tr('antwortet nicht – Kabel prüfen')
        : !ok
            ? tr('wird gestartet …')
            : values.isNotEmpty
                ? i2cValues(values, opts)
                : tr('in Betrieb');
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(_kindIcons[kind] ?? Icons.memory, color: ok ? rc.ok : (d['error'] != null ? rc.crit : rc.muted)),
      title: Text('${d['name']}'.isEmpty ? _label('${d['type']}') : '${d['name']}'),
      subtitle: Text('${_label('${d['type']}')} · ${i2cAddr(d['addr'] as int)}\n$state',
          style: TextStyle(fontSize: 12, color: d['error'] != null ? rc.crit : rc.muted)),
      isThreeLine: true,
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _edit(d),
    );
  }
}

/// Plus: anstecken, suchen, Gerät wählen.
class _AddDialog extends StatefulWidget {
  final Map<String, dynamic> types;
  final Set<int> used;
  const _AddDialog({required this.types, required this.used});
  @override
  State<_AddDialog> createState() => _AddDialogState();
}

class _AddDialogState extends State<_AddDialog> {
  List<Map<String, dynamic>>? _found;
  bool _busy = false, _manual = false;
  String? _error;
  final _addr = TextEditingController();

  @override
  void dispose() {
    _addr.dispose();
    super.dispose();
  }

  Future<void> _scan() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await app.box!.call('i2c_scan', const {}, const Duration(seconds: 40));
      final l = [for (final f in (r['found'] as List? ?? const [])) (f as Map).cast<String, dynamic>()];
      l.sort((a, b) => (a['used'] == true ? 1 : 0) - (b['used'] == true ? 1 : 0));
      if (mounted) setState(() => _found = l);
    } catch (e) {
      if (mounted) setState(() => _error = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _pick(int addr, String? type) {
    final t = type ?? 'custom';
    Navigator.pop(context, {
      'addr': addr,
      'type': t,
      'name': (widget.types[t] as Map?)?['kind'] == 'display' ? tr('Display') : '',
      'opts': <String, dynamic>{},
    });
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    final found = _found;
    final fresh = found?.where((f) => f['used'] != true).length ?? 0;
    return AlertDialog(
      title: Text(tr('Gerät hinzufügen')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('1. Gerät in eine freie I²C-Buchse stecken, am besten bei ausgeschalteter Node.\n2. Auf „Suchen“ tippen.\n3. Das neue Gerät antippen.')),
            const SizedBox(height: 12),
            if (found != null && _error == null) ...[
              Text(
                  fresh > 0
                      ? tr('{0} neue(s) Gerät(e) gefunden:', [fresh])
                      : tr('Kein neues Gerät gefunden. Prüfe den Stecker und ob 3V3, GND, SDA und SCL richtig verbunden sind.'),
                  style: TextStyle(color: fresh > 0 ? rc.ok : rc.warn)),
              for (final f in found)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  enabled: f['used'] != true,
                  leading: Icon(f['type'] == null ? Icons.help_outline : _kindIcons[(widget.types[f['type']] as Map?)?['kind']] ?? Icons.memory),
                  title: Text(f['type'] == null ? tr('Unbekanntes Gerät') : _label(f['type'] as String)),
                  subtitle: Text('${i2cAddr(f['addr'] as int)} · ${f['used'] == true ? tr('schon eingerichtet') : f['type'] == null ? tr('Typ selbst auswählen') : f['sure'] == true ? tr('sicher erkannt') : tr('vermutet – bitte prüfen')}'),
                  onTap: f['used'] == true ? null : () => _pick(f['addr'] as int, f['type'] as String?),
                ),
            ],
            if (_error != null) Text(_error!, style: TextStyle(color: rc.crit)),
            if (_manual)
              Row(children: [
                Expanded(
                    child: TextField(
                        controller: _addr, autofocus: true, decoration: InputDecoration(labelText: tr('Adresse (z. B. 0x3C)')))),
                const SizedBox(width: 8),
                TextButton(
                    onPressed: () {
                      final a = parseI2cAddr(_addr.text);
                      if (a == null || widget.used.contains(a)) {
                        toast(context, a == null ? tr('Ungültige Adresse (0x08 bis 0x77)') : tr('Diese Adresse ist schon eingerichtet.'), error: true);
                        return;
                      }
                      final t = [
                        for (final e in widget.types.entries)
                          if (((e.value as Map)['addrs'] as List).contains(a)) e.key
                      ];
                      _pick(a, t.isEmpty ? null : t.first);
                    },
                    child: Text(tr('Weiter'))),
              ])
            else
              TextButton(onPressed: () => setState(() => _manual = true), child: Text(tr('Adresse von Hand eingeben'))),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Abbrechen'))),
        FilledButton.icon(
          onPressed: _busy ? null : _scan,
          icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.search),
          label: Text(found == null ? tr('Suchen') : tr('Nochmal suchen')),
        ),
      ],
    );
  }
}

class _EditResult {
  final Map<String, dynamic>? dev; // null = entfernen
  _EditResult(this.dev);
}

/// Ein Gerät einrichten: Name, Typ, Zweck.
class I2cEditPage extends StatefulWidget {
  final Map<String, dynamic> dev, types;
  final bool isNew;
  final Future<void> Function(Map<String, dynamic> dev) test;
  const I2cEditPage({super.key, required this.dev, required this.types, required this.isNew, required this.test});
  @override
  State<I2cEditPage> createState() => _I2cEditPageState();
}

class _I2cEditPageState extends State<I2cEditPage> {
  late String _type = widget.dev['type'] as String;
  late final Map<String, dynamic> _o = Map<String, dynamic>.from((widget.dev['opts'] as Map?) ?? const {});
  late final _name = TextEditingController(text: '${widget.dev['name'] ?? ''}');
  final Map<String, TextEditingController> _num = {};
  bool _testing = false;

  int get _addr => widget.dev['addr'] as int;
  String get _kind => (widget.types[_type] as Map?)?['kind'] as String? ?? 'sensor';

  @override
  void dispose() {
    _name.dispose();
    for (final c in _num.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, dynamic> _result() => {'addr': _addr, 'type': _type, 'name': _name.text.trim(), 'opts': _o};

  /// Zahlenfeld für eine Einstellung; hex = Registeradresse.
  Widget _number(String key, String label, num def, {bool hex = false, String? suffix}) {
    final c = _num.putIfAbsent(key, () {
      final v = (_o[key] as num?) ?? def;
      return TextEditingController(text: hex ? i2cAddr(v.toInt()) : (v == v.roundToDouble() ? '${v.round()}' : '$v'));
    });
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: TextField(
        controller: c,
        keyboardType: hex ? TextInputType.text : const TextInputType.numberWithOptions(decimal: true, signed: true),
        decoration: InputDecoration(labelText: label, suffixText: suffix),
        onChanged: (s) {
          final t = s.trim().replaceAll(',', '.');
          final num? v = hex ? int.tryParse(t.toLowerCase().replaceFirst('0x', ''), radix: 16) : num.tryParse(t);
          if (v != null) _o[key] = v;
        },
      ),
    );
  }

  Widget _switch(String key, String title, bool def, {String? sub}) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(title),
        subtitle: sub == null ? null : Text(sub, style: const TextStyle(fontSize: 12)),
        value: _o[key] as bool? ?? def,
        onChanged: (v) => setState(() => _o[key] = v),
      );

  Widget _choice<T>(String title, T value, Map<T, String> items, void Function(T) set) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(children: [
          Expanded(flex: 3, child: Text(title)),
          const SizedBox(width: 8),
          Flexible(
            flex: 2,
            child: DropdownButton<T>(
              isExpanded: true,
              value: items.containsKey(value) ? value : items.keys.first,
              items: [
                for (final e in items.entries)
                  DropdownMenuItem<T>(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => v == null && null is! T ? null : setState(() => set(v as T)),
            ),
          ),
        ]),
      );

  /// Ablauf-Liste: Seiten an/aus, Reihenfolge per Ziehen, eigene Dauer je Seite.
  Widget _flow(String enKey, String orderKey, String durKey, Map<String, String> labels) {
    final order = <String>[
      for (final k in ((_o[orderKey] as List?) ?? (_o[enKey] as List?) ?? const []).cast<String>())
        if (labels.containsKey(k)) k,
    ];
    for (final k in labels.keys) {
      if (!order.contains(k)) order.add(k);
    }
    final on = ((_o[enKey] as List?) ?? labels.keys.toList()).cast<String>().toSet();
    final dur = Map<String, dynamic>.from((_o[durKey] as Map?) ?? const {});
    void save(Set<String> en) {
      _o[orderKey] = List<String>.from(order);
      _o[enKey] = [for (final k in order) if (en.contains(k)) k];
    }

    void toggle(String k, bool v) => setState(() {
          final n = {...on};
          v ? n.add(k) : n.remove(k);
          if (n.isEmpty) {
            toast(context, tr('Mindestens eine Seite muss an sein.'), error: true);
            return;
          }
          save(n);
        });

    return ReorderableListView(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorder: (a, b) => setState(() {
        if (b > a) b--;
        order.insert(b, order.removeAt(a));
        save(on);
      }),
      children: [
        for (var i = 0; i < order.length; i++)
          Row(
            key: ValueKey(order[i]),
            children: [
            Checkbox(
              value: on.contains(order[i]),
              onChanged: (v) => toggle(order[i], v == true),
            ),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => toggle(order[i], !on.contains(order[i])),
                child: Text(tr(labels[order[i]]!), style: const TextStyle(fontSize: 13)),
              ),
            ),
              DropdownButton<int>(
                value: _durs.contains((dur[order[i]] as num?)?.toInt()) ? (dur[order[i]] as num).toInt() : 0,
                items: [
                  DropdownMenuItem(value: 0, child: Text(tr('Standard'))),
                  for (final d in _durs) DropdownMenuItem(value: d, child: Text(tr('{0} s', [d]))),
                ],
                onChanged: (v) => setState(() {
                  if (v == null || v == 0) {
                    dur.remove(order[i]);
                  } else {
                    dur[order[i]] = v;
                  }
                  _o[durKey] = dur;
                }),
              ),
              ReorderableDragStartListener(
                index: i,
                child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle)),
              ),
            ],
          ),
      ],
    );
  }

  /// Auswahl, bei der 0 „Standard“ bedeutet (Schlüssel wird dann entfernt).
  Widget _optChoice(String key, String title, int def, Map<int, String> items) =>
      _choice<int>(title, (_o[key] as num?)?.toInt() ?? def, items, (v) {
        if (v == def) {
          _o.remove(key);
        } else {
          _o[key] = v;
        }
      });

  List<Widget> _display(BuildContext context) {
    final night = _o['night_from'] != null && _o['night_to'] != null;
    final hours = {for (var h = 0; h < 24; h++) h: '${h.toString().padLeft(2, '0')}:00'};
    return [
      Section(
        title: tr('Seiten und Ablauf'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Haken = Seite wird gezeigt. Reihenfolge mit dem Griff rechts ziehen, Dauer je Seite daneben.'),
              style: TextStyle(fontSize: 12, color: context.rc.muted)),
          _flow('pages', 'page_order', 'page_dur', _pages),
          _choice<int>(tr('Standard-Dauer je Seite'), (_o['page_s'] as num? ?? 6).toInt(),
              {for (final s in const [3, 5, 6, 8, 10, 15, 20, 30, 60]) s: tr('{0} s', [s])}, (v) => _o['page_s'] = v),
          _switch('msg_now', tr('Neue Nachricht sofort zeigen'), true),
          if (_o['msg_now'] as bool? ?? true)
            _optChoice('msg_s', tr('Neue Nachricht zeigen für'), 25,
                {for (final s in const [10, 25, 60, 120, 300]) s: tr('{0} s', [s])}),
          _switch('show_dm', tr('Auch private Nachrichten zeigen'), true),
        ]),
      ),
      const SizedBox(height: 12),
      Section(
        title: tr('Während einer Übertragung'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _switch('xfer', tr('Dateiübertragung anzeigen'), true,
              sub: tr('Während ein Bild, eine Sprachnachricht oder eine Datei über LR-Funk gesendet oder empfangen wird, hält der Seitenwechsel an und das Display zeigt nur die Übertragung: Art, Animation, Fortschritt, Teile und Restzeit, einen Verlauf als Kurve sowie Sendeleistung bzw. Empfangssignal; danach kurz das Ergebnis.')),
          if (_o['xfer'] as bool? ?? true) ...[
            Text(tr('Diese Seiten wechseln sich während der Übertragung ab (eigene Auswahl, unabhängig von den normalen Seiten).'),
                style: TextStyle(fontSize: 12, color: context.rc.muted)),
            _flow('xpages', 'xpage_order', 'xpage_dur', _xpages),
            _optChoice('xfer_s', tr('Standard-Dauer je Seite'), 0,
                {0: tr('wie oben (mind. 4 s)'), for (final s in const [3, 5, 8, 10, 15, 20, 30]) s: tr('{0} s', [s])}),
            _optChoice('xfer_done_s', tr('Ergebnis danach zeigen'), 12,
                {0: tr('nicht'), for (final s in const [5, 12, 30, 60]) s: tr('{0} s', [s])}),
          ],
        ]),
      ),
      const SizedBox(height: 12),
      Section(
        title: tr('Erweitert'),
        child: Column(children: [
          _switch('slide', tr('Seiten gleiten beim Wechsel'), true),
          _switch('line', tr('Zeitlinie unter der Kopfzeile'), true,
              sub: tr('Die gepunktete Linie füllt sich bis zum nächsten Seitenwechsel.')),
          _optChoice('marquee', tr('Lauftext für lange Zeilen'), 14,
              {0: tr('aus (abschneiden)'), 8: tr('langsam'), 14: tr('normal'), 24: tr('schnell')}),
        ]),
      ),
      const SizedBox(height: 12),
      Section(
        title: tr('Helligkeit und Ausschalten'),
        child: Column(children: [
          _choice<int>(tr('Helligkeit'), (_o['bright'] as num? ?? 1).toInt(), {0: tr('dunkel'), 1: tr('mittel'), 2: tr('hell')}, (v) => _o['bright'] = v),
          _switch('auto_dim', tr('Bei Dunkelheit abdunkeln'), false, sub: tr('Braucht einen Helligkeitssensor (BH1750)')),
          _choice<int>(tr('Ausschalten ohne neue Nachricht'), (_o['sleep_min'] as num? ?? 0).toInt(),
              {0: tr('nie'), for (final m in const [1, 5, 15, 60]) m: tr('nach {0} min', [m])}, (v) => _o['sleep_min'] = v),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Nachts ausschalten')),
            value: night,
            onChanged: (v) => setState(() {
              _o['night_from'] = v ? 22 : null;
              _o['night_to'] = v ? 7 : null;
            }),
          ),
          if (night) ...[
            _choice<int>(tr('von'), (_o['night_from'] as num).toInt(), hours, (v) => _o['night_from'] = v),
            _choice<int>(tr('bis'), (_o['night_to'] as num).toInt(), hours, (v) => _o['night_to'] = v),
          ],
          _switch('rotate', tr('Bild um 180° drehen'), false),
          Text(tr('OLED-Displays brennen mit der Zeit ein. Ausschalten verlängert die Lebensdauer.'),
              style: TextStyle(fontSize: 12, color: context.rc.muted)),
        ]),
      ),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: _testing
            ? null
            : () async {
                setState(() => _testing = true);
                try {
                  await widget.test(_result());
                } catch (_) {}
                if (mounted) setState(() => _testing = false);
              },
        icon: const Icon(Icons.visibility_outlined),
        label: Text(tr('Speichern und Testbild zeigen')),
      ),
    ];
  }

  List<Widget> _usage() => [
        if (_kind != 'clock') _switch('show', tr('Auf dem Display anzeigen'), true),
        if (_kind != 'power' && _type != 'custom') ...[
          _switch('mesh', tr('Messwerte ins Mesh senden'), false,
              sub: tr('Alle im Hauptkanal können sie sehen. Haben mehrere Geräte denselben Messwert, zählt das erste.')),
          if (_o['mesh'] == true)
            _choice<int>(tr('Senden alle'), (_o['mesh_min'] as num? ?? 30).toInt(),
                {for (final m in const [15, 30, 60, 180]) m: tr('{0} min', [m])}, (v) => _o['mesh_min'] = v),
        ],
        if (_kind == 'power')
          _switch('battery', tr('Das ist der Akku der Node'), false, sub: tr('Ladung und Spannung stehen dann in der Telemetrie im Mesh.')),
      ];

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    final fit = [
      for (final e in widget.types.entries)
        if (((e.value as Map)['addrs'] as List).contains(_addr)) e.key
    ];
    final order = [...fit, for (final k in widget.types.keys) if (!fit.contains(k)) k];
    final values = (widget.dev['values'] as Map?) ?? const {};
    final pins = [for (var i = 0; i < 8; i++) ((_o['pins'] as List?)?.elementAtOrNull(i) as String?) ?? ''];
    return Scaffold(
      appBar: AppBar(title: Text(widget.isNew ? tr('Neues Gerät einrichten') : tr('Gerät bearbeiten')), actions: [
        if (!widget.isNew)
          IconButton(
              tooltip: tr('Gerät entfernen'), onPressed: () => Navigator.pop(context, _EditResult(null)), icon: Icon(Icons.delete_outline, color: rc.crit)),
      ]),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(padding: const EdgeInsets.all(16), children: [
              Section(
                title: tr('Gerät an Adresse {0}', [i2cAddr(_addr)]),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  DropdownButtonFormField<String>(
                    initialValue: widget.types.containsKey(_type) ? _type : null,
                    isExpanded: true,
                    decoration: InputDecoration(labelText: tr('Was ist angeschlossen?')),
                    items: [
                      for (final k in order)
                        DropdownMenuItem(
                            value: k,
                            child: Text('${_label(k)}${fit.contains(k) || k == 'custom' ? '' : tr(' – andere Adresse üblich')}', overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) => setState(() => _type = v ?? _type),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 4, bottom: 8),
                    child: Text(tr((i2cTypes[_type] ?? ('', '')).$2), style: TextStyle(fontSize: 12, color: rc.muted)),
                  ),
                  TextField(controller: _name, maxLength: 30, decoration: InputDecoration(labelText: tr('Name (z. B. Außen, Akku)'))),
                  if (values.isNotEmpty) KV(tr('Messwert jetzt'), i2cValues(values, _o)),
                ]),
              ),
              const SizedBox(height: 12),
              if (_kind == 'display')
                ..._display(context)
              else if (_kind == 'io')
                Section(
                  title: tr('Belegung der 8 Anschlüsse'),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    for (var i = 0; i < 8; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: DropdownButtonFormField<String>(
                          initialValue: _pinUses.containsKey(pins[i]) ? pins[i] : '',
                          isExpanded: true,
                          decoration: InputDecoration(labelText: 'P$i'),
                          items: [
                            for (final e in _pinUses.entries)
                              DropdownMenuItem(value: e.key, child: Text(tr(e.value), overflow: TextOverflow.ellipsis)),
                          ],
                          onChanged: (v) => setState(() {
                            pins[i] = v ?? '';
                            _o['pins'] = pins;
                          }),
                        ),
                      ),
                    Text(tr('Taster: zwischen Anschluss und GND. LED: mit Vorwiderstand (330 Ω) von 3,3 V zum Anschluss.'),
                        style: TextStyle(fontSize: 12, color: rc.muted)),
                  ]),
                )
              else ...[
                Section(title: tr('Verwendung'), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ..._usage(),
                  if (_kind == 'clock')
                    Text(tr('Die Node holt sich nach dem Einschalten die Uhrzeit aus diesem Baustein. Gestellt wird er automatisch nach Internet, GPS oder App.'),
                        style: TextStyle(fontSize: 12, color: rc.muted)),
                ])),
                if (_kind == 'sensor' || _type == 'ina219' || _type == 'ina226') ...[
                  const SizedBox(height: 12),
                  Section(
                    title: _type == 'custom' ? tr('Messwert auslesen') : tr('Abgleich'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (_type == 'custom') ...[
                        _number('reg', tr('Register (hexadezimal, siehe Datenblatt)'), 0, hex: true),
                        _choice<int>(tr('Anzahl Bytes'), (_o['len'] as num? ?? 2).toInt(), {for (var i = 1; i <= 4; i++) i: '$i'}, (v) => _o['len'] = v),
                        _switch('signed', tr('Zahl kann negativ sein'), false),
                        _switch('le', tr('Niedrigstes Byte zuerst (Little Endian)'), false),
                        _number('factor', tr('Faktor'), 1),
                        _number('offset', tr('Danach dazuzählen'), 0),
                        TextFormField(
                            initialValue: '${_o['unit'] ?? ''}', maxLength: 8, decoration: InputDecoration(labelText: tr('Einheit (z. B. °C)')), onChanged: (v) => _o['unit'] = v.trim()),
                        _choice<int>(tr('Nachkommastellen'), (_o['digits'] as num? ?? 1).toInt(), {for (var i = 0; i <= 3; i++) i: '$i'}, (v) => _o['digits'] = v),
                      ] else if (_kind == 'power')
                        _number('shunt', tr('Messwiderstand auf dem Modul'), 0.1, suffix: 'Ω')
                      else
                        _number('t_off', tr('Temperatur korrigieren um'), 0, suffix: '°C'),
                    ]),
                  ),
                ],
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                  onPressed: () => Navigator.pop(context, _EditResult(_result())), icon: const Icon(Icons.check), label: Text(tr('Speichern'))),
            ]),
          ),
        ),
      ),
    );
  }
}
