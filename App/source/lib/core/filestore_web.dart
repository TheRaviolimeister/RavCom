import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// Im Browser true: Dateien lassen sich nur herunterladen, nicht mit einer anderen App öffnen.
const bool fsDownloadOnly = true;

/// Dateien der Web-App liegen im Speicher der Seite (bis zum Neuladen). Schlüssel „mem:<nr>/<name>“.
final Map<String, Uint8List> _mem = {};
int _next = 0;

Future<String?> fsSave(String sub, String name, Uint8List data, {bool unique = true}) async {
  final key = 'mem:${_next++}/$sub/$name';
  _mem[key] = data;
  return key;
}

bool fsExists(String? path) => path != null && _mem.containsKey(path);

Future<Uint8List> fsRead(String path) async {
  final d = _mem[path];
  if (d == null) throw StateError('Datei nicht mehr im Browser-Speicher (Seite neu geladen?)');
  return d;
}

Future<void> fsDelete(String path) async => _mem.remove(path);

/// Im Browser: Datei herunterladen.
Future<void> fsOpen(String path, String name, String mime) async => fsOpenBytes(await fsRead(path), name, mime);

Future<void> fsOpenBytes(Uint8List data, String name, String mime) async {
  final blob = web.Blob([data.toJS].toJS, web.BlobPropertyBag(type: mime.isEmpty ? 'application/octet-stream' : mime));
  final url = web.URL.createObjectURL(blob);
  final a = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = name
    ..style.display = 'none';
  web.document.body?.append(a);
  a.click();
  a.remove();
  Future<void>.delayed(const Duration(minutes: 1), () => web.URL.revokeObjectURL(url));
}

Widget fsImage(String path, {BoxFit? fit}) {
  final d = _mem[path];
  if (d == null) return const SizedBox.shrink();
  return Image.memory(d, fit: fit);
}

/// Im Browser gibt es keine Pfade – Dateiauswahl liefert die Daten direkt.
Future<Uint8List> fsReadPath(String path) async => throw UnsupportedError('kein Dateisystem im Browser');

bool fsPathExists(String path) => false;

/// Sprachaufnahme im Browser: das Plugin liefert eine Blob-Adresse.
Future<Uint8List> readRecording(String path) async {
  final r = await web.window.fetch(path.toJS).toDart;
  final ab = await r.arrayBuffer().toDart;
  web.URL.revokeObjectURL(path);
  return ab.toDart.asUint8List();
}
