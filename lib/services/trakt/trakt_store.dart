import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';

import 'trakt_client.dart';
import 'trakt_models.dart';

/// Dónde se guarda el estado de Trakt. Hoy son dos archivos JSON en la carpeta
/// de soporte; cuando exista la migración de la base de datos (tablas
/// `trakt_outbox` y `trakt_unmatched`) basta otra implementación.
abstract class TraktStorage {
  Future<Map<String, dynamic>?> read(String name);
  Future<void> write(String name, Map<String, dynamic>? value);
}

class FileTraktStorage implements TraktStorage {
  FileTraktStorage({Future<Directory> Function()? directory})
      : _directory = directory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directory;
  static const _bigFile = 100 * 1024;

  Future<File> _file(String name) async =>
      File('${(await _directory()).path}/trakt_$name.json');

  @override
  Future<Map<String, dynamic>?> read(String name) async {
    try {
      final f = await _file(name);
      if (!await f.exists()) return null;
      final text = await f.readAsString();
      // La copia de Trakt puede pesar cientos de KB: fuera del hilo que pinta.
      final v = text.length > _bigFile
          ? await Isolate.run(() => jsonDecode(text))
          : jsonDecode(text);
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null; // archivo dañado: se vuelve a sincronizar desde cero
    }
  }

  @override
  Future<void> write(String name, Map<String, dynamic>? value) async {
    final f = await _file(name);
    if (value == null) {
      if (await f.exists()) await f.delete();
      return;
    }
    // Escribir aparte y renombrar: un corte de luz deja el archivo anterior.
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(jsonEncode(value), flush: true);
    await tmp.rename(f.path);
  }
}

class MemoryTraktStorage implements TraktStorage {
  final Map<String, String> data = {};

  @override
  Future<Map<String, dynamic>?> read(String name) async {
    final raw = data[name];
    return raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
  }

  @override
  Future<void> write(String name, Map<String, dynamic>? value) async {
    value == null ? data.remove(name) : data[name] = jsonEncode(value);
  }
}

enum TraktOpType { history, pause, historyRemove, wishAdd, wishRemove }

/// Una escritura pendiente de llegar a Trakt.
class TraktOp {
  TraktOp({
    required this.type,
    required this.target,
    required this.at,
    this.title = '',
    this.year,
    this.progress = 0,
    this.bulk = false,
    this.ambiguous = false,
    this.session = 0,
  });

  final TraktOpType type;

  /// Clave de [TraktRef], o clave de deseo (`603|movie`).
  final String target;
  final String title;
  final int? year;

  /// Cuándo se vio (historial) o cuándo se dejó (posición), en hora de Trakt.
  final DateTime at;
  final double progress;

  /// Viene de una sincronización y no de algo recién visto: cuenta para el
  /// tope del primer día.
  final bool bulk;

  /// Envío aprobado en la vista previa al que pertenece; 0 = ninguno.
  final int session;

  /// Ya se intentó y no se sabe si Trakt lo guardó: comprobar antes de repetir.
  bool ambiguous;

  TraktRef? get ref => TraktRef.fromKey(target, title: title, year: year);

  Map<String, dynamic> toJson() => {
        'op': type.name,
        'k': target,
        't': title,
        if (year != null) 'y': year,
        'at': at.millisecondsSinceEpoch,
        if (progress > 0) 'p': progress,
        if (bulk) 'b': true,
        if (ambiguous) 'a': true,
        if (session != 0) 's': session,
      };

  static TraktOp? fromJson(Object? j) {
    if (j is! Map) return null;
    final type = TraktOpType.values.asNameMap()[j['op']];
    if (type == null || j['k'] is! String || j['at'] is! int) return null;
    return TraktOp(
      type: type,
      target: j['k'] as String,
      title: j['t'] is String ? j['t'] as String : '',
      year: j['y'] is int ? j['y'] as int : null,
      at: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      progress: j['p'] is num ? (j['p'] as num).toDouble() : 0,
      bulk: j['b'] == true,
      ambiguous: j['a'] == true,
      session: j['s'] is int ? j['s'] as int : 0,
    );
  }
}

/// Una reproducción que Rensi añadió a Trakt (para no repetirla y para poder
/// deshacerla).
class TraktSent {
  TraktSent({
    required this.key,
    required this.title,
    required this.watchedAt,
    required this.session,
    this.historyId,
  });
  final String key;
  final String title;
  final DateTime watchedAt;

  /// Envío al que pertenece: «Deshacer» actúa sobre el último.
  final int session;
  final int? historyId;

  Map<String, dynamic> toJson() => {
        'k': key,
        't': title,
        'at': watchedAt.millisecondsSinceEpoch,
        's': session,
        if (historyId != null) 'id': historyId,
      };

  static TraktSent? fromJson(Object? j) {
    if (j is! Map || j['k'] is! String || j['at'] is! int) return null;
    return TraktSent(
      key: j['k'] as String,
      title: j['t'] is String ? j['t'] as String : '',
      watchedAt: DateTime.fromMillisecondsSinceEpoch(j['at'] as int),
      session: j['s'] is int ? j['s'] as int : 0,
      historyId: j['id'] is int ? j['id'] as int : null,
    );
  }
}

/// Título local sin id de TMDb.
class TraktUnmatched {
  const TraktUnmatched({
    required this.link,
    required this.isShow,
    required this.title,
    this.year,
    this.count = 1,
  });

  /// Identifica el título en este aparato (ver [traktLinkKey]).
  final String link;
  final bool isShow;
  final String title;
  final int? year;

  /// Reproducciones locales afectadas.
  final int count;

  Map<String, dynamic> toJson() => {
        'l': link,
        's': isShow,
        't': title,
        if (year != null) 'y': year,
        'n': count,
      };

  static TraktUnmatched? fromJson(Object? j) {
    if (j is! Map || j['l'] is! String) return null;
    return TraktUnmatched(
      link: j['l'] as String,
      isShow: j['s'] == true,
      title: '${j['t'] ?? ''}',
      year: j['y'] is int ? j['y'] as int : null,
      count: j['n'] is int ? j['n'] as int : 1,
    );
  }
}

/// `m|<lista>|<película>` o `s|<lista>|<serie>`.
String traktLinkKey({
  required bool isShow,
  required String playlistId,
  required String id,
}) =>
    '${isShow ? 's' : 'm'}|$playlistId|$id';

/// Correspondencia fijada a mano ([auto] = false) o deducida por título y año.
class TraktLink {
  const TraktLink(this.tmdb, this.title, this.year, {this.auto = false});
  final int tmdb;
  final String title;
  final int? year;

  /// Deducida: vale para traer vistos, nunca para subirlos.
  final bool auto;

  Map<String, dynamic> toJson() => {
        'id': tmdb,
        't': title,
        if (year != null) 'y': year,
        if (auto) 'a': true,
      };

  static TraktLink? fromJson(Object? j) {
    if (j is! Map || j['id'] is! int) return null;
    return TraktLink(
      j['id'] as int,
      '${j['t'] ?? ''}',
      j['y'] is int ? j['y'] as int : null,
      auto: j['a'] == true,
    );
  }
}

/// Qué hacer con lo que ya estaba en este aparato al conectar la cuenta.
enum TraktUploadDecision { pending, send, downloadOnly }

/// Lo que Trakt tiene, tal como se bajó la última vez.
class TraktRemoteCache {
  final Map<String, DateTime> watched = {};

  /// Cuántas veces consta cada visto. Null = copia de una versión que no las
  /// contaba: se vuelve a bajar.
  Map<String, int>? plays;

  int playsOf(String key) =>
      watched.containsKey(key) ? (plays?[key] ?? 1) : 0;

  /// Trakt acaba de registrar una reproducción más.
  void played(String key, DateTime at) {
    plays?.update(key, (n) => n + 1, ifAbsent: () => 1);
    final had = watched[key];
    if (had == null || had.isBefore(at)) watched[key] = at;
  }

  /// Fecha que tenía, o null si no constaba.
  DateTime? forget(String key) {
    plays?.remove(key);
    return watched.remove(key);
  }

  final Map<String, TraktPlayback> playback = {};

  /// Lista de seguimiento de Trakt (`603|movie`). Null = aún sin bajar.
  Set<String>? wishes;

  /// Títulos distintos que se tienen de Trakt, como claves de deseo.
  Set<String> received({
    bool history = true,
    bool progress = true,
    bool watchlist = true,
  }) {
    String of(String key) {
      final p = key.split(':'); // m:603, e:1399:1:2
      return '${p[1]}|${p[0] == 'm' ? 'movie' : 'tv'}';
    }

    return {
      if (history) ...watched.keys.map(of),
      if (progress) ...playback.keys.map(of),
      if (watchlist) ...?wishes,
    };
  }

  /// `m:603` / `s:1399` → título, año y duración (para emparejar y mostrar).
  final Map<String, (String, int?, int?)> titles = {};

  static String titleKey(TraktRef r) =>
      r.kind == TraktKind.movie ? 'm:${r.tmdb}' : 's:${r.tmdb}';

  TraktRef? refFor(String key) {
    final bare = TraktRef.fromKey(key);
    if (bare == null) return null;
    final t = titles[titleKey(bare)];
    return TraktRef.fromKey(key, title: t?.$1 ?? '', year: t?.$2);
  }

  int? runtimeOf(TraktRef r) =>
      playback[r.key]?.runtimeMinutes ?? titles[titleKey(r)]?.$3;

  Map<String, dynamic> toJson() => {
        'watched': {
          for (final e in watched.entries) e.key: e.value.millisecondsSinceEpoch,
        },
        if (plays case final n?) 'plays': n,
        'playback': {
          for (final e in playback.entries)
            e.key: [
              e.value.progress,
              e.value.pausedAt.millisecondsSinceEpoch,
              e.value.runtimeMinutes,
            ],
        },
        'titles': {
          for (final e in titles.entries)
            e.key: [e.value.$1, e.value.$2, e.value.$3],
        },
        if (wishes case final w?) 'wishes': w.toList(),
      };

  void loadJson(Map<String, dynamic>? j) {
    watched.clear();
    playback.clear();
    titles.clear();
    wishes = null;
    plays = null;
    if (j == null) return;
    if (j['plays'] case final Map<dynamic, dynamic> m) {
      plays = {
        for (final e in m.entries)
          if (e.value is int) '${e.key}': e.value as int,
      };
    }
    if (j['wishes'] case final List<dynamic> l) {
      wishes = l.whereType<String>().toSet();
    }
    final w = j['watched'], p = j['playback'], t = j['titles'];
    if (t is Map) {
      for (final e in t.entries) {
        final v = e.value;
        if (v is List && v.length == 3) {
          titles['${e.key}'] = (
            '${v[0] ?? ''}',
            v[1] is int ? v[1] as int : null,
            v[2] is int ? v[2] as int : null,
          );
        }
      }
    }
    if (w is Map) {
      for (final e in w.entries) {
        if (e.value is int && TraktRef.fromKey('${e.key}') != null) {
          watched['${e.key}'] =
              DateTime.fromMillisecondsSinceEpoch(e.value as int);
        }
      }
    }
    if (p is Map) {
      for (final e in p.entries) {
        final v = e.value;
        final ref = refFor('${e.key}');
        if (ref == null || v is! List || v.length != 3) continue;
        if (v[0] is! num || v[1] is! int) continue;
        playback[ref.key] = TraktPlayback(
          ref: ref,
          progress: (v[0] as num).toDouble(),
          pausedAt: DateTime.fromMillisecondsSinceEpoch(v[1] as int),
          runtimeMinutes: v[2] is int ? v[2] as int : null,
        );
      }
    }
  }
}

/// Estado persistente completo de la integración.
class TraktStore {
  TraktStore(this._storage);

  final TraktStorage _storage;
  static const maxOutbox = 500;
  static const _maxSent = 2000;

  // Cuenta y ritmo.
  String username = '';

  /// Lo visto antes de este momento necesita permiso para subir.
  DateTime? connectedAt;
  DateTime? lastSyncAt;
  bool needsReconnect = false;
  bool accountLimitHit = false;

  /// Se conectó sin poder preguntar de quién es la cuenta: comprobarlo antes de
  /// usar la cola y las marcas guardadas.
  bool unverifiedAccount = false;

  /// Trakt rechaza a la app o a la cuenta: no insistir hasta entonces.
  DateTime? blockedUntil;
  TraktErrorKind? blockedBy;

  /// Hora de Trakt menos hora de este aparato. Muchas TV van desfasadas, y las
  /// fechas mal puestas duplican vistos y falsean qué es lo más reciente.
  Duration clockOffset = Duration.zero;
  DateTime toServer(DateTime d) => d.add(clockOffset);
  DateTime toLocal(DateTime d) => d.subtract(clockOffset);

  TraktActivities activities = const TraktActivities();

  /// Respuesta del usuario a la vista previa. Solo cambia si él contesta.
  TraktUploadDecision decision = TraktUploadDecision.pending;
  DateTime? firstUploadAt;
  int firstDayUploads = 0;
  int session = 0;

  /// ¿Se enviaba la última vez que se miró? Null = estado de una versión que
  /// aún no tenía «Enviar a Trakt lo que veo».
  bool? sending;

  /// Falta preguntar si se vuelve a encender el envío: la 2.24.1 lo apagó sola
  /// a quien eligió «Solo descargar» al vincular, y su estado es idéntico al de
  /// quien lo apagó a mano. Null = aún no se ha mirado.
  bool? askSendOff;

  /// Cuándo se volvió a encender el envío (hora de este aparato): lo visto
  /// antes no sube, porque se vio con el envío apagado.
  DateTime? sendFrom;

  /// Deseos añadidos o quitados aquí con el envío apagado: se quedan aquí.
  final Set<String> mutedAdds = {};
  final Set<String> mutedRemovals = {};

  /// Cola heredada de una versión anterior, apartada hasta que el usuario diga
  /// si se envía o se descarta.
  final List<TraktOp> held = [];

  /// Títulos recibidos en la última sincronización, y cuántos de ellos están en
  /// alguna lista de este aparato. Null = no se ha contado.
  int? received;
  int? matched;

  final List<TraktOp> outbox = [];
  final List<TraktSent> sent = [];
  final List<TraktUnmatched> unmatched = [];
  final Map<String, TraktLink> links = {};
  final Set<String> ignored = {};

  /// Títulos que el usuario desmarcó en la vista previa: nunca se envían.
  final Set<String> excluded = {};

  /// `lista|segundo`: de cuándo son las filas que llegaron de otro aparato o de
  /// una copia. Sin el vídeo, porque el id de una lista M3U cambia al recargarla.
  /// Si aquí se vuelve a ver, la fecha cambia y ya es propia. No depende de la
  /// cuenta: sobrevive a desvincular.
  final Set<String> _foreign = {};
  static const _maxForeign = 50000;

  static String _foreignKey(String playlistId, DateTime at) =>
      '$playlistId|${at.millisecondsSinceEpoch ~/ 1000}';

  bool isForeign(String playlistId, DateTime at) =>
      _foreign.contains(_foreignKey(playlistId, at));

  /// Un favorito, con la fecha en que se guardó: si aquí se quita y se vuelve a
  /// añadir, ya es propio.
  static String _favoriteKey(String row, DateTime at) =>
      'f|$row|${at.millisecondsSinceEpoch ~/ 1000}';

  bool isForeignFavorite(String row, DateTime createdAt) =>
      _foreign.contains(_favoriteKey(row, createdAt));
  bool isForeignWish(String key) => _foreign.contains('w|$key');

  Future<void> noteForeignSaved({
    Iterable<(String, DateTime)> favorites = const [],
    Iterable<String> wishes = const [],
  }) =>
      _addForeign([
        for (final (row, at) in favorites) _favoriteKey(row, at),
        for (final w in wishes) 'w|$w',
      ]);

  /// Los deseos no llevan fecha: el que ya no está aquí deja de ser ajeno.
  Future<void> keepForeignWishes(Set<String> here) async {
    bool gone(String k) => k.startsWith('w|') && !here.contains(k.substring(2));
    if (!_foreign.any(gone)) return;
    _foreign.removeWhere(gone);
    await _writeForeign();
  }

  Future<void> noteForeign(
          Iterable<({String playlistId, DateTime at})> rows) =>
      _addForeign([for (final r in rows) _foreignKey(r.playlistId, r.at)]);

  Future<void> _addForeign(List<String> keys) {
    _foreign.addAll(keys);
    final extra = _foreign.length - _maxForeign;
    if (extra > 0) _foreign.removeAll(_foreign.take(extra).toList());
    return _writeForeign();
  }

  // Aparte: puede ser grande y casi nunca cambia.
  Future<void> _writeForeign() =>
      _write('foreign', () => {'rows': _foreign.toList()});

  /// Clave → cuándo se marcó «no visto» (hora de Trakt): lo que se vio antes no
  /// se vuelve a subir aunque siga entero en el historial de aquí.
  final Map<String, int> unwatched = {};

  /// Lo que el usuario aprobó en una vista previa. Lo que no esté aquí y sea
  /// anterior a conectar no sube sin preguntar.
  final Set<String> approved = {};
  final Set<String> wishBase = {};

  /// Clave de deseo → favoritos (`lista|tipo|id`) que la tenían en «Mi lista»
  /// la última vez. Un favorito también desaparece al borrar su lista o deja de
  /// reconocerse mientras el catálogo no está: nada de eso es quitarlo.
  /// Null = versión que aún no contaba los favoritos.
  Map<String, List<String>>? wishFavorites;

  /// Deseos que ya estaban aquí al conectar (o al restaurar una copia): suben
  /// solo con permiso. Null = aún no se ha mirado.
  Set<String>? wishBefore;

  /// Falso hasta la primera vuelta de una versión que señala lo recibido de otro
  /// aparato ([isForeignFavorite]): lo que ya había no se sabe de quién es.
  bool savedOriginKnown = false;

  /// Clave → fecha (hora de Trakt) de la última posición local que Trakt tuvo.
  /// Una posición no posterior a esa ya se entregó: si allí no está, es que el
  /// usuario la quitó.
  final Map<String, int> agreed = {};

  void agree(String key, DateTime at) {
    final ms = at.millisecondsSinceEpoch;
    if ((agreed[key] ?? 0) < ms) agreed[key] = ms;
  }

  // Copia de lo que hay en Trakt.
  final TraktRemoteCache remote = TraktRemoteCache();

  /// Clave → último instante remoto ya volcado al historial local. Evita que
  /// lo que el usuario borra del historial reaparezca en la siguiente vuelta.
  final Map<String, int> applied = {};

  /// Clave → lista en la que se volcó. Borrar esa lista se lleva su historial,
  /// y eso no es que el usuario quitara el título: ver [forgetLostSources].
  final Map<String, String> appliedTo = {};

  /// ¿Lo volcado se perdió con su lista? [playlists]: las que quedan.
  bool lostWithSource(String key, Set<String> playlists) {
    final p = appliedTo[key];
    return p != null && !p.startsWith('__cast__') && !playlists.contains(p);
  }

  void forgetLostSources(Set<String> playlists) {
    final lost = [
      for (final k in appliedTo.keys) if (lostWithSource(k, playlists)) k,
    ];
    for (final k in lost) {
      appliedTo.remove(k);
      applied.remove(k);
    }
  }

  /// Lo volcado cuya fila ya no está, con su lista en pie: la borró el usuario.
  /// Deja de depender de esa lista, para que quitarla después no lo devuelva.
  /// [present]: clave → listas en las que tiene fila. [unsure]: listas con filas
  /// sin identificar; ahí la ausencia no prueba nada.
  void forgetRemovedRows(Map<String, Set<String>> present, Set<String> unsure) =>
      appliedTo.removeWhere((key, p) =>
          !unsure.contains(p) && !(present[key]?.contains(p) ?? false));

  /// Títulos de Trakt ya buscados por nombre en el catálogo actual.
  final Set<String> scannedTitles = {};

  Future<void> load() async {
    final s = await _storage.read('state') ?? const <String, dynamic>{};
    final c = await _storage.read('cache');
    final f = (await _storage.read('foreign'))?['rows'];
    _foreign
      ..clear()
      ..addAll([if (f is List) ...f.whereType<String>()]);
    DateTime? date(String k) => s[k] is int
        ? DateTime.fromMillisecondsSinceEpoch(s[k] as int)
        : null;
    List<Object?> list(String k) => s[k] is List ? s[k] as List : const [];
    Map<String, dynamic> map(Object? v) =>
        v is Map<String, dynamic> ? v : const {};

    username = s['username'] is String ? s['username'] as String : '';
    connectedAt = date('connectedAt');
    lastSyncAt = date('lastSyncAt');
    needsReconnect = s['needsReconnect'] == true;
    accountLimitHit = s['accountLimitHit'] == true;
    savedOriginKnown = s['savedOriginKnown'] == true;
    unverifiedAccount = s['unverifiedAccount'] == true;
    blockedUntil = date('blockedUntil');
    blockedBy = TraktErrorKind.values.asNameMap()[s['blockedBy']];
    clockOffset = Duration(
      seconds: s['clockOffset'] is int ? s['clockOffset'] as int : 0,
    );
    activities = TraktActivities.fromJson(s['activities']);
    decision = TraktUploadDecision.values.asNameMap()[s['decision']] ??
        TraktUploadDecision.pending;
    firstUploadAt = date('firstUploadAt');
    firstDayUploads =
        s['firstDayUploads'] is int ? s['firstDayUploads'] as int : 0;
    session = s['session'] is int ? s['session'] as int : 0;
    sending = s['sending'] is bool ? s['sending'] as bool : null;
    sendFrom = date('sendFrom');
    askSendOff = s['askSendOff'] is bool ? s['askSendOff'] as bool : null;
    mutedAdds
      ..clear()
      ..addAll(list('mutedAdds').whereType<String>());
    mutedRemovals
      ..clear()
      ..addAll(list('mutedRemovals').whereType<String>());
    held
      ..clear()
      ..addAll(list('held').map(TraktOp.fromJson).nonNulls);
    received = s['received'] is int ? s['received'] as int : null;
    matched = s['matched'] is int ? s['matched'] as int : null;
    outbox
      ..clear()
      ..addAll(list('outbox').map(TraktOp.fromJson).nonNulls);
    sent
      ..clear()
      ..addAll(list('sent').map(TraktSent.fromJson).nonNulls);
    unmatched
      ..clear()
      ..addAll(list('unmatched').map(TraktUnmatched.fromJson).nonNulls);
    links.clear();
    for (final e in map(s['links']).entries) {
      final l = TraktLink.fromJson(e.value);
      if (l != null) links[e.key] = l;
    }
    ignored
      ..clear()
      ..addAll(list('ignored').whereType<String>());
    excluded
      ..clear()
      ..addAll(list('excluded').whereType<String>());
    wishBase
      ..clear()
      ..addAll(list('wishBase').whereType<String>());
    wishBefore = s['wishBefore'] is List
        ? list('wishBefore').whereType<String>().toSet()
        : null;
    final favorites = s['wishFavorites'];
    wishFavorites = favorites is! Map
        ? null
        : {
            for (final e in favorites.entries)
              if (e.value is List)
                '${e.key}': [...(e.value as List).whereType<String>()],
          };
    agreed.clear();
    for (final e in map(s['agreed']).entries) {
      if (e.value is int) agreed[e.key] = e.value as int;
    }
    unwatched.clear();
    for (final e in map(s['unwatched']).entries) {
      if (e.value is int) unwatched[e.key] = e.value as int;
    }
    approved
      ..clear()
      ..addAll(list('approved').whereType<String>());

    remote.loadJson(c == null ? null : map(c['remote']));
    scannedTitles
      ..clear()
      ..addAll([
        // Otra clave que antes: las versiones anteriores daban por buscados
        // títulos que miraron en un catálogo todavía vacío.
        if (c?['scanned2'] case final List<dynamic> l) ...l.whereType<String>(),
      ]);
    applied.clear();
    for (final e in map(c?['applied']).entries) {
      if (e.value is int) applied[e.key] = e.value as int;
    }
    appliedTo.clear();
    // Agrupado por lista: la clave de cada episodio ya va en `applied`.
    for (final e in map(c?['appliedTo']).entries) {
      if (e.value is! List) continue;
      for (final k in (e.value as List).whereType<String>()) {
        appliedTo[k] = e.key;
      }
    }
  }

  // Se crea al usarla: así cuelga de quien guarda y no de quien construye.
  late Future<void> _saving = Future.value();

  Future<void> _write(String name, Map<String, dynamic>? Function() value) =>
      _saving = _saving.then((_) => _storage.write(name, value())).catchError(
            (_) {}, // sin espacio en disco: se reintenta en el próximo cambio
          );

  /// Estado pequeño (cola, cuenta). Se guarda en cada cambio.
  Future<void> save() => _write('state', () {
        if (sent.length > _maxSent) {
          sent.removeRange(0, sent.length - _maxSent);
        }
        return {
          'username': username,
          'connectedAt': connectedAt?.millisecondsSinceEpoch,
          'lastSyncAt': lastSyncAt?.millisecondsSinceEpoch,
          'needsReconnect': needsReconnect,
          'accountLimitHit': accountLimitHit,
          'savedOriginKnown': savedOriginKnown,
          'unverifiedAccount': unverifiedAccount,
          'blockedUntil': blockedUntil?.millisecondsSinceEpoch,
          'blockedBy': blockedBy?.name,
          'clockOffset': clockOffset.inSeconds,
          'activities': activities.toJson(),
          'decision': decision.name,
          'firstUploadAt': firstUploadAt?.millisecondsSinceEpoch,
          'firstDayUploads': firstDayUploads,
          'session': session,
          'sending': sending,
          'askSendOff': askSendOff,
          'sendFrom': sendFrom?.millisecondsSinceEpoch,
          'mutedAdds': mutedAdds.toList(),
          'mutedRemovals': mutedRemovals.toList(),
          'held': [for (final o in held) o.toJson()],
          'received': received,
          'matched': matched,
          'outbox': [for (final o in outbox) o.toJson()],
          'sent': [for (final o in sent) o.toJson()],
          'unmatched': [for (final o in unmatched) o.toJson()],
          'links': {for (final e in links.entries) e.key: e.value.toJson()},
          'ignored': ignored.toList(),
          'excluded': excluded.toList(),
          'wishBase': wishBase.toList(),
          'wishBefore': wishBefore?.toList(),
          'wishFavorites': wishFavorites,
          'agreed': agreed,
          'unwatched': unwatched,
          'approved': approved.toList(),
        };
      });

  /// Copia de Trakt (puede pesar cientos de KB): solo tras sincronizar.
  Future<void> saveCache() => _write(
        'cache',
        () => {
          'remote': remote.toJson(),
          'applied': applied,
          'appliedTo': {
            for (final p in appliedTo.values.toSet())
              p: [
                for (final e in appliedTo.entries) if (e.value == p) e.key,
              ],
          },
          'scanned2': scannedTitles.toList(),
        },
      );

  /// Olvida la cuenta y conserva las correspondencias hechas a mano, que
  /// describen las listas del usuario y no la cuenta.
  Future<void> clearAccount() async {
    username = '';
    connectedAt = null;
    lastSyncAt = null;
    needsReconnect = false;
    accountLimitHit = false;
    unverifiedAccount = false;
    blockedUntil = null;
    blockedBy = null;
    activities = const TraktActivities();
    decision = TraktUploadDecision.pending;
    firstUploadAt = null;
    firstDayUploads = 0;
    // Con otra cuenta se vuelve a preguntar por todo lo de este aparato.
    sendFrom = null;
    askSendOff = false;
    mutedAdds.clear();
    mutedRemovals.clear();
    held.clear();
    received = null;
    matched = null;
    outbox.clear();
    sent.clear();
    unmatched.clear();
    links.removeWhere((_, l) => l.auto);
    excluded.clear();
    wishBase.clear();
    wishBefore = null;
    wishFavorites = null;
    agreed.clear();
    unwatched.clear();
    approved.clear();
    remote.loadJson(null);
    applied.clear();
    appliedTo.clear();
    scannedTitles.clear();
    await save();
    await _write('cache', () => null);
    await _saving;
  }

  /// ¿Rensi ya mandó este visto (o uno del mismo título en las 12 h
  /// anteriores o posteriores)? Cubre el hueco entre enviar algo y que Trakt
  /// lo devuelva en la siguiente lectura.
  bool alreadySent(String key, DateTime at) => sent.any(
        (s) =>
            s.key == key &&
            s.watchedAt.difference(at).abs() < const Duration(hours: 12),
      );
}
