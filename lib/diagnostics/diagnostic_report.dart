import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/list_stats.dart';
import 'package:rensi_iptv/diagnostics/network_check.dart';
import 'package:rensi_iptv/diagnostics/playback_recorder.dart';
import 'package:rensi_iptv/diagnostics/sensitive_mask.dart';
import 'package:rensi_iptv/diagnostics/storage_report.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/update/app_version.dart';

/// Todo lo que sabe la pantalla de Diagnóstico en un momento dado.
@immutable
class DiagnosticData {
  const DiagnosticData({
    this.app,
    this.device = const {},
    this.playback,
    this.decoderPreference = 'auto',
    this.lists = const [],
    this.storage,
    this.exits = const [],
    this.network,
    this.nativeLog = '',
    this.liveLog = '',
    this.responses = const [],
  });

  final InstalledApp? app;

  /// Respuesta de `DeviceReport.kt`.
  final Map<String, Object?> device;
  final PlaybackSummary? playback;
  final String decoderPreference;
  final List<ListStats> lists;
  final StorageReport? storage;
  final List<ExitRecord> exits;
  final NetworkCheckResult? network;
  final String nativeLog;

  /// Lo apuntado en los canales en directo (`LiveEvents`).
  final String liveLog;

  /// Lo que contestó el proveedor cuando no contestó vídeo, ya enmascarado.
  final List<ProviderResponse> responses;

  Map<String, Object?> section(String key) => switch (device[key]) {
    final Map<String, Object?> m => m,
    _ => const {},
  };

  List<Object?> list(Map<String, Object?> from, String key) =>
      switch (from[key]) {
        final List<Object?> l => l,
        _ => const [],
      };
}

/// Una línea del diagnóstico. [bad] la resalta: es lo que hay que mirar.
@immutable
class DiagRow {
  const DiagRow(
    this.label,
    this.value, {
    this.bad = false,
    this.private = false,
  });
  final String label, value;
  final bool bad;

  /// Se ve en la pantalla del aparato, pero no sale en el informe.
  final bool private;
}

enum DiagSection {
  summary,
  device,
  video,
  network,
  provider,
  lists,
  storage,
  exits,
}

/// Convierte [DiagnosticData] en las líneas que se ven y en el texto que se
/// exporta. Los dos salen de aquí, así que siempre dicen lo mismo.
class DiagnosticReport {
  DiagnosticReport(this.data, this.loc, {DateTime? now})
    : now = now ?? DateTime.now();

  final DiagnosticData data;
  final AppLocalizations loc;
  final DateTime now;

  late final _number = NumberFormat.decimalPattern(loc.localeName);
  late final _decimalSign = _number.symbols.DECIMAL_SEP;
  late final _dateTime = DateFormat.yMd(loc.localeName).add_Hm();
  late final _date = DateFormat.yMd(loc.localeName);

  String bytes(Object? v) =>
      v is num ? formatBytes(v.toInt(), decimal: _decimalSign) : '—';
  String number(num? v) => v == null ? '—' : _number.format(v);
  String dateTime(DateTime? d) => d == null ? '—' : _dateTime.format(d);
  String _oneDecimal(num v) =>
      v.toStringAsFixed(1).replaceAll('.', _decimalSign);
  static String _join(Iterable<Object?> parts) =>
      parts.where((p) => p != null && '$p'.trim().isNotEmpty).join(' · ');
  String _yesNo(Object? v) => v == true ? loc.dia_yes : loc.dia_no;

  String title(DiagSection s) => switch (s) {
    DiagSection.summary => loc.dia_sec_summary,
    DiagSection.device => loc.dia_sec_device,
    DiagSection.video => loc.dia_sec_video,
    DiagSection.network => loc.dia_sec_network,
    DiagSection.provider => loc.res_section,
    DiagSection.lists => loc.dia_sec_lists,
    DiagSection.storage => loc.dia_sec_storage,
    DiagSection.exits => loc.dia_sec_exits,
  };

  List<DiagRow> rows(DiagSection s) => switch (s) {
    DiagSection.summary => _summary(),
    DiagSection.device => _device(),
    DiagSection.video => _video(),
    DiagSection.network => _network(),
    DiagSection.provider => _provider(),
    DiagSection.lists => _lists(),
    DiagSection.storage => _storage(),
    DiagSection.exits => _exits(),
  };

  String get appVersion {
    final a = data.app;
    return a == null ? '—' : '${a.version} (${a.build})${a.isQa ? ' QA' : ''}';
  }

  String get deviceName =>
      _join([data.device['manufacturer'], data.device['model']]);

  String get _android => data.device['release'] == null
      ? '—'
      : '${data.device['release']} (API ${data.device['sdk']})';

  /// Lo que probablemente explique un problema, en una frase cada cosa.
  List<String> findings() {
    final storage = data.section('storage');
    final memory = data.section('memory');
    final free = storage['free'], available = memory['available'];
    final p = data.playback;
    final crash = data.exits.where((e) => e.isCrash).firstOrNull;
    final dropped = p?.droppedFrames ?? 0;
    return [
      if (crash != null && now.difference(crash.time) < const Duration(days: 7))
        loc.dia_find_crash(dateTime(crash.time)),
      if (free is num && free < 300 * 1000 * 1000)
        loc.dia_find_storage(bytes(free)),
      if (memory['low'] == true && available is num)
        loc.dia_find_memory(bytes(available)),
      if (data.section('network')['transport'] == 'none') loc.dia_find_offline,
      for (final l in data.lists) ...[
        if (l.isExpired(now)) loc.dia_find_expired(l.name),
        if (l.isEmpty) loc.dia_find_empty(l.name),
      ],
      if (p != null && p.seconds >= 30 && dropped > p.seconds)
        loc.dia_find_dropped(number(dropped)),
      if (p != null && p.rebuffers >= 3) loc.dia_find_rebuffers(p.rebuffers),
      if (data.network?.verdict == SpeedVerdict.slow) loc.dia_find_slow,
    ];
  }

  List<DiagRow> _summary() {
    final found = findings();
    return [
      if (found.isEmpty)
        DiagRow(loc.dia_status, loc.dia_no_problems)
      else
        for (final f in found) DiagRow(loc.dia_attention, f, bad: true),
      DiagRow('Rensi IPTV', appVersion),
      if (deviceName.isNotEmpty) DiagRow(loc.dia_model, deviceName),
      DiagRow('Android', _android),
      if (data.section('app')['lastUpdate'] case final num t)
        DiagRow(
          loc.dia_installed_on,
          dateTime(DateTime.fromMillisecondsSinceEpoch(t.toInt())),
        ),
      DiagRow(
        loc.dia_recent_errors,
        number(DiagnosticLog.instance.errors.length),
      ),
    ];
  }

  List<DiagRow> _device() {
    final d = data.device, m = data.section('memory');
    if (d.isEmpty) return [DiagRow(loc.dia_sec_device, loc.dia_unavailable)];
    return [
      DiagRow(loc.dia_model, deviceName),
      DiagRow(loc.dia_chip, _join([d['soc'], d['platform'], d['hardware']])),
      DiagRow('Android', _join([_android, d['securityPatch']])),
      DiagRow('ABI', _join(data.list(d, 'abis'))),
      DiagRow(loc.dia_process, d['process64'] == true ? '64 bit' : '32 bit'),
      DiagRow(loc.dia_cores, '${d['cores'] ?? '—'}'),
      DiagRow(loc.dia_memory_total, bytes(m['total'])),
      DiagRow(
        loc.dia_memory_free,
        bytes(m['available']),
        bad: m['low'] == true,
      ),
      DiagRow(loc.dia_memory_app, bytes(m['appPss'])),
      DiagRow(loc.dia_memory_low_device, _yesNo(m['lowRamDevice'])),
    ];
  }

  String _mode(Object? raw) {
    if (raw is! Map<String, Object?>) return '—';
    final hz = raw['hz'];
    return '${raw['w']}×${raw['h']} '
            '${hz is num ? '${_oneDecimal(hz)} Hz' : ''}'
        .trim();
  }

  static const _videoMimes = {
    'video/avc': 'H.264', 'video/hevc': 'HEVC', 'video/av01': 'AV1',
    'video/x-vnd.on2.vp9': 'VP9', 'video/mpeg2': 'MPEG-2',
    'video/mp4v-es': 'MPEG-4', 'video/wvc1': 'VC-1',
    'video/dolby-vision': 'Dolby Vision', //
  };

  List<DiagRow> _video() {
    final display = data.section('display');
    final p = data.playback;
    final props = p?.props ?? const <String, String>{};
    final dropped = p?.droppedFrames;
    final codecs = data
        .list(data.device, 'codecs')
        .whereType<Map<String, Object?>>();
    return [
      if (display.isNotEmpty) ...[
        DiagRow(loc.dia_screen_mode, _mode(display['mode'])),
        DiagRow(
          loc.dia_screen_modes,
          _join({for (final m in data.list(display, 'modes')) _mode(m)}),
        ),
        DiagRow(
          loc.dia_ui_size,
          '${display['uiWidth']}×${display['uiHeight']} · '
          '${display['densityDpi']} dpi',
        ),
        DiagRow(
          'HDR',
          data.list(display, 'hdr').isEmpty
              ? loc.dia_no
              : _join(data.list(display, 'hdr')),
        ),
      ],
      DiagRow(loc.dia_decoder_setting, switch (data.decoderPreference) {
        'auto' => loc.dia_decoder_auto,
        'hw_direct' => loc.dia_decoder_direct,
        'hw_copy' => loc.dia_decoder_copy,
        'software' => loc.dia_decoder_software,
        final other => other,
      }),
      if (p == null)
        DiagRow(loc.dia_last_playback, loc.dia_never_played)
      else ...[
        DiagRow(
          loc.dia_last_playback,
          _join([dateTime(p.startedAt), _duration(p.seconds)]),
        ),
        DiagRow(
          loc.dia_decoder_used,
          _join([props['hwdec-current'], props['current-vo']]),
        ),
        if (props['rensi-output'] case final output?)
          DiagRow(loc.son_output_used, output),
        DiagRow(
          loc.dia_video_stream,
          _join([
            p.resolution,
            if (p.fps != null) '${_oneDecimal(p.fps!)} fps',
            props['video-format'],
            props['video-params/pixelformat'],
          ]),
        ),
        DiagRow(
          loc.dia_audio_stream,
          _join([
            props['audio-codec-name'],
            if (props['audio-params/channel-count'] != null)
              '${props['audio-params/channel-count']}ch',
            props['current-ao'],
          ]),
        ),
        DiagRow(
          loc.dia_dropped,
          number(dropped),
          bad: p.seconds >= 30 && (dropped ?? 0) > p.seconds,
        ),
        DiagRow(
          loc.dia_start_time,
          p.firstFrameMs == null
              ? '—'
              : '${_oneDecimal(p.firstFrameMs! / 1000)} s',
        ),
        DiagRow(
          loc.dia_rebuffers,
          '${p.rebuffers} · ${_oneDecimal(p.rebufferMs / 1000)} s',
          bad: p.rebuffers >= 3,
        ),
        if (p.bufferSeconds != null)
          DiagRow(loc.dia_buffer, '${_oneDecimal(p.bufferSeconds!)} s'),
        if (p.errors > 0)
          DiagRow(loc.dia_playback_errors, number(p.errors), bad: true),
      ],
      for (final e in _videoMimes.entries)
        if (codecs.where((c) => c['mime'] == e.key).toList() case final found
            when codecs.isNotEmpty)
          DiagRow(e.value, _codec(found)),
      if (data.list(data.device, 'audioOutputs') case final out
          when out.isNotEmpty)
        DiagRow(loc.dia_audio_outputs, _join(out)),
    ];
  }

  String _codec(List<Map<String, Object?>> found) {
    if (found.isEmpty) return loc.dia_codec_none;
    final hw = found.where((c) => c['hardware'] == true).toList();
    if (hw.isEmpty) return loc.dia_codec_software;
    final best = hw.reduce(
      (a, b) => (a['maxW'] as num? ?? 0) >= (b['maxW'] as num? ?? 0) ? a : b,
    );
    return _join([
      loc.dia_codec_hardware,
      if (best['maxW'] != null) '${best['maxW']}×${best['maxH']}',
    ]);
  }

  String _duration(int seconds) {
    final d = Duration(seconds: seconds);
    return d.inHours > 0
        ? '${d.inHours} h ${d.inMinutes % 60} min'
        : d.inMinutes > 0
        ? '${d.inMinutes} min'
        : '$seconds s';
  }

  String speedText(NetworkCheckResult r) => switch (r.verdict) {
    SpeedVerdict.uhd => loc.dia_speed_uhd,
    SpeedVerdict.fullHd => loc.dia_speed_fhd,
    SpeedVerdict.hd => loc.dia_speed_hd,
    SpeedVerdict.sd => loc.dia_speed_sd,
    SpeedVerdict.slow => loc.dia_speed_slow,
    null => '—',
  };

  String failureText(String failure) => switch (failure) {
    'unreachable' => loc.dia_net_unreachable,
    'timeout' => loc.dia_net_timeout,
    'noList' => loc.dia_net_no_list,
    'playing' => loc.dia_net_playing,
    final f when f.startsWith('http ') => loc.dia_net_http(
      f.substring('http '.length),
    ),
    _ => loc.dia_net_failed,
  };

  List<DiagRow> _network() {
    final n = data.section('network');
    final r = data.network;
    final kbps = n['linkDownKbps'];
    return [
      if (n.isNotEmpty) ...[
        DiagRow(loc.dia_connection, switch (n['transport']) {
          'ethernet' => loc.dia_net_cable,
          'wifi' => 'Wi-Fi',
          'mobile' => loc.dia_net_mobile,
          'none' => loc.dia_net_none,
          _ => loc.dia_net_other,
        }, bad: n['transport'] == 'none'),
        if (n['transport'] != 'none') ...[
          DiagRow(
            loc.dia_internet,
            _yesNo(n['validated']),
            bad: n['validated'] == false,
          ),
          DiagRow('VPN', _yesNo(n['vpn'])),
          if (kbps is num && kbps > 0)
            DiagRow(
              loc.dia_link_speed,
              '${number((kbps / 1000).round())} Mb/s',
            ),
        ],
      ],
      if (r != null) ...[
        if (r.latencyMs != null)
          DiagRow(
            loc.dia_latency,
            '${r.latencyMs} ms (±${r.jitterMs ?? 0})',
            bad: r.latencyMs! > 300,
          ),
        if (r.mbps != null)
          DiagRow(
            loc.dia_speed,
            '${_oneDecimal(r.mbps!)} Mb/s · ${speedText(r)}',
            bad: r.verdict == SpeedVerdict.slow,
          ),
        if (r.failure != null)
          DiagRow(loc.dia_test_result, failureText(r.failure!), bad: true),
      ],
    ];
  }

  List<DiagRow> _lists() {
    if (data.lists.isEmpty) {
      return [DiagRow(loc.dia_sec_lists, loc.dia_lists_none)];
    }
    return [
      for (final (i, l) in data.lists.indexed) ...[
        DiagRow(loc.dia_list_n(i + 1), l.name, private: true),
        DiagRow(
          loc.dia_list_type(i + 1),
          l.type == PlaylistType.xtream ? 'Xtream' : 'M3U',
        ),
        DiagRow(
          loc.dia_list_content,
          loc.dia_list_counts(
            number(l.movies),
            number(l.series),
            number(l.channels),
          ),
          bad: l.isEmpty,
        ),
        DiagRow(loc.dia_list_synced, dateTime(l.lastSync)),
        if (l.status != null)
          DiagRow(
            loc.dia_list_account,
            _join([
              l.status,
              if (l.maxConnections != null)
                loc.dia_list_connections(
                  l.activeConnections ?? '0',
                  l.maxConnections!,
                ),
            ]),
            bad: l.status!.toLowerCase() != 'active',
          ),
        if (l.expires != null)
          DiagRow(
            loc.dia_list_expires,
            _date.format(l.expires!),
            bad: l.isExpired(now),
          ),
      ],
    ];
  }

  List<DiagRow> _storage() {
    final s = data.storage;
    final free = data.section('storage')['free'];
    return [
      if (free is num)
        DiagRow(
          loc.dia_storage_free,
          '${bytes(free)} / ${bytes(data.section('storage')['total'])}',
          bad: free < 300 * 1000 * 1000,
        ),
      if (s != null) ...[
        DiagRow(loc.dia_storage_images, bytes(s.images)),
        DiagRow(loc.dia_storage_tmdb, number(s.tmdbEntries)),
        DiagRow(loc.dia_storage_database, bytes(s.database)),
        DiagRow(loc.dia_storage_downloads, bytes(s.downloads)),
        DiagRow(loc.dia_storage_updates, bytes(s.updates)),
        DiagRow(loc.dia_storage_logs, bytes(s.logs)),
      ],
    ];
  }

  String exitText(ExitRecord e) => switch (e.reason) {
    3 => loc.dia_exit_memory,
    4 || 5 || 7 => loc.dia_exit_crash,
    6 => loc.dia_exit_anr,
    10 || 11 => loc.dia_exit_user,
    15 || 16 => loc.dia_exit_updated,
    1 => loc.dia_exit_normal,
    _ => loc.dia_exit_system,
  };

  /// De la más reciente a la más antigua: hora, código y tipo; después clase,
  /// tamaño, redirecciones (y si acabó en otro servidor), cabeceras y texto.
  List<DiagRow> _provider() => data.responses.isEmpty
      ? [DiagRow(loc.res_section, loc.res_none)]
      : [
          for (final r in data.responses.reversed)
            DiagRow(
              '${dateTime(r.at)} · ${r.status}'
              '${r.type.isEmpty ? '' : ' ${r.type}'}',
              _join([
                r.kind.name,
                if (r.times > 1) '×${r.times}',
                bytes(r.bytes),
                if (r.hops > 0) '3xx×${r.hops}${r.otherServer ? ' ≠' : ' ='}',
                for (final h in r.headers.entries) '${h.key}: ${h.value}',
                if (r.text.isNotEmpty) '«${r.text}»',
              ]),
              bad: true,
            ),
        ];

  List<DiagRow> _exits() => data.exits.isEmpty
      ? [DiagRow(loc.dia_sec_exits, loc.dia_exits_none)]
      : [
          for (final e in data.exits)
            DiagRow(
              dateTime(e.time),
              _join([exitText(e), e.name, if (e.pss > 0) bytes(e.pss)]),
              bad: e.isCrash || e.reason == 3,
            ),
        ];

  /// Informe completo en texto. Pasa entero por [mask] aunque el registro ya
  /// estuviera tachado: es lo último antes de salir del aparato.
  String toText(SensitiveMask mask, {List<LogEntry>? log}) {
    final out = StringBuffer()
      ..writeln('# Rensi IPTV — ${loc.dia_title}')
      ..writeln(now.toUtc().toIso8601String());
    for (final s in DiagSection.values) {
      out.writeln('\n## ${title(s)}');
      for (final r in rows(s)) {
        if (!r.private) {
          out.writeln('${r.bad ? '! ' : '  '}${r.label}: ${r.value}');
        }
      }
    }
    final traces = data.exits.where((e) => e.trace != null || e.isCrash);
    for (final e in traces) {
      out
        ..writeln('\n### ${e.name} ${e.time.toUtc().toIso8601String()}')
        ..writeln([e.description, e.trace].whereType<String>().join('\n'));
    }
    out.writeln('\n## ${loc.dia_sec_log}');
    for (final e in log ?? DiagnosticLog.instance.entries) {
      out.writeln(e.toText());
    }
    if (data.liveLog.trim().isNotEmpty) {
      out
        ..writeln('\n## RENSI_LIVE')
        ..writeln(data.liveLog.trim());
    }
    if (data.nativeLog.trim().isNotEmpty) {
      out
        ..writeln('\n## logcat RENSI_NATIVE')
        ..writeln(data.nativeLog.trim());
    }
    return mask(out);
  }

  /// Dirección que abre en GitHub un informe ya escrito, para el código QR. No
  /// envía nada: lo revisa y lo publica la persona desde su teléfono. Corto a
  /// propósito, porque un QR con más datos no se lee desde el sofá.
  Uri githubIssue(SensitiveMask mask) {
    final d = data.device;
    final p = data.playback;
    final crash = data.exits.where((e) => e.isCrash).firstOrNull;
    final error = DiagnosticLog.instance.errors.lastOrNull;
    String cut(String s, int n) => s.length <= n ? s : '${s.substring(0, n)}…';
    final body = StringBuffer()
      ..writeln('Rensi $appVersion')
      ..writeln(
        '$deviceName · Android $_android · '
        '${_join(data.list(d, 'abis').take(1))}',
      );
    if (p != null) {
      body.writeln(
        _join([
          p.props['hwdec-current'],
          p.props['current-vo'],
          p.resolution,
          p.props['video-format'],
        ]),
      );
    }
    if (crash != null) {
      body.writeln('${crash.name} ${crash.time.toUtc().toIso8601String()}');
    }
    if (error != null) {
      body.writeln(cut(error.message.split('\n').take(4).join('\n'), 280));
    }
    return Uri.https('github.com', '/breisnerlopez/rensi-iptv/issues/new', {
      'labels': 'crash-report',
      'title': crash == null ? 'Informe de Rensi' : 'Cierre: ${crash.name}',
      'body': cut(mask(body), 700),
    });
  }

  List<int> toBytes(SensitiveMask mask) => utf8.encode(toText(mask));
}
