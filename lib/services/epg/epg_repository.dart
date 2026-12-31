import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/epg/epg_channels.dart';
import 'package:rensi_iptv/services/epg/epg_database.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:sqlite3_flutter_libs/sqlite3_flutter_libs.dart';

/// Lo que la interfaz necesita de la guía guardada. ES EL CONTRATO que usan las
/// demás pantallas (En vivo, reproductor): no cambia sin avisar. Los tests ponen
/// aquí datos inventados.
///
/// Las claves de canal salen de [EpgChannels.keyOf]. Todo puede lanzar si la base
/// está ocupada o dañada: quien pregunta lo trata como «aún no se sabe».
abstract class EpgStore {
  /// Cambia cuando hay guía nueva, otra correspondencia o se ha vaciado.
  Listenable get changes;

  /// Programas que pisan `[from, to)` por clave de canal. Una clave ausente no
  /// tiene guía asignada.
  Future<Map<String, List<EpgProgramme>>> range(
      String playlistId, List<String>? keys, DateTime from, DateTime to);

  /// Ahora y siguiente. [keys] null = todos los canales de la lista.
  Future<Map<String, EpgNowNext>> nowNext(
      String playlistId, List<String>? keys, DateTime at);

  /// Completa [programme] con subtítulo y sinopsis.
  Future<EpgProgramme> details(EpgProgramme programme);
}

extension EpgStoreItems on EpgStore {
  /// Lo que se emite y lo que sigue en el canal [item], en orden, durante
  /// [ahead]. Vacío = la guía guardada no lo tiene (toca preguntar al panel, ver
  /// `EpgPanel`).
  Future<List<EpgProgramme>> upcoming(String playlistId, ContentItem item,
      {Duration ahead = const Duration(hours: 8), DateTime? now}) async {
    final key = EpgChannels.keyOf(item);
    final at = now ?? DateTime.now();
    return (await range(playlistId, [key], at, at.add(ahead)))[key] ??
        const [];
  }
}

/// Acceso a `epg.db` desde la interfaz. Todas las consultas corren en UN isolate
/// propio que vive mientras la app: ni una lectura de disco en el de la
/// interfaz.
class EpgRepository implements EpgStore {
  EpgRepository({this.path, this.setup});

  static final EpgRepository instance = EpgRepository();

  /// Ruta de la base; null = `epg.db` en la carpeta de datos de la app.
  final String? path;

  /// Preparación de cada isolate (tests).
  final void Function()? setup;

  final ValueNotifier<int> _changes = ValueNotifier(0);
  @override
  Listenable get changes => _changes;
  void notifyChanged() => _changes.value++;

  Future<String> databasePath() async =>
      path ?? '${(await getApplicationSupportDirectory()).path}/epg.db';

  Future<SendPort>? _worker;
  Isolate? _isolate;
  Completer<void>? _exited;

  Future<SendPort> _start() async {
    if (path == null && Platform.isAndroid) {
      try {
        // Android antiguos: hay que cargar la biblioteca antes de abrirla.
        await applyWorkaroundToOpenSqlite3OnOldAndroidVersions();
      } catch (_) {}
    }
    final file = await databasePath();
    final ready = ReceivePort();
    _isolate = await Isolate.spawn(_serve, (ready.sendPort, file, setup),
        debugName: 'epg-db', errorsAreFatal: true, onError: ready.sendPort);
    final first = await ready.first;
    if (first is! SendPort) {
      throw StateError('epg.db');
    }
    // Si el isolate muere, la próxima consulta levanta otro.
    final exited = _exited = Completer<void>();
    final exit = ReceivePort();
    exit.listen((_) {
      exit.close();
      // Solo el suyo: tras `dispose` puede haber ya otro en marcha.
      if (identical(_exited, exited)) _worker = null;
      exited.complete();
    });
    _isolate!.addOnExitListener(exit.sendPort);
    return first;
  }

  static void _serve((SendPort, String, void Function()?) args) {
    final (ready, file, setup) = args;
    setup?.call();
    final db = EpgDatabase.open(file);
    final port = ReceivePort();
    ready.send(port.sendPort);
    port.listen((message) {
      if (message is! (SendPort, Object? Function(EpgDatabase))) {
        db.close();
        port.close();
        return;
      }
      final (reply, query) = message;
      try {
        reply.send((true, query(db)));
      } catch (e) {
        reply.send((false, e.runtimeType.toString()));
      }
    });
  }

  /// Ejecuta [query] en el isolate de la guía. Lo que capture debe poder
  /// enviarse entre isolates: por eso los métodos de abajo la construyen en
  /// funciones estáticas, sin `this`.
  Future<T> _run<T>(Object? Function(EpgDatabase) query,
      {Duration timeout = const Duration(seconds: 30)}) async {
    SendPort worker;
    try {
      worker = await (_worker ??= _start());
    } catch (_) {
      _worker = null;
      rethrow;
    }
    final reply = ReceivePort();
    worker.send((reply.sendPort, query));
    try {
      final (ok, value) = await reply.first
          .timeout(timeout) as (bool, Object?);
      if (!ok) throw StateError('epg: $value');
      return value as T;
    } finally {
      reply.close();
    }
  }

  @override
  Future<Map<String, List<EpgProgramme>>> range(
          String playlistId, List<String>? keys, DateTime from, DateTime to) =>
      _run(_qRange(playlistId, keys, epgSeconds(from), epgSeconds(to)));

  static Object? Function(EpgDatabase) _qRange(
          String p, List<String>? k, int a, int b) =>
      (db) => db.range(p, k, a, b);

  @override
  Future<Map<String, EpgNowNext>> nowNext(
          String playlistId, List<String>? keys, DateTime at) =>
      _run(_qNowNext(playlistId, keys, epgSeconds(at)));

  static Object? Function(EpgDatabase) _qNowNext(
          String p, List<String>? k, int at) =>
      (db) => db.nowNext(p, k, at);

  @override
  Future<EpgProgramme> details(EpgProgramme programme) async {
    final id = programme.textId;
    if (id == null) return programme;
    final (subtitle, description) = await _run<(String?, String?)>(_qBody(id));
    return programme.withDetails(subtitle, description);
  }

  static Object? Function(EpgDatabase) _qBody(int id) => (db) => db.body(id);

  /// Programas por título, sin distinguir tildes ni mayúsculas, desde [from].
  /// Es la entrada para la búsqueda global.
  Future<List<EpgSearchHit>> search(
    String query, {
    String? playlistId,
    DateTime? from,
    Duration ahead = const Duration(days: 7),
    int limit = 50,
  }) {
    final a = from ?? DateTime.now();
    return _run(_qSearch(
        query, playlistId, epgSeconds(a), epgSeconds(a.add(ahead)), limit));
  }

  static Object? Function(EpgDatabase) _qSearch(
          String q, String? p, int a, int b, int limit) =>
      (db) => db.search(q, a, b, playlist: p, limit: limit);

  Future<List<EpgGuideChannel>> guideChannels(String query,
          {int limit = 200}) =>
      _run(_qGuide(query, limit));

  static Object? Function(EpgDatabase) _qGuide(String q, int limit) =>
      (db) => db.guideChannels(q, limit: limit);

  Future<(EpgGuideChannel, EpgMatchKind)?> linkOf(
          String playlistId, String channelKey) =>
      _run(_qLink(playlistId, channelKey));

  static Object? Function(EpgDatabase) _qLink(String p, String k) =>
      (db) => db.linkOf(p, k);

  Future<bool> hasProgrammes(int guideRow) => _run(_qHas(guideRow));

  static Object? Function(EpgDatabase) _qHas(int row) =>
      (db) => db.hasProgrammes(row);

  Future<List<EpgSourceStatus>> statuses() => _run(_qStatuses);
  static Object? _qStatuses(EpgDatabase db) => db.statuses();

  /// Rehace la correspondencia canal ↔ guía. Devuelve los canales con guía.
  Future<int> relink(
    String playlistId,
    List<EpgChannelRef> channels, {
    required List<EpgSourceConfig> sources,
    Map<String, String> manual = const {},
    int? now,
  }) async {
    final n =
        await _run<int>(_qRelink(playlistId, channels, sources, manual, now));
    notifyChanged();
    return n;
  }

  static Object? Function(EpgDatabase) _qRelink(
          String p,
          List<EpgChannelRef> c,
          List<EpgSourceConfig> s,
          Map<String, String> m,
          int? now) =>
      (db) {
        final n = db.relink(p, c, sources: s, manual: m, now: now);
        for (final x in s) {
          db.setMatched(x.id);
        }
        return n;
      };

  Future<void> removeSource(String sourceId) async {
    await _run<Object?>(_qRemove(sourceId));
    notifyChanged();
    // El disco se devuelve por partes: entre una y otra pasan las consultas.
    while (await _run<bool>(_qClean, timeout: const Duration(minutes: 3))) {}
  }

  static Object? _qClean(EpgDatabase db) => db.cleanStep();

  /// Trae la guía que una versión anterior guardó en la base principal. [read]
  /// da las filas por tandas (lista vacía = fin). False si no hacía falta.
  Future<bool> importLegacy(
      String sourceId,
      Future<List<(String, int, int, String, String?)>> Function() read,
      {int? now, String signature = ''}) async {
    var rows = await read();
    if (rows.isEmpty || !await _run<bool>(_qLegacyBegin(sourceId))) {
      return false;
    }
    while (rows.isNotEmpty) {
      await _run<Object?>(_qLegacyAdd(rows));
      rows = await read();
    }
    await _run<Object?>(_qLegacyEnd(
        now ?? epgSeconds(DateTime.now()), signature));
    return true;
  }

  static Object? Function(EpgDatabase) _qLegacyBegin(String id) =>
      (db) => db.legacyBegin(id);
  static Object? Function(EpgDatabase) _qLegacyAdd(
          List<(String, int, int, String, String?)> rows) =>
      (db) {
        db.legacyAdd(rows);
        return null;
      };
  static Object? Function(EpgDatabase) _qLegacyEnd(
          int now, String signature) =>
      (db) {
        db.legacyEnd(now, signature);
        return null;
      };

  static Object? Function(EpgDatabase) _qRemove(String id) => (db) {
        db.removeSource(id);
        return null;
      };

  /// «Limpiar guía»: borra todo lo descargado. Fuentes y asignaciones, que son
  /// del usuario, se conservan.
  Future<void> clear() async {
    await _run<Object?>(_qClear, timeout: const Duration(minutes: 3));
    notifyChanged();
  }

  static Object? _qClear(EpgDatabase db) {
    db.clear();
    return null;
  }

  /// Bytes que ocupa la guía en disco.
  Future<int> sizeOnDisk() async {
    final file = await databasePath();
    var total = 0;
    for (final s in const ['', '-wal']) {
      final f = File('$file$s');
      if (await f.exists()) total += await f.length();
    }
    return total;
  }

  /// Termina cuando el isolate ha cerrado la base y ha salido: desde ahí nadie
  /// toca ya `epg.db` ni sus `-wal`/`-shm`, y la carpeta se puede borrar.
  Future<void> dispose() async {
    final worker = _worker;
    _worker = null;
    if (worker == null) return;
    try {
      final port = await worker;
      final exited = _exited!.future;
      port.send(null);
      await exited.timeout(const Duration(seconds: 30));
    } catch (_) {}
  }
}
