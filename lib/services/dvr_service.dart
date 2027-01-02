import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
// ignore: implementation_imports
import 'package:media_kit/src/player/native/core/native_library.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'package:rensi_iptv/services/dvr/ts_head.dart';
import 'package:rensi_iptv/services/dvr/ts_info.dart';
import 'package:rensi_iptv/services/mpv_properties.dart';

/// Una grabación guardada en este aparato.
@immutable
class Recording {
  const Recording({
    required this.path,
    required this.title,
    required this.startedAt,
    required this.bytes,
    this.duration,
    this.card = const RecordingCard(),
    this.parts = const [],
  });

  /// Los archivos que siguen a [path] cuando la grabación va en varias
  /// partes (una unidad FAT32 no admite archivos de 4 GB): `a.part002.ts`,
  /// `a.part003.ts`… en orden. Vacía si cabe en uno. [bytes] y [duration] son
  /// los de todas juntas: es UNA grabación.
  final List<String> parts;

  /// Todos sus archivos, en el orden en que se ven.
  List<String> get files => [path, ...parts];

  static final _part = RegExp(r'^(.*)\.part(\d{3})(\.[^./]+)$');

  /// Si [path] es una parte (`a.part002.ts`), el primer archivo de su
  /// grabación (`a.ts`); null si no lo es.
  static String? firstOf(String path) {
    final m = _part.firstMatch(path);
    return m == null ? null : '${m[1]}${m[3]}';
  }

  /// Las partes que siguen a [first] y existen, en orden. Se corta en el
  /// primer hueco: lo de después no seguiría a lo anterior.
  static List<String> partsOf(String first) {
    final dot = first.lastIndexOf('.');
    if (dot <= first.lastIndexOf('/')) return const [];
    final out = <String>[];
    for (var n = 2; n < 1000; n++) {
      final p = '${first.substring(0, dot)}.part'
          '${n.toString().padLeft(3, '0')}${first.substring(dot)}';
      if (!File(p).existsSync()) break;
      out.add(p);
    }
    return out;
  }

  /// Lo que dura, leído del propio archivo; null si no se sabe.
  final Duration? duration;

  /// Su ficha (programa, por qué terminó, por dónde se dejó); vacía si no
  /// tiene.
  final RecordingCard card;

  /// El canal, como se veía si la ficha lo dice.
  String get channel => card.channel.isNotEmpty ? card.channel : title;

  /// Lo que se enseña como nombre: el que le puso el usuario, el programa de
  /// la guía o, sin ninguno, el canal.
  String get name => card.title.isNotEmpty
      ? card.title
      : card.program.isNotEmpty
          ? card.program
          : channel;

  Recording withDuration(Duration? duration) => Recording(
        path: path,
        title: title,
        startedAt: startedAt,
        bytes: bytes,
        duration: duration,
        card: card,
        parts: parts,
      );

  /// Con sus partes: el tamaño pasa a ser el de todas.
  Recording withParts(List<String> parts) {
    var all = bytes;
    for (final p in parts) {
      try {
        all += File(p).lengthSync();
      } catch (_) {}
    }
    return Recording(
      path: path,
      title: title,
      startedAt: startedAt,
      bytes: all,
      duration: duration,
      card: card,
      parts: parts,
    );
  }

  Recording withCard(RecordingCard card) => Recording(
        path: path,
        title: title,
        startedAt: startedAt,
        bytes: bytes,
        duration: duration,
        card: card,
        parts: parts,
      );

  final String path;
  final String title;
  final DateTime startedAt;
  final int bytes;

  /// `Canal_1-20270101-213005.ts` → («Canal 1», su fecha). También el nombre
  /// de antes (`Canal_1-1767229200000.ts`). Null si no es nuestro.
  static Recording? fromFile(File file) {
    final name = file.path.split('/').last;
    try {
      DateTime at;
      String title;
      final m = RegExp(r'^(.*)-(\d{4})(\d{2})(\d{2})-(\d{2})(\d{2})(\d{2})\.ts$')
          .firstMatch(name);
      if (m != null) {
        final n = [for (var i = 2; i <= 7; i++) int.parse(m[i]!)];
        at = DateTime(n[0], n[1], n[2], n[3], n[4], n[5]);
        title = m[1]!;
      } else {
        final old = RegExp(r'^(.*)-(\d{12,14})\.ts$').firstMatch(name);
        if (old == null) return null;
        at = DateTime.fromMillisecondsSinceEpoch(int.parse(old[2]!));
        title = old[1]!;
      }
      return Recording(
        path: file.path,
        title: title.replaceAll('_', ' '),
        startedAt: at,
        bytes: file.lengthSync(),
      );
    } catch (_) {
      return null;
    }
  }

  /// El nombre del archivo de [channel] empezado a las [at]: el canal y la
  /// hora, solo con letras, cifras, guiones y guiones bajos (vale en FAT).
  static String fileName(String channel, DateTime at) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${_sanitize(channel)}-${at.year}${two(at.month)}${two(at.day)}'
        '-${two(at.hour)}${two(at.minute)}${two(at.second)}.ts';
  }

  // (Las letras turcas, por su código: el código no lleva textos en turco.)
  static const _plain = {
    'á': 'a', 'à': 'a', 'ä': 'a', 'â': 'a', 'ã': 'a', 'å': 'a', //
    'é': 'e', 'è': 'e', 'ë': 'e', 'ê': 'e',
    'í': 'i', 'ì': 'i', 'ï': 'i', 'î': 'i', '\u0131': 'i',
    'ó': 'o', 'ò': 'o', 'ö': 'o', 'ô': 'o', 'õ': 'o', 'ø': 'o',
    'ú': 'u', 'ù': 'u', 'ü': 'u', 'û': 'u',
    'ñ': 'n', 'ç': 'c', '\u015f': 's', '\u011f': 'g', 'ß': 'ss',
    'Á': 'A', 'À': 'A', 'Ä': 'A', 'Â': 'A', 'Ã': 'A', 'Å': 'A',
    'É': 'E', 'È': 'E', 'Ë': 'E', 'Ê': 'E',
    'Í': 'I', 'Ì': 'I', 'Ï': 'I', 'Î': 'I', '\u0130': 'I',
    'Ó': 'O', 'Ò': 'O', 'Ö': 'O', 'Ô': 'O', 'Õ': 'O', 'Ø': 'O',
    'Ú': 'U', 'Ù': 'U', 'Ü': 'U', 'Û': 'U',
    'Ñ': 'N', 'Ç': 'C', '\u015e': 'S', '\u011e': 'G',
  };

  static String _sanitize(String name) {
    final plain = name.split('').map((c) => _plain[c] ?? c).join();
    final cleaned = plain
        .replaceAll(RegExp(r'[^A-Za-z0-9 _-]'), ' ')
        .trim()
        .replaceAll(RegExp(r'[\s_]+'), '_');
    // Un nombre en otro alfabeto se queda sin letras: uno genérico.
    final capped = RegExp('[A-Za-z0-9]').hasMatch(cleaned) ? cleaned : 'canal';
    return capped.length > 40 ? capped.substring(0, 40) : capped;
  }
}

/// Por qué no empezó (o se paró sola) una grabación. [slow]: la memoria donde
/// se guarda no da abasto. [channelClosed]: el canal se cerró o se cambió.
/// [maxDuration]: llegó a la duración máxima elegida en Ajustes.
/// [paused]: el canal se puso en pausa (o la app pasó a segundo plano): el
/// reproductor deja de leer y el relevo de copiar. [fileTooBig]: el archivo
/// llegó al tope de la unidad (4 GB en FAT32).
enum DvrProblem {
  noSpace,
  failed,
  slow,
  channelClosed,
  maxDuration,
  paused,
  fileTooBig,

  /// El proveedor dejó de dar el canal y no volvió.
  provider,

  /// Aún se está cerrando la grabación anterior (el relevo tarda en soltar
  /// el archivo y la conexión): no se empieza otra hasta que acabe.
  saving,

  /// La unidad donde se grababa ya no está (un USB retirado).
  storageGone,

  /// No se sabe cuánto sitio queda donde se iba a grabar: no se empieza.
  spaceUnknown,
}

/// Quién escribe el archivo.
enum DvrEngine {
  /// mpv, lo que va llegando (`stream-record`).
  stream,

  /// mpv, la caché del retroceso desde lo más antiguo (`dump-cache`).
  cache,

  /// El relevo local del directo: el TS ya empalmado, sin pasar por mpv. Es
  /// lo que graba en Android, cuyo libmpv viene sin muxers.
  relay,
}

/// Lo libre que hay que dejar en el destino: la memoria interna es del sistema
/// entero; en una unidad externa basta con no llenarla.
int dvrReserveFor({required bool internal}) =>
    internal ? kLiveShiftReserveBytes : 200 * 1024 * 1024;

/// Grabar el canal que se está viendo.
///
/// Tres motores ([DvrEngine]). Si el libmpv sabe escribir y el retroceso
/// está encendido, se vuelca su caché desde lo más antiguo (`dump-cache`): la
/// grabación incluye lo ya visto. Si no, y el canal va por el relevo local,
/// graba el relevo desde ahora. Y si no, mpv vuelca lo que llega
/// (`stream-record`). Sin ninguno de los tres, no se ofrece grabar.
///
/// No es grabación programada: solo se graba lo que está abierto.
class DvrService {
  DvrService._();
  static final DvrService instance = DvrService._();

  /// Folder (under application support) where recordings are written.
  static const String recordingsSubdir = 'recordings';

  /// En pruebas, lo que se quiera que conteste [engineCanRecord].
  @visibleForTesting
  static bool? canMuxOverride;
  static bool? _canMux;

  /// El motor sabe escribir un archivo. El libmpv de algunas compilaciones
  /// (la de Android de media_kit, hoy) viene sin ningún muxer de FFmpeg: ahí
  /// ni `stream-record` ni `dump-cache` pueden grabar, y no se ofrece.
  bool get engineCanRecord => canMuxOverride ?? (_canMux ??= _probeMuxer());

  /// Se puede grabar el canal abierto. [relayUrl]: su dirección de verdad si
  /// va por el relevo local, null si no (HLS, relevo apagado…).
  bool canRecord({String? relayUrl}) =>
      RecordingGate.on && (engineCanRecord || relayUrl != null);

  /// En pruebas, si hay relevo local (ahí no arranca solo).
  @visibleForTesting
  static bool? relayOffered;

  /// Tiene sentido enseñar «Grabaciones» y su carpeta: hay con qué grabar. El
  /// relevo viene encendido; que un canal concreto vaya por él se mira al
  /// abrirlo ([canRecord]).
  bool get offered =>
      RecordingGate.on &&
      (engineCanRecord ||
          (relayOffered ?? !Platform.environment.containsKey('FLUTTER_TEST')));

  /// En pruebas, un relevo de mentira.
  @visibleForTesting
  late Future<bool> Function(String url, String path, int reserveBytes)
      relayStart = (url, path, reserve) => LiveRelay.startRecording(url, path,
          reserveBytes: reserve,
          // La grabación no depende del reproductor: ni una pausa ni que
          // se vaya la cierran. La cierra quien la lleva (este servicio).
          keepAlive: true,
          // En una unidad externa (FAT32 no admite archivos de 4 GB) sigue
          // en otro archivo antes de llegar: `a.ts`, `a.part002.ts`…
          maxPartBytes: relayPartBytes,
          // Empezando por lo ya visto, si se guardaba y se pidió.
          backlog: _pendingBacklog);

  /// Lo que se le pide al relevo como tope por archivo (0: sin tope).
  @visibleForTesting
  int get relayPartBytes => _internal ? 0 : partBytes;

  /// Lo más que ocupa cada archivo de una grabación en una unidad externa:
  /// por debajo de los 4 GiB de FAT32, con holgura.
  @visibleForTesting
  int partBytes = 3900 * 1024 * 1024;
  @visibleForTesting
  Future<int> Function(String url) relayStop = LiveRelay.stopRecording;

  /// El relevo aún tiene abierto el archivo (y la conexión) de ese canal.
  @visibleForTesting
  bool Function(String url) relayBusy = LiveRelay.isRecording;

  /// Se está cerrando una grabación: el relevo puede tardar hasta un minuto
  /// en soltar el archivo y la conexión. Mientras, se enseña «Guardando…» y
  /// no se empieza otra.
  final ValueNotifier<bool> saving = ValueNotifier(false);

  /// Nada a medias: ni se graba ni se está cerrando un archivo o escribiendo
  /// su ficha. Hasta entonces la app debe seguir viva (el servicio de Android
  /// no se suelta antes).
  final ValueNotifier<bool> idle = ValueNotifier(true);

  void _busy() => idle.value = _activePath == null && _closing.isEmpty;

  /// En pruebas, cada cuánto se mira si el relevo ya soltó, y hasta cuándo.
  @visibleForTesting
  Duration savingPoll = const Duration(milliseconds: 250);
  @visibleForTesting
  Duration savingPatience = const Duration(seconds: 90);

  /// Espera a que el relevo suelte de verdad el archivo de [url].
  Future<void> _untilReleased(String url) async {
    final clock = Stopwatch()..start();
    while (relayBusy(url) && clock.elapsed < savingPatience) {
      await Future<void>.delayed(savingPoll);
    }
  }

  static bool _probeMuxer() {
    for (final open in <DynamicLibrary Function()>[
      () => DynamicLibrary.open(NativeLibrary.path),
      DynamicLibrary.process,
    ]) {
      try {
        final guess = open().lookupFunction<
            Pointer<Void> Function(Pointer<Utf8>, Pointer<Void>, Pointer<Void>),
            Pointer<Void> Function(Pointer<Utf8>, Pointer<Void>,
                Pointer<Void>)>('av_guess_format');
        final name = 'mpegts'.toNativeUtf8();
        final found = guess(name, nullptr, nullptr) != nullptr;
        calloc.free(name);
        return found;
      } catch (_) {
        // Otra biblioteca, o sin el símbolo: se prueba la siguiente.
      }
    }
    return false;
  }

  /// En pruebas: carpeta interna y espacio libre de mentira.
  @visibleForTesting
  Future<Directory> Function()? internalDirectory;
  @visibleForTesting
  Future<int?> Function(String path) freeSpace = liveShiftFreeBytes;
  @visibleForTesting
  Duration watchEvery = const Duration(seconds: 5);

  String? _activePath;
  DvrEngine? _engine;
  String? _relayUrl;

  /// La grabación en marcha sigue aunque el reproductor deje de leer (pausa,
  /// INICIO): mpv con muxers graba lo que llega, y el relevo (`keepAlive`)
  /// no depende de quien mira.
  bool get survivesPause => true;

  /// El relevo graba con `keepAlive`: ni la pausa ni el cierre del
  /// reproductor cortan la copia.
  static const relayKeepsAlive = true;

  /// Con qué se está grabando; null si no se graba.
  DvrEngine? get engine => _engine;
  bool _internal = true;
  Timer? _watch;
  Player? _player;

  /// Desde cuándo se graba; null si no se graba. La interfaz pinta la duración.
  final ValueNotifier<DateTime?> since = ValueNotifier(null);

  /// La grabación se paró sola (sin sitio, disco lento, fallo, canal
  /// cerrado): la pantalla lo cuenta. [savedPath]: lo que quedó guardado.
  void Function(DvrProblem problem, String? savedPath)? onStopped;

  /// Lo mismo, cuando no hay reproductor que lo cuente (se graba por detrás):
  /// lo dice la marca global de la app.
  void Function(DvrProblem problem, String? savedPath)? onStoppedApart;

  void _tell(DvrProblem problem, String? saved) =>
      (onStopped ?? onStoppedApart)?.call(problem, saved);

  /// El canal que se graba por el relevo (su dirección de siempre), o null.
  /// Abrir ESE canal no pide otra conexión; cualquier otra cosa, sí.
  String? get recordingUrl => _engine == DvrEngine.relay ? _relayUrl : null;

  /// Qué canal se graba, con la identidad que usa quien lo abrió (lista +
  /// id): para saber si lo que se va a abrir es ese mismo. '' si no se graba.
  String get recordingKey => isRecording ? _pendingKey : '';

  /// La lista (la cuenta) del canal que se graba; null si no se sabe.
  String? get recordingPlaylistId {
    final key = recordingKey;
    final cut = key.indexOf('\u0001');
    return cut <= 0 ? null : key.substring(0, cut);
  }
  String _pendingKey = '';

  /// Cómo se llama el canal que se graba (para decirlo), o ''.
  String get recordingChannel => isRecording ? _card.channel : '';

  /// La que se graba es de un canal protegido (o en incógnito): su nombre no
  /// se enseña sin el PIN.
  bool get recordingLocked => isRecording && _card.locked;
  bool _pendingLocked = false;
  Duration _pendingBacklog = Duration.zero;
  @visibleForTesting
  Duration get debugPendingBacklog => _pendingBacklog;

  // --- Lo ya visto («grabar desde hace N min») ------------------------------

  /// En pruebas, el relevo de mentira.
  @visibleForTesting
  void Function(Duration window,
          {required String directory,
          required int maxBytes,
          required int reserveBytes}) relayKeepBack = LiveRelay.keepBack;
  @visibleForTesting
  Future<Duration> Function(String url) relayKept = LiveRelay.kept;

  /// Con menos que esto guardado no merece la pena preguntar «¿desde
  /// cuándo?». Las pruebas lo bajan (su canal dura un minuto).
  @visibleForTesting
  static Duration backOffer = const Duration(minutes: 1);

  /// ¿Se ofrece empezar por lo ya visto, con [kept] guardado?
  static bool offersBack(Duration kept) => kept >= backOffer;

  /// Lo último que se le pidió al relevo (para no repetirlo).
  int? _keptMinutes;

  /// Le dice al relevo cuánto de lo ya visto guardar, según Ajustes
  /// (`rec_back_minutes`; 0 = nada, de fábrica). Vale para los canales que se
  /// abran desde entonces. Con la compuerta apagada, o si graba el propio
  /// motor (que ya tiene su caché), nada. Al arrancar y al cambiar el ajuste.
  Future<void> applyKeepBack() async {
    var minutes = 0;
    try {
      if (RecordingGate.on && !engineCanRecord) {
        minutes = await recordingBackMinutes.read();
      }
      if (minutes == _keptMinutes) return;
      if (minutes <= 0) {
        // Nunca se encendió: no hay nada que apagar ni carpeta que crear.
        if (_keptMinutes == null) return;
        relayKeepBack(Duration.zero,
            directory: '', maxBytes: 0, reserveBytes: 0);
      } else {
        final cache = await (keepBackDirectory ?? getApplicationCacheDirectory)();
        relayKeepBack(
          Duration(minutes: minutes),
          directory: '${cache.path}/$keepBackFolder',
          // Hasta el triple de un canal HD corriente (un 4K): si no llega,
          // se guarda menos rato, no más sitio.
          maxBytes: minutes * kLiveShiftTypicalBytesPerMinute * 3,
          reserveBytes: dvrReserveFor(internal: true),
        );
      }
      _keptMinutes = minutes;
      _ringOffTold = false;
    } catch (_) {}
  }

  /// Subcarpeta (en la caché de la app: el sistema puede vaciarla, y el
  /// relevo la limpia al empezar) para lo ya visto. Nunca en la unidad USB.
  static const keepBackFolder = 'visto';

  /// En pruebas, la carpeta de caché.
  @visibleForTesting
  Future<Directory> Function()? keepBackDirectory;

  @visibleForTesting
  void debugForgetKeepBack() {
    _keptMinutes = null;
    _ringOffTold = false;
  }

  bool _ringOffTold = false;

  /// El relevo dejó de guardar lo ya visto (`anillo`). `true` si toca
  /// decirlo: una vez, no en cada canal que se abra con el disco lleno (se
  /// vuelve a decir si se cambia el ajuste).
  bool ringWentOff() {
    if (!keepsBack || _ringOffTold) return false;
    return _ringOffTold = true;
  }

  /// Lo ya visto se está guardando (ajuste encendido y aplicado).
  bool get keepsBack => (_keptMinutes ?? 0) > 0;

  /// Cuánto de lo ya visto de [relayUrl] se puede meter en una grabación
  /// que empiece ahora (cero: nada, o no se guarda).
  Future<Duration> keptBack(String? relayUrl) async {
    if (relayUrl == null || (_keptMinutes ?? 0) <= 0) return Duration.zero;
    try {
      return await relayKept(relayUrl);
    } catch (_) {
      return Duration.zero;
    }
  }

  /// Lo ya visto dejó de guardarse solo (poco sitio, disco lento): hasta que
  /// se abra otro canal no hay «desde hace N min».
  void Function(String motivo)? onNotice;

  /// ¿Sigue la grabación sin reproductor? Solo la que lleva el relevo.
  bool get outlivesPlayer => isRecording && _engine == DvrEngine.relay;

  /// Quien está enseñando la grabación en pantalla (el reproductor del canal
  /// que se graba). Sin nadie, la enseña la marca global.
  final ValueNotifier<Object?> presenter = ValueNotifier(null);

  /// Para las pruebas de pantalla: deja el servicio como si el relevo
  /// estuviera grabando [channel] en [path] desde [begun] (sin reproductor).
  @visibleForTesting
  void debugRecording(String path,
      {required String channel,
      String key = '',
      DateTime? begun,
      bool locked = false}) {
    _activePath = path;
    _engine = DvrEngine.relay;
    _relayUrl = 'prueba:$channel';
    _pendingKey = key;
    _card = RecordingCard(channel: channel, locked: locked);
    _startedAt = begun ?? clock();
    idle.value = false;
    since.value = _startedAt;
  }

  /// El reproductor se va y la grabación sigue: ya no hay a quién pedirle
  /// nada ni quien la enseñe.
  void detach(Object who) {
    if (presenter.value == who) presenter.value = null;
    _player = null;
  }

  Future<Directory> _internalDir() async {
    final Directory own;
    if (internalDirectory case final d?) {
      own = await d();
    } else {
      final dir = await getApplicationSupportDirectory();
      own = Directory('${dir.path}/$recordingsSubdir');
    }
    // Los nombres de las grabaciones protegidas, siempre aquí dentro.
    RecordingCard.privateDir = '${own.path}/$privateCards';
    return own;
  }

  /// Dónde se graba: la carpeta elegida, o la de la app si no hay o no está.
  Future<(Directory, bool internal)> target() async {
    final own = await _internalDir();
    final chosen = await recordingsLocation.read();
    if (chosen.isNotEmpty && chosen != own.path) {
      // Unidad desconectada o de solo lectura: se graba en la de la app.
      if (await usableFolderAsync(chosen)) return (Directory(chosen), false);
    }
    own.createSync(recursive: true);
    return (own, true);
  }

  /// Las carpetas donde puede haber grabaciones: la de la app y la elegida.
  Future<Set<String>> _folders() async {
    final dirs = <String>{(await _internalDir()).path};
    final chosen = await recordingsLocation.read();
    if (chosen.isNotEmpty) dirs.add(chosen);
    return dirs;
  }

  /// Subcarpeta (dentro de la de la app) con los nombres de las protegidas.
  static const privateCards = '.fichas';

  /// Nombre de archivo de una grabación protegida: no dice de qué canal es.
  static const neutralName = 'Grabacion';

  /// Marca de «se está grabando» junto al archivo. Si la app muere a media
  /// grabación, la marca se queda: así se sabe qué archivo hay que cerrar
  /// bien ([recover]).
  static const markerSuffix = '.grabando';

  /// Menos que esto no es una grabación: ni las tablas.
  static const _minBytes = 188 * 3;

  /// Archivos que se están cerrando ahora mismo (parar tarda un momento): no
  /// son restos de un cierre a la fuerza.
  final Set<String> _closing = {};

  /// Cierra bien lo que dejó un cierre a la fuerza: cada archivo con marca (y
  /// que no sea el que se graba ahora) se recorta a paquetes enteros y se le
  /// ordenan los extremos, como al parar; si no tiene nada que ver, se borra.
  /// Devuelve cuántas grabaciones recuperó. Nunca lanza.
  Future<int> recover() => _recovering ??=
      _recover().whenComplete(() => _recovering = null);

  /// Una pasada a la vez: el arranque y «Grabaciones» la piden casi juntos, y
  /// ordenar dos veces el mismo archivo le quitaría otro fotograma.
  Future<int>? _recovering;

  Future<int> _recover() async {
    var recovered = 0;
    try {
      for (final path in await _folders()) {
        final dir = Directory(path);
        if (!dir.existsSync()) continue;
        for (final m in dir.listSync()) {
          if (m is! File || !m.path.endsWith(markerSuffix)) continue;
          final ts = m.path.substring(0, m.path.length - markerSuffix.length);
          if (ts == _activePath || _closing.contains(ts)) continue;
          try {
            // Las partes que siguen: la última pudo quedar a medio paquete
            // (o vacía), las demás se cerraron bien al cambiar de archivo.
            for (final p in Recording.partsOf(ts).reversed) {
              final part = File(p);
              final length = part.lengthSync();
              if (length < _minBytes) {
                part.deleteSync();
                continue;
              }
              if (length % 188 != 0) {
                final raf = part.openSync(mode: FileMode.append);
                raf.truncateSync(length ~/ 188 * 188);
                raf.closeSync();
              }
              break;
            }
            final file = File(ts);
            if (file.existsSync()) {
              final length = file.lengthSync();
              if (length < _minBytes) {
                file.deleteSync();
                RecordingCard.delete(ts);
              } else {
                final card = RecordingCard.read(ts);
                // Con el motivo ya apuntado, el archivo ya se cerró bien (o ya
                // se recuperó y la marca no se pudo borrar): no se repite.
                if (card?.end == null) {
                  if (length % 188 != 0) {
                    final raf = file.openSync(mode: FileMode.append);
                    raf.truncateSync(length ~/ 188 * 188);
                    raf.closeSync();
                  }
                  await tidyTsHead(ts);
                  (card ?? const RecordingCard())
                      .copyWith(end: RecordingEnd.killed)
                      .write(ts);
                  recovered++;
                }
              }
            }
            m.deleteSync();
          } catch (_) {}
        }
      }
    } catch (_) {}
    if (recovered > 0) this.recovered.value += recovered;
    return recovered;
  }

  /// Grabaciones recuperadas tras un cierre a la fuerza que aún no se han
  /// contado en pantalla. Quien lo cuenta lo pone a cero.
  final ValueNotifier<int> recovered = ValueNotifier(0);

  void _mark(String path) {
    try {
      File('$path$markerSuffix').writeAsStringSync('');
    } catch (_) {}
  }

  void _unmark(String path) {
    try {
      final m = File('$path$markerSuffix');
      if (m.existsSync()) m.deleteSync();
    } catch (_) {}
  }

  final Map<String, (int bytes, Duration? duration)> _durations = {};

  /// Todas las grabaciones, la más reciente primero, con su duración.
  Future<List<Recording>> list() async => measure(await listFast());

  /// Pone a cada una su duración, leyéndola del archivo si no se sabía.
  Future<List<Recording>> measure(List<Recording> list) async {
    final out = <Recording>[];
    for (final r in list) {
      var known = _durations[r.path];
      if (known == null || known.$1 != r.bytes) {
        // En varias partes dura la suma: cada archivo lleva su propio reloj.
        Duration? all;
        for (final f in r.files) {
          final d = await tsDuration(f);
          if (d != null) all = (all ?? Duration.zero) + d;
        }
        known = _durations[r.path] = (r.bytes, all);
      }
      out.add(r.withDuration(known.$2));
    }
    return out;
  }

  /// La lista sin abrir ningún vídeo (la duración, solo si ya se sabía): para
  /// pintar enseguida; [measure] la completa.
  Future<List<Recording>> listFast() async {
    await recover();
    final out = <Recording>[];
    for (final path in await _folders()) {
      try {
        final dir = Directory(path);
        if (!dir.existsSync()) continue;
        for (final f in dir.listSync()) {
          if (f is! File || f.path == _activePath) continue;
          // Una parte no es una fila: va con la grabación a la que sigue.
          if (Recording.firstOf(f.path) != null) continue;
          final one = Recording.fromFile(f);
          // Vacío: un intento que no llegó a escribir nada, no una grabación.
          if (one == null || one.bytes == 0) continue;
          final r = one.withParts(Recording.partsOf(one.path));
          final known = _durations[r.path];
          out.add(r
              .withDuration(known != null && known.$1 == r.bytes ? known.$2 : null)
              .withCard(RecordingCard.read(r.path) ?? const RecordingCard()));
        }
      } catch (_) {}
    }
    out.sort((a, b) => b.startedAt.compareTo(a.startedAt));
    return out;
  }

  /// Cuánto cabe, más o menos, donde se graba: lo libre menos el margen, a
  /// lo que ocupa un canal HD corriente, y sin pasar de la duración máxima de
  /// Ajustes. Null si no se sabe lo libre.
  ///
  /// [bytesPerSecond]: lo que llega de verdad de este canal, si se sabe (un
  /// canal 4K ocupa el triple que uno HD). En una unidad externa se cuenta
  /// además con el tope de 4 GB por archivo de FAT32: mientras la grabación
  /// no siga en otro archivo, ahí se acaba.
  Future<Duration?> fits({int? bytesPerSecond}) async {
    try {
      final (dir, internal) = await target();
      final free = await freeSpace(dir.path);
      if (free == null) return null;
      var room = free - dvrReserveFor(internal: internal);
      if (room <= 0) return Duration.zero;
      // Solo si graba el propio motor en un archivo: el relevo sigue en otro.
      if (!internal && engineCanRecord && room > fileLimit) room = fileLimit;
      final perMinute = bytesPerSecond != null && bytesPerSecond > 0
          ? bytesPerSecond * 60
          : kLiveShiftTypicalBytesPerMinute;
      var minutes = room ~/ perMinute;
      final max = await recordingMaxMinutes.read();
      if (max > 0 && minutes > max) minutes = max;
      return Duration(minutes: minutes);
    } catch (_) {
      return null;
    }
  }

  /// Lo libre en la carpeta donde se graba ahora; null si no se sabe.
  Future<int?> freeInTarget() async {
    try {
      return await freeSpace((await target()).$1.path);
    } catch (_) {
      return null;
    }
  }

  Future<bool> delete(Recording recording) async {
    try {
      // Todas sus partes (las de la lista y las que haya ahora en el disco).
      for (final path in {
        ...recording.files,
        ...Recording.partsOf(recording.path),
      }) {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      }
      _unmark(recording.path);
      RecordingCard.delete(recording.path);
      _durations.remove(recording.path);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Empieza a grabar. [fromPts] y [kept]: con retroceso, desde dónde volcar y
  /// cuánto hay ya guardado. [relayUrl]: la dirección de verdad del canal si
  /// va por el relevo. Devuelve el problema, o null si está grabando.
  Future<DvrProblem?> record(
    Player player, {
    required String channelName,
    String channelKey = '',
    String programName = '',
    String? relayUrl,
    double? fromPts,
    Duration kept = Duration.zero,
    bool locked = false,
    Duration backlog = Duration.zero,
  }) async {
    if (!RecordingGate.on) return DvrProblem.failed;
    _pendingLocked = locked;
    _pendingBacklog = Duration.zero;
    if (_activePath != null || _starting) return DvrProblem.failed;
    _pendingKey = channelKey;
    if (saving.value) return DvrProblem.saving;
    final platform = player.platform;
    if (platform is! NativePlayer) return DvrProblem.failed;
    final DvrEngine engine;
    if (engineCanRecord && fromPts != null) {
      engine = DvrEngine.cache;
    } else if (relayUrl != null) {
      engine = DvrEngine.relay;
      // Lo ya visto que el relevo tenga guardado ([applyKeepBack]) y se haya
      // pedido; si no, desde ahora.
      kept = backlog;
      _pendingBacklog = backlog;
    } else if (engineCanRecord) {
      engine = DvrEngine.stream;
    } else {
      return DvrProblem.failed;
    }
    _starting = true;
    try {
      return await _record(player, platform, engine,
          channelName: channelName,
          programName: programName,
          relayUrl: relayUrl,
          fromPts: fromPts,
          kept: kept);
    } finally {
      _starting = false;
    }
  }

  bool _starting = false;

  Future<DvrProblem?> _record(
    Player player,
    NativePlayer platform,
    DvrEngine engine, {
    required String channelName,
    required String programName,
    required String? relayUrl,
    required double? fromPts,
    required Duration kept,
  }) async {
    final Directory dir;
    try {
      final (where, internal) = await target();
      dir = where;
      _internal = internal;
    } catch (_) {
      return DvrProblem.failed;
    }
    final free = await freeSpace(dir.path);
    final reserve = dvrReserveFor(internal: _internal);
    // Lo ya guardado se copia de golpe: tiene que caber además del margen.
    final backlog = kept.inSeconds * kLiveShiftTypicalBytesPerMinute ~/ 60;
    // Sin saber lo libre (una unidad que no contesta) no es «sin espacio».
    if (free == null) return DvrProblem.spaceUnknown;
    if (free - backlog < reserve) return DvrProblem.noSpace;

    final begun = DateTime.now().subtract(kept);
    // Protegida: el archivo (quizá en un USB) no dice de qué canal es.
    final fileChannel = _pendingLocked ? neutralName : channelName;
    var path = '${dir.path}/${Recording.fileName(fileChannel, begun)}';
    // Dos en el mismo segundo (parar y volver a grabar): no se pisa.
    for (var n = 2; File(path).existsSync() && n < 10; n++) {
      path = '${dir.path}/${Recording.fileName('$fileChannel $n', begun)}';
    }
    try {
      switch (engine) {
        case DvrEngine.cache:
          // La orden no termina hasta que se para el volcado: no se espera.
          unawaited(platform.command(
              ['dump-cache', fromPts!.toStringAsFixed(3), 'no', path]));
        case DvrEngine.stream:
          await MpvProperties.write(player, 'stream-record', path);
        case DvrEngine.relay:
          // Él vuelve a mirar el sitio (y lo vigila mientras escribe).
          if (!await relayStart(relayUrl!, path, reserve)) {
            _dropEmpty(path);
            return DvrProblem.failed;
          }
      }
    } catch (_) {
      _dropEmpty(path);
      return DvrProblem.failed;
    }
    _engine = engine;
    _relayUrl = relayUrl;
    _activePath = path;
    _player = player;
    if (engine == DvrEngine.relay && LiveRelay.onRecording != relayEvent) {
      LiveRelay.onRecording = relayEvent;
    }
    _mark(path);
    _card = RecordingCard(
        channel: channelName.trim(),
        program: programName.trim(),
        locked: _pendingLocked)
      ..write(path);
    _startedAt = clock();
    var max = 0;
    try {
      max = await recordingMaxMinutes.read();
    } catch (_) {}
    _maxDuration = max <= 0 ? null : Duration(minutes: max);
    idle.value = false;
    since.value = begun;
    _watch?.cancel();
    _watch = Timer.periodic(watchEvery, (_) => unawaited(_checkLimits()));
    return null;
  }

  RecordingCard _card = const RecordingCard();

  /// Un intento de grabar que falló puede dejar el archivo creado y vacío.
  void _dropEmpty(String path) {
    try {
      final f = File(path);
      if (f.existsSync() && f.lengthSync() == 0) f.deleteSync();
    } catch (_) {}
  }

  /// Apunta en la ficha por qué terminó. Si el archivo no quedó, la ficha
  /// tampoco.
  void _finish(String path, String? kept, RecordingEnd end) {
    if (kept == null) return RecordingCard.delete(path);
    (RecordingCard.read(path) ?? _card).copyWith(end: end).write(path);
  }

  static RecordingEnd _endOf(DvrProblem problem) => switch (problem) {
        DvrProblem.noSpace => RecordingEnd.space,
        DvrProblem.slow => RecordingEnd.slow,
        DvrProblem.channelClosed => RecordingEnd.channel,
        DvrProblem.maxDuration => RecordingEnd.limit,
        DvrProblem.failed => RecordingEnd.error,
        DvrProblem.paused => RecordingEnd.paused,
        DvrProblem.fileTooBig => RecordingEnd.fileLimit,
        DvrProblem.provider => RecordingEnd.provider,
        DvrProblem.saving => RecordingEnd.error,
        DvrProblem.storageGone => RecordingEnd.storage,
        DvrProblem.spaceUnknown => RecordingEnd.error,
      };

  /// En pruebas, otro reloj.
  DateTime Function() clock = DateTime.now;
  DateTime? _startedAt;
  Duration? _maxDuration;

  /// Cada pocos segundos: ¿queda sitio?, ¿ha llegado a la duración máxima?
  Future<void> _checkLimits() async {
    final path = _activePath;
    final player = _player;
    if (path == null) return;
    // Con el relevo la grabación puede seguir sin reproductor.
    if (player == null && _engine != DvrEngine.relay) return;
    final limit = _maxDuration;
    final started = _startedAt;
    if (limit != null && started != null && clock().difference(started) >= limit) {
      final saved = await stop(player, why: DvrProblem.maxDuration);
      _tell(DvrProblem.maxDuration, saved);
      return;
    }
    final folder = File(path).parent;
    final free = await freeSpace(folder.path);
    if (_activePath != path) return;
    if (free == null) {
      // No se sabe lo libre. Si la carpeta ya no está (un USB retirado), se
      // acabó, y se dice lo que es; si sigue ahí, se sigue grabando: el
      // relevo vigila lo suyo y avisará si no puede escribir.
      if (await _folderThere(folder)) return;
      final saved = await stop(player, why: DvrProblem.storageGone);
      return _tell(DvrProblem.storageGone, saved);
    }
    if (free >= dvrReserveFor(internal: _internal)) return;
    final saved = await stop(player, why: DvrProblem.noSpace);
    _tell(DvrProblem.noSpace, saved);
  }

  /// Lo que cuenta el relevo ([LiveRelay.onEvent]). Con `grabación fin` el
  /// archivo ya está cerrado: paró solo, y aquí se avisa del motivo.
  void relayEvent(String event, Map<String, Object?> data) {
    if (_engine == DvrEngine.relay &&
        (data['url'] == null || data['url'] == _relayUrl)) {
      // Sin proveedor, el relevo reintenta: se enseña, y al volver se quita.
      if (event == 'grabación espera') retrying.value = true;
      if (event == 'grabación vuelve') retrying.value = false;
    }
    if (event == 'grabación aviso' &&
        _engine == DvrEngine.relay &&
        _activePath != null &&
        (data['url'] == null || data['url'] == _relayUrl)) {
      // A la grabación le falta algo de lo ya visto: se apunta en su ficha
      // (la fila lo dirá) y se dice ahora.
      final motivo = data['motivo'];
      if (motivo == 'salto' && !_card.gap) {
        _card = _card.copyWith(gap: true)..write(_activePath!);
        onNotice?.call('salto');
      } else if (motivo == 'copia_incompleta' && !_card.partial) {
        _card = _card.copyWith(partial: true)..write(_activePath!);
        onNotice?.call('copia_incompleta');
      }
      return;
    }
    if (event != 'grabación fin' || _engine != DvrEngine.relay) return;
    final path = _activePath;
    if (path == null) return;
    // El aviso de otra grabación (un canal anterior que se cierra tarde) no
    // es de esta: si dice de cuál es, tiene que coincidir.
    final itsPath = data['path'], itsUrl = data['url'];
    // (Si va por la segunda parte o más, el aviso nombra esa parte.)
    if (itsPath is String &&
        itsPath != path &&
        Recording.firstOf(itsPath) != path) {
      return;
    }
    if (itsUrl is String && itsUrl != _relayUrl) return;
    _clear();
    var problem = switch (data['motivo']) {
      'espacio' => DvrProblem.noSpace,
      'lento' => DvrProblem.slow,
      'canal' => DvrProblem.channelClosed,
      'proveedor' => DvrProblem.provider,
      _ => DvrProblem.failed,
    };
    final kept = _keep(path);
    _dropEmptyParts(path);
    // Un fallo al escribir con la carpeta desaparecida es un USB retirado.
    if (problem == DvrProblem.failed && !File(path).parent.existsSync()) {
      problem = DvrProblem.storageGone;
    }
    // En FAT32 un archivo no pasa de 4 GB: la escritura falla justo ahí. No
    // es un fallo del disco, y se dice lo que es.
    if (problem == DvrProblem.failed && kept != null && _atFileLimit(kept)) {
      problem = DvrProblem.fileTooBig;
    }
    if (kept == null) {
      _unmark(path);
      _finish(path, null, _endOf(problem));
      return _tell(problem, null);
    }
    _closing.add(path);
    _busy();
    unawaited(tidyTsHead(kept).whenComplete(() {
      _finish(path, kept, _endOf(problem));
      _unmark(path);
      _closing.remove(path);
      _busy();
      _tell(problem, kept);
    }));
  }

  /// Grabando, el proveedor no da datos y el relevo está reintentando.
  final ValueNotifier<bool> retrying = ValueNotifier(false);

  void _clear() {
    retrying.value = false;
    presenter.value = null;
    _activePath = null;
    _engine = null;
    _relayUrl = null;
    _watch?.cancel();
    _watch = null;
    _player = null;
    since.value = null;
  }

  /// El tope de tamaño de un archivo en FAT32 (4 GiB − 1), con 1 MiB de
  /// margen: la última escritura no entra entera.
  static const fatFileLimit = 4 * 1024 * 1024 * 1024 - 1;

  /// En pruebas, otro tope.
  @visibleForTesting
  int fileLimit = fatFileLimit;

  bool _atFileLimit(String path) {
    try {
      return File(path).lengthSync() >= fileLimit - 1024 * 1024;
    } catch (_) {
      return false;
    }
  }

  /// El archivo si tiene algo; si quedó vacío se borra.
  Future<bool> _folderThere(Directory folder) async {
    try {
      return await folder.exists();
    } catch (_) {
      return false;
    }
  }

  /// El relevo tiene abierta una conexión para grabar que no es la de ningún
  /// reproductor: la de una grabación que sigue por detrás, o la de una que
  /// se está cerrando («Guardando…»: el relevo la retiene hasta soltar el
  /// archivo, hasta un minuto). Quien vaya a abrir otra la cuenta.
  bool get holdsConnection =>
      saving.value || (outlivesPlayer && presenter.value == null);

  /// Una parte que el relevo abrió y no llegó a llenar no es parte de nada.
  void _dropEmptyParts(String first) {
    for (final p in Recording.partsOf(first).reversed) {
      try {
        final f = File(p);
        if (f.lengthSync() >= _minBytes) break;
        f.deleteSync();
      } catch (_) {
        break;
      }
    }
  }

  /// Lo que ocupa ahora mismo lo que se está grabando (todas sus partes).
  int get activeBytes {
    final path = _activePath;
    if (path == null) return 0;
    var all = 0;
    for (final p in [path, ...Recording.partsOf(path)]) {
      try {
        all += File(p).lengthSync();
      } catch (_) {}
    }
    return all;
  }

  String? _keep(String path) {
    final f = File(path);
    try {
      if (f.existsSync() && f.lengthSync() > 0) return path;
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
    return null;
  }

  /// Path of the recording in progress, or null when idle.
  String? get activePath => _activePath;
  bool get isRecording => _activePath != null;

  /// Stop the active recording. Returns the finished file's path when it exists
  /// and holds data, else null (and cleans up an empty stub). Clearing
  /// `stream-record` (empty string) tells libmpv to finalize the file.
  ///
  /// [why]: si no la para el usuario (zapear o salir: [DvrProblem
  /// .channelClosed]); queda apuntado en la ficha de la grabación.
  ///
  /// [player]: solo hace falta si graba mpv (con el relevo no hay reproductor
  /// que valga: puede no haberlo).
  Future<String?> stop(Player? player, {DvrProblem? why}) async {
    final path = _activePath;
    final engine = _engine;
    final relayUrl = _relayUrl;
    _clear();
    if (path == null) return null;
    _closing.add(path);
    _busy();
    try {
      final kept = await _close(player, path, engine, relayUrl);
      _finish(path, kept, why == null ? RecordingEnd.stopped : _endOf(why));
      return kept;
    } finally {
      _unmark(path);
      _closing.remove(path);
      _busy();
    }
  }

  Future<String?> _close(
      Player? player, String path, DvrEngine? engine, String? relayUrl) async {
    if (engine == DvrEngine.relay) {
      // Espera a que lo que estaba en cola quede escrito y el archivo cerrado.
      // Un 0 con el relevo aún ocupado no es «nada que guardar»: se está
      // cerrando; el archivo se mira cuando lo suelte.
      saving.value = true;
      try {
        await relayStop(relayUrl!);
        await _untilReleased(relayUrl);
      } catch (_) {
      } finally {
        saving.value = false;
      }
      final kept = _keep(path);
      _dropEmptyParts(path);
      // El relevo empieza a copiar en cualquier paquete: que el archivo
      // arranque en una imagen completa.
      if (kept != null) await tidyTsHead(kept);
      return kept;
    }
    final platform = player?.platform;
    if (platform is NativePlayer && !platform.disposed) {
      try {
        if (engine == DvrEngine.cache) {
          // Un nombre vacío para el volcado en curso y cierra el archivo.
          await platform
              .command(['dump-cache', '0', '0', ''])
              .timeout(const Duration(seconds: 3), onTimeout: () {});
        } else {
          await MpvProperties.write(player!, 'stream-record', '');
        }
      } catch (_) {
        // Even if the property clear fails, fall through to inspect the file.
      }
    }
    return _keep(path);
  }

  /// [path] es una carpeta normal en la que se puede escribir (no una
  /// dirección `content://` ni una unidad de solo lectura).
  /// Lo mismo sin parar la pantalla: una unidad USB lenta puede tardar.
  static Future<bool> usableFolderAsync(String path) async {
    if (!path.startsWith('/') || path.contains('://')) return false;
    try {
      final dir = await Directory(path).create(recursive: true);
      final probe =
          File('${dir.path}/.rensi_${DateTime.now().microsecondsSinceEpoch}');
      await probe.writeAsBytes(const [0], flush: true);
      await probe.delete();
      return true;
    } catch (_) {
      return false;
    }
  }

  static bool usableFolder(String path) {
    if (!path.startsWith('/') || path.contains('://')) return false;
    try {
      final dir = Directory(path)..createSync(recursive: true);
      final probe = File('${dir.path}/.rensi_${DateTime.now().microsecondsSinceEpoch}');
      probe.writeAsBytesSync(const [0], flush: true);
      probe.deleteSync();
      return true;
    } catch (_) {
      return false;
    }
  }
}
