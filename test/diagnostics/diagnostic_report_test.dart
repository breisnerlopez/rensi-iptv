import 'dart:io';

import 'dart:ui';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_report.dart';
import 'package:rensi_iptv/diagnostics/list_stats.dart';
import 'package:rensi_iptv/diagnostics/playback_recorder.dart';
import 'package:rensi_iptv/diagnostics/sensitive_mask.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';

import '../helpers/test_database.dart';

const deviceFixture = <String, Object?>{
  'manufacturer': 'Hisense',
  'model': 'Smart TV',
  'platform': 'merak',
  'hardware': 'mt5896',
  'release': '12',
  'sdk': 31,
  'abis': ['armeabi-v7a', 'armeabi'],
  'process64': false,
  'cores': 4,
  'memory': {
    'total': 2400000000, 'available': 150000000, 'low': true, 'appPss': 1, //
  },
  'display': {
    'mode': {'w': 3840, 'h': 2160, 'hz': 59.94},
    'modes': [
      {'w': 3840, 'h': 2160, 'hz': 59.94},
      {'w': 3840, 'h': 2160, 'hz': 23.976},
    ],
    'uiWidth': 1920, 'uiHeight': 1080, 'densityDpi': 320,
    'hdr': ['HDR10', 'HLG'], //
  },
  'codecs': [
    {
      'name': 'c2.mtk.hevc', 'mime': 'video/hevc', 'hardware': true,
      'maxW': 4096, 'maxH': 2176, //
    },
    {
      'name': 'c2.android.vp9',
      'mime': 'video/x-vnd.on2.vp9',
      'hardware': false,
    },
  ],
  'storage': {'free': 200000000, 'total': 8000000000},
  'network': {'transport': 'wifi', 'validated': true, 'linkDownKbps': 120000},
};

void main() {
  test('el diagnóstico no lee mpv en el hilo de la interfaz', () {
    // `getProperty` es síncrona: con el decodificador atascado, ANR.
    for (final f in Directory('lib/diagnostics').listSync(recursive: true)) {
      if (f is! File) continue;
      expect(
        f.readAsStringSync(),
        isNot(matches(RegExp(r'\.getProperty\('))),
        reason: f.path,
      );
    }
  });

  late AppLocalizations loc;
  final now = DateTime(2026, 12, 31, 12);
  setUpAll(() async {
    await initializeDateFormatting('es');
    loc = await AppLocalizations.delegate.load(const Locale('es'));
  });

  DiagnosticData data() => DiagnosticData(
    device: deviceFixture,
    lists: [
      ListStats(
        id: '1',
        name: 'Proveedor Secreto',
        type: PlaylistType.xtream,
        movies: 40000,
        series: 5000,
        channels: 2900,
        status: 'Active',
        maxConnections: '1',
        expires: DateTime(2026, 12, 1),
      ),
    ],
    exits: [
      ExitRecord(
        reason: 5,
        time: DateTime(2026, 12, 31, 10),
        description: 'crash en http://h.example/live/u/p/1.ts',
      ),
    ],
    playback: PlaybackSummary(startedAt: now)
      ..seconds = 60
      ..rebuffers = 4
      ..props.addAll({
        'video-params/w': '1920', 'video-params/h': '1080',
        'estimated-vf-fps': '23.976', 'frame-drop-count': '100',
        'hwdec-current': 'mediacodec', 'current-vo': 'mediacodec_embed', //
        'rensi-output': 'plano (auto)',
      }),
  );

  String valueOf(DiagnosticReport r, DiagSection s, String label) =>
      r.rows(s).firstWhere((x) => x.label == label).value;

  test('señala lo que explica un problema', () {
    final found = DiagnosticReport(data(), loc, now: now).findings();
    expect(found, [
      contains('se cerró por un error'),
      contains('espacio libre'),
      contains('memoria libre'),
      contains('ha caducado'),
      contains('100'),
      contains('4 veces'),
    ]);
    expect(DiagnosticReport(const DiagnosticData(), loc).findings(), isEmpty);
  });

  test('datos del aparato, la pantalla y el vídeo', () {
    final r = DiagnosticReport(data(), loc, now: now);
    expect(valueOf(r, DiagSection.device, loc.dia_chip), 'merak · mt5896');
    expect(
      valueOf(r, DiagSection.video, loc.dia_screen_mode),
      '3840×2160 59,9 Hz',
    );
    expect(valueOf(r, DiagSection.video, 'HDR'), 'HDR10 · HLG');
    expect(valueOf(r, DiagSection.video, 'HEVC'), 'Por hardware · 4096×2176');
    expect(valueOf(r, DiagSection.video, 'VP9'), loc.dia_codec_software);
    expect(valueOf(r, DiagSection.video, 'AV1'), loc.dia_codec_none);
    expect(
      valueOf(r, DiagSection.video, loc.dia_decoder_used),
      'mediacodec · mediacodec_embed',
    );
    expect(valueOf(r, DiagSection.video, loc.son_output_used), 'plano (auto)');
    expect(
      valueOf(r, DiagSection.lists, loc.dia_list_content),
      '40.000 películas · 5.000 series · 2.900 canales',
    );
  });

  test('el informe exportado no lleva nombres, servidores ni claves', () {
    final mask = SensitiveMask()..learn(name: 'Proveedor Secreto');
    final text = DiagnosticReport(data(), loc, now: now).toText(
      mask,
      log: [
        LogEntry(
          now,
          LogLevel.error,
          'player',
          'Proveedor Secreto: http://h.example/live/usuario/clave/1.ts',
        ),
      ],
    );
    for (final secret in [
      'Secreto', 'h.example', 'usuario/', 'clave/', //
    ]) {
      expect(text, isNot(contains(secret)), reason: secret);
    }
    for (final useful in [
      'mt5896', 'CRASH_NATIVE', 'mediacodec_embed', '! ', //
    ]) {
      expect(text, contains(useful));
    }
  });

  test('el informe de GitHub cabe en un QR y no lleva datos de listas', () {
    final uri = DiagnosticReport(
      data(),
      loc,
      now: now,
    ).githubIssue(SensitiveMask()..learn(name: 'Proveedor Secreto'));
    expect(
      '$uri',
      startsWith('https://github.com/breisnerlopez/rensi-iptv/issues/new?'),
    );
    expect('$uri'.length, lessThan(1500));
    expect(uri.queryParameters['labels'], 'crash-report');
    expect(uri.queryParameters['body'], contains('Hisense'));
    expect('$uri', isNot(contains('Secreto')));
  });

  test('el informe exportado lleva lo apuntado en los canales en directo', () {
    const lines = '2027-01-01 21:03:05.120 descartes vo=+3 dec=+0 tarde=+1\n'
        '2027-01-01 21:03:07.300 bufer_vacio cache=0.0 espera=no';
    final text = DiagnosticReport(
            const DiagnosticData(liveLog: lines), loc)
        .toText(SensitiveMask());
    expect(text, contains('## RENSI_LIVE\n$lines'));
    expect(DiagnosticReport(const DiagnosticData(), loc).toText(SensitiveMask()),
        isNot(contains('RENSI_LIVE')));
  });

  test('vale con el aparato mudo (escritorio, canal ausente)', () {
    final r = DiagnosticReport(const DiagnosticData(), loc);
    for (final s in DiagSection.values) {
      r.rows(s);
    }
    expect(r.toText(SensitiveMask()), contains('Diagnóstico'));
  });

  test('la última reproducción se guarda y se recupera', () {
    final p = data().playback!;
    final back = PlaybackSummary.fromJson(p.toJson());
    expect(back.resolution, '1920×1080');
    expect(back.droppedFrames, 100);
    expect(back.rebuffers, 4);
  });

  test('recuentos de una lista leídos de la base de datos', () async {
    final db = createTestDatabase();
    addTearDown(db.close);
    final p = Playlist(
      id: 'p1',
      name: 'L',
      type: PlaylistType.xtream,
      url: 'http://h.example:80',
      username: 'u',
      password: 'c',
      createdAt: now,
    );
    await db.insertPlaylist(p);
    final reader = ListStatsReader(db);
    expect((await reader.read(p)).isEmpty, isTrue);
    expect(await reader.sampleUrl(p), isNull);
    await db.customInsert(
      'INSERT INTO vod_streams (stream_id, name, stream_icon, category_id, '
      "rating, rating5based, container_extension, playlist_id) "
      "VALUES ('7','x','','1','',0,'mkv',?)",
      variables: [Variable.withString('p1')],
    );
    final stats = await reader.read(p);
    expect(stats.movies, 1);
    expect(stats.series, 0);
    expect(stats.channels, 0);
    expect('${await reader.sampleUrl(p)}', 'http://h.example/movie/u/c/7.mkv');
  });
}
