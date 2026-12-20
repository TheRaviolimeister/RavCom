/// Gesendete und empfangene Dateien: auf Geräten im Ordner Dokumente/LR2021, im Browser (Web-App) im Speicher
/// der Seite mit Herunterladen statt Öffnen.
library;

export 'filestore_io.dart' if (dart.library.js_interop) 'filestore_web.dart';
