// Retroceso en directo: lo que se guarda, cuánto ocupa y qué se puede soltar.
// Aquí solo hay cuentas; quien habla con mpv es `live_shift_session.dart`.
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

/// Minutos que se pueden elegir; 0 = apagado.
const liveShiftChoices = [0, 15, 30, 60];

/// Espacio que nunca se toca: por debajo, ni se guarda ni se graba.
const int kLiveShiftReserveBytes = 1024 * 1024 * 1024;

/// Con menos que esto disponible no merece la pena encenderlo.
const int kLiveShiftMinBudgetBytes = 150 * 1024 * 1024;

/// Lo que ocupa un minuto de un canal HD corriente (6 Mb/s), para el cálculo que
/// se enseña en Ajustes.
const int kLiveShiftTypicalBytesPerMinute = 45 * 1024 * 1024;

/// Techo por minuto: un canal 4K de 25 Mb/s.
const int kLiveShiftMaxBytesPerMinute = 190 * 1024 * 1024;

/// Espacio que ocupará, a lo sumo y con un canal corriente, esa ventana.
int liveShiftTypicalBytes(int minutes) =>
    minutes * kLiveShiftTypicalBytesPerMinute;

/// De lo libre, la parte que como mucho se lleva el retroceso: viene encendido
/// de fábrica y nadie lo pidió, así que en un aparato con poco sitio se queda
/// con poco.
const int kLiveShiftFreeShare = 4;

/// Lo que se puede retroceder cuando se guarda en memoria (sin sitio en el
/// almacenamiento): lo que el motor ya tenía de lo visto, ni un byte más.
const liveShiftMemoryWindow = Duration(seconds: 90);

/// Por qué el retroceso guarda menos de lo elegido en este aparato.
enum LiveShiftLimit {
  /// No queda sitio en el almacenamiento (menos de 1 GB + 150 MB libres).
  noSpace,

  /// El almacenamiento no sabe devolver trozos de un archivo.
  noPunch,
}

/// Lo último que se supo: lo enseña Ajustes, no un aviso en cada canal.
final ValueNotifier<LiveShiftLimit?> liveShiftLimit = ValueNotifier(null);

/// En un almacenamiento que no devuelve trozos (FAT32, exFAT) el archivo crece
/// todo el rato que se ve el mismo canal: aunque haya sitio de sobra, nunca
/// pasa de esto.
const int kLiveShiftNoHolesMaxBytes = 16 * 1024 * 1024 * 1024;

/// Sin poder devolver trozos solo merece la pena si cabe, al menos, el doble
/// de la ventana de un canal corriente: con menos, lo guardado empezaría de
/// nuevo cada pocos minutos.
int liveShiftNoHolesMinBytes(int minutes) => math.max(
    kLiveShiftMinBudgetBytes, 2 * liveShiftTypicalBytes(minutes));

/// Cuánto puede ocupar en disco el retroceso, o null si no cabe.
///
/// [freeBytes] es lo libre AHORA en el volumen elegido (sin contar lo que el
/// propio retroceso ya ocupa, que se pasa en [usedBytes]). Nunca el margen
/// [reserveBytes] (el último GB en la memoria del aparato), y nunca más de una
/// cuarta parte de lo libre.
///
/// [holes] falso: el almacenamiento no devuelve trozos de un archivo. El tope
/// ya no es «ventana × caudal» sino el tamaño del archivo entero, que crece
/// mientras se siga en el mismo canal: al llegar se empieza uno nuevo.
/// [fileLimit]: lo más que puede medir un archivo ahí (4 GB en FAT32).
int? liveShiftBudget({
  required int minutes,
  required int? freeBytes,
  int usedBytes = 0,
  int reserveBytes = kLiveShiftReserveBytes,
  bool holes = true,
  int? fileLimit,
}) {
  if (minutes <= 0) return null;
  // Sin saber lo libre no se arriesga la memoria del aparato.
  if (freeBytes == null) return null;
  final room = freeBytes + usedBytes - reserveBytes;
  final share = (freeBytes + usedBytes) ~/ kLiveShiftFreeShare;
  if (holes) {
    if (room < kLiveShiftMinBudgetBytes) return null;
    final ceiling = minutes * kLiveShiftMaxBytesPerMinute;
    return math.min(ceiling, math.min(room, share));
  }
  var cap = math.min(kLiveShiftNoHolesMaxBytes, math.min(room, share));
  var need = liveShiftNoHolesMinBytes(minutes);
  if (fileLimit != null) {
    final ceiling = liveShiftFileCeiling(fileLimit);
    cap = math.min(cap, ceiling);
    // Con 60 min, dos ventanas (5,4 GB) no caben en un archivo de FAT32:
    // basta con que quepa el archivo más grande posible.
    need = math.min(need, ceiling);
  }
  return cap < need ? null : cap;
}

/// Hasta dónde se deja crecer un archivo cuyo sistema de archivos corta en
/// [fileLimit]: se para bastante antes (a 3,5 GB de los 4 de FAT32).
int liveShiftFileCeiling(int fileLimit) =>
    fileLimit - math.min(512 * 1024 * 1024, fileLimit ~/ 8);

/// Lo que ve la interfaz.
@immutable
class LiveShift {
  const LiveShift({
    required this.window,
    required this.available,
    required this.behind,
    required this.liveAt,
    this.inMemory = false,
  });

  /// Lo elegido en Ajustes.
  final Duration window;

  /// Cuánto se puede retroceder desde el directo ahora mismo.
  final Duration available;

  /// Cuánto va la imagen por detrás del directo; cero = en directo.
  final Duration behind;

  /// Hora de reloj del borde del directo.
  final DateTime liveAt;

  /// Sin sitio en el almacenamiento: solo hay lo poco que el motor tiene en
  /// memoria. Sirve para volver a ver lo último, no para dejar el canal parado.
  final bool inMemory;

  /// Se puede dejar en pausa y seguir después desde ahí.
  bool get canPause => !inMemory;

  bool get atLive => behind < liveShiftEdge;

  /// Hora real de lo que se está viendo.
  DateTime get watchingAt => liveAt.subtract(behind);

  /// Hora real de lo más antiguo que se puede ver.
  DateTime get oldestAt => liveAt.subtract(available);

  @override
  bool operator ==(Object other) =>
      other is LiveShift &&
      other.window == window &&
      other.inMemory == inMemory &&
      other.available.inSeconds == available.inSeconds &&
      other.behind.inSeconds == behind.inSeconds &&
      other.liveAt.difference(liveAt).inSeconds == 0;

  @override
  int get hashCode =>
      Object.hash(window, available.inSeconds, behind.inSeconds);
}

/// Por debajo de esto se considera que se está viendo el directo.
const liveShiftEdge = Duration(seconds: 4);

/// «−02:35», «−1:02:35».
String liveShiftBehindLabel(Duration behind) {
  final s = behind.inSeconds;
  String two(int n) => n.toString().padLeft(2, '0');
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  return h > 0 ? '−$h:${two(m)}:${two(s % 60)}' : '−${two(m)}:${two(s % 60)}';
}

/// Lo que mpv cuenta de su caché (`demuxer-cache-state`, en JSON).
@immutable
class CacheState {
  const CacheState({
    required this.cacheEnd,
    required this.rangeStart,
    required this.ranges,
    required this.indexBytes,
    required this.fileBytes,
  });

  /// Marca de tiempo de lo último recibido.
  final double cacheEnd;

  /// Principio del tramo que llega hasta [cacheEnd].
  final double rangeStart;
  final int ranges;

  /// Memoria que ocupa el índice de paquetes.
  final int indexBytes;

  /// Lo escrito en el archivo de caché desde que se abrió el canal.
  final int fileBytes;

  static CacheState? parse(String text) {
    if (text.isEmpty) return null;
    try {
      final j = jsonDecode(text);
      if (j is! Map) return null;
      final end = (j['cache-end'] as num?)?.toDouble();
      if (end == null) return null;
      final ranges = j['seekable-ranges'];
      var start = end;
      var count = 0;
      if (ranges is List) {
        count = ranges.length;
        for (final r in ranges) {
          if (r is! Map) continue;
          final a = (r['start'] as num?)?.toDouble();
          final b = (r['end'] as num?)?.toDouble();
          // El tramo vivo es el que acaba en el borde.
          if (a != null && b != null && (end - b).abs() < 5) start = a;
        }
      }
      return CacheState(
        cacheEnd: end,
        rangeStart: start,
        ranges: count,
        indexBytes: (j['total-bytes'] as num?)?.toInt() ?? 0,
        fileBytes: (j['file-cache-bytes'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Qué parte del archivo de caché ya no hace falta.
///
/// El archivo de mpv solo crece: lo que el reproductor suelta no se reutiliza.
/// Como en un directo lo escrito va al ritmo del reloj, se apunta cada poco
/// cuánto llevaba escrito el archivo y a qué hora; todo lo anterior a «ahora −
/// ventana» (o a lo que se está viendo, si va más atrás) se puede liberar.
class LiveShiftTrimmer {
  LiveShiftTrimmer({
    required this.window,
    required this.budgetBytes,
    bool holes = true,
  }) : _canFree = holes;

  final Duration window;

  /// Tope en disco. Puede bajar si el aparato se queda sin sitio.
  int budgetBytes;

  /// Holgura entre lo que se enseña como disponible y lo que de verdad queda:
  /// los paquetes de audio y vídeo no se escriben en orden exacto de tiempo.
  static const slack = Duration(seconds: 30);

  /// Lo que el motor lleva recibido por delante de la imagen (el colchón del
  /// directo). El recorte va por la hora a la que se ESCRIBIÓ cada trozo, y lo
  /// que se ve ahora se escribió ese rato antes: sin contarlo, el extremo de
  /// la ventana caería en lo ya liberado.
  Duration lead = const Duration(seconds: 15);

  Duration get margin => slack + lead;

  final List<(DateTime at, int bytes)> _marks = [];
  DateTime? _startedAt;
  int _freed = 0;
  DateTime? _freedUntil;
  int _length = 0;
  bool _canFree;

  /// Falso si el almacenamiento no deja liberar trozos de un archivo: entonces
  /// el archivo crece hasta el tope y hay que empezar uno nuevo.
  bool get canFree => _canFree;

  /// La liberación pedida no se pudo hacer.
  void freeingFailed() {
    _canFree = false;
    _freed = 0;
    _freedUntil = null;
  }

  /// Bytes del principio del archivo ya liberados.
  int get freedBytes => _freed;

  /// Lo que ocupa de verdad.
  int get liveBytes => math.max(0, _length - _freed);
  bool get overBudget => liveBytes > budgetBytes;

  /// Lo que mide el archivo (con o sin trozos devueltos).
  int get fileLength => _length;

  /// Sin poder devolver trozos: ¿toca empezar un archivo nuevo? Viendo el
  /// directo ([atLive]) se hace un poco antes del tope, que es cuando menos
  /// se pierde (solo lo retrocedible); yendo por detrás se apura hasta el
  /// tope, porque empezar de nuevo devuelve al directo.
  bool rotationDue({required bool atLive}) {
    if (_canFree) return false;
    if (liveBytes >= budgetBytes) return true;
    return atLive && liveBytes >= budgetBytes - budgetBytes ~/ 10;
  }

  /// Desde qué hora hay imagen guardada.
  DateTime? get keptFrom => _freedUntil ?? _startedAt;

  void reset() {
    _marks.clear();
    _startedAt = null;
    _freed = 0;
    _freedUntil = null;
    _length = 0;
  }

  /// Cuánto se puede retroceder a las [now].
  Duration availableAt(DateTime now) {
    final from = keptFrom;
    if (from == null) return Duration.zero;
    final kept = now.difference(from) - (_freedUntil == null ? Duration.zero : margin);
    if (kept <= Duration.zero) return Duration.zero;
    return kept < window ? kept : window;
  }

  /// Apunta el tamaño del archivo y devuelve hasta dónde liberar (desplazamiento
  /// desde el principio), o null si no hay nada nuevo que soltar.
  ///
  /// [behind]: cuánto va la imagen por detrás del directo; nunca se libera lo
  /// que aún no se ha visto.
  int? mark(DateTime now, int fileLength, {required Duration behind}) {
    if (fileLength < _length) reset(); // archivo nuevo: el canal se reabrió
    _startedAt ??= now;
    _length = fileLength;
    if (!_canFree) return null;
    if (_marks.isEmpty || now.difference(_marks.last.$1) >= const Duration(seconds: 5)) {
      _marks.add((now, fileLength));
    }
    final keep = behind > window ? behind : window;
    var limit = now.subtract(keep + margin);
    // Si no cabe, se acorta la ventana; pero lo que se está viendo no se toca.
    final watching = now.subtract(behind + margin);
    int? cut;
    DateTime? cutAt;
    for (final (at, bytes) in _marks) {
      final byTime = !at.isAfter(limit);
      // Se recorta algo antes de llegar al tope: entre apunte y apunte el
      // archivo sigue creciendo.
      final bySize = fileLength - bytes > budgetBytes - budgetBytes ~/ 10 &&
          !at.isAfter(watching);
      if (!byTime && !bySize) break;
      cut = bytes;
      cutAt = at;
    }
    if (cut == null || cut <= _freed) return null;
    return _accept(cut, cutAt!);
  }

  int _accept(int cut, DateTime at) {
    _freed = cut;
    _freedUntil = at;
    _marks.removeWhere((m) => m.$1.isBefore(at));
    return cut;
  }
}
