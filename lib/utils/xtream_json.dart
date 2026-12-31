import 'dart:convert';

import 'package:rensi_iptv/utils/type_convertions.dart';

/// The answers of an Xtream panel.
///
/// It is not one program but many, most written in PHP, and they agree on little
/// more than the names of the fields: numbers come as text, "nothing" as `[]`,
/// `null` or `false`, and a list with gaps in its keys as an object. All of
/// that is read here; what is not an answer (an error page, a rejected account)
/// throws, so that it never replaces what is already stored.

Object? decodeXtream(List<int> bodyBytes) =>
    json.decode(utf8.decode(bodyBytes, allowMalformed: true));

/// The rows of a catalogue, each with its [idKey]. An empty list is a valid
/// answer; one with nothing usable in it is not.
List<Map<String, dynamic>> xtreamRows(Object? decoded, String idKey) {
  final Iterable<Object?> all = switch (decoded) {
    List() => decoded,
    Map() => decoded.values,
    _ => throw FormatException('Not a list: ${decoded.runtimeType}'),
  };
  final rows = [
    for (final row in all)
      if (row is Map && xtreamId(row[idKey]).isNotEmpty)
        row is Map<String, dynamic> ? row : Map<String, dynamic>.from(row),
  ];
  if (rows.isEmpty && all.isNotEmpty) {
    throw FormatException('No entry has $idKey');
  }
  return rows;
}

/// An id as it goes in an address: 123, never "123.0".
String xtreamId(Object? value) => value is double && value == value.truncate()
    ? value.toInt().toString()
    : value is bool
        ? ''
        : safeString(value);

/// Newer panels fill in only `category_ids`, a list.
String xtreamCategoryId(Map<String, dynamic> json) {
  final id = xtreamId(json['category_id']);
  if (id.isNotEmpty) return id;
  final ids = json['category_ids'];
  return ids is List && ids.isNotEmpty ? xtreamId(ids.first) : '';
}

/// "mkv", also when it comes as ".mkv".
String xtreamExtension(Object? value) =>
    safeString(value).replaceFirst(RegExp(r'^\.+'), '');

Map<String, dynamic> xtreamMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

/// One episode of `get_series_info`, with the season it belongs to.
typedef XtreamEpisode = ({int season, int number, Map<String, dynamic> data});

/// The `episodes` of `get_series_info` in any of its forms: an object by season
/// (`{"1": [...]}`), a list of seasons (`[[...], [...]]`, what PHP makes of it
/// when the keys are consecutive), or a plain list. [declaredSeasons] are the
/// numbers in `seasons`, to know whether a list starts at the specials.
List<XtreamEpisode> xtreamEpisodes(
  Object? episodes, {
  Set<int> declaredSeasons = const {},
}) {
  final out = <XtreamEpisode>[];

  bool isEpisode(Map value) => xtreamId(value['id']).isNotEmpty;

  void add(Map value, int? season, int position) {
    final own = safeString(value['season']);
    final number = safeString(value['episode_num']);
    out.add((
      // Panels that do not know the season say 0, inside another one.
      season: own.isEmpty || safeInt(own) == 0
          ? season ?? (own.isEmpty ? 1 : 0)
          : safeInt(own),
      number: number.isEmpty ? position + 1 : safeInt(number),
      data: Map<String, dynamic>.from(value),
    ));
  }

  void season(Object? value, int? number) {
    final items = switch (value) {
      List() => value,
      Map() when value['episodes'] is List => value['episodes'] as List,
      Map() => value.values.toList(),
      _ => const [],
    };
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item is Map && isEpisode(item)) add(item, number, i);
    }
  }

  if (episodes is Map) {
    if (episodes.values.any((v) => v is Map && isEpisode(v))) {
      season(episodes, null);
    } else {
      episodes.forEach((key, value) => season(value, int.tryParse('$key')));
    }
  } else if (episodes is List) {
    final first = declaredSeasons.contains(0) ? 0 : 1;
    for (var i = 0; i < episodes.length; i++) {
      final item = episodes[i];
      if (item is Map && isEpisode(item)) {
        add(item, null, i);
      } else {
        final own = item is Map ? safeString(item['season_number']) : '';
        season(item, own.isEmpty ? i + first : safeInt(own));
      }
    }
  }
  return out;
}
