import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rensi_iptv/services/epg/epg_matcher.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';
import 'package:rensi_iptv/services/xmltv_parser.dart' show XmltvText;
import 'package:sqlite3/sqlite3.dart';

/// `epg.db`: la guía, en un archivo SQLite PROPIO y fuera del esquema principal.
///
/// Es un dato voluminoso y regenerable: se puede borrar entero sin perder nada
/// del usuario, no viaja en la copia y no obliga a migrar la base principal.
/// Las decisiones del usuario (fuentes, asignaciones) viven en preferencias.
///
/// Esta clase es síncrona: se usa siempre dentro de un isolate (consultas en
/// `EpgRepository`, escritura en `epg_ingest.dart`), nunca en el de la interfaz.
///
/// Cada fuente tiene una GENERACIÓN activa. Una ingesta escribe la siguiente en
/// transacciones cortas, invisible para las consultas, y al terminar cambia el
/// puntero: cancelar o morir a mitad deja la guía anterior intacta.
class EpgDatabase {
  EpgDatabase._(this._db);

  final Database _db;

  static const int _version = 3;

  static EpgDatabase open(String path) {
    var db = _tryOpen(path);
    if (db == null) {
      // Dañada o de otra versión: es regenerable, se empieza de cero.
      deleteFiles(path);
      db = _tryOpen(path);
    }
    if (db == null) throw const FileSystemException('epg.db');
    return EpgDatabase._(db);
  }

  static EpgDatabase memory() =>
      EpgDatabase._(sqlite3.openInMemory()).._create();

  static Database? _tryOpen(String path) {
    Database? db;
    try {
      db = sqlite3.open(path);
      db.execute('PRAGMA busy_timeout = 15000');
      final version = db.userVersion;
      if (version != 0 && version != _version) {
        db.dispose();
        return null;
      }
      if (version == 0) db.execute('PRAGMA auto_vacuum = INCREMENTAL');
      db
        ..execute('PRAGMA journal_mode = WAL')
        // Un corte de luz puede perder la última guía, no corromperla.
        ..execute('PRAGMA synchronous = NORMAL')
        ..execute('PRAGMA temp_store = MEMORY')
        ..execute('PRAGMA cache_size = -2048')
        ..execute('PRAGMA journal_size_limit = 4194304');
      if (version == 0) EpgDatabase._(db)._create();
      db.select('SELECT 1 FROM sources LIMIT 1');
      return db;
    } on SqliteException {
      db?.dispose();
      return null;
    }
  }

  static void deleteFiles(String path) {
    for (final suffix in const ['', '-wal', '-shm', '-journal']) {
      final f = File('$path$suffix');
      if (f.existsSync()) f.deleteSync();
    }
  }

  void _create() {
    transaction(() {
      _db.execute('''
CREATE TABLE IF NOT EXISTS sources(
  id INTEGER PRIMARY KEY, key TEXT NOT NULL UNIQUE, gen INT NOT NULL DEFAULT 0,
  last_ok INT, last_try INT, retry_after INT, error TEXT,
  fails INT NOT NULL DEFAULT 0, cancels INT NOT NULL DEFAULT 0,
  etag TEXT, modified TEXT, signature TEXT NOT NULL DEFAULT '',
  channels INT NOT NULL DEFAULT 0, matched INT NOT NULL DEFAULT 0,
  programmes INT NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS channels(
  id INTEGER PRIMARY KEY, src INT NOT NULL, gen INT NOT NULL,
  guide_id TEXT NOT NULL, name TEXT NOT NULL, folded TEXT NOT NULL);
CREATE INDEX IF NOT EXISTS channels_src ON channels(src, gen);
CREATE TABLE IF NOT EXISTS programmes(
  ch INT NOT NULL, start INT NOT NULL, stop INT NOT NULL,
  title INT NOT NULL, body INT, PRIMARY KEY(ch, start)) WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS titles(
  id INTEGER PRIMARY KEY, title TEXT NOT NULL, folded TEXT);
CREATE TABLE IF NOT EXISTS bodies(id INTEGER PRIMARY KEY, body TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS links(
  playlist TEXT NOT NULL, key TEXT NOT NULL, ch INT NOT NULL,
  shift INT NOT NULL, kind INT NOT NULL,
  PRIMARY KEY(playlist, key)) WITHOUT ROWID;
''');
      _db.userVersion = _version;
    });
  }

  void close() {
    _nowNext?.dispose();
    _range?.dispose();
    _insert?.dispose();
    _title?.dispose();
    _body?.dispose();
    _db.dispose();
  }

  T transaction<T>(T Function() body) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final r = body();
      _db.execute('COMMIT');
      return r;
    } catch (_) {
      if (!_db.autocommit) _db.execute('ROLLBACK');
      rethrow;
    }
  }

  // --- Consultas ----------------------------------------------------------------

  PreparedStatement? _nowNext;
  PreparedStatement? _range;

  /// (canal de la guía, desfase) de cada clave que tenga correspondencia. Con
  /// [keys] null, todas las de la lista.
  Map<String, (int, int)> _links(String playlist, List<String>? keys) {
    if (keys == null) {
      return {
        for (final r in _db.select(
            'SELECT key, ch, shift FROM links WHERE playlist = ?', [playlist]))
          r['key'] as String: (r['ch'] as int, r['shift'] as int),
      };
    }
    final out = <String, (int, int)>{};
    final q = _db.prepare(
        'SELECT ch, shift FROM links WHERE playlist = ? AND key = ?');
    for (final k in keys) {
      final r = q.select([playlist, k]);
      if (r.isNotEmpty) {
        out[k] = (r.first['ch'] as int, r.first['shift'] as int);
      }
    }
    q.dispose();
    return out;
  }

  /// Ahora y siguiente. Los canales sin correspondencia no aparecen.
  Map<String, EpgNowNext> nowNext(
      String playlist, List<String>? keys, int at) {
    final q = _nowNext ??= _db.prepare('''
SELECT p.start, p.stop, t.title, p.body FROM programmes p
JOIN titles t ON t.id = p.title
WHERE p.ch = ?1 AND p.start >= COALESCE(
  (SELECT MAX(start) FROM programmes WHERE ch = ?1 AND start <= ?2), 0)
ORDER BY p.start LIMIT 2''');
    return _links(playlist, keys).map((key, link) {
      EpgProgramme? now, next;
      for (final r in q.select([link.$1, at - link.$2])) {
        final p = _programme(r, link.$2);
        if (p.start > at) {
          next ??= p;
        } else if (p.end > at) {
          now = p;
        }
      }
      return MapEntry(key, EpgNowNext(now, next));
    });
  }

  /// Programas que pisan `[from, to)`, en orden y sin solaparse. Un canal con
  /// correspondencia pero sin programas devuelve lista vacía; sin
  /// correspondencia, no aparece.
  Map<String, List<EpgProgramme>> range(
      String playlist, List<String>? keys, int from, int to) {
    final q = _range ??= _db.prepare('''
SELECT p.start, p.stop, t.title, p.body FROM programmes p
JOIN titles t ON t.id = p.title
WHERE p.ch = ?1 AND p.start < ?3 AND p.start >= COALESCE(
  (SELECT MAX(start) FROM programmes WHERE ch = ?1 AND start <= ?2), 0)
ORDER BY p.start''');
    return _links(playlist, keys).map((key, link) {
      final out = <EpgProgramme>[];
      for (final r in q.select([link.$1, from - link.$2, to - link.$2])) {
        final p = _programme(r, link.$2);
        if (p.end <= from) continue;
        // Guías sucias: si dos programas se pisan, manda el que empieza después.
        if (out.isNotEmpty && out.last.end > p.start) {
          final last = out.removeLast();
          if (p.start > last.start) {
            out.add(EpgProgramme(
              start: last.start,
              end: p.start,
              title: last.title,
              textId: last.textId,
            ));
          }
        }
        out.add(p);
      }
      return MapEntry(key, out);
    });
  }

  static EpgProgramme _programme(Row r, int shift) => EpgProgramme(
        start: (r['start'] as int) + shift,
        end: (r['stop'] as int) + shift,
        title: r['title'] as String,
        textId: r['body'] as int?,
      );

  static const String _separator = '\u001F';

  /// (subtítulo, sinopsis) de un `textId`.
  (String?, String?) body(int textId) {
    final r = _db.select('SELECT body FROM bodies WHERE id = ?', [textId]);
    if (r.isEmpty) return (null, null);
    final parts = (r.first['body'] as String).split(_separator);
    String? clean(String s) => s.isEmpty ? null : s;
    return parts.length == 1
        ? (null, clean(parts[0]))
        : (clean(parts[0]), clean(parts[1]));
  }

  /// Programas cuyo título contiene todas las palabras de [query], que aún no
  /// han terminado en [from] y empiezan antes de [to].
  List<EpgSearchHit> search(String query, int from, int to,
      {String? playlist, int limit = 50}) {
    final words = EpgMatcher.fold(query)
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return const [];
    // Una ñ escrita con n también vale: el índice ya la guarda plegada.
    final where = [
      for (final _ in words) "COALESCE(folded, title) LIKE ? ESCAPE '\\'"
    ].join(' AND ');
    final like = [
      for (final w in words)
        '%${w.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%'
    ];
    final rows = _db.select('''
WITH hit(id) AS MATERIALIZED (SELECT id FROM titles WHERE $where)
SELECT l.playlist, l.key, l.shift, p.start, p.stop, p.body, t.title
FROM links l JOIN programmes p ON p.ch = l.ch JOIN titles t ON t.id = p.title
WHERE p.title IN (SELECT id FROM hit)
  AND p.stop + l.shift > ? AND p.start + l.shift < ?
  ${playlist == null ? '' : 'AND l.playlist = ?'}
ORDER BY p.start + l.shift LIMIT ?''',
        [...like, from, to, if (playlist != null) playlist, limit]);
    return [
      for (final r in rows)
        EpgSearchHit(r['playlist'] as String, r['key'] as String,
            _programme(r, r['shift'] as int)),
    ];
  }

  /// Canales de las guías activas, para la asignación manual.
  List<EpgGuideChannel> guideChannels(String query, {int limit = 200}) {
    final words = EpgMatcher.fold(query)
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .toList();
    final rows = _db.select('''
SELECT c.id, c.guide_id, c.name, s.key FROM channels c
JOIN sources s ON s.id = c.src AND s.gen = c.gen
WHERE ${words.isEmpty ? '1' : [for (final _ in words) "c.folded LIKE ? ESCAPE '\\'"].join(' AND ')}
ORDER BY c.folded LIMIT ?''', [
      for (final w in words)
        '%${w.replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')}%',
      limit,
    ]);
    return [
      for (final r in rows)
        EpgGuideChannel(
          rowId: r['id'] as int,
          guideId: r['guide_id'] as String,
          name: (r['name'] as String).split('\n').first,
          sourceKey: r['key'] as String,
        ),
    ];
  }

  /// Canal de la guía que usa [key] y cómo se eligió, o null.
  (EpgGuideChannel, EpgMatchKind)? linkOf(String playlist, String key) {
    final r = _db.select('''
SELECT c.id, c.guide_id, c.name, s.key AS source, l.kind FROM links l
JOIN channels c ON c.id = l.ch JOIN sources s ON s.id = c.src
WHERE l.playlist = ? AND l.key = ?''', [playlist, key]);
    if (r.isEmpty) return null;
    final row = r.first;
    return (
      EpgGuideChannel(
        rowId: row['id'] as int,
        guideId: row['guide_id'] as String,
        name: (row['name'] as String).split('\n').first,
        sourceKey: row['source'] as String,
      ),
      EpgMatchKind.values[row['kind'] as int],
    );
  }

  bool hasProgrammes(int channelRow) => _db.select(
      'SELECT 1 FROM programmes WHERE ch = ? LIMIT 1', [channelRow]).isNotEmpty;

  List<EpgSourceStatus> statuses() {
    DateTime? time(Object? v) => v == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch((v as int) * 1000);
    return [
      for (final r in _db.select('SELECT * FROM sources ORDER BY id'))
        EpgSourceStatus(
          sourceId: r['key'] as String,
          lastSuccess: time(r['last_ok']),
          lastAttempt: time(r['last_try']),
          retryAfter: time(r['retry_after']),
          error: r['error'] as String?,
          failures: r['fails'] as int,
          cancels: r['cancels'] as int,
          channels: r['channels'] as int,
          matched: r['matched'] as int,
          programmes: r['programmes'] as int,
          signature: r['signature'] as String,
        ),
    ];
  }

  // --- Correspondencia ------------------------------------------------------------

  /// Rehace la correspondencia de [playlist] con las guías activas de
  /// [sources] (en orden de prioridad). [manual]: clave → identificador.
  /// Devuelve cuántos canales tienen guía.
  int relink(
    String playlist,
    List<EpgChannelRef> channels, {
    required List<EpgSourceConfig> sources,
    Map<String, String> manual = const {},
    int? now,
  }) {
    final order = <String, int>{
      for (final (i, s) in sources
          .where((s) => s.enabled && s.servesPlaylist(playlist))
          .indexed)
        s.id: i,
    };
    final shift = {for (final s in sources) s.id: s.shiftMinutes * 60};
    final guide = [
      for (final r in _db.select('''
SELECT c.id, c.guide_id, c.name, s.key FROM channels c
JOIN sources s ON s.id = c.src AND s.gen = c.gen'''))
        if (order.containsKey(r['key']))
          EpgGuideChannel(
            rowId: r['id'] as int,
            guideId: r['guide_id'] as String,
            name: r['name'] as String,
            sourceKey: r['key'] as String,
            order: order[r['key']]!,
          ),
    ];
    final matcher = EpgMatcher(guide);
    final at = now ?? epgSeconds(DateTime.now());
    final alive = _db.prepare(
        'SELECT 1 FROM programmes WHERE ch = ? AND start > ? LIMIT 1');
    final live = <int, bool>{};
    // Un canal declarado pero sin programas recientes no tapa a otro que sí.
    bool isAlive(EpgGuideChannel c) => live[c.rowId] ??=
        alive.select([c.rowId, at - 12 * 3600]).isNotEmpty;

    final insert = _db.prepare(
        'INSERT OR REPLACE INTO links(playlist, key, ch, shift, kind) '
        'VALUES(?, ?, ?, ?, ?)');
    try {
      return _maybeTransaction(() {
        _db.execute('DELETE FROM links WHERE playlist = ?', [playlist]);
        final done = <String>{};
        var matched = 0;
        for (final c in channels) {
          if (!done.add(c.key)) continue;
          final found = matcher.candidates(c, manual: manual[c.key]);
          if (found.isEmpty) continue;
          final (g, kind) =
              found.firstWhere((m) => isAlive(m.$1), orElse: () => found.first);
          insert.execute([
            playlist, c.key, g.rowId, //
            (shift[g.sourceKey] ?? 0) + c.shiftSeconds, kind.index,
          ]);
          if (isAlive(g)) matched++;
        }
        return matched;
      });
    } finally {
      alive.dispose();
      insert.dispose();
    }
  }

  void beginBatch() => _db.execute('BEGIN IMMEDIATE');
  void commitBatch() => _db.execute('COMMIT');
  void rollbackBatch() {
    if (!_db.autocommit) _db.execute('ROLLBACK');
  }

  Map<int, String> guideIds() => {
        for (final r in _db.select('SELECT id, guide_id FROM channels'))
          r['id'] as int: r['guide_id'] as String,
      };

  T _maybeTransaction<T>(T Function() body) =>
      _db.autocommit ? transaction(body) : body();

  void forgetPlaylist(String playlist) {
    _db.execute('DELETE FROM links WHERE playlist = ?', [playlist]);
  }

  // --- Escritura --------------------------------------------------------------------

  PreparedStatement? _insert, _title, _body;

  int sourceRow(String key) {
    _db.execute('INSERT OR IGNORE INTO sources(key) VALUES(?)', [key]);
    return _db.select('SELECT id FROM sources WHERE key = ?', [key]).first['id']
        as int;
  }

  ({int gen, String? etag, String? modified, String signature, int programmes})
      sourceState(int src) {
    final r = _db.select('SELECT * FROM sources WHERE id = ?', [src]).first;
    return (
      gen: r['gen'] as int,
      etag: r['etag'] as String?,
      modified: r['modified'] as String?,
      signature: r['signature'] as String,
      programmes: r['programmes'] as int,
    );
  }

  void markAttempt(int src, int at) => _db
      .execute('UPDATE sources SET last_try = ? WHERE id = ?', [at, src]);

  void markFailure(int src, String code, {int? retryAfter}) => _db.execute(
      'UPDATE sources SET error = ?, retry_after = ?, fails = fails + 1 '
      'WHERE id = ?',
      [code, retryAfter, src]);

  void markCancelled(int src) => _db
      .execute('UPDATE sources SET cancels = cancels + 1 WHERE id = ?', [src]);

  /// La guía no ha cambiado en el servidor (304).
  void markUnchanged(int src, int at) => _db.execute(
      'UPDATE sources SET last_ok = ?, error = NULL, retry_after = NULL, '
      'fails = 0, cancels = 0 '
      'WHERE id = ?',
      [at, src]);

  int addChannel(int src, int gen, String guideId, List<String> names) {
    _db.execute(
        'INSERT INTO channels(src, gen, guide_id, name, folded) '
        'VALUES(?, ?, ?, ?, ?)',
        [
          src, gen, guideId, //
          names.isEmpty ? guideId : names.join('\n'),
          EpgMatcher.fold('${names.join(' ')} $guideId'),
        ]);
    return _db.lastInsertRowId;
  }

  // Textos ya escritos en esta ingesta: ni se decodifican otra vez.
  final Set<int> _known = {};
  final XmltvText _joined = XmltvText();

  /// Longitud máxima de una sinopsis, en bytes.
  static const int maxBody = 800;

  /// Lo que pueden ocupar en total las sinopsis de una guía. Se reparte por
  /// canales: como cada uno viene en orden de fechas, lo que se queda sin
  /// sinopsis es lo más lejano, y mañana ya la tendrá.
  static const int bodiesBudget = 96 * 1024 * 1024;
  int _bodyBytesPerChannel = 1 << 40;
  final Map<int, int> _bodyBytes = {};

  void shareBodies(int channels) {
    _bodyBytes.clear();
    _bodyBytesPerChannel =
        channels == 0 ? bodiesBudget : bodiesBudget ~/ channels;
  }

  /// Escribe un programa. Títulos y sinopsis se guardan una sola vez (el mismo
  /// se repite entre las variantes HD/SD y de un día a otro): el identificador
  /// es la huella de sus bytes, así que no hace falta buscarlo.
  void addProgramme(int ch, int start, int stop, XmltvText title,
      XmltvText subtitle, XmltvText description) {
    final titleId = _hash(title, title.length);
    if (_remember(titleId)) {
      final text = title.toString();
      final folded = EpgMatcher.fold(text);
      (_title ??= _db.prepare(
              'INSERT OR IGNORE INTO titles(id, title, folded) VALUES(?, ?, ?)'))
          .execute([titleId, text, folded == text ? null : folded]);
    }
    int? bodyId;
    if (description.isNotEmpty || subtitle.isNotEmpty) {
      var text = description;
      if (subtitle.isNotEmpty) {
        text = _joined..clear();
        for (var i = 0; i < subtitle.length; i++) {
          text.addByte(subtitle[i]);
        }
        text.addByte(0x1F);
        for (var i = 0; i < description.length; i++) {
          text.addByte(description[i]);
        }
      }
      var n = text.length;
      if (n > maxBody) {
        n = maxBody;
        while (n > 0 && text[n] & 0xC0 == 0x80) {
          n--; // sin partir un carácter
        }
      }
      bodyId = _hash(text, n);
      if (!_known.contains(bodyId) &&
          (_bodyBytes[ch] ?? 0) + n > _bodyBytesPerChannel) {
        bodyId = null;
      } else if (_remember(bodyId)) {
        _bodyBytes[ch] = (_bodyBytes[ch] ?? 0) + n;
        var s = text.toString();
        if (n < text.length) s = '${_cut(text, n)}…';
        (_body ??= _db.prepare(
                'INSERT OR IGNORE INTO bodies(id, body) VALUES(?, ?)'))
            .execute([bodyId, s]);
      }
    }
    (_insert ??= _db.prepare('INSERT OR REPLACE INTO '
            'programmes(ch, start, stop, title, body) VALUES(?, ?, ?, ?, ?)'))
        .execute([ch, start, stop, titleId, bodyId]);
  }

  static String _cut(XmltvText t, int n) => utf8.decode(
      Uint8List.fromList([for (var i = 0; i < n; i++) t[i]]),
      allowMalformed: true);

  bool _remember(int id) {
    if (_known.length > 40000) _known.clear();
    return _known.add(id);
  }

  /// Dos huellas de 29 bits con mezclas distintas. Aritmética de enteros
  /// pequeños: en 32 bits, multiplicar enteros de 64 crea un objeto por byte.
  static int _hash(XmltvText t, int n) {
    var a = 0x1A2B3C, b = 5381;
    for (var i = 0; i < n; i++) {
      final x = t[i];
      a = 0x1FFFFFFF & (a + x);
      a = 0x1FFFFFFF & (a + ((0x0007FFFF & a) << 10));
      a ^= a >> 6;
      b = 0x1FFFFFFF & (((b & 0x00FFFFFF) << 5) + b) ^ x;
    }
    a = 0x1FFFFFFF & (a + ((0x03FFFFFF & a) << 3));
    a ^= a >> 11;
    a = 0x1FFFFFFF & (a + ((0x00003FFF & a) << 15));
    return a * 0x20000000 + b;
  }

  /// Programas sin final: acaban donde empieza el siguiente, o a la hora.
  void closeOpenEnds(int src, int gen) {
    _db.execute('''
UPDATE programmes SET stop = MIN(start + 21600, COALESCE(
  (SELECT MIN(n.start) FROM programmes n
   WHERE n.ch = programmes.ch AND n.start > programmes.start), start + 3600))
WHERE stop = 0 AND ch IN (SELECT id FROM channels WHERE src = ? AND gen = ?)''',
        [src, gen]);
  }

  /// Copia a la generación [gen] lo ya emitido que la guía nueva no trae: los
  /// proveedores recortan el pasado y el archivo (catch-up) lo necesita.
  void carryPast(int src, int oldGen, int gen, int now,
      int Function(String guideId) keepSeconds) {
    if (oldGen == 0) return;
    final old = {
      for (final r in _db.select(
          'SELECT id, guide_id FROM channels WHERE src = ? AND gen = ?',
          [src, oldGen]))
        r['guide_id'] as String: r['id'] as int,
    };
    final first =
        _db.prepare('SELECT MIN(start) AS s FROM programmes WHERE ch = ?');
    final copy = _db.prepare('''
INSERT OR IGNORE INTO programmes(ch, start, stop, title, body)
SELECT ?1, start, stop, title, body FROM programmes
WHERE ch = ?2 AND start < ?3 AND stop <= ?3 AND stop > ?4''');
    for (final r in _db.select(
        'SELECT id, guide_id FROM channels WHERE src = ? AND gen = ?',
        [src, gen])) {
      final from = old[r['guide_id']];
      if (from == null) continue;
      final id = r['id'] as int;
      final start = first.select([id]).first['s'] as int?;
      if (start == null) continue; // sin programas nuevos no hay canal
      copy.execute([
        id, from, start < now ? start : now, //
        now - keepSeconds(r['guide_id'] as String),
      ]);
    }
    first.dispose();
    copy.dispose();
  }

  /// Lo que la generación [gen] tiene por emitir entre [now] y [horizon], y
  /// hasta cuándo llega: con esto se decide si una guía nueva mejora la que hay.
  /// [used] descarta los canales que ya no le sirven a nadie.
  ({int count, int end}) reach(int src, int gen, int now, int horizon,
      {bool Function(int row, String guideId)? used}) {
    if (gen == 0) return (count: 0, end: 0);
    final q = _db.prepare('SELECT COUNT(*) AS n, MAX(stop) AS e FROM programmes '
        'WHERE ch = ? AND stop > ? AND start < ?');
    var count = 0, end = 0;
    for (final r in _db.select(
        'SELECT id, guide_id FROM channels WHERE src = ? AND gen = ?',
        [src, gen])) {
      final id = r['id'] as int;
      if (used != null && !used(id, r['guide_id'] as String)) continue;
      final x = q.select([id, now, horizon]).first;
      count += x['n'] as int;
      final e = x['e'] as int? ?? 0;
      if (e > end) end = e;
    }
    q.dispose();
    return (count: count, end: end);
  }

  /// Canales de la guía que usan ahora mismo las claves [keys] de [playlist].
  Set<int> linkedRows(String playlist, Set<String> keys) => {
        for (final r in _db.select(
            'SELECT key, ch FROM links WHERE playlist = ?', [playlist]))
          if (keys.contains(r['key'])) r['ch'] as int,
      };

  /// Completa una guía que llegó cortada con lo que falte y sí estaba en la
  /// anterior: los canales que no llegaron y el final del último.
  void carryMissing(int src, int oldGen, int gen, int now) {
    if (oldGen == 0) return;
    final fresh = {
      for (final r in _db.select(
          'SELECT id, guide_id FROM channels WHERE src = ? AND gen = ?',
          [src, gen]))
        r['guide_id'] as String: r['id'] as int,
    };
    final last =
        _db.prepare('SELECT MAX(stop) AS e FROM programmes WHERE ch = ?');
    final alive = _db
        .prepare('SELECT 1 FROM programmes WHERE ch = ? AND stop > ? LIMIT 1');
    final copy = _db.prepare('''
INSERT OR IGNORE INTO programmes(ch, start, stop, title, body)
SELECT ?1, start, stop, title, body FROM programmes
WHERE ch = ?2 AND start >= ?3 AND stop > ?4''');
    for (final r in _db.select(
        'SELECT id, guide_id, name, folded FROM channels '
        'WHERE src = ? AND gen = ?',
        [src, oldGen])) {
      if (alive.select([r['id'], now]).isEmpty) continue;
      var id = fresh[r['guide_id']];
      if (id == null) {
        _db.execute(
            'INSERT INTO channels(src, gen, guide_id, name, folded) '
            'VALUES(?, ?, ?, ?, ?)',
            [src, gen, r['guide_id'], r['name'], r['folded']]);
        id = _db.lastInsertRowId;
      }
      copy.execute(
          [id, r['id'], last.select([id]).first['e'] as int? ?? 0, now]);
    }
    last.dispose();
    alive.dispose();
    copy.dispose();
  }

  // --- Guía de versiones anteriores -------------------------------------------------

  final Map<String, int> _legacyRows = {};
  int _legacySrc = 0;

  /// Empieza a traer la guía de una versión anterior como si la hubiera bajado
  /// la fuente [key]. False si esa fuente ya tiene guía propia.
  bool legacyBegin(String key) {
    _legacySrc = sourceRow(key);
    if (sourceState(_legacySrc).gen > 0) return false;
    sweep();
    _legacyRows.clear();
    shareBodies(0);
    return true;
  }

  /// (canal, inicio, fin, título, sinopsis).
  void legacyAdd(List<(String, int, int, String, String?)> rows) {
    XmltvText text(String s) {
      final t = XmltvText();
      utf8.encode(s).forEach(t.addByte);
      return t;
    }

    final none = XmltvText();
    transaction(() {
      for (final (channel, start, stop, title, description) in rows) {
        final row = _legacyRows[channel] ??=
            addChannel(_legacySrc, 1, channel, const []);
        addProgramme(row, start, stop, text(title), none,
            description == null ? none : text(description));
      }
    });
  }

  /// La activa SIN fecha de descarga: la fuente queda pendiente de actualizar.
  /// [signature] dice de qué dirección era, para juzgar la primera descarga.
  void legacyEnd(int now, String signature) {
    activate(_legacySrc, 1,
        at: now,
        channels: _legacyRows.length,
        programmes: countProgrammes(_legacySrc, 1),
        signature: signature);
    _db.execute('UPDATE sources SET last_ok = NULL WHERE id = ?', [_legacySrc]);
    _legacyRows.clear();
    _known.clear();
  }

  int countProgrammes(int src, int gen) => _db.select('''
SELECT COUNT(*) AS n FROM programmes
WHERE ch IN (SELECT id FROM channels WHERE src = ? AND gen = ?)''',
      [src, gen]).first['n'] as int;

  void activate(int src, int gen,
      {required int at,
      required int channels,
      required int programmes,
      required String signature,
      String? etag,
      String? modified}) {
    _db.execute('''
UPDATE sources SET gen = ?, last_ok = ?, error = NULL, retry_after = NULL,
  fails = 0, cancels = 0,
  channels = ?, programmes = ?, signature = ?, etag = ?, modified = ?
WHERE id = ?''',
        [gen, at, channels, programmes, signature, etag, modified, src]);
  }

  void setMatched(String sourceKey) {
    _db.execute('''
UPDATE sources SET matched = (SELECT COUNT(*) FROM links l
  JOIN channels c ON c.id = l.ch WHERE c.src = sources.id)
WHERE key = ?''', [sourceKey]);
  }

  /// Borra lo que no pertenece a ninguna generación activa, por canales y en
  /// transacciones cortas: una consulta de la interfaz no espera al borrado.
  void sweep({void Function()? pause}) {
    final dead = [
      for (final r in _db.select('''
SELECT c.id FROM channels c LEFT JOIN sources s ON s.id = c.src
WHERE s.id IS NULL OR s.gen <> c.gen'''))
        r['id'] as int,
    ];
    for (var i = 0; i < dead.length; i += 50) {
      final part = dead.skip(i).take(50).join(',');
      transaction(() {
        _db
          ..execute('DELETE FROM programmes WHERE ch IN ($part)')
          ..execute('DELETE FROM channels WHERE id IN ($part)');
      });
      pause?.call();
    }
  }

  /// Quita de una fuente los programas terminados hace más de lo que se conserva, los textos que
  /// ya nadie usa, y devuelve el espacio al sistema.
  void purge(int src, int now, {required int Function(int ch) keepSeconds}) {
    final ids = [
      for (final r
          in _db.select('SELECT id FROM channels WHERE src = ?', [src]))
        r['id'] as int,
    ];
    for (var i = 0; i < ids.length; i += 200) {
      transaction(() {
        for (final id in ids.skip(i).take(200)) {
          final cut = now - keepSeconds(id);
          _db.execute(
              'DELETE FROM programmes WHERE ch = ? AND start < ? AND stop <= ?',
              [id, cut, cut]);
        }
      });
    }
    _dropOrphans();
    _known.clear();
    _db
      ..execute('PRAGMA incremental_vacuum')
      ..execute('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  /// Textos que ya no usa ningún programa.
  void _dropOrphans() {
    for (final (table, column) in const [('titles', 'title'), ('bodies', 'body')]) {
      final orphans = [
        for (final r in _db.select('SELECT id FROM $table WHERE id NOT IN '
            '(SELECT $column FROM programmes WHERE $column IS NOT NULL)'))
          r['id'] as int,
      ];
      for (var i = 0; i < orphans.length; i += 1000) {
        final part = orphans.skip(i).take(1000).join(',');
        transaction(
            () => _db.execute('DELETE FROM $table WHERE id IN ($part)'));
      }
    }
  }

  /// Quita la fuente de la vista. El disco lo devuelve [cleanStep], por partes.
  void removeSource(String key) {
    transaction(() {
      _db
        ..execute(
            'DELETE FROM links WHERE ch IN (SELECT c.id FROM channels c '
            'JOIN sources s ON s.id = c.src WHERE s.key = ?)',
            [key])
        ..execute('DELETE FROM sources WHERE key = ?', [key]);
    });
  }

  /// Un trozo de limpieza (canales muertos, textos sueltos o páginas libres).
  /// Devuelve false cuando ya no queda nada: quien llama deja pasar las demás
  /// consultas entre trozo y trozo.
  bool cleanStep() {
    final dead = _db.select('''
SELECT c.id FROM channels c LEFT JOIN sources s ON s.id = c.src
WHERE s.id IS NULL LIMIT 200''');
    if (dead.isNotEmpty) {
      final part = [for (final r in dead) r['id']].join(',');
      transaction(() => _db
        ..execute('DELETE FROM programmes WHERE ch IN ($part)')
        ..execute('DELETE FROM channels WHERE id IN ($part)'));
      _cleaning = true;
      return true;
    }
    if (_cleaning) {
      _cleaning = false;
      _dropOrphans();
      return true;
    }
    int free() => _db.select('PRAGMA freelist_count').first.values.first as int;
    final before = free();
    if (before > 0) {
      _db.execute('PRAGMA incremental_vacuum(4000)');
      final after = free();
      if (after > 0 && after < before) return true;
    }
    _db.execute('PRAGMA wal_checkpoint(TRUNCATE)');
    return false;
  }

  bool _cleaning = false;

  /// «Limpiar guía».
  void clear() {
    transaction(() {
      for (final t in const [
        'programmes', 'titles', 'bodies', 'links', 'channels', 'sources', //
      ]) {
        _db.execute('DELETE FROM $t');
      }
    });
    _db
      ..execute('PRAGMA incremental_vacuum')
      ..execute('PRAGMA wal_checkpoint(TRUNCATE)');
  }
}
