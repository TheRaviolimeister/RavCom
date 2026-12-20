import 'dart:io';

import 'plat.dart';

/// Windows/Linux: Die Programmdatei heißt seit 1.12 „RavCom(.exe)“ statt „lr2021_app(.exe)“.
/// Ältere Apps spielen das Update ein und starten danach noch die alte Datei – die übergibt hier an die neue und
/// beendet sich. Die neue entfernt die alte Datei und legt unter Windows einen Startmenü-Eintrag „RavCom“ an, damit
/// die Windows-Suche die App unter ihrem Namen findet.
Future<void> migrateExeName() async {
  if (!(Plat.isWindows || Plat.isLinux)) return;
  try {
    final exe = File(Platform.resolvedExecutable);
    final dir = exe.parent.path;
    final ext = Plat.isWindows ? '.exe' : '';
    final name = exe.uri.pathSegments.last;
    final newExe = File('$dir${Plat.sep}RavCom$ext');
    final oldExe = File('$dir${Plat.sep}lr2021_app$ext');
    if (name.toLowerCase() == 'lr2021_app$ext' && await newExe.exists()) {
      await Process.start(newExe.path, const [], workingDirectory: dir, mode: ProcessStartMode.detached);
      exit(0);
    }
    if (name.toLowerCase() != 'ravcom$ext') return; // selbst gebaut unter anderem Namen: nichts anfassen
    // alte Programmdatei weg (die alte App hat sich eben beendet, ggf. kurz warten)
    for (var i = 0; i < 5 && await oldExe.exists(); i++) {
      try {
        await oldExe.delete();
      } catch (_) {
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
    if (Plat.isWindows) await _startMenuEntry(newExe.path, dir);
  } catch (_) {
    // nur Komfort – die App läuft auch ohne
  }
}

/// Startmenü-Verknüpfung „RavCom“ (für die aktuelle Programmdatei) anlegen bzw. auf diese Datei richten.
/// wscript ist ein Fensterprogramm ohne Konsole – es blinkt kein schwarzes Fenster auf.
Future<void> _startMenuEntry(String exe, String dir) async {
  final appData = Platform.environment['APPDATA'];
  if (appData == null || appData.isEmpty) return;
  final lnk = '$appData\\Microsoft\\Windows\\Start Menu\\Programs\\RavCom.lnk';
  String q(String s) => s.replaceAll('"', '""');
  final vbs = File('${Directory.systemTemp.path}\\ravcom_lnk.vbs');
  await vbs.writeAsString('Set s = CreateObject("WScript.Shell")\r\n'
      'Set l = s.CreateShortcut("${q(lnk)}")\r\n'
      'If LCase(l.TargetPath) <> LCase("${q(exe)}") Then\r\n'
      '  l.TargetPath = "${q(exe)}"\r\n'
      '  l.WorkingDirectory = "${q(dir)}"\r\n'
      '  l.Description = "RavCom"\r\n'
      '  l.Save\r\n'
      'End If\r\n');
  await Process.run('wscript.exe', ['//B', '//Nologo', vbs.path]);
  try {
    await vbs.delete();
  } catch (_) {}
}
