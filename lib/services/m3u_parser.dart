import 'dart:async';
import 'dart:convert' show LineSplitter, utf8;
import 'dart:io' show File, HttpClient;
import 'package:rensi_iptv/models/content_type.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../models/m3u_item.dart';
import 'live/m3u_catchup.dart';
import '../utils/credential_scrubber.dart';

class M3uParseException implements Exception {
  final String code;
  final String? detail;

  /// [detail] is scrubbed on the way in: it is routinely the offending playlist
  /// URL, which for M3U carries `username=`/`password=`, and this exception is
  /// rendered on screen by the data-loader screens.
  M3uParseException(this.code, [String? detail])
      : detail = detail == null ? null : scrubCredentials(detail);

  @override
  String toString() =>
      detail == null ? 'M3uParseException($code)' : 'M3uParseException($code): $detail';
}

class M3uParser {
  static const int _maxResponseBytes = 50 * 1024 * 1024; // 50 MB cap
  static const _allowedSchemes = {'http', 'https'};

  static final RegExp _tvgIdRe = RegExp(r'tvg-id="(.*?)"');
  static final RegExp _tvgNameRe = RegExp(r'tvg-name="(.*?)"');
  static final RegExp _tvgLogoRe = RegExp(r'tvg-logo="(.*?)"');
  static final RegExp _tvgUrlRe = RegExp(r'tvg-url="(.*?)"');
  static final RegExp _tvgShiftRe = RegExp(r'tvg-shift="(.*?)"');
  static final RegExp _groupTitleRe = RegExp(r'group-title="(.*?)"');
  static final RegExp _userAgentRe = RegExp(r'user-agent="(.*?)"');

  static Future<List<M3uItem>> parseM3uFile(Map<String, String> params) async {
    return await M3uParser.parseFile(params['id']!, params['filePath']!);
  }

  static Future<List<M3uItem>> parseFile(
    String playlistId,
    String filePath,
  ) async {
    try {
      final file = File(filePath);
      final lines = file
          .openRead()
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      return await parseLines(playlistId, lines);
    } catch (e) {
      debugPrint('M3U file parse error: ${scrubCredentials(e)}');
      throw M3uParseException('m3u_file_read_failed', e.toString());
    }
  }

  /// `compute()` entry point for parsing an in-memory M3U buffer.
  ///
  /// Expects [params] with:
  ///   - `id`: the target playlist id (String)
  ///   - `bytes`: the raw file bytes (Uint8List)
  static Future<List<M3uItem>> parseM3uBytes(Map<String, Object> params) async {
    return M3uParser.parseBytes(
      params['id']! as String,
      params['bytes']! as Uint8List,
    );
  }

  /// Decode UTF-8 bytes (tolerating a BOM and malformed sequences) and
  /// parse them as M3U. Use this on Android/iOS when the picker returns
  /// the file content directly so we never have to open() a SAF path.
  static List<M3uItem> parseBytes(String playlistId, Uint8List bytes) {
    try {
      // Strip a leading UTF-8 BOM (EF BB BF) — common on M3Us exported
      // from Windows. utf8.decoder doesn't drop it on its own.
      Uint8List input = bytes;
      if (bytes.length >= 3 &&
          bytes[0] == 0xEF &&
          bytes[1] == 0xBB &&
          bytes[2] == 0xBF) {
        input = Uint8List.sublistView(bytes, 3);
      }
      final content = utf8.decode(input, allowMalformed: true);
      return parseM3u(playlistId, content);
    } catch (e) {
      debugPrint('M3U bytes parse error: ${scrubCredentials(e)}');
      throw M3uParseException('m3u_file_read_failed', e.toString());
    }
  }

  static Future<List<M3uItem>> parseM3uUrl(Map<String, String> params) async {
    return await M3uParser.parseUrl(params['id']!, params['url']!);
  }

  static Future<List<M3uItem>> parseUrl(String playlistId, String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !_allowedSchemes.contains(uri.scheme.toLowerCase())) {
      throw M3uParseException('m3u_url_invalid_scheme', url);
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..maxConnectionsPerHost = 4;

    try {
      final request = await client.getUrl(uri);
      final response = await request.close();

      if (response.statusCode != 200) {
        throw M3uParseException(
          'm3u_url_http_status',
          response.statusCode.toString(),
        );
      }

      final contentLength = response.contentLength;
      if (contentLength > 0 && contentLength > _maxResponseBytes) {
        throw M3uParseException(
          'm3u_url_response_too_large',
          contentLength.toString(),
        );
      }

      var received = 0;
      final lineStream = response
          .transform<List<int>>(
            StreamTransformer<List<int>, List<int>>.fromHandlers(
              handleData: (data, sink) {
                received += data.length;
                if (received > _maxResponseBytes) {
                  sink.addError(
                    M3uParseException(
                      'm3u_url_response_too_large',
                      received.toString(),
                    ),
                  );
                  sink.close();
                  return;
                }
                sink.add(data);
              },
            ),
          )
          .transform(utf8.decoder)
          .transform(const LineSplitter());
      return await parseLines(playlistId, lineStream);
    } on M3uParseException {
      rethrow;
    } catch (e) {
      debugPrint('M3U URL parse error: ${scrubCredentials(e)}');
      throw M3uParseException('m3u_url_fetch_failed', e.toString());
    } finally {
      client.close(force: true);
    }
  }

  static Map<String, List<M3uItem>> groupChannels(List<M3uItem> channels) {
    final grouped = <String, List<M3uItem>>{};

    for (final channel in channels) {
      final group = channel.groupTitle ?? 'Other';
      grouped.putIfAbsent(group, () => []).add(channel);
    }

    final sortedKeys = grouped.keys.toList()..sort();
    final sortedGrouped = <String, List<M3uItem>>{};

    for (final key in sortedKeys) {
      sortedGrouped[key] = grouped[key]!;
    }

    return sortedGrouped;
  }

  static List<M3uItem> parseM3u(String playlistId, String content) {
    return parseRawLines(playlistId, const LineSplitter().convert(content));
  }

  static Future<List<M3uItem>> parseLines(
    String playlistId,
    Stream<String> lines,
  ) async {
    final parser = _M3uLineParser(playlistId);
    await for (final line in lines) {
      parser.addLine(line);
    }
    return parser.items;
  }

  static List<M3uItem> parseRawLines(
    String playlistId,
    Iterable<String> lines,
  ) {
    final parser = _M3uLineParser(playlistId);
    for (final line in lines) {
      parser.addLine(line);
    }
    return parser.items;
  }

  static String? _extractTvgId(String line) =>
      _tvgIdRe.firstMatch(line)?.group(1);
  static String? _extractTvgName(String line) =>
      _tvgNameRe.firstMatch(line)?.group(1);
  static String? _extractTvgLogo(String line) =>
      _tvgLogoRe.firstMatch(line)?.group(1);
  static String? _extractTvgUrl(String line) =>
      _tvgUrlRe.firstMatch(line)?.group(1);
  static String? _extractTvgShift(String line) =>
      _tvgShiftRe.firstMatch(line)?.group(1);
  static String? _extractGroupTitle(String line) =>
      _groupTitleRe.firstMatch(line)?.group(1);
  static String? _extractUserAgent(String line) =>
      _userAgentRe.firstMatch(line)?.group(1);

  static final RegExp _videoFileRe = RegExp(
    r'\.(mkv|mp4|avi|mov|m4v|wmv|webm|mpe?g|divx|flv)$',
    caseSensitive: false,
  );

  static ContentType _detectContentType(String url, String? name) {
    final lowerUrl = url.toLowerCase();
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';

    // What an Xtream panel puts in the path, before looking at the whole
    // address: the host may well be called "movies" or "series".
    if (path.contains('/live/')) return ContentType.liveStream;
    if (path.contains('/series/')) return ContentType.series;
    if (path.contains('/movie/')) return ContentType.vod;

    if (lowerUrl.contains('movie')) {
      return ContentType.vod;
    } else if (lowerUrl.contains('series')) {
      return ContentType.series;
    } else if (_videoFileRe.hasMatch(path)) {
      // A plain file is not a channel, whatever server it is on.
      return SeriesParser.isEpisodeName(name)
          ? ContentType.series
          : ContentType.vod;
    } else {
      return ContentType.liveStream;
    }
  }
}

class _M3uLineParser {
  final String playlistId;
  final Uuid _uuid = Uuid();
  final List<M3uItem> items = [];
  Map<String, String?> _currentMeta = {};
  String? _currentName;

  /// Archivo declarado en la cabecera `#EXTM3U`: vale para los canales que no
  /// digan otra cosa.
  String _header = '';

  _M3uLineParser(this.playlistId);

  /// The comma before the name: the first one outside quotes, since a group may
  /// be called "Action, Drama". With the quotes unbalanced, just the first.
  static int _nameComma(String line) {
    var quoted = false;
    for (var i = 0; i < line.length; i++) {
      final c = line.codeUnitAt(i);
      if (c == 0x22) quoted = !quoted;
      if (c == 0x2c && !quoted) return i;
    }
    return line.indexOf(',');
  }

  void addLine(String rawLine) {
    final line = rawLine.trim();

    if (line.startsWith('#EXTM3U')) {
      _header = line.contains('catchup') ? line.substring(7) : '';
      return;
    }

    if (line.startsWith('#EXTINF')) {
      final commaIndex = _nameComma(line);
      final metadataPart = commaIndex != -1
          ? line.substring(0, commaIndex)
          : line;

      _currentName = commaIndex != -1
          ? line.substring(commaIndex + 1).trim()
          : null;

      _currentMeta = {
        'tvg-id': M3uParser._extractTvgId(metadataPart),
        'tvg-name': M3uParser._extractTvgName(metadataPart),
        'tvg-logo': M3uParser._extractTvgLogo(metadataPart),
        'tvg-url': M3uParser._extractTvgUrl(metadataPart),
        // Días, tipo y plantilla del archivo, sea cual sea el dialecto, y el
        // número del canal.
        'tvg-rec': M3uCatchup.encodeAll('$metadataPart $_header'),
        'tvg-shift': M3uParser._extractTvgShift(metadataPart),
        'group-title': M3uParser._extractGroupTitle(metadataPart),
        'user-agent': M3uParser._extractUserAgent(metadataPart),
        // It may also come in the line before.
        'group-name': _currentMeta['group-name'],
      };
      return;
    }

    if (line.startsWith('#EXTGRP:')) {
      _currentMeta['group-name'] = line.substring(8).trim();
      return;
    }

    if (line.isEmpty || line.startsWith('#')) return;

    final group = _currentMeta['group-title']?.trim() ?? '';
    items.add(
      M3uItem(
        id: _uuid.v4(),
        playlistId: playlistId,
        url: line,
        contentType: M3uParser._detectContentType(line, _currentName),
        name: _currentName,
        tvgId: _currentMeta['tvg-id'],
        tvgName: _currentMeta['tvg-name'],
        tvgLogo: _currentMeta['tvg-logo'],
        tvgUrl: _currentMeta['tvg-url'],
        tvgRec: _currentMeta['tvg-rec'],
        tvgShift: _currentMeta['tvg-shift'],
        // The other way of saying it. Categories are made from this one, and
        // with them what is hidden, locked or for adults.
        groupTitle: group.isEmpty
            ? _currentMeta['group-name']
            : _currentMeta['group-title'],
        groupName: _currentMeta['group-name'],
        userAgent: _currentMeta['user-agent'],
        referrer: null,
      ),
    );

    _currentMeta.clear();
    _currentName = null;
  }
}

class M3uTempSeries {
  final String name;
  final int seasonNumber;
  final int episodeNumber;
  final M3uItem m3uItem;

  M3uTempSeries(this.name, this.seasonNumber, this.episodeNumber, this.m3uItem);

  @override
  String toString() {
    return "$name $seasonNumber $episodeNumber";
  }
}

/// Recognises an episode by the name an M3U list gives it.
///
/// There is no standard: every provider writes it its own way, so these are the
/// ways seen in real lists, from the least to the most ambiguous.
class SeriesParser {
  /// What may stand between the parts: "S01E01", "S1 E1", "S01.E01",
  /// "T1 - E1", "S01, E01", "[S01][E01]".
  static const _sep = r'[\s._\-–—|:,;/()\[\]]*';

  /// Not in the middle of a word or a number ("Los4 E1", "1920x1080").
  static const _start = r'(?<![\p{L}\p{N}])';
  static const _end = r'(?!\p{N})';

  static const _seasonWords =
      r'(?:seasons?|temporadas?|temp|tempo|saisons?|staffel|stagione|sezon|'
      r'сезон|сез|الموسم|सीज़न|सीजन)';
  static const _episodeWords =
      r'(?:episodes?|episodios?|episódios?|épisodes?|episodi|capítulos?|'
      r'capitulos?|cap|epis|ep|folge|puntata|odcinek|bölüm|bolum|серия|сер|'
      r'эпизод|الحلقة|एपिसोड|e)';

  static RegExp _re(String pattern) =>
      RegExp(pattern, caseSensitive: false, unicode: true);

  /// Season and episode, in groups 1 and 2.
  static final List<RegExp> _full = [
    // S01E01, S1 E1, S01EP01, S01xE01, T1 E1, T01:E01, T1 Cap 1.
    _re('$_start[ST]$_sep(\\d{1,4})${_sep}x?$_sep'
        '(?:episodio|episode|capítulo|capitulo|cap|ep|e)$_sep(\\d{1,4})$_end'),
    // Season 1 Episode 1, Temporada 1 - Capítulo 1, Staffel 1 Folge 1.
    _re('$_start$_seasonWords$_sep(\\d{1,4})$_sep'
        '$_episodeWords$_sep(\\d{1,4})$_end'),
    // 1. Sezon 2. Bölüm, 1 сезон 2 серия, 1ª temporada 2º episodio.
    _re('$_start(\\d{1,3})(?:st|nd|rd|th|ª|º|а|я|-й)?$_sep$_seasonWords$_sep'
        '(\\d{1,4})(?:st|nd|rd|th|ª|º|а|я|-й)?$_sep$_episodeWords(?!\\p{L})'),
    // 第1季第2集.
    _re(r'第\s*(\d{1,3})\s*季\s*第?\s*(\d{1,4})\s*[集话話]'),
    // 1x01. Two digits at least: "4x4" is a car and "16x9" a screen.
    _re('$_start(\\d{1,2})\\s?[x×]\\s?(\\d{2,3})(?![\\p{L}\\p{N}])'),
  ];

  /// Only the episode, in group 1: "Capítulo 12", "Ep. 5", "E05". The usual
  /// for soap operas, which have a single season. A film may be called that
  /// too ("Episode IV", "Episode 4"), so it takes a list that says it is one.
  static final RegExp _episodeOnly = _re(
    '$_start(?:(?:episodes?|episodios?|episódios?|épisodes?|capítulos?|'
    'capitulos?|cap|ep|folge|bölüm|bolum|серия|الحلقة)$_sep(\\d{1,4})|'
    'e(\\d{2,4}))$_end',
  );

  /// Ends that separate the show from the number and are not part of its name.
  static final _tail = RegExp(r'[\s._\-–—|:,;/(\[]+$');
  static final _head = RegExp(r'^[\s._\-–—|:,;/)\]]+');

  static ({String name, int season, int episode})? _match(
    String text, {
    required bool episodeOnly,
  }) {
    RegExpMatch? m;
    for (final re in _full) {
      m = re.firstMatch(text);
      if (m != null) break;
    }
    var season = 1;
    String? number;
    if (m != null) {
      season = int.parse(m.group(1)!);
      number = m.group(2);
    } else if (episodeOnly) {
      m = _episodeOnly.firstMatch(text);
      number = m?.group(1) ?? m?.group(2);
    }
    if (m == null || number == null) return null;

    var name = text.substring(0, m.start).replaceFirst(_tail, '');
    // A file name: "The.Office.S01E01.1080p".
    if (!name.contains(' ')) name = name.replaceAll(RegExp(r'[._]+'), ' ');
    return (name: name.trim(), season: season, episode: int.parse(number));
  }

  /// Whether [name] says season and episode, which no film or channel does.
  static bool isEpisodeName(String? name) {
    final found = name == null ? null : _match(name.trim(), episodeOnly: false);
    if (found == null) return false;
    // "10x10" alone is a film.
    return found.name.isNotEmpty ||
        _full.take(_full.length - 1).any((re) => re.hasMatch(name!));
  }

  static M3uTempSeries? parse(M3uItem item) {
    final title = item.name?.trim() ?? '';
    final tvgName = item.tvgName?.trim() ?? '';
    var source = title;
    var found = _match(title, episodeOnly: true);
    if (found == null && tvgName.isNotEmpty) {
      source = tvgName;
      found = _match(tvgName, episodeOnly: true);
    }
    if (found == null) return null;

    var show = found.name;
    if (show.isEmpty) {
      // "S01E01 - Pilot": the show is somewhere else.
      final other = tvgName.isEmpty || tvgName == source
          ? null
          : _match(tvgName, episodeOnly: true)?.name;
      final group = item.groupTitle?.trim() ?? '';
      show = (other ?? '').isNotEmpty
          ? other!
          : group.isNotEmpty
              ? group
              : _afterNumber(source);
    }
    if (show.isEmpty) return null;
    return M3uTempSeries(show, found.season, found.episode, item);
  }

  static String _afterNumber(String text) {
    for (final re in [..._full, _episodeOnly]) {
      final m = re.firstMatch(text);
      if (m != null) {
        return text.substring(m.end).replaceFirst(_head, '').trim();
      }
    }
    return '';
  }

  static String generateSeriesId(String playlistId, String seriesName) {
    return '${playlistId}_${seriesName.toLowerCase().replaceAll(' ', '_')}';
  }

  static String generateSeasonId(String seriesId, int seasonNumber) {
    return '${seriesId}_s${seasonNumber.toString().padLeft(2, '0')}';
  }

  static String generateEpisodeId(String seasonId, int episodeNumber) {
    return '${seasonId}_e${episodeNumber.toString().padLeft(2, '0')}';
  }
}
