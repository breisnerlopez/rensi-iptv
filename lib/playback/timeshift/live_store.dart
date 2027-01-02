// El «almacén»: en qué volumen de este aparato se guardan el retroceso en
// directo (ajuste «Dónde guardar…»).
//
// Tres sitios posibles: la memoria de la app («interna», que con la app movida
// a un USB adoptado YA es ese USB), la carpeta propia de la app en una unidad
// USB extraíble (sin permisos: `getExternalCacheDirs`/`getExternalFilesDirs`)
// o, si no hay dónde, nada en disco («en memoria»).
//
// Para quien grabe: [LiveStore.recordingsFolder].
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';

import 'hole_punch.dart';
import 'live_shift.dart';

/// Lo elegido en Ajustes. Viaja en la copia tal cual (nunca el volumen).
enum StorePref {
  /// De fábrica: el USB si hay uno con sitio y velocidad; si no, la interna.
  auto,

  /// Siempre la memoria de la app.
  internal,

  /// Solo el USB: si no está (o no vale), NADA se escribe en la interna y el
  /// retroceso se queda en memoria.
  usb;

  static StorePref parse(String value) => values.firstWhere(
      (p) => p.name == value,
      orElse: () => StorePref.auto);
}

enum StoreKind { internal, usb, memory }

/// Por qué no se guarda donde se pidió.
enum StoreWhy {
  /// No hay ninguna unidad USB montada.
  noUsb,

  /// La hay, pero con poco sitio libre.
  usbSmall,

  /// Escribe demasiado despacio para el caudal de un canal.
  usbSlow,

  /// Falló al escribir o se sacó con un canal abierto.
  usbFailed,

  /// La memoria de la app (un USB adoptado) escribe demasiado despacio.
  slow,

  /// La memoria de la app falló al escribir.
  failed,
}

/// Un volumen donde la app tiene carpeta propia.
@immutable
class StoreVolume {
  const StoreVolume({
    required this.id,
    required this.cachePath,
    this.filesPath,
    this.label,
    this.fs,
  });

  static const internalId = 'internal';

  /// UUID con que Android monta la unidad (`1A2B-3C4D`), o [internalId]. Solo
  /// vive en memoria: ni se guarda ni viaja.
  final String id;

  /// Nombre que le da el sistema («Unidad USB de …»).
  final String? label;

  /// Carpeta de caché de la app en el volumen: lo que se puede perder.
  final String cachePath;

  /// Carpeta de archivos de la app en el volumen: lo que se conserva.
  final String? filesPath;

  /// Sistema de archivos (`vfat`, `exfat`…), si se pudo saber.
  final String? fs;

  bool get isInternal => id == internalId;

  /// Carpeta del retroceso en este volumen.
  Directory get shiftRoot => Directory('$cachePath/${LiveStore.shiftFolder}');

  /// Lo que dice el NOMBRE del sistema de archivos sobre el tamaño máximo de
  /// un archivo: verdadero = 4 GB (FAT32), falso = sin ese límite, null = no
  /// se sabe. Solo es una pista para cuando probarlo no contesta.
  bool? get fatByName => switch (fs) {
        'vfat' || 'msdos' || 'fat' || 'fat32' => true,
        'exfat' || 'texfat' || 'ntfs' || 'tntfs' || 'ntfs3' => false,
        'ext4' || 'f2fs' || 'ext3' || 'ext2' => false,
        _ => null,
      };
}

/// El mayor archivo que cabe en FAT32.
const int kFat32MaxFileBytes = 4 * 1024 * 1024 * 1024 - 1;

/// Lo que hay montado ahora.
@immutable
class StoreScan {
  const StoreScan({this.usb = const [], this.internalAdopted = false});

  /// Unidades extraíbles (y un volumen adoptado con el almacenamiento
  /// compartido, si la app sigue en la memoria del aparato).
  final List<StoreVolume> usb;

  /// La app vive en un volumen adoptado: su «interna» es ese USB.
  final bool internalAdopted;
}

/// Dónde va el retroceso del canal que se abre.
@immutable
class StoreTarget {
  const StoreTarget({
    required this.kind,
    this.volume,
    this.root,
    this.budget,
    this.holes = true,
    this.reserve = kLiveShiftReserveBytes,
    this.why,
    this.limit,
    this.provisional = false,
  });

  final StoreKind kind;
  final StoreVolume? volume;

  /// El motivo es «lento», pero solo por una primera sonda: se está volviendo
  /// a medir ([LiveStore.probing]). Aún no se le dice al usuario.
  final bool provisional;

  /// Carpeta `live_shift` del volumen; null en memoria.
  final Directory? root;
  final int? budget;

  /// El volumen devuelve trozos de un archivo (`PUNCH_HOLE`).
  final bool holes;

  /// Lo libre que nunca se toca en ese volumen.
  final int reserve;
  final StoreWhy? why;

  /// Lo que se apunta en [liveShiftLimit] (motivos de la memoria de la app).
  final LiveShiftLimit? limit;

  String get volumeId => volume?.id ?? StoreVolume.internalId;
}

/// Lo que cuenta la línea de Ajustes: dónde se guarda de verdad y por qué.
@immutable
class StoreStatus {
  const StoreStatus({
    required this.kind,
    this.label,
    this.adopted = false,
    this.freeBytes,
    this.why,
    this.holes = true,
    this.probing = false,
    this.probingVolume,
    this.usbNext = false,
    this.budgetBytes,
  });

  final StoreKind kind;
  final String? label;

  /// «Interna» es un USB adoptado.
  final bool adopted;
  final int? freeBytes;
  final StoreWhy? why;
  final bool holes;

  /// [why] es «lento» solo de momento: se está volviendo a medir. Al acabar,
  /// [LiveStore.status] cambia solo (sin abrir otro canal).
  final bool probing;

  /// De qué volumen es la medida que se espera ([probing]).
  final String? probingVolume;

  /// Se acabó de medir y el USB vale, pero lo de ahora se guarda en otro
  /// sitio (no se cambia a mitad de canal): se usará en el canal siguiente.
  final bool usbNext;

  /// Lo más que puede ocupar lo guardado en ese sitio (el tope del canal que
  /// se abrió); null en memoria o si no se sabe.
  final int? budgetBytes;
}

/// Destino de las grabaciones. [maxFileBytes]: tamaño máximo de un archivo en
/// ese volumen (4 GB − 1 en FAT32), o null si no hay límite conocido: una
/// grabación más larga tiene que partirse en varios archivos.
///
/// [freeBytes]: lo libre ahora en el volumen (null = no se sabe).
/// [reserveBytes]: lo que hay que dejar siempre libre ahí.
typedef StoreFolder = ({
  Directory directory,
  bool internal,
  StoreVolume? volume,
  int? maxFileBytes,
  int? freeBytes,
  int reserveBytes,
});

class LiveStore {
  LiveStore._();

  static const shiftFolder = 'live_shift';
  static const recordingsFolderName = 'recordings';

  /// Margen que nunca se toca en una unidad extraíble: no es el disco del
  /// sistema, basta con no llenarla.
  static const int usbReserveBytes = 256 * 1024 * 1024;

  /// Por debajo de esto (bytes/s) el volumen no da para el caudal de un canal.
  ///
  /// El caudal del canal no se conoce al elegir (se elige antes de abrirlo),
  /// así que es un valor fijo: el canal más gordo que se espera ver
  /// ([expectedPeakBitsPerSecond], 12 Mbit/s; un HD normal son 6) con un
  /// 25 % de margen = 15 Mbit/s = 1,79 MiB/s. El retroceso solo necesita la
  /// MEDIA sostenida: mpv escribe lo que recibe, sin `fsync`, y las ráfagas
  /// (un segmento HLS entero de golpe) las absorbe la caché de páginas; leer
  /// a la vez lo ya escrito cuesta poco en una memoria flash. La sonda, en
  /// cambio, cuenta el `fsync` de cada muestra: mide por lo bajo. Si aun así
  /// el volumen no da abasto en uso, el vigilante de la sesión lo deja
  /// (`perdido=escritura`) y sigue en memoria. Números y razones en
  /// `docs/dev/retroceso-directo.md`.
  static const int minWriteBytesPerSecond =
      expectedPeakBitsPerSecond * 5 ~/ 4 ~/ 8; // 1 875 000 B/s

  /// Caudal del canal más exigente para el que se dimensiona el USB.
  static const int expectedPeakBitsPerSecond = 12 * 1000 * 1000;

  /// La sonda de velocidad (una vez por volumen y arranque): una escritura en
  /// frío que NO cuenta ([probeWarmUpBytes]: crear el archivo y despertar la
  /// unidad es lo que más varía) y [probeSamples] muestras de
  /// [probeSampleBytes], cada una con su `fsync`; vale la mediana. En total
  /// [probeBytes], menos que los 4 MiB de una sola escritura de antes.
  static const int probeWarmUpBytes = 256 * 1024;
  static const int probeSampleBytes = 1024 * 1024;
  static const int probeSamples = 3;
  static const int probeBytes =
      probeWarmUpBytes + probeSamples * probeSampleBytes;

  /// Pasado esto no se empieza otra muestra: en un volumen muy lento decide
  /// lo ya medido, sin alargar la apertura del canal.
  static const probeBudget = Duration(milliseconds: 1500);

  /// Una sonda por debajo del mínimo NO da el volumen por lento: el mismo
  /// USB tiene rachas de 1–2 s (otra escritura del sistema, su propia
  /// recolección) en las que mide 5–20 veces menos. Hasta [probeAttempts]
  /// sondas por ronda: si la primera sale baja, otra EN EL ACTO (más corta:
  /// [probeQuickBudget]), dentro de la apertura del canal; si también, dos
  /// más en segundo plano, a los [probeRetryFirst] y pasados otros
  /// [probeRetryNext], sin parar nada. Lento solo si TODAS quedan por debajo;
  /// en cuanto una pasa, el volumen vale (desde el canal SIGUIENTE si ya fue
  /// en segundo plano: no se cambia de almacén a mitad de canal).
  static const int probeAttempts = 4;
  static const probeRetryFirst = Duration(seconds: 12);
  static const probeRetryNext = Duration(seconds: 33);

  /// La segunda sonda en el acto solo si a la apertura le queda rato; y no
  /// empieza más muestras pasado [probeQuickBudget]. Eso no corta una
  /// escritura que ya está en curso: lo que de verdad acota la espera es
  /// [probePatience].
  static const probeQuickIfUnder = Duration(milliseconds: 2700);
  static const probeQuickBudget = Duration(milliseconds: 500);

  /// Tope DURO de lo que la apertura de un canal espera a las sondas, sean
  /// las suyas o unas que ya estaban en marcha: pasado esto el canal abre con
  /// «lento» provisional y la sonda acaba en segundo plano (su veredicto vale
  /// para el canal siguiente).
  static const probePatience = Duration(seconds: 3);

  /// «Lento» caduca: pasado esto, el siguiente canal vuelve a medir.
  static const slowFor = Duration(minutes: 10);

  /// Desgaste: como mucho esto escrito en sondas por volumen y hora (dos
  /// rondas enteras). Agotado, vale lo último que se supo hasta que haya cupo.
  static const int probeHourlyBytes = 2 * probeAttempts * probeBytes;

  /// Un volumen que falló al escribir no se vuelve a probar hasta que se saca
  /// y se vuelve a poner, o hasta pasado este rato.
  static const quarantine = Duration(minutes: 15);

  /// Un volumen que se ha ido (expulsado o arrancado) no ha fallado: basta con
  /// no tocarlo mientras Android termina de desmontarlo. Pasado esto, si
  /// vuelve a estar montado, se usa en el siguiente canal.
  static const ejectHold = Duration(seconds: 30);

  /// Dónde se guarda ahora y por qué; null hasta la primera mirada.
  static final ValueNotifier<StoreStatus?> status = ValueNotifier(null);

  /// En pruebas, lo que hay montado. Cambiarlo olvida lo último mirado.
  @visibleForTesting
  static Future<StoreScan> Function()? get scanOverride => _scanOverride;
  static set scanOverride(Future<StoreScan> Function()? value) {
    _scanOverride = value;
    _lastScan = null;
  }

  static Future<StoreScan> Function()? _scanOverride;

  /// Cada cuánto se vuelve a preguntar al sistema qué hay montado: zapear no
  /// cuesta una llamada nativa por canal, y un USB recién enchufado se ve en
  /// el canal siguiente.
  static const scanTtl = Duration(seconds: 10);

  /// Lo que puede tardar el sistema en contestar; pasado, vale lo último.
  static const scanPatience = Duration(seconds: 2);

  static (StoreScan, DateTime)? _lastScan;

  /// La próxima vez se pregunta al sistema aunque se acabe de preguntar:
  /// tras un fallo, una expulsión o al entrar en Ajustes.
  static void forget() => _lastScan = null;
  static bool _adopted = false;
  static final Map<String, String?> _fsNames = {};

  /// Bytes por segundo que escribe [root]; null = no se pudo medir.
  @visibleForTesting
  static Future<double?> Function(Directory root)? speedOverride;

  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static final Map<String, DateTime> _failed = {};
  static final Map<String, _Probe> _probes = {};

  /// En pruebas: cómo se deja para luego un reintento de la sonda (de verdad,
  /// un `Timer`).
  @visibleForTesting
  static void Function(Duration after, Future<void> Function() run)?
      retryOverride;
  static final Map<String, (int, DateTime)> _learned = {};

  /// Lo aprendido de un archivo que dejó de crecer caduca: si fue un tropiezo
  /// y no el máximo del sistema de archivos, no se arrastra hasta que se
  /// desenchufe. Si era de verdad, se vuelve a aprender.
  static const learnedFor = Duration(hours: 2);
  static final Map<String, int?> _limits = {};

  /// En pruebas: lo que contesta la pregunta de los 4 GB por archivo.
  @visibleForTesting
  static Future<bool?> Function(String directory)? limitProbeOverride;

  @visibleForTesting
  static void debugReset() {
    _failed.clear();
    _probes.clear();
    _probeLog.clear();
    retryOverride = null;
    probeStall = null;
    _rates.clear();
    _learned.clear();
    _limits.clear();
    limitProbeOverride = null;
    freeBytesOverride = null;
    _onEject.clear();
    _unwatch();
    status.value = null;
    scanOverride = null;
    _adopted = false;
    _fsNames.clear();
    speedOverride = null;
    clock = DateTime.now;
  }

  // --- Qué hay montado ------------------------------------------------------

  /// Las palabras de `qa_store`, separadas por `+` (la orden `qa_pref` parte
  /// por comas: una coma aquí dentro no llegaría) o por espacios o comas.
  @visibleForTesting
  static Set<String> qaWords(String raw) => raw
      .split(RegExp(r'[+,\s]+'))
      .where((t) => t.isNotEmpty)
      .toSet();

  static Future<Set<String>> _qa() async {
    if (!kRensiQa) return const {};
    try {
      return qaWords(await qaStore.read());
    } catch (_) {
      return const {};
    }
  }

  static const qaVolumeId = 'QA00-0000';

  /// Qué hay montado. Se pregunta al sistema como mucho cada [scanTtl]
  /// ([fresh] lo salta) y nunca se espera más de [scanPatience].
  static Future<StoreScan> scan({bool fresh = false}) async {
    final last = _lastScan;
    var found = last?.$1 ?? const StoreScan();
    if (fresh ||
        last == null ||
        clock().difference(last.$2).abs() >= scanTtl) {
      try {
        found = await (_scanOverride ?? _platformScan)()
            .timeout(scanPatience);
      } catch (_) {
        // No contesta: lo último que se supo (nada, si nunca contestó).
      }
      _lastScan = (found, clock());
    }
    final qa = await _qa();
    if (qa.isNotEmpty) {
      var usb = found.usb;
      if (qa.contains('ausente')) usb = const [];
      if (qa.contains('presente') && !qa.contains('ausente')) {
        final base = '${(await getApplicationCacheDirectory()).path}/qa_usb';
        usb = [
          StoreVolume(
            id: qaVolumeId,
            label: 'QA',
            cachePath: '$base/cache',
            filesPath: '$base/files',
            fs: qa.contains('fat32') ? 'vfat' : null,
          ),
        ];
      }
      found = StoreScan(
        usb: usb,
        internalAdopted: found.internalAdopted || qa.contains('adoptado'),
      );
    }
    // Lo que ya no está montado deja de estar en cuarentena y se vuelve a
    // medir: al enchufarlo de nuevo, se usa en el siguiente canal.
    _adopted = found.internalAdopted;
    final present = {for (final v in found.usb) v.id, StoreVolume.internalId};
    final now = clock();
    _failed.removeWhere(
        (id, until) => !present.contains(id) || !now.isBefore(until));
    _probes.removeWhere((id, _) => !present.contains(id));
    _probeLog.removeWhere((id, _) => !present.contains(id));
    _rates.removeWhere((id, _) => !present.contains(id));
    _learned.removeWhere((id, l) =>
        !present.contains(id) || now.difference(l.$2) > learnedFor);
    _limits.removeWhere((id, _) => !present.contains(id));
    _fsNames.removeWhere((id, _) => !present.contains(id));
    return found;
  }

  static Future<StoreScan> _platformScan() async {
    if (!Platform.isAndroid) return const StoreScan();
    final raw = await SystemBridge.instance.storage();
    if (raw == null) return const StoreScan();
    final first = parseScan(raw);
    // `/proc/mounts` solo se lee cuando aparece un volumen que no se conocía.
    if (first.usb.any((v) => !_fsNames.containsKey(v.id))) {
      var mounts = '';
      try {
        mounts = await File('/proc/mounts')
            .readAsString()
            .timeout(const Duration(seconds: 1));
      } catch (_) {}
      for (final v in first.usb) {
        _fsNames[v.id] = fsTypeOf(v.id, mounts);
      }
    }
    return StoreScan(
      internalAdopted: first.internalAdopted,
      usb: [
        for (final v in first.usb)
          StoreVolume(
            id: v.id,
            label: v.label,
            cachePath: v.cachePath,
            filesPath: v.filesPath,
            fs: _fsNames[v.id],
          ),
      ],
    );
  }

  /// Lo que contesta el lado nativo (`StorageVolumes.kt`), ya con tipos.
  @visibleForTesting
  static StoreScan parseScan(Map<Object?, Object?> raw, {String mounts = ''}) {
    final usb = <StoreVolume>[];
    for (final m in raw['volumes'] as List<Object?>? ?? const []) {
      if (m is! Map) continue;
      final id = m['uuid'] as String?;
      final cache = m['cache'] as String?;
      if (id == null || id.isEmpty || cache == null) continue;
      usb.add(StoreVolume(
        id: id,
        label: m['label'] as String?,
        cachePath: cache,
        filesPath: m['files'] as String?,
        fs: fsTypeOf(id, mounts),
      ));
    }
    return StoreScan(
      usb: usb,
      internalAdopted: raw['internalAdopted'] == true,
    );
  }

  /// El sistema de archivos del volumen [uuid] según `/proc/mounts`. Android
  /// lo enseña a las apps detrás de FUSE; el de verdad es el montaje de
  /// `/mnt/media_rw/<uuid>`. Null si no aparece.
  static String? fsTypeOf(String uuid, String mounts) {
    const wrappers = {'fuse', 'sdcardfs', 'esdfs', 'tmpfs', 'fuse.sdcard'};
    for (final line in mounts.split('\n')) {
      final f = line.trim().split(RegExp(r'\s+'));
      if (f.length < 3 || !f[1].endsWith('/$uuid')) continue;
      final type = f[2].toLowerCase();
      if (wrappers.contains(type)) continue;
      return type;
    }
    return null;
  }

  // --- Lo aprendido de cada volumen (solo en memoria) ------------------------

  /// El volumen falló al escribir o se sacó: no se usa hasta que se vuelva a
  /// poner, o pase [hold] (un rato largo si falló; corto si solo se fue).
  static void markFailed(String id, {Duration hold = quarantine}) {
    _failed[id] = clock().add(hold);
    forget();
    final now = status.value;
    status.value = StoreStatus(
      kind: StoreKind.memory,
      adopted: now?.adopted ?? false,
      why: id == StoreVolume.internalId ? StoreWhy.failed : StoreWhy.usbFailed,
    );
  }

  static bool failed(String id) => _failed.containsKey(id);

  /// Un archivo dejó de crecer al llegar a [bytes] aunque el volumen sigue
  /// escribiendo: ese es su límite por archivo.
  static void learnFileLimit(String id, int bytes) =>
      _learned[id] = (bytes, clock());

  /// Tamaño máximo de un archivo en [volume] (null = la memoria de la app),
  /// según lo ya probado ([probeFileLimit]) y lo aprendido; null = sin límite
  /// conocido.
  static int? fileLimit(StoreVolume? volume) {
    final id = volume?.id ?? StoreVolume.internalId;
    final learned = _learned[id]?.$1;
    final known = _limits[id];
    if (learned == null) return known;
    return known == null || learned < known ? learned : known;
  }

  /// Averigua (una vez por volumen) si [volume] corta los archivos a 4 GB,
  /// PROBANDO en [directory], no por el nombre del sistema de archivos: un
  /// USB formateado por la TV es FAT32, pero puede venir de fuera en exFAT o
  /// NTFS. Si la prueba no contesta, vale el nombre; y si tampoco se sabe, en
  /// un volumen que no devuelve trozos ([holes] falso) se supone FAT32, que es
  /// lo prudente: se empieza archivo nuevo antes de tiempo, nunca tarde.
  static Future<int?> probeFileLimit(
    StoreVolume volume,
    Directory directory, {
    required bool holes,
  }) async {
    if (!_limits.containsKey(volume.id)) {
      bool? fat;
      if ((await _qa()).contains('fat32')) {
        fat = true;
      } else {
        fat = await (limitProbeOverride ?? probesFourGbLimit)(directory.path);
        fat ??= volume.fatByName ?? !holes;
      }
      _limits[volume.id] = fat ? kFat32MaxFileBytes : null;
    }
    return fileLimit(volume);
  }

  /// ¿Sigue ahí el volumen? Solo hace falta preguntarlo por el de pruebas:
  /// los de verdad se notan porque su carpeta desaparece o deja de escribir.
  static Future<bool> gone(String id) async {
    if (id != qaVolumeId) return false;
    final qa = await _qa();
    return qa.contains('ausente') || !qa.contains('presente');
  }

  // --- Sonda de velocidad ----------------------------------------------------

  /// ¿Es lento [root]? Mide ([measureWrite]) la primera vez; si sale por
  /// debajo del mínimo, otra vez en el acto, y si sigue, contesta «sí» para
  /// ESTE canal y deja reintentos en segundo plano ([probeAttempts]); ver
  /// [probing]. «Vale» dura mientras el volumen siga puesto; «lento»,
  /// [slowFor]. Quien pregunta mientras otro está midiendo espera a esa
  /// medida (el arranque de la app y el primer canal no se pisan).
  static Future<bool> isSlow(String id, Directory root) async {
    if ((await _qa()).contains('lento')) {
      _probes[id] = _Probe()..slow = true;
      return true;
    }
    if (_probes[id]?.inline case final running?) {
      await running.timeout(probePatience, onTimeout: () {});
    }
    final known = _probes[id];
    if (known != null) {
      final slow = known.slow;
      // Midiéndose todavía: de momento no se usa.
      if (slow == null) return true;
      if (!slow) return false;
      final until = known.until;
      if (until == null || clock().isBefore(until) || !_probeAllowance(id)) {
        return true;
      }
    }
    final probe = _probes[id] = _Probe();
    final round = probe.inline = _open(id, root, probe)
        .catchError((_) {})
        .whenComplete(() => probe.inline = null);
    // Sin pasar de [probePatience]: si la sonda se alarga (un USB en plena
    // racha, o lentísimo), sigue sola y este canal no la espera.
    await round.timeout(probePatience, onTimeout: () {});
    return _probes[id]?.slow != false;
  }

  /// La primera sonda de [id] salió lenta y aún se está volviendo a medir:
  /// «lento» todavía no es un veredicto.
  static bool probing(String id) {
    final p = _probes[id];
    return p != null && p.slow == null;
  }

  static final Map<String, List<DateTime>> _probeLog = {};

  /// ¿Queda cupo de escritura en sondas para [id] en esta hora?
  static bool _probeAllowance(String id) {
    final now = clock();
    final log = _probeLog[id] ??= [];
    log.removeWhere((t) => now.difference(t).abs() >= const Duration(hours: 1));
    return (log.length + 1) * probeBytes <= probeHourlyBytes;
  }

  /// Lo que se mide dentro de la apertura: una sonda y, si sale baja y no
  /// tardó demasiado, otra corta. Lo demás queda para luego.
  static Future<void> _open(String id, Directory root, _Probe probe) async {
    final took = Stopwatch()..start();
    await _attempt(id, root, probe);
    if (probe.slow == null &&
        probe.attempts == 1 &&
        took.elapsed < probeQuickIfUnder) {
      await _attempt(id, root, probe, budget: probeQuickBudget);
    }
    _later(id, root, probe);
  }

  /// Deja para luego el siguiente intento de [probe], si le quedan.
  static void _later(String id, Directory root, _Probe probe) {
    if (!identical(_probes[id], probe) || probe.slow != null) return;
    if (probe.attempts == 0) {
      // Ni se llegó a medir (sin cupo, en cuarentena): no se sabe nada.
      _probes.remove(id);
      return;
    }
    final after = probe.background == 0 ? probeRetryFirst : probeRetryNext;
    probe.background++;
    Future<void> again() async {
      await _attempt(id, root, probe);
      _later(id, root, probe);
    }

    final schedule = retryOverride;
    if (schedule != null) {
      schedule(after, again);
    } else {
      Timer(after, () => unawaited(again().catchError((_) {})));
    }
  }

  /// Un intento de la ronda [probe]: mide, lo apunta y, si ya se sabe, deja
  /// el veredicto.
  static Future<void> _attempt(
    String id,
    Directory root,
    _Probe probe, {
    Duration budget = probeBudget,
  }) async {
    // Se sacó, se reinició o ya hay otra ronda: esta no cuenta.
    if (!identical(_probes[id], probe) || probe.slow != null) return;
    if (failed(id) || !_probeAllowance(id)) {
      // Sin poder medir más, vale lo visto hasta ahora.
      if (probe.attempts > 0) _verdict(id, probe, slow: true);
      return;
    }
    _probeLog[id]!.add(clock());
    final measure = speedOverride;
    final rate = await (measure != null
        ? measure(root)
        : measureWrite(root, budget: budget));
    if (!identical(_probes[id], probe)) return;
    probe.attempts++;
    if (rate != null) _rates[id] = rate;
    // No se pudo ni escribir: no se sabe (no es «lento»); como siempre.
    final low = rate != null && rate < minWriteBytesPerSecond;
    final more = probe.attempts < probeAttempts;
    _log({
      'sonda': shortId(id),
      'intento': probe.attempts,
      'escritura_mb_s': rate == null
          ? '?'
          : (rate / (1024 * 1024)).toStringAsFixed(1),
      'minimo_mb_s':
          (minWriteBytesPerSecond / (1024 * 1024)).toStringAsFixed(1),
      'resultado': rate == null
          ? 'sin_medir'
          : !low
              ? 'vale'
              : more
                  ? 'reintento'
                  : 'lento',
    });
    if (!low || !more) _verdict(id, probe, slow: low);
  }

  /// Se acabó de medir. Si Ajustes estaba contando «comprobando el USB», deja
  /// de contarlo ya, sin esperar a que se abra otro canal: o es lento de
  /// verdad, o no había motivo (lo que se guarda ahora sigue donde está; el
  /// canal siguiente irá al USB).
  static void _verdict(String id, _Probe probe, {required bool slow}) {
    probe.slow = slow;
    probe.until = slow ? clock().add(slowFor) : null;
    final shown = status.value;
    // Solo si lo que Ajustes espera es la medida de ESTE volumen.
    if (shown == null || !shown.probing || shown.probingVolume != id) return;
    status.value = StoreStatus(
      kind: shown.kind,
      label: shown.label,
      adopted: shown.adopted,
      freeBytes: shown.freeBytes,
      why: slow ? shown.why : null,
      holes: shown.holes,
      usbNext: !slow,
      budgetBytes: shown.budgetBytes,
    );
  }

  static final Map<String, double> _rates = {};

  /// Lo que se ha PROBADO del volumen, en una línea que se puede leer en la
  /// TV: `RENSI_LIVE almacen volumen=… fs=… max_archivo=… huecos=…
  /// escritura_mb_s=…`. El nombre del sistema de archivos es solo un dato:
  /// lo que decide son las pruebas.
  static void _logVolume(StoreVolume? volume, {required bool holes}) {
    final id = volume?.id ?? StoreVolume.internalId;
    _log({
      // Sin el identificador entero de la unidad: esta línea acaba en el
      // informe de diagnóstico.
      'volumen': shortId(id),
      'fs': volume?.fs ?? '?',
      'max_archivo': switch (fileLimit(volume)) {
        final int limit => '${limit ~/ (1024 * 1024)}MB',
        null => 'sin',
      },
      'huecos': holes ? 'si' : 'no',
      'escritura_mb_s': switch (_rates[id]) {
        final double rate => (rate / (1024 * 1024)).toStringAsFixed(1),
        null => _probes[id]?.slow == true ? 'lento' : '?',
      },
      'minimo_mb_s':
          (minWriteBytesPerSecond / (1024 * 1024)).toStringAsFixed(1),
    });
  }

  /// La mediana de las muestras de la sonda (bytes/s): una muestra rara, por
  /// arriba o por abajo, no decide. Con dos, la media; sin ninguna, null.
  @visibleForTesting
  static double? medianRate(List<double> samples) {
    if (samples.isEmpty) return null;
    final sorted = [...samples]..sort();
    final mid = sorted.length ~/ 2;
    return sorted.length.isOdd
        ? sorted[mid]
        : (sorted[mid - 1] + sorted[mid]) / 2;
  }

  /// El archivo de la sonda en [root]: con el número del proceso, para que
  /// dos procesos de la app (el principal y uno de fondo) no escriban y
  /// borren el mismo.
  @visibleForTesting
  static File probeFile(Directory root) => File('${root.path}/.sonda-$pid');

  /// Bytes por segundo que escribe [root]: la mediana de [probeSamples]
  /// muestras, cada una asegurada en disco, tras una escritura en frío que no
  /// cuenta. 0 si se pasa de tiempo y null si ni siquiera se pudo escribir.
  static Future<double?> measureWrite(
    Directory root, {
    Duration budget = probeBudget,
  }) async {
    final file = probeFile(root);
    RandomAccessFile? out;
    _writing.add(file.path);
    try {
      final block = Uint8List(probeSampleBytes);
      for (var i = 0; i < block.length; i += 4096) {
        block[i] = i & 0xff;
      }
      final samples = <double>[];
      Future<void> write() async {
        final total = Stopwatch()..start();
        out = await file.open(mode: FileMode.write);
        await out!.writeFrom(block, 0, probeWarmUpBytes);
        await out!.flush();
        for (var n = 0; n < probeSamples; n++) {
          if (samples.isNotEmpty && total.elapsed >= budget) break;
          final clock = Stopwatch()..start();
          await probeStall?.call();
          await out!.writeFrom(block);
          await out!.flush();
          final micros = clock.elapsedMicroseconds;
          samples.add(probeSampleBytes * 1e6 / (micros <= 0 ? 1 : micros));
        }
      }

      const patience = Duration(seconds: 6);
      var late = false;
      await write().timeout(patience, onTimeout: () => late = true);
      // Ni una muestra en ese tiempo: lento sin más. Con alguna, lo medido.
      if (late && samples.isEmpty) return 0;
      return medianRate(samples);
    } catch (_) {
      return null;
    } finally {
      try {
        await out?.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
      // Esperando a que se borre: no queda sonda aunque se mida varias veces.
      try {
        await file.delete().timeout(const Duration(seconds: 2));
      } catch (_) {}
      _writing.remove(file.path);
    }
  }

  static final Set<String> _writing = {};

  /// [path] es una sonda de ESTE proceso que se está escribiendo ahora: el
  /// barrido de restos no la toca (la borra la propia sonda al acabar). Las
  /// de otro proceso, o una que quedó de un corte, sí se barren.
  static bool probeInFlight(String path) => _writing.contains(path);

  /// En pruebas: una espera antes de cada muestra, para un volumen que se
  /// atasca con el reloj de verdad.
  @visibleForTesting
  static Future<void> Function()? probeStall;

  // --- Elegir ----------------------------------------------------------------

  /// El volumen en los registros: `interna` o las cuatro primeras letras.
  static String shortId(String id) => id == StoreVolume.internalId
      ? 'interna'
      : id.length <= 4
          ? id
          : id.substring(0, 4);

  /// Dónde guardar el retroceso de [minutes] minutos según [pref].
  ///
  /// [internalRoot]: carpeta `live_shift` de la app. [canPunch] prueba si una
  /// carpeta devuelve trozos. El tope (25 % de lo libre, márgenes) se calcula
  /// sobre el volumen elegido.
  static Future<StoreTarget> resolve({
    required StorePref pref,
    required int minutes,
    required Directory internalRoot,
    required Future<int?> Function(String path) freeSpace,
    required Future<bool> Function(Directory root) canPunch,
  }) async {
    // Con «Memoria interna» no se mira ni se toca el USB al abrir un canal:
    // igual que antes de existir este ajuste.
    final found = pref == StorePref.internal
        ? StoreScan(internalAdopted: _adopted)
        : await scan();
    final qa = await _qa();
    StoreWhy? why;
    var provisional = false;
    String? measured;
    StoreTarget? target;
    int? targetFree;
    if (pref != StorePref.internal) {
      if (found.usb.isEmpty) why = StoreWhy.noUsb;
      // Lo que se descarta, con su sitio libre (null = no se llegó a saber):
      // el motivo que se cuenta es el del MEJOR situado, no el del último
      // que se miró (un segundo volumen diminuto no tapa al grande lento).
      final dropped = <(StoreWhy, int?, bool, String)>[];
      void drop(StoreVolume v, StoreWhy because, [int? free]) {
        // Si «lento» es aún provisional se mira AHORA: al acabar el bucle
        // (otro volumen, otra sonda) puede haber cambiado.
        dropped.add((
          because,
          free,
          because == StoreWhy.usbSlow && probing(v.id),
          v.id,
        ));
        _log({
          'descarta': 'usb',
          'volumen': shortId(v.id),
          'motivo': because.name,
          'libreMB': free == null ? '?' : free ~/ (1024 * 1024),
        });
      }

      final options = <(StoreVolume, int)>[];
      for (final v in found.usb) {
        // También del que falló se mira el sitio: si es el grande, el motivo
        // que se cuenta es el suyo y no el de otro más pequeño.
        Future<int?> room() async {
          try {
            return await freeSpace(v.shiftRoot.path) ??
                await freeSpace(v.cachePath);
          } catch (_) {
            return null;
          }
        }

        if (failed(v.id)) {
          drop(v, StoreWhy.usbFailed, await room());
          continue;
        }
        try {
          await v.shiftRoot
              .create(recursive: true)
              .timeout(const Duration(seconds: 3));
        } catch (_) {
          // Montada, pero Android no deja escribir (solo lectura, rota).
          drop(v, StoreWhy.usbFailed, await room());
          continue;
        }
        final free = await freeSpace(v.shiftRoot.path);
        if (free == null) {
          drop(v, StoreWhy.usbSmall);
          continue;
        }
        options.add((v, free));
      }
      // La que más sitio tiene, primero.
      options.sort((a, b) => b.$2.compareTo(a.$2));
      for (final (v, free) in options) {
        final holes = !qa.contains('sin_huecos') &&
            !qa.contains('fat32') &&
            await canPunch(v.shiftRoot);
        var budget = liveShiftBudget(
          minutes: minutes,
          freeBytes: free,
          reserveBytes: usbReserveBytes,
          holes: holes,
          fileLimit: await probeFileLimit(v, v.shiftRoot, holes: holes),
        );
        if (budget != null && kRensiQa) {
          // Para ver el reinicio controlado en minutos (solo app de pruebas).
          try {
            final cap = await qaStoreCapMb.read();
            if (cap > 0) budget = cap * 1024 * 1024;
          } catch (_) {}
        }
        if (budget == null) {
          drop(v, StoreWhy.usbSmall, free);
          continue;
        }
        final slow = await isSlow(v.id, v.shiftRoot);
        _logVolume(v, holes: holes);
        if (slow) {
          drop(v, StoreWhy.usbSlow, free);
          continue;
        }
        target = StoreTarget(
          kind: StoreKind.usb,
          volume: v,
          root: v.shiftRoot,
          budget: budget,
          holes: holes,
          reserve: usbReserveBytes,
        );
        targetFree = free;
        break;
      }
      if (target == null && dropped.isNotEmpty) {
        // El de más sitio; a igualdad (o sin saberse), el primero que se vio.
        var best = dropped.first;
        for (final d in dropped.skip(1)) {
          if ((d.$2 ?? -1) > (best.$2 ?? -1)) best = d;
        }
        why = best.$1;
        provisional = best.$3;
        measured = best.$4;
      }
    }
    if (target == null && pref == StorePref.usb && found.usb.isNotEmpty) {
      // Pidió el USB y lo hay, pero no vale (lleno, lento, falló): nada a
      // disco, y se dice. SIN ninguno conectado (una copia restaurada en un
      // aparato sin USB, o el USB guardado en un cajón) se usa la memoria de
      // la app, como en Automático: el retroceso no se queda en un minuto.
      target = StoreTarget(
          kind: StoreKind.memory, why: why, provisional: provisional);
    }
    if (target == null) {
      final (t, free) = await _internal(
        minutes: minutes,
        root: internalRoot,
        freeSpace: freeSpace,
        canPunch: canPunch,
        adopted: found.internalAdopted,
        why: why,
        provisional: provisional,
      );
      target = t;
      targetFree = free;
    }
    // Lo que se mide es el USB descartado o, en un USB adoptado, la propia
    // «interna».
    final waiting = !target.provisional
        ? null
        : target.why == StoreWhy.slow
            ? StoreVolume.internalId
            : measured;
    var usbNext = false;
    if (target.provisional && (waiting == null || !probing(waiting))) {
      // «Provisional» se apuntó al descartar el USB, y desde entonces se ha
      // tardado (mirar la interna): la sonda en segundo plano puede haber
      // dado ya su veredicto, y entonces nadie apagaría el «comprobando».
      // Se cuenta lo definitivo: lento de verdad, o vale para el siguiente.
      usbNext = waiting != null && _probes[waiting]?.slow == false;
      target = StoreTarget(
        kind: target.kind,
        volume: target.volume,
        root: target.root,
        budget: target.budget,
        holes: target.holes,
        reserve: target.reserve,
        why: usbNext ? null : target.why,
        limit: target.limit,
      );
    }
    status.value = StoreStatus(
      kind: target.kind,
      label: target.volume?.label,
      adopted: found.internalAdopted,
      freeBytes: targetFree,
      why: target.why,
      holes: target.holes,
      probing: target.provisional,
      probingVolume: target.provisional ? waiting : null,
      usbNext: usbNext,
      budgetBytes: target.budget,
    );
    _log({
      'sitio': target.kind.name,
      'pref': pref.name,
      if (target.why case final w?) 'motivo': w.name,
      if (target.provisional) 'midiendo': 'si',
      if (target.limit case final l?) 'limite': l.name,
      if (found.internalAdopted) 'adoptado': 'si',
      if (target.kind != StoreKind.memory) ...{
        'huecos': target.holes ? 'si' : 'no',
        'libreMB': targetFree == null ? '?' : targetFree ~/ (1024 * 1024),
        'topeMB': (target.budget ?? 0) ~/ (1024 * 1024),
      },
    });
    return target;
  }

  static Future<(StoreTarget, int?)> _internal({
    required int minutes,
    required Directory root,
    required Future<int?> Function(String path) freeSpace,
    required Future<bool> Function(Directory root) canPunch,
    required bool adopted,
    required StoreWhy? why,
    required bool provisional,
  }) async {
    StoreTarget memory({LiveShiftLimit? limit, StoreWhy? because}) =>
        StoreTarget(
            kind: StoreKind.memory,
            why: because ?? why,
            limit: limit,
            provisional: because == null && provisional);
    if (failed(StoreVolume.internalId)) {
      return (memory(because: StoreWhy.failed), null);
    }
    try {
      root.createSync(recursive: true);
    } catch (_) {
      return (memory(because: StoreWhy.failed), null);
    }
    final free = await freeSpace(root.path);
    final budget = liveShiftBudget(minutes: minutes, freeBytes: free);
    if (budget == null) return (memory(limit: LiveShiftLimit.noSpace), free);
    if (!await canPunch(root)) {
      return (memory(limit: LiveShiftLimit.noPunch), free);
    }
    // Un USB adoptado puede ser lento, y ahí no hay otra memoria a la que ir.
    if (adopted) {
      final slow = await isSlow(StoreVolume.internalId, root);
      _logVolume(null, holes: true);
      if (slow) {
        return (
          StoreTarget(
              kind: StoreKind.memory,
              why: StoreWhy.slow,
              provisional: probing(StoreVolume.internalId)),
          free,
        );
      }
    }
    return (
      StoreTarget(
        kind: StoreKind.internal,
        root: root,
        budget: budget,
        why: why,
        provisional: provisional,
      ),
      free,
    );
  }

  /// Carpetas `live_shift` de todos los volúmenes montados (para barrer los
  /// restos de otra sesión, también en un USB que se enchufó más tarde).
  static Future<List<Directory>> shiftRoots(
    Directory internalRoot, {
    bool usb = true,
  }) async {
    if (!usb) return [internalRoot];
    final found = await scan();
    return [
      internalRoot,
      for (final v in found.usb)
        if (!failed(v.id)) v.shiftRoot,
    ];
  }

  // --- Grabaciones -----------------------------------------------------------

  /// La «carpeta de almacén» para grabar según el ajuste [pref]: la carpeta
  /// `recordings` de la app en el USB elegido, ya creada y comprobado que se
  /// puede escribir, que no es lento y que le queda sitio. Null = no hay USB
  /// que valga (o se eligió la interna): quien graba usa su carpeta de la
  /// memoria de la app.
  ///
  /// Con [StorePref.usb] y sin unidad también es null: una grabación la pide
  /// el usuario a propósito, y es mejor guardarla en la interna que perderla.
  ///
  /// Quien grabe en ella DEBE: partir los archivos por debajo de
  /// `maxFileBytes`; atender [watchEject] mientras tenga un archivo abierto
  /// (si no, sacar el USB mata la app); y llamar a [markFailed] si la
  /// escritura falla. Para listar lo grabado, [recordingFolders].
  static Future<StoreFolder?> recordingsFolder(
    StorePref pref, {
    int minFreeBytes = 512 * 1024 * 1024,
  }) async {
    if (pref == StorePref.internal) return null;
    final found = await scan();
    StoreFolder? best;
    int bestFree = -1;
    for (final v in found.usb) {
      final files = v.filesPath;
      if (files == null || failed(v.id)) continue;
      final dir = Directory('$files/$recordingsFolderName');
      try {
        await dir.create(recursive: true).timeout(const Duration(seconds: 3));
        final probe = File('${dir.path}/.rensi-probe');
        await probe
            .writeAsString('ok', flush: true)
            .timeout(const Duration(seconds: 3));
        await probe.delete();
        // Las sondas, en la carpeta de caché del volumen (que se barre): en
        // la de grabaciones no se deja nada que no sea una grabación.
        await v.shiftRoot
            .create(recursive: true)
            .timeout(const Duration(seconds: 3));
      } catch (_) {
        continue;
      }
      final free = await freeBytes(dir.path);
      if (free != null && free - usbReserveBytes < minFreeBytes) continue;
      if (await isSlow(v.id, v.shiftRoot)) continue;
      if ((free ?? 0) > bestFree) {
        bestFree = free ?? 0;
        // Sin saber si devuelve trozos, lo prudente: ante la duda, FAT32.
        final limit = await probeFileLimit(v, v.shiftRoot, holes: false);
        best = (
          directory: dir,
          internal: false,
          volume: v,
          maxFileBytes: limit,
          freeBytes: free,
          reserveBytes: usbReserveBytes,
        );
      }
    }
    return best;
  }

  /// Las carpetas de grabaciones de TODOS los USB montados que ya tienen una
  /// (no crea ninguna): para listar lo grabado aunque ahora el ajuste diga
  /// «interna» o se haya enchufado otra unidad.
  static Future<List<Directory>> recordingFolders() async {
    final found = await scan();
    final out = <Directory>[];
    for (final v in found.usb) {
      final files = v.filesPath;
      if (files == null) continue;
      final dir = Directory('$files/$recordingsFolderName');
      try {
        if (await dir.exists().timeout(const Duration(seconds: 2))) {
          out.add(dir);
        }
      } catch (_) {}
    }
    return out;
  }

  /// En pruebas, lo libre que se finge.
  @visibleForTesting
  static Future<int?> Function(String path)? freeBytesOverride;

  /// Lo libre en el volumen de [path] (`StatFs` en Android), o null.
  static Future<int?> freeBytes(String path) async {
    if (freeBytesOverride case final f?) return f(path);
    try {
      return await SystemBridge.instance.freeBytes(path);
    } catch (_) {
      return null;
    }
  }

  /// Lo mismo que [recordingsFolder] para una carpeta CUALQUIERA (la que el
  /// usuario eligió a mano, o la de la memoria de la app): en qué volumen
  /// está, cuánto hay libre y cuánto puede medir un archivo ahí. No crea
  /// nada fuera de [directory].
  static Future<StoreFolder> describe(Directory directory) async {
    final found = await scan();
    StoreVolume? volume;
    for (final v in found.usb) {
      // /storage/<UUID>/… : cualquier carpeta de esa unidad.
      final mount = v.cachePath.split('/').take(3).join('/');
      if (directory.path == mount || directory.path.startsWith('$mount/')) {
        volume = v;
      }
    }
    int? limit;
    if (volume != null) {
      try {
        // La sonda, en la carpeta de caché del volumen: nada en [directory].
        await volume.shiftRoot
            .create(recursive: true)
            .timeout(const Duration(seconds: 3));
        limit = await probeFileLimit(volume, volume.shiftRoot, holes: false);
      } catch (_) {
        limit = fileLimit(volume);
      }
    }
    return (
      directory: directory,
      internal: volume == null,
      volume: volume,
      maxFileBytes: limit,
      freeBytes: await freeBytes(directory.path),
      reserveBytes: volume == null ? kLiveShiftReserveBytes : usbReserveBytes,
    );
  }

  /// ¿Sigue montado el volumen [id]? (Un archivo de una unidad que no está no
  /// se ha perdido.)
  static Future<bool> mounted(String id) async =>
      id == StoreVolume.internalId ||
      (await scan()).usb.any((v) => v.id == id);

  /// Horas que caben en [folder] a [bytesPerSecond] (un canal HD corriente
  /// si no se sabe), dejando su margen: para «Caben unas N h».
  static Duration? fits(StoreFolder folder, {int? bytesPerSecond}) {
    final free = folder.freeBytes;
    if (free == null) return null;
    final rate = bytesPerSecond ?? kLiveShiftTypicalBytesPerMinute ~/ 60;
    final room = free - folder.reserveBytes;
    return room <= 0 || rate <= 0
        ? Duration.zero
        : Duration(seconds: room ~/ rate);
  }

  // --- Expulsión -------------------------------------------------------------
  //
  // Al desmontar una unidad (expulsarla o arrancarla), Android avisa a los
  // procesos que tienen archivos abiertos en ella con SIGINT, espera unos
  // segundos, repite con SIGTERM y, si siguen abiertos, los mata. Una app
  // corriente no atiende SIGINT y muere a la primera. Mientras haya un canal
  // guardando en un USB extraíble, aquí se atienden las dos señales: la
  // sesión suelta su archivo enseguida y la app sigue viva.

  static final Set<void Function(String cause)> _onEject = {};
  static StreamSubscription<ProcessSignal>? _sigint, _sigterm;

  static void watchEject(void Function(String cause) lost) {
    _onEject.add(lost);
    if (!Platform.isAndroid) return;
    try {
      // Si el sistema no deja atender señales, se sigue sin ello.
      _sigint ??= ProcessSignal.sigint
          .watch()
          .listen((_) => _eject('SIGINT'), onError: (Object _) {});
      _sigterm ??= ProcessSignal.sigterm
          .watch()
          .listen((_) => _eject('SIGTERM'), onError: (Object _) {});
    } catch (_) {}
  }

  static void unwatchEject(void Function(String cause) lost) {
    _onEject.remove(lost);
    if (_onEject.isEmpty) _unwatch();
  }

  static void _unwatch() {
    unawaited(_sigint?.cancel());
    unawaited(_sigterm?.cancel());
    _sigint = null;
    _sigterm = null;
  }

  static void _eject(String cause) {
    forget();
    for (final lost in _onEject.toList()) {
      lost(cause);
    }
  }

  /// Como si el sistema avisara de que va a desmontar la unidad.
  @visibleForTesting
  static void debugEject() => _eject('SIGINT');

  // --- Registro --------------------------------------------------------------

  static void _log(Map<String, Object?> data) => storeLog(data);
}

/// `RENSI_LIVE almacen …`: con un canal abierto va al registro del directo; si
/// no (al arrancar, desde Ajustes), a la consola con la misma etiqueta.
void storeLog(Map<String, Object?> data) {
  final events = LiveEvents.instance;
  if (events.active) return events.note('almacen', data);
  final line = StringBuffer('RENSI_LIVE almacen');
  data.forEach((k, v) => line.write(' $k=$v'));
  debugPrint('$line');
}

/// Una ronda de sondas de un volumen.
class _Probe {
  int attempts = 0;

  /// null = la primera salió lenta y se está volviendo a medir.
  bool? slow;

  /// Intentos dejados para luego.
  int background = 0;

  /// Lo que se está midiendo dentro de una apertura; null si no hay nada.
  Future<void>? inline;

  /// Hasta cuándo vale «lento»; null = mientras el volumen siga puesto.
  DateTime? until;
}
