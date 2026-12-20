import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

/// Im Browser true: Dateien lassen sich nur herunterladen, nicht mit einer anderen App öffnen.
const bool fsDownloadOnly = false;

/// Datei unter Dokumente/LR2021/[sub] speichern; mit [unique] bekommt ein schon vorhandener Name „_1“, „_2“ …
/// Gibt den Pfad zurück (null, wenn nicht möglich).
Future<String?> fsSave(String sub, String name, Uint8List data, {bool unique = true}) async {
  final dir = await getApplicationDocumentsDirectory();
  final sep = Platform.pathSeparator;
  final d = Directory('${dir.path}${sep}LR2021$sep$sub');
  await d.create(recursive: true);
  var f = File('${d.path}$sep$name');
  var k = 1;
  while (unique && await f.exists()) {
    final dot = name.lastIndexOf('.');
    final n2 = dot > 0 ? '${name.substring(0, dot)}_$k${name.substring(dot)}' : '${name}_$k';
    f = File('${d.path}$sep$n2');
    k++;
  }
  await f.writeAsBytes(data);
  return f.path;
}

bool fsExists(String? path) => path != null && File(path).existsSync();

Future<Uint8List> fsRead(String path) => File(path).readAsBytes();

Future<void> fsDelete(String path) async {
  try {
    await File(path).delete();
  } catch (_) {}
}

/// Datei mit der passenden App öffnen.
Future<void> fsOpen(String path, String name, String mime) async {
  await OpenFilex.open(path);
}

/// Daten ohne gespeicherte Datei öffnen (z. B. umgewandelte Sprachnachricht): über eine temporäre Datei.
Future<void> fsOpenBytes(Uint8List data, String name, String mime) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}${Platform.pathSeparator}$name');
  await f.writeAsBytes(data);
  await OpenFilex.open(f.path);
}

Widget fsImage(String path, {BoxFit? fit}) => Image.file(File(path), fit: fit);

/// Datei an einem beliebigen Pfad lesen (Dateiauswahl).
Future<Uint8List> fsReadPath(String path) => File(path).readAsBytes();

bool fsPathExists(String path) => File(path).existsSync();

/// Sprachaufnahme lesen und die temporäre Datei löschen.
Future<Uint8List> readRecording(String path) async {
  final f = File(path);
  final d = await f.readAsBytes();
  try {
    await f.delete();
  } catch (_) {}
  return d;
}
