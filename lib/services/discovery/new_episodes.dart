import 'discovery_library.dart' show PanelChanges;
import 'discovery_models.dart';

/// Lo que se sabía de una copia de una serie la última vez que se miró.
class _Seen {
  _Seen({this.mark, this.keys, this.updatedAt});

  /// Huella barata de sus episodios ([DiscoveryLibrary.episodeMarks]).
  String? mark;

  /// Null: nunca se han tenido sus episodios.
  Set<EpisodeKey>? keys;

  /// `last_modified` del proveedor, en segundos.
  int? updatedAt;

  Map<String, dynamic> toJson() => {
        if (mark != null) 'm': mark,
        if (keys != null) 'k': encodeKeys(keys!),
        if (updatedAt != null) 'u': updatedAt,
      };

  static _Seen? fromJson(Object? j) => j is! Map
      ? null
      : _Seen(
          mark: j['m'] is String ? j['m'] as String : null,
          keys: j['k'] is String ? decodeKeys(j['k'] as String) : null,
          updatedAt: j['u'] is int ? j['u'] as int : null,
        );
}

/// `1:1-10,12;2:1-3`. Una telenovela de 900 capítulos ocupa ocho letras.
String encodeKeys(Set<EpisodeKey> keys) {
  final sorted = keys.toList()..sort(compareEpisodes);
  final out = StringBuffer();
  int? season;
  for (var i = 0; i < sorted.length;) {
    final (s, first) = sorted[i];
    var last = first;
    while (++i < sorted.length && sorted[i] == (s, last + 1)) {
      last++;
    }
    out.write(s == season ? ',' : '${season == null ? '' : ';'}$s:');
    out.write(first == last ? '$first' : '$first-$last');
    season = s;
  }
  return out.toString();
}

Set<EpisodeKey> decodeKeys(String raw) {
  final out = <EpisodeKey>{};
  for (final block in raw.split(';')) {
    final cut = block.indexOf(':');
    final s = cut < 0 ? null : int.tryParse(block.substring(0, cut));
    if (s == null) continue;
    for (final range in block.substring(cut + 1).split(',')) {
      final p = range.split('-').map(int.tryParse).toList();
      if (p.contains(null) || p.last! - p.first! > 20000) continue;
      for (var n = p.first!; n <= p.last!; n++) {
        out.add((s, n));
      }
    }
  }
  return out;
}

/// Novedad pendiente de ver.
class FoundEpisodes {
  FoundEpisodes({
    required this.playlistId,
    required this.seriesId,
    required this.track,
    required this.title,
    required this.keys,
    required this.at,
    this.notified = false,
  });

  final String playlistId;
  String seriesId;

  /// Clave de seguimiento de la copia ([NewEpisodesTracker.trackKey]).
  final String track;
  String title;

  /// Vacío: el proveedor solo avisó de que la serie cambió.
  Set<EpisodeKey> keys;
  DateTime at;
  bool notified;

  Map<String, dynamic> toJson() => {
        'p': playlistId,
        's': seriesId,
        'v': track,
        't': title,
        'k': encodeKeys(keys),
        'at': at.millisecondsSinceEpoch,
        if (notified) 'n': true,
      };

  static FoundEpisodes? fromJson(Object? j) {
    if (j is! Map || j['p'] is! String || j['s'] is! String) return null;
    if (j['v'] is! String || j['k'] is! String || j['at'] is! int) return null;
    return FoundEpisodes(
      playlistId: j['p'] as String,
      seriesId: j['s'] as String,
      track: j['v'] as String,
      title: '${j['t'] ?? ''}',
      keys: decodeKeys(j['k'] as String),
      at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      notified: j['n'] == true,
    );
  }
}

/// Lo que hace falta para mirar una serie que se sigue.
class FollowedSeries {
  const FollowedSeries({
    required this.versions,
    required this.marks,
    required this.detailDates,
  });

  final List<SeriesVersion> versions;

  /// Por [SeriesVersion.key].
  final Map<String, String> marks;
  final Map<String, int> detailDates;
}

/// Detecta qué ha llegado entre dos actualizaciones del catálogo, comparando lo
/// guardado con lo que se vio la última vez. No pide nada a nadie.
///
/// Hay dos señales:
/// - EXACTA: aparecen episodios que no estaban. En M3U ocurre al actualizar la
///   lista; en Xtream, al abrir la ficha, que es cuando el panel los da.
/// - AVISO: el panel cambia la fecha de modificación de la serie. No dice qué
///   episodio es (preguntarlo costaría una petición por serie), así que se
///   muestra como «Actualizada» hasta que la ficha traiga los episodios.
///
/// La primera vez que se ve una serie solo se toma nota: añadir una lista o
/// marcar un favorito no inunda el Inicio de «novedades».
class NewEpisodesTracker {
  final Map<String, _Seen> _seen = {};
  final List<FoundEpisodes> found = [];

  /// Lista → fecha más nueva de su catálogo la última vez que se miró.
  final Map<String, int> panelSeen = {};

  static const keepFor = Duration(days: 30);
  static const _maxSeen = 1500;

  /// En M3U el id de la serie cambia en cada actualización: se sigue por su
  /// nombre y su versión.
  static String trackKey(SeriesVersion v) => v.isM3u
      ? '${v.playlist.id}|n|${v.sortName}|${v.year ?? ''}|${v.quality ?? ''}|'
          '${v.lang ?? ''}'
      : '${v.playlist.id}|s|${v.id}';

  void load(Map<String, dynamic>? j) {
    _seen.clear();
    found.clear();
    panelSeen.clear();
    if (j?['panels'] case final Map<String, dynamic> p) {
      for (final e in p.entries) {
        if (e.value is int) panelSeen[e.key] = e.value as int;
      }
    }
    final s = j?['seen'], f = j?['found'];
    if (s is Map) {
      for (final e in s.entries) {
        final v = _Seen.fromJson(e.value);
        if (v != null) _seen['${e.key}'] = v;
      }
    }
    if (f is List) found.addAll(f.map(FoundEpisodes.fromJson).nonNulls);
  }

  Map<String, dynamic> toJson() {
    // Las que hace más que no se siguen, fuera (se reinsertan al mirarlas).
    while (_seen.length > _maxSeen) {
      _seen.remove(_seen.keys.first);
    }
    return {
      'seen': {for (final e in _seen.entries) e.key: e.value.toJson()},
      'found': [for (final f in found) f.toJson()],
      'panels': panelSeen,
    };
  }

  /// Una copia por clave de seguimiento. Cada actualización de una lista M3U deja
  /// la serie anterior en la base, con otro id y el mismo nombre: la buena es la
  /// que conserva más episodios en la lista.
  static List<SeriesVersion> _current(FollowedSeries f) {
    int count(SeriesVersion v) =>
        int.tryParse((f.marks[v.key] ?? '').split(':').first) ?? 0;
    final best = <String, SeriesVersion>{};
    for (final v in f.versions) {
      final track = trackKey(v), old = best[track];
      if (old == null || count(v) > count(old)) best[track] = v;
    }
    return best.values.toList();
  }

  /// Copias cuyos episodios hay que leer porque su huella cambió.
  List<SeriesVersion> needEpisodes(List<FollowedSeries> followed) => [
        for (final f in followed)
          for (final v in _current(f))
            if (f.marks[v.key] case final String m)
              if (_seen[trackKey(v)]?.mark != m) v,
      ];

  /// Compara y apunta. [episodes]: los de [needEpisodes]. Devuelve si cambió
  /// algo que haya que guardar.
  bool update(
    List<FollowedSeries> followed,
    Map<String, Set<EpisodeKey>> episodes, {
    required DateTime now,
    Map<String, PanelChanges> panels = const {},
  }) {
    var dirty = false;
    final hints = <(SeriesVersion, FollowedSeries)>[];
    final watchedPanels = <String, int>{};

    for (final f in followed) {
      // Lo que ya tenía cualquier copia no es nuevo porque llegue a otra.
      final known = <EpisodeKey>{
        for (final v in f.versions) ...?_seen[trackKey(v)]?.keys,
      };
      var exact = false;
      for (final v in _current(f)) {
        final track = trackKey(v);
        final old = _seen.remove(track);
        final s = _seen[track] = old ?? _Seen();
        final mark = f.marks[v.key];
        if (mark != null && s.mark != mark) {
          final current = episodes[v.key] ?? const <EpisodeKey>{};
          final fresh = s.keys == null
              ? const <EpisodeKey>{}
              : {
                  for (final k in current)
                    // Los especiales llegan a destiempo y nadie los espera.
                    if (k.$1 != 0 && !known.contains(k)) k,
                };
          // La lista cambió su forma de numerar: ni es la misma lista ni se
          // puede comparar. Se empieza de nuevo.
          final renumbered = s.keys != null &&
              s.keys!.length > 2 &&
              // Con muchos menos no es otra numeración: es una lista a medio
              // descargar, y al completarse parecería todo nuevo.
              current.length * 2 >= s.keys!.length &&
              s.keys!.where(current.contains).length * 2 < s.keys!.length;
          if (fresh.isNotEmpty && !renumbered) {
            exact = true;
            _note(v, fresh, now);
          }
          // Unión: un episodio que desaparece y vuelve no es nuevo otra vez.
          s.keys = renumbered || s.keys == null ? current : {...s.keys!, ...current};
          s.mark = mark;
          known.addAll(current);
          dirty = true;
        }
        final at = v.updatedAt;
        if (at != null && !v.isM3u) {
          watchedPanels[v.playlist.id] =
              (watchedPanels[v.playlist.id] ?? 0) + 1;
          if (s.updatedAt != at) {
            final before = s.updatedAt;
            s.updatedAt = at;
            dirty = true;
            final age = now
                .difference(DateTime.fromMillisecondsSinceEpoch(at * 1000));
            if (old != null &&
                before != null &&
                at > before &&
                !exact &&
                age < keepFor &&
                // La ficha ya se abrió después de ese cambio.
                (f.detailDates[v.key] ?? 0) < at) {
              hints.add((v, f));
            }
          }
        } else if (old == null) {
          dirty = true;
        }
      }
      // Los episodios ya se conocen: el aviso genérico sobra.
      final before = found.length;
      found.removeWhere((x) =>
          x.keys.isEmpty &&
          f.versions.any((v) =>
              trackKey(v) == x.track &&
              (f.detailDates[v.key] ?? 0) >= (v.updatedAt ?? 1 << 40)));
      if (found.length != before) dirty = true;
    }

    // Hay paneles que cambian la fecha de todo su catálogo a la vez al
    // reordenarlo. Eso no son novedades.
    final perPanel = <String, int>{};
    for (final (v, _) in hints) {
      perPanel[v.playlist.id] = (perPanel[v.playlist.id] ?? 0) + 1;
    }
    for (final (v, _) in hints) {
      final c = panels[v.playlist.id];
      if (panelSeen.containsKey(v.playlist.id) &&
          c != null &&
          c.changed >= 20 &&
          c.changed * 3 > c.total) {
        continue;
      }
      final n = perPanel[v.playlist.id]!;
      if (n >= 6 && n * 2 > watchedPanels[v.playlist.id]!) continue;
      _note(v, const {}, now);
    }

    for (final p in panels.entries) {
      // Una fecha futura dejaría la cuenta a cero para siempre.
      final at = p.value.newest.clamp(0, now.millisecondsSinceEpoch ~/ 1000);
      if (panelSeen[p.key] != at) dirty = true;
      panelSeen[p.key] = at;
    }

    final before = found.length;
    found.removeWhere((x) => now.difference(x.at) > keepFor);
    return dirty || found.length != before;
  }

  void _note(SeriesVersion v, Set<EpisodeKey> keys, DateTime now) {
    final track = trackKey(v);
    final old = found.where((x) => x.track == track).firstOrNull;
    if (old == null) {
      found.add(FoundEpisodes(
        playlistId: v.playlist.id,
        seriesId: v.id,
        track: track,
        title: v.title,
        keys: {...keys},
        at: now,
      ));
      return;
    }
    // Solo se vuelve a notificar si hay episodios concretos nuevos: ni pasar de
    // «cambió algo» a saber qué es, ni otra «Actualizada» que sigue sin abrirse.
    if (old.keys.isNotEmpty && keys.isNotEmpty) old.notified = false;
    old
      ..seriesId = v.id
      ..title = v.title
      ..keys = {...old.keys, ...keys}
      ..at = now;
  }

  /// El usuario ya lo ha mirado o lo ha quitado de la fila.
  bool dismiss(Iterable<SeriesVersion> versions) {
    final tracks = versions.map(trackKey).toSet();
    final before = found.length;
    found.removeWhere((x) => tracks.contains(x.track));
    return found.length != before;
  }
}
