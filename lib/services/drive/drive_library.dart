import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_name_parser.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/tmdb_service.dart';

class DriveFolderRef {
  const DriveFolderRef(this.id, this.name,
      {this.byLink = false,
      this.missing = false,
      this.viaPicker = false,
      this.file = false});

  /// Un vídeo suelto que la persona eligió en Google, no una carpeta.
  const DriveFolderRef.looseFile(this.id)
      : name = '',
        byLink = false,
        missing = false,
        viaPicker = false,
        file = true;
  final String id;
  final String name;

  /// Añadida con un enlace compartido: se lee sin cuenta.
  final bool byLink;

  /// La última vez Google dijo que ya no existe (o que ya no se comparte). Se
  /// recuerda para poder decirlo y dejar quitarla.
  final bool missing;

  /// Marcada en el selector de Google con el permiso mínimo: Drive da la
  /// carpeta pero no su contenido. Se recuerda para leerla entera en cuanto
  /// haya lectura de todo el Drive.
  final bool viaPicker;

  /// No es una carpeta sino un vídeo suelto, elegido uno a uno en Google
  /// cuando el permiso alcanzaba solo a eso. Se recuerda para que elegir
  /// carpetas después lo sume en vez de pisarlo.
  final bool file;

  DriveFolderRef withMissing(bool missing) => DriveFolderRef(id, name,
      byLink: byLink, missing: missing, viaPicker: viaPicker, file: file);

  /// No es una carpeta: «todo lo que la persona eligió en Google», cuando el
  /// permiso alcanza solo a eso.
  static const pickedId = '__picked__';
  static const picked = DriveFolderRef(pickedId, '');
  bool get isPicked => id == pickedId;

  Map<String, dynamic> toJson() =>
      {
        'id': id,
        'name': name,
        if (byLink) 'link': true,
        if (missing) 'gone': true,
        if (viaPicker) 'pick': true,
        if (file) 'file': true,
      };

  /// El identificador de carpeta de un enlace de Drive, o null.
  static String? idFromLink(String text) {
    final uri = Uri.tryParse(text.trim());
    if (uri == null || uri.host != 'drive.google.com') return null;
    final parts = uri.pathSegments;
    final at = parts.indexOf('folders');
    final id = at >= 0 && at + 1 < parts.length
        ? parts[at + 1]
        : uri.queryParameters['id'];
    return id != null && RegExp(r'^[\w-]{10,}$').hasMatch(id) ? id : null;
  }

  static List<DriveFolderRef> parseList(String raw) {
    try {
      return [
        for (final f in jsonDecode(raw) as List)
          if (f is Map && f['id'] is String && (f['id'] as String).isNotEmpty)
            DriveFolderRef(
              f['id'] as String,
              '${f['name'] ?? ''}',
              byLink: f['link'] == true,
              missing: f['gone'] == true,
              viaPicker: f['pick'] == true,
              file: f['file'] == true,
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  @override
  bool operator ==(Object other) => other is DriveFolderRef && other.id == id;
  @override
  int get hashCode => id.hashCode;
}

enum DriveVideoKind { movie, episode, other }

class DriveSubtitle {
  const DriveSubtitle(this.id, this.name);
  final String id;
  final String name;

  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

/// Un vídeo indexado.
class DriveVideo {
  const DriveVideo({
    required this.id,
    required this.fileName,
    required this.title,
    this.year,
    this.season,
    this.episode,
    this.size = 0,
    this.modified,
    this.duration,
    this.subtitles = const [],
    this.tmdbId,
    this.poster = '',
    this.overview = '',
    this.matched = false,
    this.byLink = false,
    this.folder = '',
    this.nameKey = '',
  });

  /// Construye el vídeo a partir de su archivo, sus carpetas (la más cercana
  /// primero) y los subtítulos de la misma carpeta.
  factory DriveVideo.fromFile(
    DriveFile file, {
    List<String> folders = const [],
    Iterable<DriveFile> siblings = const [],
    bool byLink = false,
    DriveVideoName? parsed,
  }) {
    final n = parsed ?? parseDriveVideoName(file.name, folders);
    return DriveVideo(
      id: file.id,
      fileName: file.name,
      title: n.title,
      year: n.year,
      season: n.season,
      episode: n.episode,
      size: file.size,
      modified: file.modified,
      duration: file.duration,
      subtitles: subtitlesFor(file.name, siblings),
      byLink: byLink,
      folder: driveFolderLabel(n, folders),
      nameKey: driveTitleKey(n.title),
    );
  }

  final String id;
  final String fileName;
  final String title;
  final int? year;
  final int? season;
  final int? episode;
  final int size;
  final DateTime? modified;
  final Duration? duration;
  final List<DriveSubtitle> subtitles;
  final int? tmdbId;
  final String poster;
  final String overview;

  /// Ya se buscó en TMDb (haya o no resultado).
  final bool matched;

  /// Se lee con la clave de la app, sin cuenta.
  final bool byLink;

  /// La carpeta con la que se agrupa en el catálogo; vacía si no se sabe.
  final String folder;

  /// Lo que decía el nombre del archivo. A diferencia de [seriesKey] no cambia
  /// cuando TMDb corrige el título.
  final String nameKey;

  DriveLink get link => DriveLink(id, fileName, byLink: byLink);

  DriveVideoKind get kind => episode != null
      ? DriveVideoKind.episode
      : (year != null || tmdbId != null)
          ? DriveVideoKind.movie
          : DriveVideoKind.other;

  /// Agrupa los episodios de una serie.
  String get seriesKey => driveTitleKey(title);

  String get extension => DriveFile.extensionOf(fileName);

  /// `S01E02` se escribe siempre igual en todos los idiomas.
  String get episodeCode => episode == null
      ? ''
      : 'S${'${season ?? 1}'.padLeft(2, '0')}E${'$episode'.padLeft(2, '0')}';

  String get displayTitle => episode != null
      ? '$title · $episodeCode'
      : year == null
          ? title
          : '$title ($year)';

  /// Subtítulos con el mismo nombre: `Peli.srt`, `Peli.es.srt`.
  static List<DriveSubtitle> subtitlesFor(
    String videoName,
    Iterable<DriveFile> siblings,
  ) {
    String base(String n) {
      final dot = n.lastIndexOf('.');
      return (dot <= 0 ? n : n.substring(0, dot)).toLowerCase();
    }

    final stem = base(videoName);
    return [
      for (final f in siblings)
        if (f.isSubtitle &&
            (base(f.name) == stem || base(f.name).startsWith('$stem.')))
          DriveSubtitle(f.id, f.name),
    ]..sort((a, b) {
        final byLength = a.name.length.compareTo(b.name.length);
        return byLength != 0 ? byLength : a.name.compareTo(b.name);
      });
  }

  DriveVideo withTmdb(TmdbSearchResult? r) => DriveVideo(
        id: id,
        fileName: fileName,
        title: r == null || r.title.isEmpty ? title : r.title,
        year: year ?? (r == null ? null : int.tryParse(r.releaseYear ?? '')),
        season: season,
        episode: episode,
        size: size,
        modified: modified,
        duration: duration,
        subtitles: subtitles,
        tmdbId: r?.id,
        poster: r?.posterUrl ?? '',
        overview: r?.overview ?? '',
        matched: true,
        byLink: byLink,
        folder: folder,
        nameKey: nameKey,
      );

  /// Conserva lo que TMDb ya dijo de este archivo en el índice anterior, si
  /// se sigue entendiendo igual: lo que era «película» y ahora es capítulo se
  /// vuelve a buscar, o se quedaría con la ficha de otra obra.
  DriveVideo keepingMatch(DriveVideo? old) =>
      old == null ||
              !old.matched ||
              old.fileName != fileName ||
              old.nameKey != nameKey ||
              (old.episode == null) != (episode == null)
          ? this
          : DriveVideo(
              id: id,
              fileName: fileName,
              title: old.title,
              year: old.year,
              season: season,
              episode: episode,
              size: size,
              modified: modified,
              duration: duration,
              subtitles: subtitles,
              tmdbId: old.tmdbId,
              poster: old.poster,
              overview: old.overview,
              matched: true,
              byLink: byLink,
              folder: folder,
              nameKey: nameKey,
            );

  Map<String, dynamic> toJson() => {
        'id': id,
        'n': fileName,
        't': title,
        if (year != null) 'y': year,
        if (season != null) 's': season,
        if (episode != null) 'e': episode,
        'z': size,
        if (modified != null) 'm': modified!.millisecondsSinceEpoch,
        if (duration != null) 'd': duration!.inMilliseconds,
        if (subtitles.isNotEmpty) 'u': [for (final s in subtitles) s.toJson()],
        if (tmdbId != null) 'i': tmdbId,
        if (poster.isNotEmpty) 'p': poster,
        if (overview.isNotEmpty) 'o': overview,
        if (matched) 'k': true,
        if (byLink) 'l': true,
        if (folder.isNotEmpty) 'f': folder,
        if (nameKey.isNotEmpty) 'g': nameKey,
      };

  factory DriveVideo.fromJson(Map<String, dynamic> j) => DriveVideo(
        id: j['id'] as String,
        fileName: j['n'] as String,
        title: j['t'] as String,
        year: j['y'] as int?,
        season: j['s'] as int?,
        episode: j['e'] as int?,
        size: j['z'] as int? ?? 0,
        modified: j['m'] is int
            ? DateTime.fromMillisecondsSinceEpoch(j['m'] as int)
            : null,
        duration: j['d'] is int ? Duration(milliseconds: j['d'] as int) : null,
        subtitles: [
          for (final s in (j['u'] as List? ?? const []))
            DriveSubtitle('${(s as Map)['id']}', '${s['name']}'),
        ],
        tmdbId: j['i'] as int?,
        poster: j['p'] as String? ?? '',
        overview: j['o'] as String? ?? '',
        matched: j['k'] == true,
        byLink: j['l'] == true,
        folder: j['f'] as String? ?? '',
        nameKey: j['g'] as String? ?? '',
      );
}

class DriveSeries {
  DriveSeries(this.key, this.episodes);

  final String key;

  /// Ordenados por temporada y episodio.
  final List<DriveVideo> episodes;

  String get title => episodes.first.title;
  String get poster => episodes
      .firstWhere((e) => e.poster.isNotEmpty, orElse: () => episodes.first)
      .poster;
  String get overview => episodes
      .firstWhere((e) => e.overview.isNotEmpty, orElse: () => episodes.first)
      .overview;
}

/// Índice en disco (`drive_library.json`). Encapsulado aquí a propósito: el
/// día que exista la tabla `drive_items` solo cambia esta clase.
class DriveIndexStore {
  const DriveIndexStore({this.directory});

  final Directory? directory;

  Future<File> _file() async {
    final dir = directory ?? await getApplicationSupportDirectory();
    return File('${dir.path}/drive_library.json');
  }

  Future<(DateTime?, List<DriveVideo>)> read() async {
    try {
      final file = await _file();
      if (!file.existsSync()) return (null, const <DriveVideo>[]);
      final text = await file.readAsString();
      // Con miles de vídeos el análisis no debe congelar la interfaz.
      return text.length > 200000 ? await compute(_parse, text) : _parse(text);
    } catch (_) {
      return (null, const <DriveVideo>[]);
    }
  }

  static const _version = 5;

  static (DateTime?, List<DriveVideo>) _parse(String text) {
    final j = jsonDecode(text) as Map<String, dynamic>;
    return (
      // Un índice hecho con otra forma de leer los nombres se rehace al entrar.
      DateTime.fromMillisecondsSinceEpoch(
          j['v'] == _version ? j['at'] as int : 0),
      [
        for (final v in j['videos'] as List)
          DriveVideo.fromJson(v as Map<String, dynamic>),
      ],
    );
  }

  Future<void> write(DateTime at, List<DriveVideo> videos) async {
    final file = await _file();
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode({
      'v': _version,
      'at': at.millisecondsSinceEpoch,
      'videos': [for (final v in videos) v.toJson()],
    }));
    await tmp.rename(file.path);
  }

  Future<void> clear() async {
    try {
      final file = await _file();
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }
}

class DriveIndexProgress {
  const DriveIndexProgress({this.folders = 0, this.videos = 0});
  final int folders;
  final int videos;
}

typedef DriveTmdbLookup = Future<List<TmdbSearchResult>> Function(
  String title, {
  int? year,
  required TmdbMediaType mediaType,
});

/// Los vídeos del Drive del usuario, indexados a partir de sus carpetas.
class DriveLibrary extends ChangeNotifier {
  DriveLibrary({
    required this.auth,
    this.store = const DriveIndexStore(),
    DriveTmdbLookup? tmdb,
    this.retryDelay = const Duration(seconds: 1),
    this.tmdbDelay = const Duration(milliseconds: 60),
  }) : _tmdb = tmdb ??
            ((title, {year, required mediaType}) => TmdbService()
                .searchTitle(title, year: year, mediaType: mediaType));

  final DriveAuth auth;
  final DriveIndexStore store;
  final DriveTmdbLookup _tmdb;

  /// El índice acaba de cambiar (leído, recorrido, con fichas o vaciado). Si
  /// falla se cuenta en [error]; el índice sigue valiendo.
  Future<void> Function(DriveLibrary library)? onIndexed;
  final Duration retryDelay;
  final Duration tmdbDelay;

  /// Pasado este tiempo, entrar en la biblioteca la refresca sola.
  static const staleAfter = Duration(hours: 24);
  static const maxVideos = 20000;
  static const _batch = 20;

  /// Propiedad con la que Rensi marca lo que crea (copias de seguridad).
  static const _ownKindKey = 'rensi_kind';

  List<DriveVideo> _videos = const [];
  List<DriveFolderRef> _folders = const [];
  DateTime? _indexedAt;
  DriveIndexProgress? _progress;
  DriveException? _error;
  bool _loaded = false;
  bool _disposed = false;
  int _generation = 0;

  List<DriveVideo> get videos => _videos;
  List<DriveFolderRef> get folders => _folders;

  /// Las elegidas que ya no existen.
  List<DriveFolderRef> get missingFolders =>
      [for (final f in _folders) if (f.missing) f];

  /// Carpetas marcadas en el selector de Google que el permiso mínimo no deja
  /// abrir.
  List<DriveFolderRef> get pickedFolders =>
      [for (final f in _folders) if (f.viaPicker) f];

  /// Hay carpetas de la cuenta elegidas con lectura de todo el Drive. El
  /// permiso mínimo (`drive.file`) no las abre: quien las tiene debe reconectar
  /// por el camino que lee el Drive entero, y nadie debe cambiarlas por «lo
  /// elegido en Google».
  bool get hasWholeFolders => wholeFolders.isNotEmpty;
  List<DriveFolderRef> get wholeFolders => [
        for (final f in _folders)
          if (!f.byLink && !f.isPicked && !f.file && !f.viaPicker) f,
      ];

  /// Hay vídeos de la cuenta (no de un enlace compartido).
  bool get hasAccountVideos => _videos.any((v) => !v.byLink);

  /// Con lectura de todo el Drive: lo que eran carpetas marcadas en Google pasa
  /// a leerse entero, con sus subcarpetas. Falso si no había ninguna (toca
  /// elegirlas en el explorador).
  ///
  /// Los vídeos sueltos elegidos en Google se conservan en los dos casos.
  Future<bool> adoptPickedFolders() async {
    await dropPicked();
    final own = _folders.where((f) => !f.byLink && !f.isPicked);
    if (own.isEmpty) return false;
    await reindex();
    return _folders.any((f) => !f.byLink && !f.isPicked && !f.file);
  }

  /// Los vídeos sueltos que se recuerdan (ver [DriveFolderRef.file]).
  List<DriveFolderRef> get looseFiles =>
      [for (final f in _folders) if (f.file) f];

  /// «Lo elegido en Google» solo vale con el permiso mínimo. Con lectura de
  /// todo el Drive sería el Drive entero y pisaría lo elegido aquí: se cambia
  /// por lo que de verdad había detrás, las carpetas marcadas y los vídeos
  /// sueltos. Devuelve si cambió algo; no vuelve a indexar.
  Future<bool> dropPicked() async {
    if (!_folders.any((f) => f.isPicked)) return false;
    final tokens = await auth.tokens(DriveGrant.library);
    if (!(tokens?.canReadAll ?? false)) return false;
    final known = {for (final f in _folders) f.id};
    await _saveFolders([
      for (final f in _folders)
        if (!f.isPicked && !f.byLink)
          f.file ? f : DriveFolderRef(f.id, f.name, missing: f.missing),
      for (final v in _videos)
        if (!v.byLink && known.add(v.id)) DriveFolderRef.looseFile(v.id),
      ..._folders.where((f) => f.byLink),
    ]);
    return true;
  }

  /// Lo elegido en el explorador de carpetas. Se suma a lo que allí no se ve
  /// (enlaces compartidos, vídeos sueltos): nunca lo pisa.
  Future<void> chooseFolders(
    List<DriveFolderRef> chosen, {
    bool keepLooseFiles = true,
  }) =>
      setFolders([
        for (final f in chosen)
          if (!f.isPicked && !f.file) f,
        if (keepLooseFiles) ...looseFiles,
        for (final f in _folders)
          if (f.byLink && !f.missing && !chosen.contains(f)) f,
      ]);

  DateTime? get indexedAt => _indexedAt;
  DriveIndexProgress? get progress => _progress;
  bool get isIndexing => _progress != null;
  DriveException? get error => _error;
  bool get isLoaded => _loaded;
  bool get isStale {
    final at = _indexedAt;
    return at == null || auth.now().difference(at) > staleAfter;
  }

  DriveClient get client =>
      DriveClient(auth: auth, grant: DriveGrant.library, retryDelay: retryDelay);

  // La pantalla los pide en cada repintado; con miles de vídeos solo se ordenan
  // cuando cambia el índice (`_videos` es siempre una lista nueva).
  List<DriveVideo>? _sortedFrom;
  List<DriveVideo> _movies = const [];
  List<DriveVideo> _others = const [];
  List<DriveSeries> _series = const [];

  void _sort() {
    if (identical(_sortedFrom, _videos)) return;
    _sortedFrom = _videos;
    _movies = _of(DriveVideoKind.movie);
    _others = _of(DriveVideoKind.other);
    _series = _groupSeries();
  }

  List<DriveVideo> get movies {
    _sort();
    return _movies;
  }

  List<DriveVideo> get others {
    _sort();
    return _others;
  }

  List<DriveSeries> get series {
    _sort();
    return _series;
  }

  DriveClient get linkClient =>
      DriveClient.byLink(auth: auth, retryDelay: retryDelay);

  bool get hasLinks => _folders.any((f) => f.byLink);

  List<DriveVideo> _of(DriveVideoKind kind) =>
      _videos.where((v) => v.kind == kind).toList()
        ..sort((a, b) =>
            driveTitleKey(a.title).compareTo(driveTitleKey(b.title)));

  List<DriveSeries> _groupSeries() {
    final groups = <String, List<DriveVideo>>{};
    for (final v in _videos) {
      if (v.kind == DriveVideoKind.episode) {
        (groups[v.seriesKey] ??= []).add(v);
      }
    }
    return [
      for (final e in groups.entries)
        DriveSeries(
          e.key,
          e.value
            ..sort((a, b) {
              final s = (a.season ?? 0).compareTo(b.season ?? 0);
              return s != 0 ? s : a.episode!.compareTo(b.episode!);
            }),
        ),
    ]..sort((a, b) => a.key.compareTo(b.key));
  }

  DriveVideo? byId(String id) => _videos.where((v) => v.id == id).firstOrNull;

  DriveSeries? seriesOf(DriveVideo v) => v.kind != DriveVideoKind.episode
      ? null
      : series.where((s) => s.key == v.seriesKey).firstOrNull;

  Future<void> load() async {
    if (_loaded) return;
    _folders =
        DriveFolderRef.parseList(await UserPreferences.getDriveFolders());
    final (at, videos) = await store.read();
    if (_loaded) return;
    _indexedAt = at;
    _videos = videos;
    _loaded = true;
    _notify();
  }

  /// Tras restaurar una copia: vuelve a leer las carpetas elegidas.
  Future<void> reload() async {
    _loaded = false;
    await load();
    await _publish();
  }

  Future<void> setFolders(List<DriveFolderRef> folders) async {
    await _saveFolders(folders);
    await reindex();
  }

  Future<void> _saveFolders(List<DriveFolderRef> folders) async {
    _folders = List.unmodifiable(folders);
    await UserPreferences.setDriveFolders(
      folders.isEmpty ? '' : jsonEncode([for (final f in folders) f.toJson()]),
    );
    _notify();
  }

  /// La persona quitó la lista: se olvidan las carpetas y el índice, no el
  /// permiso. Sin carpetas la lista no vuelve a aparecer sola.
  Future<void> removeSource() async {
    await _saveFolders(const []);
    await forget();
  }

  /// Añade una carpeta compartida por enlace.
  Future<void> addLink(String text) async {
    final id = DriveFolderRef.idFromLink(text);
    if (id == null) {
      throw const DriveException(DriveError.invalidResponse, 'link');
    }
    final folder = await linkClient.get(id);
    if (!folder.isFolder) {
      throw const DriveException(DriveError.invalidResponse, 'link');
    }
    await setFolders([
      ..._folders.where((f) => f.id != id),
      DriveFolderRef(id, folder.name, byLink: true),
    ]);
  }

  /// Recorre las carpetas elegidas. Si falla a medias se conserva el índice
  /// anterior entero: nunca queda una biblioteca a medio llenar.
  Future<void> reindex() async {
    final generation = ++_generation;
    bool stale() => generation != _generation || _disposed;
    _error = null;
    _progress = const DriveIndexProgress();
    _notify();
    try {
      await dropPicked();
      if (stale()) return;
      final dropFiles = <String>{};
      // Un mismo vídeo puede llegar por la cuenta y por un enlace: gana la
      // cuenta, que va primero.
      final found = <String, DriveVideo>{};
      final missing = <String>{};
      final granted = <DriveFolderRef>[];
      for (final byLink in [false, true]) {
        if (!_folders.any((f) => f.byLink == byLink)) continue;
        for (final v
            in await _crawl(stale, missing, granted, dropFiles,
                byLink: byLink)) {
          found.putIfAbsent(v.id, () => v);
        }
        if (stale()) return;
      }
      // Con el permiso mínimo, las carpetas marcadas en Google se apuntan: no
      // se pueden abrir, y hay que poder decirlo y arreglarlo.
      if (_folders.any((f) => f.isPicked)) {
        final before = {for (final f in pickedFolders) f.id};
        final after = {for (final f in granted) f.id};
        if (before.length != after.length || !before.containsAll(after)) {
          await _saveFolders([
            DriveFolderRef.picked,
            ...granted,
            // Las carpetas enteras de antes no se abren con este permiso, pero
            // se recuerdan: vuelven en cuanto haya lectura de todo el Drive.
            ...wholeFolders,
            ..._folders.where((f) => f.byLink),
          ]);
          if (stale()) return;
        }
      }
      // Un suelto que ya no existe no hace falta recordarlo.
      if (_folders.any((f) => f.file && dropFiles.contains(f.id))) {
        await _saveFolders([
          for (final f in _folders)
            if (!(f.file && dropFiles.contains(f.id))) f,
        ]);
        if (stale()) return;
      }
      if (_folders.any((f) => f.missing != missing.contains(f.id))) {
        await _saveFolders([
          for (final f in _folders) f.withMissing(missing.contains(f.id)),
        ]);
        if (stale()) return;
      }
      final old = {for (final v in _videos) v.id: v};
      _videos = [for (final v in found.values) v.keepingMatch(old[v.id])];
      _indexedAt = auth.now();
      try {
        await store.write(_indexedAt!, _videos);
      } on FileSystemException {
        // Sin espacio para el índice: se queda en memoria hasta cerrar.
      }
      if (!stale()) await _publish();
    } on DriveException catch (e) {
      if (!stale()) _error = e;
    } finally {
      if (!stale()) {
        _progress = null;
        _notify();
      }
    }
    if (!stale() && _error == null) await _match(stale);
  }

  /// Avisa de que el índice cambió. Que no se pueda guardar el catálogo no
  /// detiene nada, pero se cuenta.
  Future<void> _publish() async {
    try {
      await onIndexed?.call(this);
    } catch (e) {
      debugPrint('Drive: catálogo sin guardar (${e.runtimeType})');
      _error = const DriveException(DriveError.catalogue);
      _notify();
    }
  }

  /// Apunta en [missing] las carpetas elegidas que ya no existen, en
  /// [granted] las marcadas en el selector de Google y en [dropFiles] los
  /// vídeos sueltos que sobra recordar.
  Future<List<DriveVideo>> _crawl(
    bool Function() stale,
    Set<String> missing,
    List<DriveFolderRef> granted,
    Set<String> dropFiles, {
    required bool byLink,
  }) async {
    final client = byLink ? linkClient : this.client;
    final roots = _folders.where((f) => f.byLink == byLink);
    final names = {for (final f in roots) f.id: f.name};
    final parentOf = <String, String>{};
    var pending = [
      for (final f in roots)
        if (!f.isPicked && !f.file) f.id,
    ];
    final visited = {...pending};
    final out = <String, DriveVideo>{};
    var folderCount = 0;

    List<String> chain(String? id) {
      final path = <String>[];
      final seen = <String>{};
      while (id != null && seen.add(id) && path.length < 20) {
        final name = names[id] ?? '';
        if (name.isNotEmpty) path.add(name);
        id = parentOf[id];
      }
      return path;
    }

    void addFiles(Map<String, List<DriveFile>> files) {
      for (final MapEntry(key: parent, value: list) in files.entries) {
        final folders = chain(parent);
        final subs = list.where((f) => f.isSubtitle).toList();
        final videos = list.where((f) => f.isVideo).toList();
        // Juntos: «Serie 01», «Serie 02» solo se reconocen comparándolos.
        final parsed = parseDriveFolderVideos(
          [for (final f in videos) f.name],
          folders,
          [for (final f in videos) f.duration],
        );
        for (final (i, f) in videos.indexed) {
          out[f.id] = DriveVideo.fromFile(f,
              folders: folders,
              siblings: subs,
              byLink: byLink,
              parsed: parsed[i]);
        }
      }
    }

    // Lo elegido en Google puede estar en cualquier sitio, sin que se vea su
    // carpeta: Drive solo devuelve lo concedido. De una carpeta elegida se
    // recorre además su contenido, abajo.
    if (roots.any((f) => f.isPicked)) {
      final all = await client.listAll('trashed = false');
      if (stale()) return const [];
      for (final f in all.where((f) => f.isFolder)) {
        // La carpeta de las copias la creó Rensi: nadie la marcó.
        if (!f.properties.containsKey(_ownKindKey)) {
          granted.add(DriveFolderRef(f.id, f.name, viaPicker: true));
        }
        names[f.id] = f.name;
        if (f.parents.isNotEmpty) parentOf[f.id] = f.parents.first;
        if (visited.add(f.id)) pending.add(f.id);
      }
      final files = <String, List<DriveFile>>{};
      for (final f in all.where((f) => !f.isFolder)) {
        (files[f.parents.firstOrNull ?? ''] ??= []).add(f);
      }
      addFiles(files);
      _progress =
          DriveIndexProgress(folders: granted.length, videos: out.length);
      _notify();
    }

    while (pending.isNotEmpty && out.length < maxVideos) {
      final batch = pending.take(_batch).toList();
      pending = pending.skip(_batch).toList();
      final children = <DriveFile>[];
      try {
        children.addAll(await client.listAll(
          '(${batch.map((id) => '${DriveClient.quote(id)} in parents').join(' or ')})'
          ' and trashed = false',
        ));
      } on DriveException catch (e) {
        if (e.error != DriveError.notFound) rethrow;
        // Google rechaza la consulta entera por una sola carpeta que ya no
        // existe: se preguntan una a una y se sigue con las demás.
        for (final id in batch) {
          if (stale()) return const [];
          try {
            children.addAll(await client.listChildren(id));
          } on DriveException catch (e) {
            if (e.error != DriveError.notFound) rethrow;
            if (roots.any((f) => f.id == id)) missing.add(id);
          }
        }
      }
      if (stale()) return const [];
      final files = <String, List<DriveFile>>{};
      for (final f in children) {
        // `root` es un alias: Drive devuelve el identificador real del padre.
        final parent = f.parents.where(batch.contains).firstOrNull ??
            (batch.contains('root') ? 'root' : batch.first);
        if (f.isFolder) {
          if (visited.add(f.id)) {
            names[f.id] = f.name;
            parentOf[f.id] = parent;
            pending.add(f.id);
          }
        } else {
          (files[parent] ??= []).add(f);
        }
      }
      addFiles(files);
      folderCount += batch.length;
      _progress = DriveIndexProgress(folders: folderCount, videos: out.length);
      _notify();
    }

    // Los sueltos: uno a uno, salvo los que ya salieron por una carpeta.
    final loose = [
      for (final f in roots)
        if (f.file) f.id,
    ];
    if (loose.isNotEmpty && !roots.any((f) => f.isPicked)) {
      final old = {for (final v in _videos) v.id: v};
      for (var i = 0; i < loose.length; i += 8) {
        if (stale()) return const [];
        await Future.wait([
          for (final id in loose.skip(i).take(8))
            () async {
              // Ya salió por una carpeta: se sigue recordando, por si luego
              // se quita esa carpeta.
              if (out.containsKey(id)) return;
              try {
                final f = await client.get(id);
                if (f.trashed || !f.isVideo) {
                  dropFiles.add(id);
                  return;
                }
                // Sus subtítulos se conocieron con el permiso mínimo.
                out[id] = DriveVideo.fromFile(f, siblings: [
                  for (final s in old[id]?.subtitles ?? const <DriveSubtitle>[])
                    DriveFile(id: s.id, name: s.name),
                ]);
              } on DriveException catch (e) {
                if (e.error != DriveError.notFound) rethrow;
                dropFiles.add(id);
              }
            }(),
        ]);
      }
      _progress = DriveIndexProgress(folders: folderCount, videos: out.length);
      _notify();
    }
    return out.values.toList();
  }

  /// Empareja con TMDb lo que falte, una petición por título.
  Future<void> _match(bool Function() stale) async {
    final cache = <String, TmdbSearchResult?>{};
    var changed = 0;
    for (final v in [..._videos]) {
      if (v.matched) continue;
      if (stale()) return;
      final isShow = v.kind == DriveVideoKind.episode;
      final key = '$isShow|${v.seriesKey}|${v.year}';
      if (!cache.containsKey(key)) {
        try {
          final results = await _tmdb(
            v.title,
            year: v.year,
            mediaType: isShow ? TmdbMediaType.tv : TmdbMediaType.movie,
          );
          cache[key] = pickTmdbMatch(v, results);
        } on TmdbException catch (e) {
          // Sin clave, sin red o con límite: se seguirá al volver a indexar.
          debugPrint('Drive: TMDb no disponible (${e.reason.name})');
          break;
        } catch (_) {
          break;
        }
        await Future<void>.delayed(tmdbDelay);
      }
      if (stale()) return;
      final i = _videos.indexWhere((x) => x.id == v.id);
      if (i < 0) continue;
      _videos = [..._videos]..[i] = v.withTmdb(cache[key]);
      if (++changed % 20 == 0) _notify();
    }
    if (changed == 0 || stale()) return;
    _notify();
    try {
      await store.write(_indexedAt ?? auth.now(), _videos);
    } on FileSystemException {
      // Igual que arriba.
    }
    if (!stale()) await _publish();
  }

  /// Precisión antes que cobertura: mismo título (localizado u original) y,
  /// si el nombre trae año, el mismo ±1.
  static TmdbSearchResult? pickTmdbMatch(
    DriveVideo v,
    List<TmdbSearchResult> results,
  ) {
    final key = driveTitleKey(v.title);
    for (final r in results) {
      final same = driveTitleKey(r.title) == key ||
          (r.originalTitle != null && driveTitleKey(r.originalTitle!) == key);
      if (!same) continue;
      final year = int.tryParse(r.releaseYear ?? '');
      if (v.year != null && (year == null || (year - v.year!).abs() > 1)) {
        continue;
      }
      return r;
    }
    return null;
  }

  /// Al desvincular: se olvida el índice; las carpetas elegidas se conservan
  /// por si se vuelve a conectar la misma cuenta.
  Future<void> forget() async {
    _generation++;
    _videos = const [];
    _indexedAt = null;
    _progress = null;
    _error = null;
    await store.clear();
    _notify();
    await _publish();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
