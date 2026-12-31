import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:rensi_iptv/services/epg/epg_ingest.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/xmltv_parser.dart';
import 'package:sqlite3/open.dart';

/// La libsqlite3 del sistema. De nivel superior: también corre dentro de los
/// isolates de la guía.
void loadTestSqlite() => open.overrideFor(
    OperatingSystem.linux, () => DynamicLibrary.open('libsqlite3.so.0'));

/// 15-08-2026 12:00 UTC, a en punto.
final int noon = DateTime.utc(2026, 8, 15, 12).millisecondsSinceEpoch ~/ 1000;

String xmltvTime(int s, [String offset = '+0000']) {
  final t = DateTime.fromMillisecondsSinceEpoch(s * 1000, isUtc: true);
  String two(int n) => '$n'.padLeft(2, '0');
  return '${t.year}${two(t.month)}${two(t.day)}'
      '${two(t.hour)}${two(t.minute)}${two(t.second)} $offset';
}

XmltvText text(String s) {
  final t = XmltvText();
  utf8.encode(s).forEach(t.addByte);
  return t;
}

EpgChannelRef channel(int i, {String? name, String? guideId, int archive = 0}) =>
    EpgChannelRef(
      id: '$i',
      key: '$i',
      name: name ?? 'Canal $i HD',
      guideId: guideId ?? 'canal$i.es',
      archiveDays: archive,
      number: i,
    );

/// Una guía sintética escrita por trozos (nunca entera en memoria).
void writeXmltv(
  File file, {
  required int channels,
  required int from,
  required int hours,
  int minutes = 60,
  int descriptionLength = 200,
  String title = 'Programa',
}) {
  final out = file.openSync(mode: FileMode.write);
  final buffer = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8"?>\n'
        '<!DOCTYPE tv SYSTEM "xmltv.dtd">\n<tv generator-info-name="test">\n');
  for (var c = 1; c <= channels; c++) {
    buffer.write('  <channel id="canal$c.es"><display-name lang="es">'
        'Canal $c</display-name></channel>\n');
  }
  void flush() {
    out.writeStringSync(buffer.toString());
    buffer.clear();
  }

  final n = hours * 60 ~/ minutes;
  for (var c = 1; c <= channels; c++) {
    for (var i = 0; i < n; i++) {
      final start = from + i * minutes * 60;
      final d = 'Sinopsis $c-$i: '.padRight(descriptionLength, 'ñ');
      buffer.write('  <programme start="${xmltvTime(start)}" '
          'stop="${xmltvTime(start + minutes * 60)}" channel="canal$c.es">\n'
          '    <title lang="es">$title ${i % 40} &amp; m&#225;s</title>\n'
          '    <desc lang="es">$d</desc>\n  </programme>\n');
    }
    if (buffer.length > 256 * 1024) flush();
  }
  buffer.write('</tv>\n');
  flush();
  out.closeSync();
}

EpgIngestRequest ingestRequest(
  String db,
  String url,
  List<EpgChannelRef> channels, {
  EpgSourceConfig? source,
  Map<String, String> manual = const {},
  int retentionDays = 1,
  int futureDays = 7,
  int? now,
}) {
  final s = source ?? const EpgSourceConfig(id: 'xmltv', url: 'x');
  return EpgIngestRequest(
    databasePath: db,
    source: s,
    url: url,
    sources: [s],
    playlists: [EpgIngestPlaylist('pl', channels, manual)],
    retentionDays: retentionDays,
    futureDays: futureDays,
    now: now ?? noon,
    setup: loadTestSqlite,
  );
}
