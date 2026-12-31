import 'package:flutter/foundation.dart';

/// Archivo («catch-up») de un canal M3U: cuántos días guarda y cómo se pide.
///
/// Las listas lo anuncian con varios dialectos (`catchup`, `catchup-type`,
/// `catchup-days`, `catchup-source`, `timeshift`, `tvg-rec`). El esquema solo
/// tiene la columna `tvg_rec`, que casi siempre llega vacía: ahí se guarda todo
/// como `días;tipo;plantilla`. Un `tvg-rec` a secas («7») es un caso válido de
/// ese mismo formato, así que las filas antiguas se siguen leyendo.
///
/// Un cuarto campo opcional, siempre al final y con marca, lleva el número del
/// canal (`tvg-chno`): `7;shift;;#12`, o `0;;;#12` sin archivo. Con marca porque
/// la plantilla puede contener `;`.
@immutable
class M3uCatchup {
  const M3uCatchup(this.days, {this.type = '', this.source = ''});

  final int days;

  /// `default`, `append`, `shift`, `flussonic`, `xc`… Vacío = por la dirección.
  final String type;
  final String source;

  /// Días que se suponen cuando la lista dice que hay archivo pero no cuánto.
  static const int _unknownDays = 3;

  static final Map<String, RegExp> _attribute = {
    for (final a in const [
      'catchup', 'catchup-type', 'catchup-days', 'catchup-source', //
      'timeshift', 'tvg-rec',
    ])
      a: RegExp('(?:^|\\s)$a="([^"]*)"', caseSensitive: false),
  };

  static final RegExp _numberAttribute = RegExp(
      r'(?:^|\s)(?:tvg-chno|channel-number)="\s*(\d{1,6})\s*"',
      caseSensitive: false);
  static final RegExp _numberField = RegExp(r';#(\d+)$');

  /// Número de canal guardado en `tvg_rec`; null si la lista no lo trae o la
  /// fila es anterior a este campo.
  static int? numberOf(String? stored) => stored == null
      ? null
      : int.tryParse(_numberField.firstMatch(stored)?.group(1) ?? '');

  /// [numberOf] en SQL, para ordenar y buscar sin traer las filas.
  static const String numberSql =
      "CASE WHEN rtrim(tvg_rec, '0123456789') LIKE '%;#' THEN "
      "CAST(substr(tvg_rec, length(rtrim(tvg_rec, '0123456789')) + 1) "
      'AS INTEGER) END';

  /// Todo lo que se guarda en `tvg_rec`: archivo y número. Sin número, el
  /// formato es el de siempre.
  static String? encodeAll(String attributes) {
    final archive = encode(attributes);
    final number =
        int.tryParse(_numberAttribute.firstMatch(attributes)?.group(1) ?? '');
    if (number == null || number <= 0) return archive;
    final fields = archive == null || archive.isEmpty
        ? '0;;'
        : archive.contains(';')
            ? archive
            : '$archive;;';
    return '$fields;#$number';
  }

  /// El archivo que se guarda en `tvg_rec` a partir de los atributos de `#EXTINF`; null
  /// si el canal no tiene archivo.
  static String? encode(String attributes) {
    if (!attributes.contains('catchup') &&
        !attributes.contains('timeshift') &&
        !attributes.contains('tvg-rec')) {
      return null;
    }
    String? get(String a) =>
        _attribute[a]!.firstMatch(attributes)?.group(1)?.trim();

    final type =
        (get('catchup') ?? get('catchup-type') ?? '').toLowerCase();
    if (const {'none', 'disabled', 'false', '0'}.contains(type)) return null;
    final source = get('catchup-source') ?? '';
    var days = 0;
    for (final a in const ['catchup-days', 'timeshift', 'tvg-rec']) {
      days = int.tryParse(get(a) ?? '') ?? 0;
      if (days > 0) break;
    }
    if (days <= 0) {
      if (type.isEmpty && source.isEmpty) return get('tvg-rec');
      days = _unknownDays;
    }
    return type.isEmpty && source.isEmpty ? '$days' : '$days;$type;$source';
  }

  static M3uCatchup? decode(String? stored) {
    if (stored == null || stored.isEmpty) return null;
    stored = stored.replaceFirst(_numberField, '');
    final a = stored.indexOf(';');
    if (a < 0) {
      final days = int.tryParse(stored.trim()) ?? 0;
      return days > 0 ? M3uCatchup(days) : null;
    }
    final b = stored.indexOf(';', a + 1);
    final days = int.tryParse(stored.substring(0, a)) ?? 0;
    if (days <= 0 || b < 0) return null;
    return M3uCatchup(days,
        type: stored.substring(a + 1, b), source: stored.substring(b + 1));
  }

  static final RegExp _xc = RegExp(
      r'^(https?://[^/]+)/(?:live/)?([^/]+)/([^/]+)/(\d+)(\.m3u8|\.ts)?(\?.*)?$');
  static final RegExp _flussonic =
      RegExp(r'^(https?://[^/]+/.*?/?)([^/]*)(mpegts|\.m3u8)(\?.+)?$');

  /// Dirección de lo que se emitió en [live] desde [start], durante [length].
  /// Null si ese canal no se puede pedir hacia atrás.
  String? url(String live, DateTime start, Duration length, {DateTime? now}) {
    final at = now ?? DateTime.now();
    String fill(String t) => _fill(t, start, length, at);
    switch (type) {
      case 'default':
        return source.isEmpty ? _shift(live, fill) : _absolute(live, fill(source));
      case 'append':
        if (source.isEmpty) return _shift(live, fill);
        final tail = fill(source);
        return live.contains('?') && tail.startsWith('?')
            ? '$live&${tail.substring(1)}'
            : '$live$tail';
      case 'shift' || 'timeshift':
        return _shift(live, fill);
      case 'flussonic' || 'flussonic-hls' || 'flussonic-ts' || 'fs':
        return _flussonicUrl(live, fill);
      case 'xc':
        return _xcUrl(live, fill);
      case 'vod':
        return source.isEmpty ? null : _absolute(live, fill(source));
      default:
        if (source.isNotEmpty) return _absolute(live, fill(source));
        return _xcUrl(live, fill) ?? _shift(live, fill);
    }
  }

  static String _absolute(String live, String target) =>
      target.startsWith('?') || target.startsWith('&')
          ? '$live$target'
          : target;

  static String _shift(String live, String Function(String) fill) =>
      '$live${live.contains('?') ? '&' : '?'}${fill('utc={utc}&lutc={lutc}')}';

  static String? _xcUrl(String live, String Function(String) fill) {
    final m = _xc.firstMatch(live);
    if (m == null) return null;
    return '${m[1]}/timeshift/${m[2]}/${m[3]}/'
        '${fill('{duration:60}/{Y}-{m}-{d}:{H}-{M}')}/${m[4]}${m[5] ?? '.ts'}';
  }

  static String? _flussonicUrl(String live, String Function(String) fill) {
    final m = _flussonic.firstMatch(live);
    if (m == null) return null;
    final base = m[1]!, name = m[2]!, tail = m[4] ?? '';
    if (m[3] == 'mpegts') {
      return fill('${base}timeshift_abs-{utc}.ts$tail');
    }
    return name == 'index' || name.isEmpty
        ? fill('${base}timeshift_rel-{offset:1}.m3u8$tail')
        : fill('$base$name-timeshift_rel-{offset:1}.m3u8$tail');
  }

  static final RegExp _token = RegExp(r'\$?\{([^}]+)\}');

  /// Rellena `{utc}`, `${start}`, `{duration:60}`, `{Y}`… Lo que no se conoce se
  /// deja como está.
  static String _fill(
      String template, DateTime start, Duration length, DateTime now) {
    final from = start.millisecondsSinceEpoch ~/ 1000;
    final seconds = length.inSeconds < 60 ? 60 : length.inSeconds;
    final current = now.millisecondsSinceEpoch ~/ 1000;
    final local = start.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    String? date(String format, DateTime t) {
      final out = format.replaceAllMapped(
          RegExp('[YmdHMS]'),
          (m) => switch (m[0]) {
                'Y' => '${t.year}',
                'm' => two(t.month),
                'd' => two(t.day),
                'H' => two(t.hour),
                'M' => two(t.minute),
                _ => two(t.second),
              });
      return out == format ? null : out;
    }

    return template.replaceAllMapped(_token, (m) {
      final whole = m[1]!;
      final colon = whole.indexOf(':');
      final name = colon < 0 ? whole : whole.substring(0, colon);
      final arg = colon < 0 ? '' : whole.substring(colon + 1);
      String number(int value) {
        final by = int.tryParse(arg);
        return by != null && by > 0
            ? '${value ~/ by}'
            : arg.isEmpty
                ? '$value'
                : date(arg,
                        DateTime.fromMillisecondsSinceEpoch(value * 1000)) ??
                    '$value';
      }

      return switch (name) {
        'utc' || 'start' => number(from),
        'utcend' || 'end' => number(from + seconds),
        'lutc' || 'now' || 'timestamp' => number(current),
        'duration' => number(seconds),
        'offset' => number(current - from),
        'Y' || 'm' || 'd' || 'H' || 'M' || 'S' => date(name, local)!,
        _ => m[0]!,
      };
    });
  }
}
