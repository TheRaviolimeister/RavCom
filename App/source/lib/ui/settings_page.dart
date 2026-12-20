import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/bytes.dart';
import '../core/modem.dart' show LoraCfg, fmtBw;
import '../core/updater.dart';
import '../geo/compass.dart';
import '../geo/coords.dart';
import '../geo/tiles.dart';
import '../mesh/lr_file.dart';
import '../mesh/meshtastic.dart';
import '../state/app.dart';
import '../state/app_state.dart';
import '../state/models.dart';
import 'i2c_section.dart';
import 'radio_page.dart';
import 'theme.dart';
import 'widgets.dart';
import '../i18n.dart';
import '../core/plat.dart';
import '../core/voice.dart';

class SettingsPage extends StatefulWidget {
  SettingsPage({super.key});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final st = app.settings;
  late final _long = TextEditingController(text: st.longName);
  late final _short = TextEditingController(text: st.shortName);
  late final _call = TextEditingController(text: st.callsign);
  late final _lat = TextEditingController(text: st.lat?.toStringAsFixed(6) ?? '');
  late final _lon = TextEditingController(text: st.lon?.toStringAsFixed(6) ?? '');
  late final _alt = TextEditingController(text: st.alt?.toString() ?? '');
  late final _pi = TextEditingController(text: st.piHost);
  late final _link = TextEditingController();
  late final _quick = TextEditingController(text: st.quickMsgs.join('\n'));

  @override
  void dispose() {
    app.settingsRequest.removeListener(_onSettingsRequest);
    for (final c in [_long, _short, _call, _lat, _lon, _alt, _pi, _quick, _link]) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() => app.changed(save: true);

  // Direktlinks (Anleitung, Hinweise): app.openSettings('schlüssel') öffnet hier die Kategorie
  String? _pendingKey;
  @override
  void initState() {
    super.initState();
    _pendingKey = app.settingsRequest.value;
    app.settingsRequest.value = null;
    app.settingsRequest.addListener(_onSettingsRequest);
  }

  void _onSettingsRequest() {
    final k = app.settingsRequest.value;
    if (k == null) return;
    app.settingsRequest.value = null;
    if (mounted) setState(() => _pendingKey = k);
  }

  double? _num(String s) => double.tryParse(s.trim().replaceAll(',', '.'));

  Widget _drop<T>(String label, T value, Map<T, String> items, void Function(T v) set) => DropdownButtonFormField<T>(
        value: items.containsKey(value) ? value : items.keys.first,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [for (final e in items.entries) DropdownMenuItem<T>(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
        onChanged: (v) {
          if (v == null) return;
          setState(() => set(v));
          _save();
        },
      );

  String _tempoAutoLabel() {
    final sl = app.lrSlot;
    if (sl == null) return tr('Automatisch');
    final now = app.fileTempoNow(sl);
    final name = switch (now) { FileTempo.fast => tr('schnell'), FileTempo.faster => tr('sehr schnell'), _ => tr('Reichweite') };
    return tr('Automatisch (jetzt: {0})', [name]);
  }

  /// Alle Abschnitte (Reihenfolge = _Cat.sections).
  List<Widget> _sections(BuildContext context) {
    final rc = context.rc;
    return <Widget>[
      Section(
        title: tr('Eigener Knoten'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(
            controller: _long,
            maxLength: 39,
            decoration: InputDecoration(labelText: tr('Name')),
            onChanged: (v) {
              st.longName = v.trim().isEmpty ? 'RavCom V1' : v.trim();
              _save();
            },
          ),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _short,
                maxLength: 4,
                decoration: InputDecoration(labelText: tr('Kürzel')),
                onChanged: (v) {
                  st.shortName = v.trim();
                  _save();
                },
              ),
            ),
            SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _call,
                maxLength: 12,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(labelText: tr('Rufzeichen')),
                onChanged: (v) {
                  st.callsign = v.trim().toUpperCase();
                  _save();
                },
              ),
            ),
          ]),
          KV('Knoten-ID', st.myNum == 0 ? tr('wird beim ersten Verbinden von ESP32 A gebildet') : nodeIdStr(st.myNum)),
          SizedBox(height: 4),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () {
                st.myNum = 0x4C520000 | Random.secure().nextInt(0x10000);
                _save();
                setState(() {});
              },
              child: Text(tr('Neue Zufalls-ID')),
            ),
          ),
          Text(tr('Die Änderung des Namens geht mit der nächsten Visitenkarte raus (Chat → Menü → Visitenkarte senden).'),
              style: TextStyle(color: rc.muted, fontSize: 12)),
        ]),
      ),
      Section(
        title: tr('Meshtastic'),
        accent: rc.hf,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < st.channels.length; i++) _ChannelRow(key: ObjectKey(st.channels[i]), index: i, onChanged: () => setState(_save)),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: st.channels.length >= 8
                  ? null
                  : () {
                      final key = List<int>.generate(16, (_) => Random.secure().nextInt(256));
                      st.channels.add(MtChannel(tr('Privat{0}', [st.channels.length]), base64Encode(key)));
                      setState(_save);
                    },
              icon: Icon(Icons.add),
              label: Text(tr('Kanal hinzufügen')),
            ),
          ),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _link,
                decoration: InputDecoration(labelText: tr('Meshtastic-Kanal-Link einfügen'), hintText: 'https://meshtastic.org/e/#…'),
              ),
            ),
            SizedBox(width: 8),
            FilledButton(
              onPressed: () {
                final l = parseChannelLink(_link.text);
                if (l == null) {
                  toast(context, tr('Kein gültiger Kanal-Link'), error: true);
                  return;
                }
                setState(() {
                  st.channels = l.channels.take(8).toList();
                  final pi = mtPresets.indexWhere((p) => p.name == l.presetName);
                  if (pi >= 0) st.mtPreset = pi;
                  _link.clear();
                  _save();
                });
                toast(context, tr('{0} Kanal/Kanäle übernommen', [l.channels.length]));
              },
              child: Text(tr('Übernehmen')),
            ),
          ]),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () {
                final link = buildChannelLink(st.channels, preset: mtPresets[st.mtPreset].name);
                Clipboard.setData(ClipboardData(text: link));
                toast(context, tr('Link kopiert – in der Meshtastic-App öffnen oder als QR teilen'));
              },
              icon: Icon(Icons.link, size: 18),
              label: Text(tr('Eigene Kanäle als Link kopieren')),
            ),
          ),
          SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: DropdownButtonFormField<int>(
                value: st.hopLimit,
                decoration: InputDecoration(labelText: tr('Max. Hops')),
                items: [for (var i = 1; i <= 7; i++) DropdownMenuItem(value: i, child: Text('$i'))],
                onChanged: (v) {
                  st.hopLimit = v ?? 3;
                  _save();
                },
              ),
            ),
            SizedBox(width: 12),
            Expanded(
              child: DropdownButtonFormField<int>(
                value: [0, 1, 3, 6, 12].contains(st.nodeInfoHours) ? st.nodeInfoHours : 3,
                decoration: InputDecoration(labelText: tr('Visitenkarte senden')),
                items: [
                  DropdownMenuItem(value: 0, child: Text(tr('nur beim Start'))),
                  DropdownMenuItem(value: 1, child: Text(tr('jede Stunde'))),
                  DropdownMenuItem(value: 3, child: Text(tr('alle 3 h'))),
                  DropdownMenuItem(value: 6, child: Text(tr('alle 6 h'))),
                  DropdownMenuItem(value: 12, child: Text(tr('alle 12 h'))),
                ],
                onChanged: (v) {
                  st.nodeInfoHours = v ?? 3;
                  _save();
                },
              ),
            ),
          ]),
          SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: _drop<String>(tr('Rolle'), st.mtRole, {
                'client': tr('Client (leitet weiter)'),
                'client_mute': tr('Client stumm (leitet nicht weiter)'),
                'router': tr('Router (leitet bevorzugt weiter)'),
              }, (v) => st.mtRole = v),
            ),
            SizedBox(width: 12),
            Expanded(
              child: _drop<String>(tr('Weiterleiten'), st.rebroadcast, {
                'all': tr('alle Pakete'),
                'local': tr('nur eigene Kanäle'),
                'known': tr('nur bekannte Knoten'),
                'none': tr('keine'),
              }, (v) => st.rebroadcast = v),
            ),
          ]),
          Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text(tr('{0} weitergeleitet, {1} unnötig (schon von anderen gesendet)', [app.relayed, app.relayCancelled]),
                style: TextStyle(color: rc.muted, fontSize: 12)),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Brücke 868 ↔ 433 MHz')),
            subtitle: Text(st.mtBridge && app.bridgeBlocker != null
                ? app.bridgeBlocker!
                : tr('Die Node reicht Meshtastic-Pakete zwischen beiden Bändern weiter und verbindet so zwei getrennte Netze.')),
            value: st.mtBridge,
            onChanged: (v) => setState(() {
              st.mtBridge = v;
              _save();
            }),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Meshtastic-Apps zulassen (TCP 4403)')),
            subtitle: Text(tr('Die offizielle Meshtastic-App oder das Meshtastic-CLI können sich über WLAN/USB mit der Node verbinden ({0}, Port 4403). Diese App arbeitet parallel weiter.', [st.piHost])),
            value: st.mtApi,
            onChanged: (v) => setState(() {
              st.mtApi = v;
              _save();
            }),
          ),
          SizedBox(height: 12),
          _drop<int>(tr('Eigene Telemetrie senden'), st.telemetryMin, {
            0: 'aus',
            15: tr('alle 15 min'),
            30: tr('alle 30 min'),
            60: tr('jede Stunde'),
          }, (v) => st.telemetryMin = v),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Vor dem Senden Kanal prüfen (LBT)')),
            subtitle: Text(tr('Wartet vor dem Senden, bis der Kanal frei ist (Listen Before Talk).')),
            value: st.lbt,
            onChanged: (v) => setState(() {
              st.lbt = v;
              _save();
            }),
          ),
        ]),
      ),
      _PowerSection(),
      Section(
        title: tr('Position'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _drop<String>('GPS-Quelle', st.gpsSource, {
            'auto': tr('Automatisch (Node-GPS, sonst Gerät)'),
            'node': tr('Nur GPS der Node (über den Pi)'),
            'geraet': tr('Nur dieses Gerät (Handy/PC)'),
            'aus': tr('Aus – Position von Hand'),
          }, (v) {
            app.setGpsSource(v).then((err) {
              if (err != null && context.mounted) toast(context, err, error: true);
            });
          }),
          Padding(
            padding: EdgeInsets.only(top: 6, bottom: 6),
            child: Text(tr('Status: {0}{1}', [app.gpsStatus, app.gpsFrom.isNotEmpty ? tr(' · letzte Position von: {0}', [app.gpsFrom]) : '']),
                style: TextStyle(color: rc.muted, fontSize: 12)),
          ),
          if (st.gpsSource == 'aus')
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () async {
                  final err = await app.locateOnce();
                  if (!context.mounted) return;
                  if (err != null) {
                    toast(context, err, error: true);
                  } else {
                    _lat.text = st.lat!.toStringAsFixed(6);
                    _lon.text = st.lon!.toStringAsFixed(6);
                    _alt.text = st.alt?.toString() ?? '';
                    toast(context, tr('Position übernommen'));
                  }
                },
                icon: Icon(Icons.gps_fixed, size: 18),
                label: Text(tr('Jetzt einmal orten')),
              ),
            ),
          if (st.gpsSource == 'aus')
          Wrap(spacing: 12, runSpacing: 12, children: [
            SizedBox(
              width: 160,
              child: TextField(
                controller: _lat,
                keyboardType: TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: InputDecoration(labelText: tr('Breite'), suffixText: '°N'),
                onChanged: (v) {
                  st.lat = _num(v);
                  _save();
                },
              ),
            ),
            SizedBox(
              width: 160,
              child: TextField(
                controller: _lon,
                keyboardType: TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: InputDecoration(labelText: tr('Länge'), suffixText: '°O'),
                onChanged: (v) {
                  st.lon = _num(v);
                  _save();
                },
              ),
            ),
            SizedBox(
              width: 120,
              child: TextField(
                controller: _alt,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: tr('Höhe'), suffixText: 'm'),
                onChanged: (v) {
                  st.alt = int.tryParse(v.trim());
                  _save();
                },
              ),
            ),
          ]),
          if (st.lat != null && st.lon != null) ...[
            SizedBox(height: 8),
            KV('MGRS', toMgrs(st.lat!, st.lon!), color: rc.hf),
            KV(tr('Locator'), toMaidenhead(st.lat!, st.lon!)),
          ],
          Text(tr('Tipp: Auf der Karte lange drücken → „Hier bin ich“.'), style: TextStyle(color: rc.muted, fontSize: 12)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Position im Mesh teilen')),
            subtitle: Text(tr('Über Meshtastic an alle')),
            value: st.sharePosition,
            onChanged: (v) => setState(() {
              st.sharePosition = v;
              _save();
            }),
          ),
          if (st.sharePosition)
            Row(children: [
              Expanded(
                child: _drop<int>(tr('Intervall'), st.posIntervalMin, {
                  5: tr('alle 5 min'),
                  15: tr('alle 15 min'),
                  30: tr('alle 30 min'),
                  60: tr('jede Stunde'),
                  180: tr('alle 3 h'),
                }, (v) => st.posIntervalMin = v),
              ),
              SizedBox(width: 12),
              Expanded(
                child: _drop<int>(tr('Genauigkeit'), st.posPrecision, {
                  32: 'genau',
                  19: tr('ca. 45 m'),
                  17: tr('ca. 180 m'),
                  15: tr('ca. 730 m'),
                  13: tr('ca. 3 km'),
                  11: tr('ca. 12 km'),
                }, (v) => st.posPrecision = v),
              ),
            ]),
        ]),
      ),
      Section(
        title: tr('LR-Funk 70 cm'),
        accent: rc.lf,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Empfang automatisch bestätigen')),
            value: st.lrAutoAck,
            onChanged: (v) => setState(() {
              st.lrAutoAck = v;
              _save();
            }),
          ),
          _drop<int>(tr('Datei-Tempo (Bilder, Dateien)'), st.lrFileTempo, {
            FileTempo.auto: _tempoAutoLabel(),
            FileTempo.reach: tr('Reichweite (normale LR-Werte)'),
            FileTempo.fast: tr('Schnell (SF7 · 250 kHz, etwa 6× schneller)'),
            FileTempo.faster: tr('Sehr schnell (SF6 · 500 kHz, etwa 20× schneller)'),
            FileTempo.custom: tr('Eigene Werte (Spreizfaktor und Bandbreite wählen)'),
          }, (v) => st.lrFileTempo = v),
          if (st.lrFileTempo == FileTempo.custom) ...[
            const SizedBox(height: 8),
            Row(children: [
              Expanded(
                child: _drop<int>(tr('Spreizfaktor für Dateien'), st.lrTempoSf, {for (var i = 5; i <= 12; i++) i: 'SF$i'},
                    (v) => st.lrTempoSf = v),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _drop<int>(tr('Bandbreite für Dateien'), st.lrTempoBw, {for (final b in FileTempo.customBws) b: fmtBw(b)},
                    (v) => st.lrTempoBw = v),
              ),
            ]),
            Builder(builder: (context) {
              final n = st.lrCfg;
              final c = LoraCfg(freqHz: n.freqHz, bwHz: st.lrTempoBw, sf: st.lrTempoSf, cr: 5, sync: n.sync, powerDbm: 0, preamble: 12);
              final tf = c.airtimeMs(LrFileProto.chunkSize24 + 30), tn = n.airtimeMs(LrFileProto.chunkSize + 30);
              final sl = app.lrSlot;
              final used = sl == null || app.fileTempoCfg(sl) != null;
              return Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                    used
                        ? tr('Ein Dateiteil braucht {0} ms statt {1} ms – etwa {2}× schneller.', [tf.round(), tn.round(), (tn / tf).toStringAsFixed(1)])
                        : tr('Diese Werte sind nicht deutlich schneller als der normale Kanal (oder dort nicht erlaubt) – Dateien gehen dann mit den normalen Werten.'),
                    style: TextStyle(fontSize: 12, color: used ? context.rc.muted : context.rc.warn)),
              );
            }),
          ],
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: Text(
                tr('Schneller heißt: kürzere Reichweite. Die Datei wird auf dem normalen Kanal angekündigt, dann senden und empfangen beide kurz mit den schnellen Werten. Antwortet dort niemand (zu weit weg oder ältere Version), geht sie automatisch mit den normalen Werten raus. „Automatisch“ wählt nach dem Signal der zuletzt gehörten Stationen. Die Bildqualität ändert sich nicht.') +
                    ' ' +
                    tr('Die Empfänger stellen sich für die Übertragung von selbst auf die angekündigten Werte um und danach wieder zurück – ihr eigener Kanal bleibt, wie er ist.'),
                style: Theme.of(context).textTheme.bodySmall),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Dateiteile doppelt senden')),
            subtitle: Text(tr('Jedes Teil geht zweimal raus (zeitversetzt) – sicherer bei schwachem Signal, dauert doppelt so lange.')),
            value: st.lrFileTwice,
            onChanged: (v) => setState(() {
              st.lrFileTwice = v;
              _save();
            }),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Dateien über 2,4 GHz (schnell)')),
            subtitle: Text(tr('Bilder und Dateien gehen auf 2425 MHz (SF5, 812 kHz) – etwa zehnmal schneller, aber mit kürzerer Reichweite. Braucht 2,4-GHz-Antennen, und die Empfänger müssen es auch eingeschaltet haben. Antwortet dort niemand, wird die Datei auf 70 cm gesendet.')),
            value: st.lrFile24,
            onChanged: (v) => setState(() {
              st.lrFile24 = v;
              _save();
            }),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Dateien ankündigen und laut senden')),
            subtitle: Text(tr('Vor einem Bild oder einer Datei kommt dreimal eine Ankündigung, gesendet wird mit der höchsten erlaubten Leistung. Andere Nodes halten ihre eigenen Sendungen so lange zurück.')),
            value: st.lrFileLoud,
            onChanged: (v) => setState(() {
              st.lrFileLoud = v;
              _save();
            }),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Bei Dateien warten, bis der Kanal frei ist')),
            subtitle: Text(tr('Vor jedem Dateiteil wird der Pegel gemessen: sendet gerade jemand anderes laut auf der Frequenz (auch kein LoRa), wird gewartet, bis er fertig ist.')),
            value: st.lrFileClear,
            onChanged: (v) => setState(() {
              st.lrFileClear = v;
              _save();
            }),
          ),
          DropdownButtonFormField<int>(
            value: [0, 10, 30, 60].contains(st.lrBeaconMin) ? st.lrBeaconMin : 0,
            decoration: InputDecoration(labelText: tr('Bake mit Rufzeichen')),
            items: [
              DropdownMenuItem(value: 0, child: Text('aus')),
              DropdownMenuItem(value: 10, child: Text(tr('alle 10 min'))),
              DropdownMenuItem(value: 30, child: Text(tr('alle 30 min'))),
              DropdownMenuItem(value: 60, child: Text(tr('jede Stunde'))),
            ],
            onChanged: (v) {
              st.lrBeaconMin = v ?? 0;
              _save();
            },
          ),
          const SizedBox(height: 8),
          Text(tr('Klartext, jede Aussendung trägt dein Rufzeichen. Frequenz und Modulation unter Funk → LF 433.'),
              style: TextStyle(color: rc.muted, fontSize: 12)),
        ]),
      ),
      Section(
        title: tr('Chat'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Ton bei neuer Nachricht')),
            value: st.sound,
            onChanged: (v) => setState(() {
              st.sound = v;
              _save();
            }),
          ),
          if (!Plat.web) ...[
            Text(tr('Sprachnachrichten (LR-Funk)'), style: TextStyle(color: rc.muted, fontSize: 12.5)),
            DropdownButton<int>(
              value: [-1, ...Voice.modes].contains(st.voiceCodec) ? st.voiceCodec : 2,
              isExpanded: true,
              items: [
                for (final m in [...Voice.modes, -1])
                  DropdownMenuItem(
                      value: m,
                      child: Text(m < 0
                          ? tr('AAC 24 kbit/s (beste Qualität, 15× größer)')
                          : tr('Codec2 {0} bit/s{1}', [Voice.bitrate(m), m == 2 ? tr(' (empfohlen)') : m == 8 ? tr(' (kleinste, schlechter verständlich)') : '']))),
              ],
              onChanged: (v) => setState(() {
                st.voiceCodec = v ?? 2;
                _save();
              }),
            ),
            Text(
                Voice.codec2
                    ? tr('Codec2 ist der Sprachcodec des Amateurfunks (FreeDV): 2 Minuten Sprache sind mit 1600 bit/s nur 24 KB statt 360 KB. Empfänger brauchen RavCom ab 1.10.')
                    : tr('Codec2 ist auf diesem Gerät nicht verfügbar – es wird AAC verwendet.'),
                style: TextStyle(color: rc.muted, fontSize: 12)),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _quick,
            minLines: 3,
            maxLines: 8,
            decoration: InputDecoration(labelText: tr('Schnellnachrichten (eine pro Zeile)')),
            onChanged: (v) {
              st.quickMsgs = v.split('\n').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
              _save();
            },
          ),
        ]),
      ),
      if (!Plat.web) const _MapCacheSection() else const SizedBox.shrink(), // Platz halten: Nummern unten gelten überall
      Section(
        title: tr('Verbindung'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Beim Start automatisch verbinden')),
            subtitle: Text(tr('Verbindet die zuletzt benutzten Modems und verbindet neu, wenn ein Kabel kurz weg war')),
            value: st.autoConnect,
            onChanged: (v) => setState(() {
              st.autoConnect = v;
              _save();
            }),
          ),
          TextField(
            controller: _pi,
            decoration: InputDecoration(labelText: tr('Adresse im WLAN'), hintText: '10.42.0.1', helperText: tr('Orange Pi im WLAN (Modems: Port 2021/2022, GPS: 2023)')),
            onChanged: (v) {
              st.piHost = v.trim();
              _save();
            },
          ),
          const SizedBox(height: 6),
          Text(tr('Funk → Verbindung „Netzwerk (Pi)“. Ports 2021 (HF) und 2022 (LF).'),
              style: TextStyle(color: rc.muted, fontSize: 12)),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('Web-App auf der Node')),
            subtitle: Text(tr('Die Node liefert diese App auch als Webseite aus: http://{0}/app/ – im Browser von Handy, Tablet oder PC, ohne Installation. Wird beim nächsten Verbinden mit der Node übernommen.', [st.piHost])),
            value: st.nodeWebApp,
            onChanged: (v) => setState(() {
              st.nodeWebApp = v;
              _save();
            }),
          ),
          const SizedBox(height: 16),
          Text(tr('Node-Kabel (USB-Konsole)'), style: TextStyle(fontWeight: FontWeight.w600, color: rc.muted)),
          Row(children: [
            Expanded(
              child: TextFormField(
                initialValue: st.nodeUser,
                decoration: InputDecoration(labelText: tr('Benutzer')),
                onChanged: (v) {
                  st.nodeUser = v.trim().isEmpty ? 'root' : v.trim();
                  _save();
                },
              ),
            ),
            SizedBox(width: 12),
            Expanded(
              child: TextFormField(
                initialValue: st.nodePass,
                obscureText: true,
                decoration: InputDecoration(labelText: tr('Passwort')),
                onChanged: (v) {
                  st.nodePass = v;
                  _save();
                },
              ),
            ),
          ]),
          SizedBox(height: 6),
          Text(tr('Funk → Verbindung „Node-Kabel“: die App meldet sich damit an der Konsole an und startet die Brücke.'),
              style: TextStyle(color: rc.muted, fontSize: 12)),
        ]),
      ),
      Section(
        title: tr('Darstellung und Daten'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('Sprache der App'), style: TextStyle(color: rc.muted, fontSize: 12.5)),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'en', label: Text('English')),
              ButtonSegment(value: 'de', label: Text('Deutsch')),
            ],
            selected: {st.lang == 'de' ? 'de' : 'en'},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => app.setLanguage(v.first)),
          ),
          const SizedBox(height: 16),
          SegmentedButton<int>(
            segments: [
              ButtonSegment(value: 0, label: Text(tr('System'))),
              ButtonSegment(value: 1, label: Text(tr('Hell'))),
              ButtonSegment(value: 2, label: Text(tr('Dunkel'))),
            ],
            selected: {st.theme},
            showSelectedIcon: false,
            onSelectionChanged: (v) {
              st.theme = v.first;
              _save();
            },
          ),
          const SizedBox(height: 16),
          Text(tr('Chatverlauf und Dateien aufbewahren'), style: TextStyle(color: rc.muted, fontSize: 12.5)),
          DropdownButton<int>(
            value: const [1, 7, 30, 90, 365, 0].contains(st.keepDays) ? st.keepDays : 0,
            isExpanded: true,
            items: [
              for (final d in const [1, 7, 30, 90, 365, 0])
                DropdownMenuItem(
                    value: d,
                    child: Text(d == 0
                        ? tr('unbegrenzt')
                        : d == 1
                            ? tr('1 Tag')
                            : d == 365
                                ? tr('1 Jahr')
                                : tr('{0} Tage', [d]))),
            ],
            onChanged: (v) async {
              if (v == null || v == st.keepDays) return;
              if (v != 0 && (st.keepDays == 0 || v < st.keepDays)) {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(tr('Aufbewahrung verkürzen?')),
                    content: Text(tr('Ältere Nachrichten und Dateien werden sofort gelöscht – in der App und auf der verbundenen Node.')),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Löschen'))),
                    ],
                  ),
                );
                if (ok != true) return;
              }
              await app.setKeepDays(v);
              if (mounted) setState(() {});
            },
          ),
          Text(tr('Gilt für alle Chats, Bilder, Videos, Sprachnachrichten und Dateien – in der App und auf der Node. Einstellungen der Node (Namen, Funkwerte, Korrektur) speichert die Node selbst.'),
              style: TextStyle(color: rc.muted, fontSize: 12)),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: Text(tr('Alles löschen?')),
                    content: Text(tr('Nachrichten, Knotenliste und Monitor werden gelöscht. Einstellungen bleiben.')),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
                      FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Löschen'))),
                    ],
                  ),
                );
                if (ok == true) await app.wipeAll();
              },
              icon: Icon(Icons.delete_forever_outlined, color: rc.crit),
              label: Text(tr('Nachrichten und Knoten löschen'), style: TextStyle(color: rc.crit)),
            ),
          ),
          const SizedBox(height: 12),
          Text(tr('RavCom App {0} · Modem-Protokoll v1', [appVersion]), style: mono(context, size: 11.5, color: rc.muted)),
        ]),
      ),
      // nicht const: sonst baut Flutter die Abschnitte bei app.changed() nicht neu (Schalter sprangen sichtbar zurück)
      // ignore: prefer_const_constructors
      _FreqCorrSection(), // 9
      // ignore: prefer_const_constructors
      _MapSettingsSection(), // 10
      // ignore: prefer_const_constructors
      _UpdateSection(), // 11
      // ignore: prefer_const_constructors
      _GuideSection(), // 12
      // ignore: prefer_const_constructors
      _SecuritySection(), // 13
      // ignore: prefer_const_constructors
      _AprsSection(), // 14
      // ignore: prefer_const_constructors
      I2cSection(), // 15
      const RadioModemSettings(), // 16
      const _NodeUpdateSection(), // 17
      const _FeatureGuideSection(), // 18 (hört selbst auf app)
    ];
  }

  int? _cat; // gewählte Kategorie (breiter Bildschirm)

  List<_Cat> get _cats {
    final st = app.settings;
    return [
      _Cat(Icons.menu_book_outlined, tr('Anleitung'), tr('Erste Schritte und alle Funktionen'), [12, 18], key: 'guide'),
      _Cat(Icons.person_outline, tr('Mein Knoten'),
          '${st.longName}${st.callsign.isNotEmpty ? ' · ${st.callsign}' : ''} · ${st.myNum == 0 ? tr('ID folgt') : nodeIdStr(st.myNum)}', [0], key: 'node'),
      _Cat(Icons.forum_outlined, tr('Meshtastic'),
          tr('{0} Kanal/Kanäle · {1} · Rolle {2}', [st.channels.length, mtPresets[st.mtPreset].name, st.mtRole]), [1], key: 'mesh'),
      _Cat(Icons.settings_input_antenna, tr('Funk und Sendeleistung'),
          tr('{0}{1} · Korrektur {2} / {3} kHz', [st.powerAuto ? tr('Leistung automatisch') : tr('Leistung von Hand'), st.licensed ? tr(' · Lizenz') : '', (st.freqCorrA / 1000).toStringAsFixed(1), (st.freqCorrB / 1000).toStringAsFixed(1)]),
          [16, 2, 9], key: 'radio'),
      _Cat(Icons.my_location, tr('Position und GPS'), '${app.gpsStatus}${st.sharePosition ? tr(' · wird geteilt') : ''}', [3], key: 'gps'),
      _Cat(Icons.cell_tower, tr('LR-Funk 70 cm'), st.lrBeaconMin > 0 ? tr('Bake alle {0} min', [st.lrBeaconMin]) : tr('Bake aus'), [4, 14], key: 'lr'),
      _Cat(Icons.chat_outlined, tr('Chat'), st.sound ? tr('Ton an') : tr('Ton aus'), [5], key: 'chat'),
      _Cat(Icons.map_outlined, tr('Karte und Offline'), tr('{0} · Namen {1}', [st.mapOffline ? 'offline' : 'online', st.mapNames ? 'an' : 'aus']), [10, 6], key: 'map'),
      _Cat(Icons.lan_outlined, tr('Verbindung'), 'Pi ${st.piHost}${st.autoConnect ? tr(' · automatisch') : ''}', [7], key: 'conn'),
      _Cat(Icons.memory, tr('I²C-Geräte'), tr('Display, Sensoren, Uhr und Taster an der Node'), [15], key: 'i2c'),
      _Cat(Icons.lock_outline, tr('Sicherheit'),
          app.nodeSecurity == null ? tr('Passwort und Bluetooth der Node') : (app.defaultPassword ? tr('Standardpasswort aktiv – bitte ändern') : tr('eigenes Passwort gesetzt')),
          [13], key: 'security'),
      _Cat(Icons.palette_outlined, tr('Darstellung und Daten'), '${st.lang == 'de' ? 'Deutsch' : 'English'} · ${[tr('System'), tr('Hell'), tr('Dunkel')][st.theme.clamp(0, 2)]}', [8], key: 'look'),
      _Cat(Icons.system_update_outlined, tr('Updates (App und Node)'),
          '${tr('Version {0}', [appVersion])}${updater.available != null ? ' · ${tr('Version {0} ist verfügbar.', [updater.available!.version])}' : ''}',
          [11, 17], key: 'update'),
    ];
  }

  Widget _catBody(BuildContext context, int i) {
    final all = _sections(context);
    final c = _cats[i];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final k in c.sections) ...[
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 760), child: all[k]),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  void _open(BuildContext context, int i, bool wide) {
    if (wide) {
      setState(() => _cat = i);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (ctx) => Scaffold(
        appBar: AppBar(title: Text(_cats[i].title)),
        body: SafeArea(child: ListenableBuilder(listenable: app, builder: (ctx, _) => _catBody(context, i))),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 900;
      final cats = _cats;
      final pk = _pendingKey;
      if (pk != null) {
        _pendingKey = null;
        final i = cats.indexWhere((c) => c.key == pk);
        if (i >= 0) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _open(context, i, wide) : null);
      }
      final list = ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          for (var i = 0; i < cats.length; i++)
            ListTile(
              selected: wide && _cat == i,
              selectedTileColor: rc.hf.withValues(alpha: 0.12),
              leading: Icon(cats[i].icon),
              title: Text(cats[i].title, style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(cats[i].summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: rc.muted)),
              trailing: wide ? null : const Icon(Icons.chevron_right),
              onTap: () => _open(context, i, wide),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Image.asset(Theme.of(context).brightness == Brightness.dark ? 'assets/wordmark_light.png' : 'assets/wordmark_dark.png',
                  height: 40, filterQuality: FilterQuality.medium),
              const SizedBox(height: 8),
              Text(tr('RavCom App {0} · Modem-Protokoll v1', [appVersion]), style: mono(context, size: 11.5, color: rc.muted)),
              const SizedBox(height: 2),
              SelectableText('RavCom by Raviolimeister (RAV1805) · PolyForm Noncommercial 1.0.0 · github.com/$updateRepo',
                  style: TextStyle(fontSize: 11.5, color: rc.muted)),
            ]),
          ),
        ],
      );
      if (!wide) return list;
      final sel = _cat ?? 0;
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(width: 320, child: list),
        const VerticalDivider(width: 1),
        Expanded(child: _catBody(context, sel)),
      ]);
    });
  }
}

class _Cat {
  final IconData icon;
  final String title, summary, key;
  final List<int> sections;
  const _Cat(this.icon, this.title, this.summary, this.sections, {this.key = ''});
}

/// Blau hervorgehobener Direktlink (Anleitung): öffnet eine Einstellungs-Kategorie oder eine Seite.
class _Link extends StatelessWidget {
  final String text;
  final VoidCallback onTap;
  const _Link(this.text, this.onTap);

  @override
  Widget build(BuildContext context) {
    final blue = Theme.of(context).brightness == Brightness.dark ? Colors.lightBlueAccent : Colors.blue.shade700;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.arrow_forward, size: 16, color: blue),
          const SizedBox(width: 4),
          Flexible(
            child: Text(text,
                style: TextStyle(color: blue, fontWeight: FontWeight.w600, decoration: TextDecoration.underline, decorationColor: blue)),
          ),
        ]),
      ),
    );
  }
}

/// Anleitung: die wichtigsten Schritte zuerst, jeweils mit Direktlink zur Einstellung.
class _GuideSection extends StatelessWidget {
  const _GuideSection();

  Widget _step(BuildContext context, int n, String title, String text, List<_Link> links) {
    final rc = context.rc;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        CircleAvatar(
            radius: 13,
            backgroundColor: rc.hf.withValues(alpha: 0.18),
            child: Text('$n', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: rc.hf))),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            const SizedBox(height: 2),
            Text(text, style: TextStyle(color: rc.muted, fontSize: 13)),
            ...links,
          ]),
        ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    void tab(int i) {
      Navigator.of(context).popUntil((r) => r.isFirst); // schmaler Bildschirm: Kategorie-Seite schließen
      app.tabRequest.value = i;
    }
    var n = 0;
    return Section(
      title: tr('Erste Schritte'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('So ist deine RavCom-Node in wenigen Minuten bereit. Die blauen Links springen direkt zur passenden Einstellung.'),
            style: TextStyle(color: rc.muted)),
        const SizedBox(height: 16),
        _step(context, ++n, tr('Mit der Node verbinden'),
            tr('Node einschalten. Handy: Bluetooth „RavCom-xxxx“ koppeln oder WLAN „RavCom-xxxx“ (Passwort lr2021node). PC: USB-Kabel an die Konsolen-Buchse. Dann auf der Funk-Seite „Node verbinden“.'),
            [_Link(tr('Funk-Seite öffnen'), () => tab(3)), _Link(tr('Verbindungsart einstellen'), () => app.openSettings('conn'))]),
        _step(context, ++n, tr('Namen festlegen'),
            tr('Am Anfang heißt die Node zufällig, z. B. „RavCom V1 3f2a“. Gib ihr einen eigenen langen und kurzen Namen (max. 4 Zeichen) – so sehen dich die anderen.'),
            [_Link(tr('Namen ändern'), () => app.openSettings('node'))]),
        _step(context, ++n, tr('Betriebsart wählen'),
            tr('Für jedes Funkmodem: Meshtastic (größtes Netz, 868/433 MHz), MeshCore (nur mithören) oder LR-Funk (eigenes Protokoll für Texte, Bilder und Dateien, 70 cm). Einstellbar auf der Funk-Seite unter „Betriebsart“.'),
            [_Link(tr('Betriebsart einstellen'), () => tab(3))]),
        _step(context, ++n, tr('Kanal wählen'),
            tr('Meshtastic: Standard ist „LongFast“ – damit erreichst du die meisten Nodes. Eigene Kanäle mit Schlüssel kannst du hinzufügen oder per Link übernehmen.'),
            [_Link(tr('Kanäle und Voreinstellung'), () => app.openSettings('mesh'))]),
        _step(context, ++n, tr('Eigenes Passwort setzen'),
            tr('Die Node startet mit dem Standardpasswort lr2021node. Setze ein eigenes – es gilt dann für WLAN, Web-Oberfläche und Konsole. Vergessen? SD-Karte mit dem Flash-Programm neu schreiben.'),
            [_Link(tr('Passwort ändern'), () => app.openSettings('security'))]),
        _step(context, ++n, tr('Position und GPS'),
            tr('Mit GPS-Modul kommt die Position von der Node, sonst vom Handy. Lege fest, ob und wie genau du sie teilst.'),
            [_Link(tr('Position einstellen'), () => app.openSettings('gps'))]),
        _step(context, ++n, tr('Funk und Sendeleistung'),
            tr('Die App hält die gesetzlichen Grenzen automatisch ein. Funkamateure tragen ihr Rufzeichen ein und schalten die Lizenz frei – nur dann ist auf 70 cm/13 cm mehr Leistung erlaubt. Die Quarzkorrektur misst die App selbst.'),
            [_Link(tr('Funk und Leistung'), () => app.openSettings('radio'))]),
        _step(context, ++n, tr('Karte offline speichern'),
            tr('Lade die Karte deiner Gegend herunter, dann geht sie auch ohne Internet.'),
            [_Link(tr('Karte einstellen'), () => app.openSettings('map'))]),
        _step(context, ++n, tr('Display und Sensoren'),
            tr('An die I²C-Buchsen der Trägerplatine passen kleine Displays, Sensoren, eine Uhr oder Taster. Gerät anstecken, in den Einstellungen auf das Plus tippen und suchen lassen. Danach festlegen, was das Display zeigt oder wofür ein Messwert benutzt wird.'),
            [_Link(tr('I²C-Geräte einrichten'), () => app.openSettings('i2c'))]),
        _step(context, ++n, tr('Loslegen'),
            tr('Im Chat schreiben, Bilder und Sprachnachrichten über LR-Funk schicken, Knoten auf Karte und Radar finden.'),
            [_Link(tr('Chat öffnen'), () => tab(0)), _Link(tr('Knoten ansehen'), () => tab(1))]),
        const Divider(),
        Text(tr('Hinweis: RavCom ist ein privates Hobbyprojekt ohne Gewähr. Wer sendet, ist selbst für die Einhaltung der Funkvorschriften verantwortlich.'),
            style: TextStyle(color: rc.muted, fontSize: 12)),
      ]),
    );
  }
}

/// Anleitung, zweiter Teil: alle Funktionen kurz erklärt, mit Sprung zur passenden Einstellung.
class _FeatureGuideSection extends StatelessWidget {
  const _FeatureGuideSection();

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    void tab(int i) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      app.tabRequest.value = i;
    }

    Widget item(IconData icon, String title, String text, [List<_Link> links = const []]) => ExpansionTile(
          tilePadding: EdgeInsets.zero,
          childrenPadding: const EdgeInsets.only(left: 40, bottom: 12),
          expandedCrossAxisAlignment: CrossAxisAlignment.start,
          leading: Icon(icon, color: rc.hf),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
          children: [
            Text(text, style: TextStyle(color: rc.muted, height: 1.35)),
            if (links.isNotEmpty) ...[const SizedBox(height: 6), Wrap(spacing: 12, children: links)],
          ],
        );

    return Section(
      title: tr('Alle Funktionen'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Antippen zum Aufklappen. Die blauen Links springen zur passenden Einstellung.'), style: TextStyle(color: rc.muted)),
        const SizedBox(height: 8),
        item(Icons.radio, tr('Funk-Seite'),
            tr('Die Funk-Seite zeigt nur das Verbinden und je Modul eine kurze Statuszeile. Betriebsart, Kanalwerte, Live-Pegel, Modem-Infos und Werkzeuge findest du unter Einstellungen → Funk und Sendeleistung.'),
            [_Link(tr('Funk-Seite öffnen'), () => tab(3)), _Link(tr('Funk und Leistung'), () => app.openSettings('radio'))]),
        item(Icons.tune, tr('Frequenzkorrektur'),
            tr('Die Quarze der Funkmodule weichen etwas ab (bei RavCom etwa +30 kHz auf 868 MHz). Die App misst die Abweichung an empfangenen Paketen und gleicht sie aus, wenn „Automatisch nachführen“ an ist. Mit „Jetzt messen“ fragt die App die Nachbarn nach ihrer Visitenkarte und misst sofort (bis 90 s, Modul im Meshtastic-Betrieb).'),
            [_Link(tr('Frequenzkorrektur'), () => app.openSettings('radio'))]),
        item(Icons.image_outlined, tr('Bilder, Dateien und Sprachnachrichten'),
            tr('Im LR-Funk-Chat über die Büroklammer: Foto, Galerie, Sprachnachricht oder Datei (bis 1 MB). Am PC und in der Web-App kannst du eine Datei auch einfach ins Chatfenster ziehen. Bilder lassen sich vorher verkleinern. Die Empfänger melden fehlende Teile, die werden nachgesendet, bis alles da ist. Antippen öffnet bzw. lädt die Datei herunter.'),
            [_Link(tr('Chat öffnen'), () => tab(0)), _Link(tr('Datei-Einstellungen'), () => app.openSettings('lr'))]),
        item(Icons.speed, tr('Datei-Tempo'),
            tr('Bilder können schneller übertragen werden: Die Datei wird auf dem normalen Kanal angekündigt, dann stellen Sender und Empfänger kurz auf schnellere Werte um und danach von selbst wieder zurück – der eingestellte Kanal der Empfänger bleibt, wie er ist. „Automatisch“ wählt nach dem Signal der zuletzt gehörten Stationen, „Eigene Werte“ lässt dich Spreizfaktor und Bandbreite selbst wählen. Im Chat siehst du, mit welchen Werten gesendet wird und wie lange es noch dauert. Wer die schnellen Werte nicht empfängt, bekommt die Datei mit den normalen.'),
            [_Link(tr('Datei-Tempo einstellen'), () => app.openSettings('lr'))]),
        item(Icons.warning_amber_rounded, tr('LR-Kanal nicht von Hand verstellen'),
            tr('Alle LR-Funk-Stationen müssen dieselbe Frequenz, Bandbreite und denselben Spreizfaktor haben (Standard 433,650 MHz · 125 kHz · SF9), sonst hören sie sich nicht. Für schnellere Bilder nicht den Kanal ändern, sondern das Datei-Tempo benutzen.'),
            [_Link(tr('Datei-Tempo einstellen'), () => app.openSettings('lr'))]),
        item(Icons.wifi_tethering, tr('Dateien über 2,4 GHz'),
            tr('Mit 2,4-GHz-Antennen gehen Dateien etwa zehnmal schneller auf 2425 MHz, bei kürzerer Reichweite. Die Empfänger müssen es auch eingeschaltet haben.'),
            [_Link(tr('LR-Funk 70 cm'), () => app.openSettings('lr'))]),
        item(Icons.inbox_outlined, tr('Postfach der Node'),
            tr('Die Node empfängt und speichert auch, wenn keine App verbunden ist, beantwortet LR-Nachrichten und sendet Dateiaufträge weiter. Beim Verbinden holt die App alles nach. Eigene Nachrichten liegen ebenfalls auf der Node, so sieht jedes Gerät den ganzen Verlauf.'),
            [_Link(tr('Aufbewahrung'), () => app.openSettings('look'))]),
        item(Icons.hub_outlined, tr('Meshtastic auf der Node'),
            tr('Die Node arbeitet im Meshtastic-Netz auch ohne App: weiterleiten, Visitenkarte, Position, Direktnachrichten mit PKI. Optional können die offizielle Meshtastic-App oder das Meshtastic-Programm am PC über TCP 4403 mit der Node sprechen.'),
            [_Link(tr('Meshtastic'), () => app.openSettings('mesh'))]),
        item(Icons.compare_arrows, tr('Brücke 868 ↔ 433 MHz'),
            tr('Leitet Meshtastic-Nachrichten zwischen dem 868- und dem 433-MHz-Netz weiter (Standard aus, nicht im Amateurfunkbetrieb).'),
            [_Link(tr('Meshtastic'), () => app.openSettings('mesh'))]),
        item(Icons.web, tr('Web-App'),
            tr('Die App läuft auch im Browser, direkt von der Node (http://10.42.0.1/app/). Erst unter Verbindung einschalten. Bilder werden im Browser nur bis zum Neuladen gehalten; danach holt die Web-App sie wieder von der Node, oder du tippst „Von der Node laden“.'),
            [_Link(tr('Verbindung'), () => app.openSettings('conn'))]),
        item(Icons.system_update_alt, tr('Updates für App und Node'),
            tr('Die App sucht beim Start nach neuen Versionen. Die Node-Software lässt sich direkt aus der App aktualisieren: Die App lädt das Paket von GitHub und überträgt es über die bestehende Verbindung (WLAN, Kabel oder Bluetooth) zur Node. Die alte Version bleibt als Sicherung. Die ESP32-Funkmodems aktualisiert die Node danach selbst.'),
            [_Link(tr('Updates'), () => app.openSettings('update'))]),
        item(Icons.bluetooth, tr('Bluetooth und iPhone'),
            tr('Android verbindet sich per Bluetooth (klassisch oder BLE), das iPhone per Bluetooth LE oder WLAN. Neue Kopplungen lassen sich in der Sicherheit sperren.'),
            [_Link(tr('Verbindung'), () => app.openSettings('conn')), _Link(tr('Sicherheit'), () => app.openSettings('security'))]),
        item(Icons.location_searching, tr('LoRa-APRS'),
            tr('Bake, Nachrichten, Digipeater und iGate auf 433,775 MHz über Modul B (Amateurfunk, Rufzeichen nötig).'),
            [_Link(tr('LR-Funk 70 cm'), () => app.openSettings('lr'))]),
        item(Icons.travel_explore, tr('Frequenzsuche'),
            tr('Die Node misst eine Weile, welche Frequenzen im 70-cm-Band belegt sind, und schlägt einen ruhigen Kanal vor.'),
            [_Link(tr('Funk und Leistung'), () => app.openSettings('radio'))]),
        item(Icons.hearing, tr('Empfangs-Automatik'),
            tr('Die Funkmodems schalten den Vorverstärker (Trägerplatine) und den Empfangs-Boost des Funkchips selbst nach dem Störpegel am Standort. Rauschen und Zustand siehst du bei den Modem-Infos.'),
            [_Link(tr('Funk und Leistung'), () => app.openSettings('radio'))]),
        item(Icons.explore_outlined, tr('Karte, Radar und Ziel-Navigation'),
            tr('Knoten und Wegpunkte auf der Karte (auch offline) und im Radar, beide drehen mit dem Kompass. Bei einem Knoten oder Wegpunkt „Hinführen“ zeigt ein großer Pfeil die Richtung. Die Abdeckungskarte zeichnet auf, wo du welche Node empfangen hast.'),
            [_Link(tr('Karte einstellen'), () => app.openSettings('map'))]),
        item(Icons.sos, tr('Notruf'),
            tr('Im Chat sendet der Notruf-Knopf deine Position mit MGRS-Koordinaten an alle.'),
            [_Link(tr('Chat öffnen'), () => tab(0))]),
        item(Icons.memory, tr('Display, Sensoren und Uhr (I²C)'),
            tr('Geräte an den I²C-Buchsen werden gesucht und erkannt. Das Display zeigt Status, Nachrichten oder Messwerte und während einer Dateiübertragung eigene Seiten mit Fortschritt, Verlauf und Funkwerten; welche Seiten, in welcher Reihenfolge und wie lange, stellst du beim Display ein. Sensoren können ins Mesh gesendet werden.'),
            [_Link(tr('I²C-Geräte einrichten'), () => app.openSettings('i2c'))]),
        item(Icons.translate, tr('Sprache'),
            tr('Deutsch oder Englisch – gilt für die App und alles, was die Node anzeigt oder meldet.'),
            [_Link(tr('Darstellung'), () => app.openSettings('look'))]),
      ]),
    );
  }
}

/// Sicherheit: ein Passwort für WLAN, Web und Konsole der Node, neue Bluetooth-Kopplungen erlauben.
class _SecuritySection extends StatefulWidget {
  const _SecuritySection();
  @override
  State<_SecuritySection> createState() => _SecuritySectionState();
}

class _SecuritySectionState extends State<_SecuritySection> {
  final _pw1 = TextEditingController(), _pw2 = TextEditingController();
  bool _busy = false, _show = false;

  @override
  void dispose() {
    _pw1.dispose();
    _pw2.dispose();
    super.dispose();
  }

  Future<void> _set() async {
    final a = _pw1.text, b = _pw2.text;
    if (a.length < 8 || a.length > 63 || a.contains(':')) {
      toast(context, tr('8 bis 63 Zeichen, ohne Doppelpunkt.'), error: true);
      return;
    }
    if (a != b) {
      toast(context, tr('Die beiden Eingaben sind verschieden.'), error: true);
      return;
    }
    setState(() => _busy = true);
    final (ok, msg) = await app.setNodePassword(a);
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) {
      _pw1.clear();
      _pw2.clear();
    }
    toast(context, msg, error: !ok);
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    final sec = app.nodeSecurity;
    return Section(
      title: tr('Sicherheit der Node'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (sec == null)
          Text(tr('Erst mit der Node verbinden (Funk → Node verbinden), dann lassen sich Passwort und Bluetooth hier einstellen.'),
              style: TextStyle(color: rc.muted))
        else ...[
          Row(children: [
            Icon(app.defaultPassword ? Icons.warning_amber_rounded : Icons.verified_user_outlined,
                color: app.defaultPassword ? rc.warn : rc.ok),
            const SizedBox(width: 8),
            Expanded(
              child: Text(app.defaultPassword
                  ? tr('Die Node nutzt noch das Standardpasswort lr2021node. Jeder in Reichweite kann sich damit ins WLAN der Node einwählen.')
                  : tr('Eigenes Passwort ist gesetzt.')),
            ),
          ]),
          const SizedBox(height: 16),
          TextField(
            controller: _pw1,
            obscureText: !_show,
            decoration: InputDecoration(
              labelText: tr('Neues Passwort (8–63 Zeichen)'),
              suffixIcon: IconButton(icon: Icon(_show ? Icons.visibility_off : Icons.visibility), onPressed: () => setState(() => _show = !_show)),
            ),
          ),
          const SizedBox(height: 8),
          TextField(controller: _pw2, obscureText: !_show, decoration: InputDecoration(labelText: tr('Passwort wiederholen'))),
          const SizedBox(height: 8),
          Text(tr('Gilt für den WLAN-Hotspot, die Web-Oberfläche und die Konsole (Benutzer lr2021 und root). Der Hotspot startet danach neu.'),
              style: TextStyle(color: rc.muted, fontSize: 12)),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: _busy ? null : _set,
            icon: _busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.lock_reset),
            label: Text(tr('Passwort setzen')),
          ),
          const SizedBox(height: 16),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: sec['bt_pairable'] != false,
            onChanged: (v) => app.setBtPairable(v),
            title: Text(tr('Neue Bluetooth-Geräte dürfen koppeln')),
            subtitle: Text(tr('Aus: Die Node ist nicht mehr sichtbar, nur schon gekoppelte Handys verbinden sich.')),
          ),
        ],
        const SizedBox(height: 8),
        Text(tr('Passwort vergessen? SD-Karte mit dem RavCom-Flash-Programm neu schreiben – danach gilt wieder lr2021node.'),
            style: TextStyle(color: rc.muted, fontSize: 12)),
      ]),
    );
  }
}

/// Frequenzkorrektur aus empfangenen Paketen messen und übernehmen.
class _FreqCorrSection extends StatelessWidget {
  const _FreqCorrSection();

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    final st = app.settings;
    return Section(
      title: tr('Frequenzkorrektur (Quarz)'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(tr('Der LR2021-Quarz weicht etwas ab (beim Core2021-HF ca. +30 kHz). Die App misst die Abweichung an empfangenen Meshtastic-Paketen (direkt gehört, gutes Signal) und gleicht sie aus.'),
            style: TextStyle(fontSize: 12, color: rc.muted)),
        const SizedBox(height: 4),
        Text(tr('„Jetzt messen“ fragt die Nachbarn nach ihrer Visitenkarte und misst bis zu 90 s lang an den Antworten (Modul muss auf Meshtastic stehen).'),
            style: TextStyle(fontSize: 12, color: rc.muted)),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Automatisch nachführen')),
          subtitle: Text(tr('Übernimmt die Messung, wenn 8 Pakete mehr als 1,5 kHz Abweichung zeigen')),
          value: st.autoFreqCorr,
          onChanged: (v) {
            st.autoFreqCorr = v;
            app.changed(save: true);
          },
        ),
        for (final s in app.slots)
          Builder(builder: (context) {
            final avg = app.freqErrAvg(s, minCount: 1);
            final n = app.freqErr[s.role]!.length;
            final corr = s.role == 'A' ? st.freqCorrA : st.freqCorrB;
            return Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: rc.band(s.role).withValues(alpha: 0.5))),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Text(s.band, style: mono(context, size: 14, weight: FontWeight.w700, color: rc.band(s.role))),
                  const Spacer(),
                  Text(tr('Korrektur {0}{1} kHz', [corr >= 0 ? '+' : '', (corr / 1000).toStringAsFixed(1)]), style: mono(context, size: 13, weight: FontWeight.w700)),
                ]),
                const SizedBox(height: 4),
                Text(
                    n == 0
                        ? tr('Noch keine Messung (braucht Meshtastic-Empfang auf diesem Modul).')
                        : tr('Gemessen: {0}{1} kHz Rest-Abweichung aus {2} Paket{3}', [avg! >= 0 ? '+' : '', (avg / 1000).toStringAsFixed(2), n, n == 1 ? '' : 'en']),
                    style: TextStyle(fontSize: 12.5, color: n == 0 ? rc.muted : (avg!.abs() > 1500 ? rc.warn : rc.ok))),
                if (app.corrInfo[s.role] != null)
                  Text(tr('Zuletzt: {0}', [app.corrInfo[s.role]]), style: TextStyle(fontSize: 11.5, color: rc.muted)),
                const SizedBox(height: 6),
                Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                  if (app.corrScan.containsKey(s.role))
                    OutlinedButton.icon(
                      onPressed: () => app.cancelFreqScan(s),
                      icon: const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                      label: Text(tr('Messe … {0} Pakete (abbrechen)', [n])),
                    )
                  else
                    FilledButton.tonalIcon(
                      onPressed: s.connected
                          ? () async {
                              final t = await app.scanFreqCorr(s);
                              if (context.mounted) toast(context, t);
                            }
                          : null,
                      icon: const Icon(Icons.radar, size: 18),
                      label: Text(tr('Jetzt messen')),
                    ),
                  TextButton.icon(
                    onPressed: n < 3 || app.corrScan.containsKey(s.role)
                        ? null
                        : () async {
                            final t = await app.applyFreqCorr(s);
                            if (context.mounted) toast(context, t);
                          },
                    icon: const Icon(Icons.tune, size: 18),
                    label: Text(tr('Messung übernehmen')),
                  ),
                ]),
              ]),
            );
          }),
      ]),
    );
  }
}

/// Karten-Einstellungen.
class _MapSettingsSection extends StatelessWidget {
  const _MapSettingsSection();

  @override
  Widget build(BuildContext context) {
    final st = app.settings;
    void set(VoidCallback f) {
      f();
      app.changed(save: true);
    }

    return Section(
      title: tr('Karte'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(
          value: layerById(st.mapLayer).id,
          decoration: InputDecoration(labelText: tr('Kartenart')),
          items: [for (final l in mapLayers) DropdownMenuItem(value: l.id, child: Text(tr(l.name)))],
          onChanged: (v) => set(() => st.mapLayer = v ?? 'topo'),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Offline (nur gespeicherte Kacheln)')),
          value: st.mapOffline,
          onChanged: (v) => set(() => st.mapOffline = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Knotennamen auf der Karte')),
          value: st.mapNames,
          onChanged: (v) => set(() => st.mapNames = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Abdeckung aufzeichnen')),
          subtitle: Text(tr('Merkt sich zu jedem Paket, wie gut es an deiner GPS-Position ankam (nur mit aktueller Ortung).')),
          value: st.covRec,
          onChanged: (v) => set(() => st.covRec = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Abdeckung auf der Karte zeigen')),
          value: st.mapCov,
          onChanged: (v) => set(() => st.mapCov = v),
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(tr('Abdeckung löschen ({0} Felder)', [app.coverage.cells.length])),
            onPressed: app.coverage.cells.isEmpty
                ? null
                : () async {
                    await app.clearCoverage();
                    set(() {});
                  },
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Kompass benutzen')),
          subtitle: Text(Compass.supported
              ? tr('Radar und Peilpfeil drehen mit dem Gerät')
              : tr('Dieses Gerät hat keinen Kompass – Norden ist immer oben')),
          value: st.compass,
          onChanged: Compass.supported ? (v) => set(() => st.compass = v) : null,
        ),
      ]),
    );
  }
}

class _ChannelRow extends StatefulWidget {
  final int index;
  final VoidCallback onChanged;
  const _ChannelRow({super.key, required this.index, required this.onChanged});
  @override
  State<_ChannelRow> createState() => _ChannelRowState();
}

class _ChannelRowState extends State<_ChannelRow> {
  late final MtChannel ch = app.settings.channels[widget.index];
  late final _name = TextEditingController(text: ch.name);
  late final _psk = TextEditingController(text: ch.pskB64);

  @override
  void dispose() {
    _name.dispose();
    _psk.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    final keyLen = ch.key.length;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 28,
          child: Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text('${widget.index}', style: mono(context, size: 13, color: rc.hf, weight: FontWeight.w700)),
          ),
        ),
        Expanded(
          flex: 2,
          child: TextField(
            controller: _name,
            maxLength: 11,
            decoration: InputDecoration(labelText: tr('Kanal'), counterText: ''),
            onChanged: (v) {
              ch.name = v.trim();
              setState(() {});
              widget.onChanged();
            },
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 3,
          child: TextField(
            controller: _psk,
            style: mono(context, size: 13),
            decoration: InputDecoration(
              labelText: tr('Schlüssel (Base64)'),
              helperText: tr('Hash {0} · {1}', [ch.hash, keyLen == 0 ? tr('unverschlüsselt') : 'AES-${keyLen * 8}']),
            ),
            onChanged: (v) {
              ch.pskB64 = v.trim();
              setState(() {});
              widget.onChanged();
            },
          ),
        ),
        if (widget.index > 0)
          IconButton(
            onPressed: () {
              app.settings.channels.removeAt(widget.index);
              widget.onChanged();
            },
            icon: const Icon(Icons.close),
            tooltip: tr('Entfernen'),
          ),
      ]),
    );
  }
}

class _MapCacheSection extends StatefulWidget {
  const _MapCacheSection();
  @override
  State<_MapCacheSection> createState() => _MapCacheSectionState();
}

class _MapCacheSectionState extends State<_MapCacheSection> {
  (int, int)? _usage;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final u = await TileStore.instance.usage();
    if (mounted) setState(() => _usage = u);
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    final u = _usage;
    return Section(
      title: 'Offline-Karten',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        KV(tr('Gespeichert'), u == null ? tr('wird gezählt …') : tr('{0} Kacheln · {1} MB', [u.$1, (u.$2 / 1048576).toStringAsFixed(1)])),
        const SizedBox(height: 6),
        Text(tr('Jede angesehene Kachel bleibt gespeichert. Ganze Gebiete: Karte → Download-Knopf. Danach „Offline“ einschalten, dann wird kein Internet mehr benutzt.'),
            style: TextStyle(color: rc.muted, fontSize: 12)),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () async {
              await TileStore.instance.clear();
              await _load();
            },
            icon: Icon(Icons.delete_outline, color: rc.crit),
            label: Text(tr('Kartenspeicher leeren'), style: TextStyle(color: rc.crit)),
          ),
        ),
      ]),
    );
  }
}

/// Sendeleistung, Lizenz, Antennen, Frequenzkorrektur.
class _PowerSection extends StatefulWidget {
  const _PowerSection();
  @override
  State<_PowerSection> createState() => _PowerSectionState();
}

class _PowerSectionState extends State<_PowerSection> {
  final st = app.settings;
  late final _gainA = TextEditingController(text: st.antGainHf.toStringAsFixed(2));
  late final _gainB = TextEditingController(text: st.antGainLf.toStringAsFixed(2));
  late final _corrA = TextEditingController(text: (st.freqCorrA / 1000).toStringAsFixed(1));
  late final _corrB = TextEditingController(text: (st.freqCorrB / 1000).toStringAsFixed(1));
  late final _ovrA = TextEditingController(text: st.overrideFreqA == 0 ? '' : (st.overrideFreqA / 1e6).toStringAsFixed(4));
  late final _ovrB = TextEditingController(text: st.overrideFreqB == 0 ? '' : (st.overrideFreqB / 1e6).toStringAsFixed(4));

  @override
  void dispose() {
    for (final c in [_gainA, _gainB, _corrA, _corrB, _ovrA, _ovrB]) {
      c.dispose();
    }
    super.dispose();
  }

  double? _num(String s) => double.tryParse(s.trim().replaceAll(',', '.'));
  void _save() => app.changed(save: true);

  Widget _module(BuildContext context, ModemSlot s) {
    final rc = context.rc;
    final col = rc.band(s.role);
    final lim = app.limitFor(s);
    final cfg = app.cfgFor(s, app.modeOf(s));
    final ham = app.hamMode(s);
    // Korrektur kann sich ändern (Messung, automatisch, von der Node) – Feld nachziehen, außer beim Tippen
    final cc = s.role == 'A' ? _corrA : _corrB;
    final cv = s.role == 'A' ? st.freqCorrA : st.freqCorrB;
    final shown = _num(cc.text);
    if (shown != null && (shown * 1000).round() != cv) cc.text = (cv / 1000).toStringAsFixed(1);
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border.all(color: col.withValues(alpha: 0.5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text(s.band, style: mono(context, size: 14, weight: FontWeight.w700, color: col)),
          const SizedBox(width: 8),
          Expanded(child: Text(radioModeName(app.modeOf(s)), style: TextStyle(color: rc.muted, fontSize: 12.5))),
          Text(lim.allowed ? '${cfg.powerDbm} dBm' : tr('Senden gesperrt'),
              style: mono(context, size: 14, weight: FontWeight.w700, color: lim.allowed ? null : rc.crit)),
        ]),
        const SizedBox(height: 4),
        Text(tr('{0} MHz · erlaubt max. {1} dBm · {2}', [(cfg.freqHz / 1e6).toStringAsFixed(4), lim.maxDbm, lim.reason]),
            style: TextStyle(color: rc.muted, fontSize: 12)),
        if (ham)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(tr('Amateurfunk-Betrieb: Meshtastic hier unverschlüsselt, Rufzeichen in der Visitenkarte.'),
                style: TextStyle(color: rc.warn, fontSize: 12)),
          ),
        if (!st.powerAuto && lim.allowed)
          Row(children: [
            Text(tr('Leistung'), style: TextStyle(color: rc.muted)),
            Expanded(
              child: Slider(
                value: app.manualPower(s).clamp(-9, lim.maxDbm).toDouble(),
                min: -9,
                max: lim.maxDbm.toDouble() <= -9 ? -8 : lim.maxDbm.toDouble(),
                divisions: (lim.maxDbm + 9).clamp(1, 40).toInt(),
                label: '${app.manualPower(s)} dBm',
                onChanged: (v) => setState(() => app.setManualPower(s, v.round())),
              ),
            ),
            SizedBox(width: 60, child: Text('${app.manualPower(s).clamp(-9, lim.maxDbm)} dBm', style: mono(context, size: 12))),
          ]),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 10, children: [
          SizedBox(
            width: 150,
            child: TextField(
              controller: s.role == 'A' ? _gainA : _gainB,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Antennengewinn'), suffixText: 'dBi'),
              onChanged: (v) {
                final x = _num(v);
                if (x == null) return;
                setState(() {
                  if (s.role == 'A') {
                    st.antGainHf = x;
                  } else {
                    st.antGainLf = x;
                  }
                });
                _save();
              },
            ),
          ),
          SizedBox(
            width: 150,
            child: TextField(
              controller: s.role == 'A' ? _corrA : _corrB,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: InputDecoration(labelText: tr('Frequenzkorrektur'), suffixText: 'kHz'),
              onChanged: (v) {
                final x = _num(v);
                if (x == null) return;
                setState(() {
                  if (s.role == 'A') {
                    st.freqCorrA = (x * 1000).round();
                  } else {
                    st.freqCorrB = (x * 1000).round();
                  }
                });
                _save();
              },
            ),
          ),
          SizedBox(
            width: 190,
            child: TextField(
              controller: s.role == 'A' ? _ovrA : _ovrB,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: tr('Meshtastic-Frequenz fest'), suffixText: 'MHz', hintText: 'automatisch'),
              onChanged: (v) {
                final x = _num(v);
                final hz = x == null ? 0 : (x * 1e6).round();
                setState(() {
                  if (s.role == 'A') {
                    st.overrideFreqA = hz;
                  } else {
                    st.overrideFreqB = hz;
                  }
                });
                _save();
              },
            ),
          ),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    return Section(
      title: tr('Sendeleistung und Lizenz'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Höchste erlaubte Leistung (automatisch)')),
          subtitle: Text(tr('Rechnet das gesetzliche Maximum für Frequenz und Antenne aus. Aus = Leistung von Hand.')),
          value: st.powerAuto,
          onChanged: (v) => setState(() {
            st.powerAuto = v;
            _save();
          }),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Amateurfunk-Lizenz vorhanden')),
          subtitle: Text(
              tr('Gibt in Amateurfunkbändern (70 cm, 13 cm) die volle Chip-Leistung frei. Dort ist Verschlüsselung verboten: Meshtastic läuft auf diesen Bändern dann unverschlüsselt mit Rufzeichen. 868 MHz bleibt verschlüsselt (dort gilt die Lizenz nicht, LongFast hat ohnehin schon volle Leistung).'),
              style: TextStyle(fontSize: 12, color: rc.muted)),
          value: st.licensed,
          onChanged: (v) {
            if (v && st.callsign.trim().isEmpty) {
              toast(context, tr('Bitte zuerst oben dein Rufzeichen eintragen'), error: true);
              return;
            }
            setState(() {
              st.licensed = v;
              _save();
            });
          },
        ),
        for (final s in app.slots) _module(context, s),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton.icon(
            onPressed: () async {
              var n = 0;
              for (final s in app.slots) {
                if (s.connected) {
                  await app.applyMode(s);
                  n++;
                }
              }
              if (context.mounted) toast(context, n == 0 ? tr('Gespeichert – gilt beim nächsten Verbinden') : tr('Auf {0} Modul(e) angewendet', [n]));
            },
            icon: const Icon(Icons.check),
            label: Text(tr('Auf Funkmodule anwenden')),
          ),
        ),
        const SizedBox(height: 6),
        Text(tr('Frequenzkorrektur: gleicht die Quarz-Abweichung aus (Monitor zeigt „Δf“ bei jedem Paket, Messen und Übernehmen weiter unten). Die ERP-Grenze gilt inkl. Antennengewinn; bei 2,15 dBi (Dipol) entspricht sie der Leistung am Chip.'),
            style: TextStyle(color: rc.muted, fontSize: 12)),
      ]),
    );
  }
}

/// Nach neuen App-Versionen suchen und installieren.
class _UpdateSection extends StatelessWidget {
  const _UpdateSection();

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    final st = app.settings;
    return ListenableBuilder(
      listenable: updater,
      builder: (context, _) {
        final u = updater.available;
        return Section(
          title: tr('App-Update'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            KV(tr('Installiert'), appVersion),
            if (u != null) KV(tr('Verfügbar'), u.version, color: rc.ok),
            if (updater.status.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(updater.status, style: TextStyle(fontSize: 12.5, color: rc.muted)),
              ),
            if (updater.progress != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(value: updater.progress, color: rc.hf, backgroundColor: rc.panelHi),
              ),
            if (Plat.isIOS)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(
                    iosTestFlight
                        ? tr('iPhone/iPad: Updates kommen über die App TestFlight. „Installieren“ öffnet TestFlight.')
                        : tr('iPhone/iPad: Mit AltStore oder SideStore und der LR2021-Quelle kommen Updates automatisch. '
                            'Sonst öffnet „Installieren“ die Download-Seite.'),
                    style: TextStyle(fontSize: 12.5, color: rc.muted)),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('Beim Start nach Updates suchen')),
              value: st.autoUpdate,
              onChanged: Updater.supported
                  ? (v) {
                      st.autoUpdate = v;
                      app.changed(save: true);
                    }
                  : null,
            ),
            Wrap(spacing: 8, runSpacing: 8, children: [
              OutlinedButton.icon(
                onPressed: updater.busy || !Updater.supported ? null : () => updater.check(),
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(tr('Jetzt suchen')),
              ),
              if (u != null)
                FilledButton.icon(
                  onPressed: updater.busy
                      ? null
                      : () async {
                          final err = await updater.install();
                          if (err != null && context.mounted) toast(context, err, error: true);
                        },
                  icon: const Icon(Icons.system_update, size: 18),
                  label: Text(tr('Version {0} installieren', [u.version])),
                ),
            ]),
            const SizedBox(height: 8),
            Text(tr('Updates kommen aus den Releases auf GitHub ({0}).', [updateRepo]), style: TextStyle(fontSize: 12, color: rc.muted)),
          ]),
        );
      },
    );
  }
}

/// Node-Software aus der App aktualisieren (über die bestehende Verbindung zur Node).
class _NodeUpdateSection extends StatelessWidget {
  const _NodeUpdateSection();

  @override
  Widget build(BuildContext context) {
    final rc = context.rc;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final sw = app.nodeSw;
        final p = app.nodePkg;
        final connected = app.boxActive;
        return Section(
          title: tr('Node-Software'),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!connected)
              Text(tr('Keine Node verbunden. Verbinde die App mit der Node (WLAN, Kabel oder Bluetooth), dann kannst du sie hier aktualisieren.'),
                  style: TextStyle(fontSize: 12.5, color: rc.muted))
            else ...[
              KV(tr('Node'), app.box!.nodeId),
              KV(tr('Installiert'), sw == null
                  ? tr('älter als 1.12')
                  : '${(sw['package'] as String?)?.isNotEmpty == true ? sw['package'] : tr('unbekannt')} (lr2021d ${sw['lr2021d']})'),
              if (p != null) KV(tr('Verfügbar'), p.version, color: app.nodeUpdateNewer ? rc.ok : null),
            ],
            if (app.nodeUpdStatus.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(app.nodeUpdStatus, style: TextStyle(fontSize: 12.5, color: rc.muted)),
              ),
            if (app.nodeUpdProgress != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: LinearProgressIndicator(value: app.nodeUpdProgress, color: rc.hf, backgroundColor: rc.panelHi),
              ),
            const SizedBox(height: 8),
            if (Plat.web)
              Text(tr('In der Web-App geht das nicht (kein Internet im Node-WLAN). Nimm die App auf Handy oder PC, oder die Web-Oberfläche der Node.'),
                  style: TextStyle(fontSize: 12.5, color: rc.muted))
            else
              Wrap(spacing: 8, runSpacing: 8, children: [
                OutlinedButton.icon(
                  onPressed: app.nodeUpdBusy ? null : () => app.checkNodeUpdate(),
                  icon: const Icon(Icons.refresh, size: 18),
                  label: Text(tr('Jetzt suchen')),
                ),
                if (connected)
                  FilledButton.icon(
                    onPressed: app.nodeUpdBusy || !app.nodeCanUpdate
                        ? null
                        : () async {
                            final again = p != null && !app.nodeUpdateNewer;
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: Text(tr('Node aktualisieren?')),
                                content: Text((again ? tr('Die Node hat diese Version schon. Trotzdem neu einspielen?') + '\n\n' : '') +
                                    tr('Die App lädt die neueste Node-Software von GitHub (Internet nötig) und überträgt sie zur Node. '
                                        'Über Bluetooth dauert das einige Minuten. Die Node spielt sie ein und startet ihren Dienst neu – '
                                        'laufende Dateiübertragungen werden dabei unterbrochen. Die alte Version bleibt als Sicherung.')),
                                actions: [
                                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Abbrechen'))),
                                  FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Aktualisieren'))),
                                ],
                              ),
                            );
                            if (ok != true) return;
                            final err = await app.updateNode();
                            if (context.mounted) toast(context, err ?? app.nodeUpdStatus, error: err != null);
                          },
                    icon: const Icon(Icons.system_update_alt, size: 18),
                    label: Text(p != null && app.nodeUpdateNewer ? tr('Node auf {0} aktualisieren', [p.version]) : tr('Node aktualisieren')),
                  ),
              ]),
            if (connected && !app.nodeCanUpdate)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text(tr('Diese Node ist noch zu alt dafür: einmal das Paket über die Web-Oberfläche einspielen (http://10.42.0.1, „Update“), danach geht es hier.'),
                    style: TextStyle(fontSize: 12, color: rc.warn)),
              ),
          ]),
        );
      },
    );
  }
}

class _AprsSection extends StatelessWidget {
  const _AprsSection();

  @override
  Widget build(BuildContext context) {
    final st = app.settings;
    final rc = context.rc;
    void set(VoidCallback f) {
      f();
      app.changed(save: true);
    }

    final blk = app.aprsTxBlocker;
    return Section(
      title: tr('LoRa-APRS'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(
            tr('APRS für Funkamateure auf 433,775 MHz (SF12, 125 kHz). Einschalten unter Funk → ESP32 B → Betriebsart „LoRa-APRS“. Stationen erscheinen auf der Karte und in der Knotenliste, Nachrichten im Chat „APRS“.'),
            style: TextStyle(color: rc.muted, fontSize: 12)),
        if (blk != null)
          Padding(padding: const EdgeInsets.only(top: 6), child: Text(blk, style: TextStyle(color: rc.warn, fontSize: 12))),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: DropdownButtonFormField<int>(
              value: st.aprsSsid.clamp(0, 15),
              decoration: InputDecoration(labelText: tr('SSID'), helperText: app.aprsCall.isEmpty ? null : app.aprsCall),
              items: [for (var i = 0; i <= 15; i++) DropdownMenuItem(value: i, child: Text(i == 0 ? tr('ohne') : '-$i'))],
              onChanged: (v) => set(() => st.aprsSsid = v ?? 0),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: DropdownButtonFormField<String>(
              value: const ['/-', '/>', '/[', '/#', '/&', '/y'].contains(st.aprsSym) ? st.aprsSym : '/-',
              decoration: InputDecoration(labelText: tr('Symbol')),
              items: [
                DropdownMenuItem(value: '/-', child: Text(tr('Haus'))),
                DropdownMenuItem(value: '/>', child: Text(tr('Auto'))),
                DropdownMenuItem(value: '/[', child: Text(tr('Fußgänger'))),
                DropdownMenuItem(value: '/y', child: Text(tr('Yagi/Funkstation'))),
                DropdownMenuItem(value: '/#', child: Text(tr('Digipeater'))),
                DropdownMenuItem(value: '/&', child: Text(tr('Gateway'))),
              ],
              onChanged: (v) => set(() => st.aprsSym = v ?? '/-'),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        TextFormField(
          initialValue: st.aprsComment,
          maxLength: 40,
          decoration: InputDecoration(labelText: tr('Kommentar in der Bake')),
          onChanged: (v) => set(() => st.aprsComment = v.replaceAll(RegExp(r'[|~]'), '')),
        ),
        DropdownButtonFormField<int>(
          value: const [0, 10, 20, 30, 60].contains(st.aprsBeaconMin) ? st.aprsBeaconMin : 30,
          decoration: InputDecoration(labelText: tr('Positionsbake')),
          items: [
            DropdownMenuItem(value: 0, child: Text(tr('aus'))),
            DropdownMenuItem(value: 10, child: Text(tr('alle 10 min'))),
            DropdownMenuItem(value: 20, child: Text(tr('alle 20 min'))),
            DropdownMenuItem(value: 30, child: Text(tr('alle 30 min'))),
            DropdownMenuItem(value: 60, child: Text(tr('jede Stunde'))),
          ],
          onChanged: (v) => set(() => st.aprsBeaconMin = v ?? 30),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('Digipeater (WIDE1-1)')),
          subtitle: Text(tr('Pakete mit WIDE1-1 im Pfad einmal weitersenden ({0} bisher).', [app.aprsDigied])),
          value: st.aprsDigi,
          onChanged: (v) => set(() => st.aprsDigi = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(tr('iGate (ins Internet)')),
          subtitle: Text(app.igateStatus.isNotEmpty
              ? '${app.igateStatus} · ${tr('{0} gemeldet', [app.aprsGated])}'
              : tr('Empfangene Pakete an APRS-IS melden (aprs.fi). Braucht Internet auf diesem Gerät.')),
          value: st.aprsIgate,
          onChanged: (v) => set(() => st.aprsIgate = v),
        ),
      ]),
    );
  }
}
