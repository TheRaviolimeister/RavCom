import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:lr2021_app/mesh/aprs.dart';

void main() {
  test('APRS: unkomprimierte Position mit LoRa-Kopf', () {
    final raw = Uint8List.fromList([0x3C, 0xFF, 0x01, ...utf8.encode('DO1ABC-7>APLRT1,WIDE1-1:!5230.98N/01322.66E>Test 123')]);
    final p = parseAprs(raw)!;
    expect(p.src, 'DO1ABC-7');
    expect(p.path, ['WIDE1-1']);
    expect(p.lat, closeTo(52.5163, 0.0001));
    expect(p.lon, closeTo(13.3777, 0.0001));
    expect(p.symCode, '>');
    expect(p.comment, 'Test 123');
  });

  test('APRS: komprimierte Position', () {
    // Beispiel aus der APRS-Spezifikation 1.01 (Kapitel 9): 49°30' N, 72°45' W
    final p = parseTnc2('DO1ABC>APRS:!/5L!!<*e7>7P[')!;
    expect(p.lat, closeTo(49.5, 0.001));
    expect(p.lon, closeTo(-72.75, 0.001));
  });

  test('APRS: Nachricht, Bestätigung, Digipeater, Passcode', () {
    final m = parseTnc2('DL0XYZ>APZRAV,WIDE1-1::DO1ABC-7 :Hallo Welt{42')!;
    expect(m.msgTo, 'DO1ABC-7');
    expect(m.msgText, 'Hallo Welt');
    expect(m.msgId, '42');
    final a = parseTnc2('DL0XYZ>APZRAV::DO1ABC   :ack42')!;
    expect(a.ackId, '42');
    final d = aprsDigipeat(m, 'DO1ABC-10')!;
    expect(utf8.decode(d.sublist(3)), 'DL0XYZ>APZRAV,DO1ABC-10*::DO1ABC-7 :Hallo Welt{42');
    expect(aprsDigipeat(parseAprs(d)!, 'DO1ABC-10'), isNull);
    expect(aprsPasscode('N0CALL'), 13023);
    expect(aprsMessageInfo('dl0xyz', 'Hi', '7'), ':DL0XYZ   :Hi{7');
  });

  test('APRS: eigene Bake lesbar', () {
    final info = aprsPositionInfo(52.51630, -13.37770, symCode: '-', comment: 'RavCom');
    final p = parseTnc2('DO1ABC>$aprsTocall:$info')!;
    expect(p.lat, closeTo(52.51630, 0.0002));
    expect(p.lon, closeTo(-13.37770, 0.0002));
    expect(p.comment, 'RavCom');
  });
}
