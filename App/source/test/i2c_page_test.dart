import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lr2021_app/core/node_box.dart';
import 'package:lr2021_app/i18n.dart';
import 'package:lr2021_app/state/app.dart';
import 'package:lr2021_app/ui/i2c_section.dart';
import 'package:lr2021_app/ui/theme.dart';

const _types = <String, dynamic>{
  'ssd1306': {'kind': 'display', 'addrs': [60, 61]},
  'sht4x': {'kind': 'sensor', 'addrs': [68]},
  'ina219': {'kind': 'power', 'addrs': [64]},
  'ds3231': {'kind': 'clock', 'addrs': [104]},
  'pcf8574': {'kind': 'io', 'addrs': [32]},
  'custom': {'kind': 'sensor', 'addrs': <int>[]},
};

/// Node-Ersatz: findet ein Display, einen Sensor und ein unbekanntes Gerät.
class _FakeBox implements NodeBox {
  List<Map<String, dynamic>> devices = [];
  final List<String> ops = [];

  @override
  List<String> get caps => const ['i2c'];

  @override
  Future<Map<String, dynamic>> call(String op, [Map<String, dynamic> args = const {}, Duration timeout = const Duration(seconds: 15)]) async {
    ops.add(op);
    if (op == 'i2c_scan') {
      final used = {for (final d in devices) d['addr']};
      return {
        'found': [
          for (final (a, t) in const [(60, 'ssd1306'), (68, 'sht4x'), (85, null)])
            {'addr': a, 'type': t, 'sure': t == 'sht4x', 'candidates': const [], 'used': used.contains(a)}
        ]
      };
    }
    if (op == 'i2c_set') {
      devices = [
        for (final d in args['devices'] as List)
          {...(d as Map).cast<String, dynamic>(), 'ok': true, 'error': null, 'values': d['type'] == 'sht4x' ? {'temp': 21.5, 'hum': 48} : {}}
      ];
    }
    return {'available': true, 'types': _types, 'devices': devices};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  testWidgets('I²C: Plus, suchen, einrichten, entfernen', (t) async {
    L.lang = 'de';
    t.view.physicalSize = const Size(400, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final box = _FakeBox();
    app.box = box;
    await t.pumpWidget(MaterialApp(
        theme: buildTheme(Brightness.dark), home: const Scaffold(body: SingleChildScrollView(child: I2cSection()))));
    await t.pumpAndSettle();
    expect(find.textContaining('Noch kein Gerät'), findsOneWidget);

    // Display hinzufügen
    await t.tap(find.byIcon(Icons.add));
    await t.pumpAndSettle();
    await t.tap(find.text('Suchen'));
    await t.pumpAndSettle();
    expect(find.text('3 neue(s) Gerät(e) gefunden:'), findsOneWidget);
    expect(find.text('Unbekanntes Gerät'), findsOneWidget);
    await t.tap(find.textContaining('SSD1306'));
    await t.pumpAndSettle();
    await t.tap(find.text('Uhr und Datum')); // Seite abwählen
    await t.pumpAndSettle();
    await t.tap(find.text('Speichern'));
    await t.pumpAndSettle(const Duration(seconds: 2));
    expect(box.devices.single['type'], 'ssd1306');
    expect((box.devices.single['opts'] as Map)['pages'], ['over', 'msg', 'radio', 'sens', 'conn']);

    // Sensor dazu: das Display ist jetzt „schon eingerichtet“
    await t.tap(find.byIcon(Icons.add));
    await t.pumpAndSettle();
    await t.tap(find.text('Suchen'));
    await t.pumpAndSettle();
    expect(find.textContaining('schon eingerichtet'), findsOneWidget);
    await t.tap(find.textContaining('SHT40').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Messwerte ins Mesh senden'));
    await t.pumpAndSettle();
    await t.tap(find.text('Speichern'));
    await t.pumpAndSettle(const Duration(seconds: 2));
    expect(box.devices.length, 2);
    expect((box.devices.last['opts'] as Map)['mesh'], true);
    expect(find.textContaining('21.5 °C · 48 %'), findsOneWidget);

    // Display wieder entfernen
    await t.tap(find.text('Display').first);
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.delete_outline));
    await t.pumpAndSettle(const Duration(seconds: 2));
    expect(box.devices.single['type'], 'sht4x');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox()); // Zeitgeber beenden
    app.box = null;
    L.lang = 'en';
  });

  for (final (type, addr) in const [('ssd1306', 60), ('sht4x', 68), ('ina219', 64), ('ds3231', 104), ('pcf8574', 32), ('custom', 85)]) {
    testWidgets('I²C-Gerät einrichten: $type (Handybreite)', (t) async {
      L.lang = 'de';
      t.view.physicalSize = const Size(360, 4600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: I2cEditPage(
              dev: {'addr': addr, 'type': type, 'name': '', 'opts': <String, dynamic>{}}, types: _types, isNew: true, test: (_) async {})));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.text('Speichern'), findsOneWidget);
      expect(find.text(i2cAddr(addr), findRichText: true), findsNothing); // steht nur in der Überschrift
      L.lang = 'en';
    });
  }
}
