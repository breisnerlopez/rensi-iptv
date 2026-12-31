import 'package:rensi_iptv/models/epg_entry.dart';

/// Un programa de la guía. Los tiempos son segundos UTC: la rejilla compara y
/// resta miles por fotograma, y un entero no pide memoria.
class EpgProgramme {
  const EpgProgramme({
    required this.start,
    required this.end,
    required this.title,
    this.subtitle,
    this.description,
    this.textId,
  });

  factory EpgProgramme.fromEntry(EpgEntry e) => EpgProgramme(
        start: e.start.millisecondsSinceEpoch ~/ 1000,
        end: e.end.millisecondsSinceEpoch ~/ 1000,
        title: e.title,
        description: e.description.isEmpty ? null : e.description,
      );

  /// Segundos desde 1970 (UTC), con el desfase de la fuente ya aplicado.
  final int start, end;
  final String title;
  final String? subtitle, description;

  /// Sinopsis guardada y aún sin leer: se pide con `EpgRepository.details`.
  final int? textId;

  /// La forma antigua, para las pantallas que aún la usan.
  EpgEntry toEntry(String channelId) => EpgEntry(
        id: '$channelId-$start',
        channelId: channelId,
        title: title,
        description: description ?? '',
        start: startTime,
        end: endTime,
      );

  DateTime get startTime =>
      DateTime.fromMillisecondsSinceEpoch(start * 1000, isUtc: true).toLocal();
  DateTime get endTime =>
      DateTime.fromMillisecondsSinceEpoch(end * 1000, isUtc: true).toLocal();
  int get minutes => (end - start) ~/ 60;

  bool isLiveAt(int at) => start <= at && at < end;

  double progressAt(int at) =>
      end <= start ? 0 : ((at - start) / (end - start)).clamp(0.0, 1.0);

  EpgProgramme withDetails(String? subtitle, String? description) =>
      EpgProgramme(
        start: start,
        end: end,
        title: title,
        subtitle: subtitle,
        description: description,
      );

  @override
  bool operator ==(Object other) =>
      other is EpgProgramme &&
      other.start == start &&
      other.end == end &&
      other.title == title;

  @override
  int get hashCode => Object.hash(start, end, title);

  @override
  String toString() => 'EpgProgramme($start–$end $title)';
}

int epgSeconds(DateTime t) => t.millisecondsSinceEpoch ~/ 1000;

/// Un canal de la lista visto desde la guía: lo justo para emparejarlo y
/// pintarlo. 2.900 de estos caben en menos de 1 MB; un `ContentItem`, no.
class EpgChannelRef {
  const EpgChannelRef({
    required this.id,
    required this.key,
    required this.name,
    this.guideId = '',
    this.logo = '',
    this.category,
    this.archiveDays = 0,
    this.shiftSeconds = 0,
    this.number = 0,
  });

  /// Identificador en la base de datos (`streamId` en Xtream, `id` en M3U).
  final String id;

  /// Clave ESTABLE entre recargas de la lista: de ella cuelgan la
  /// correspondencia y la asignación manual. En M3U el `id` se inventa en cada
  /// recarga, así que se usa `tvg-id|nombre`.
  final String key;
  final String name;

  /// `epg_channel_id` del panel o `tvg-id` del M3U.
  final String guideId;
  final String logo;
  final String? category;

  /// Días de archivo (catch-up) que guarda el proveedor.
  final int archiveDays;

  /// `tvg-shift` del M3U.
  final int shiftSeconds;

  /// Número del proveedor o, si no lo da, posición en su lista desde 1.
  final int number;

  bool get hasArchive => archiveDays > 0;

  static String m3uKey(String? tvgId, String? name) =>
      '${tvgId ?? ''}|${name ?? ''}';
}

/// Lo que se emite ahora en un canal y lo que sigue.
class EpgNowNext {
  const EpgNowNext(this.now, this.next);
  final EpgProgramme? now, next;
}

/// Un canal tal como lo declara una guía.
class EpgGuideChannel {
  const EpgGuideChannel({
    required this.rowId,
    required this.guideId,
    required this.name,
    this.sourceKey = '',
    this.order = 0,
  });

  final int rowId;
  final String guideId, name, sourceKey;

  /// Prioridad de su fuente: 0 = la primera.
  final int order;
}

/// Cómo se emparejó un canal con la guía.
enum EpgMatchKind { manual, id, name }

/// Un programa encontrado por texto.
class EpgSearchHit {
  const EpgSearchHit(this.playlistId, this.channelKey, this.programme);
  final String playlistId, channelKey;
  final EpgProgramme programme;
}

/// Una fuente de guía, tal como la configura el usuario (viaja en la copia).
class EpgSourceConfig {
  const EpgSourceConfig({
    required this.id,
    this.url = '',
    this.name = '',
    this.playlistId,
    this.shiftMinutes = 0,
    this.enabled = true,
  });

  /// La URL única de versiones anteriores (`xmltv_url`).
  static const String mainId = 'xmltv';
  static const String panelPrefix = 'panel:';

  static String panelId(String playlistId) => '$panelPrefix$playlistId';

  /// Estable y SIN credenciales: es lo único que se escribe en `epg.db`.
  final String id;
  final String url;
  final String name;

  /// Lista a la que sirve; null = todas.
  final String? playlistId;
  final int shiftMinutes;
  final bool enabled;

  /// La guía propia del panel Xtream (`xmltv.php`).
  bool get isPanel => id.startsWith(panelPrefix);

  bool servesPlaylist(String id) => playlistId == null || playlistId == id;

  EpgSourceConfig copyWith({
    String? url,
    String? name,
    int? shiftMinutes,
    bool? enabled,
  }) =>
      EpgSourceConfig(
        id: id,
        url: url ?? this.url,
        name: name ?? this.name,
        playlistId: playlistId,
        shiftMinutes: shiftMinutes ?? this.shiftMinutes,
        enabled: enabled ?? this.enabled,
      );

  Map<String, Object?> toJson() => {
        'id': id,
        if (url.isNotEmpty) 'url': url,
        if (name.isNotEmpty) 'name': name,
        if (playlistId != null) 'playlist': playlistId,
        if (shiftMinutes != 0) 'shift': shiftMinutes,
        if (!enabled) 'enabled': false,
      };

  static EpgSourceConfig? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    if (id is! String || id.isEmpty) return null;
    final url = json['url'];
    final name = json['name'];
    final playlist = json['playlist'];
    final shift = json['shift'];
    return EpgSourceConfig(
      id: id,
      url: url is String ? url : '',
      name: name is String ? name : '',
      playlistId: playlist is String ? playlist : null,
      shiftMinutes: shift is num ? shift.toInt().clamp(-1440, 1440) : 0,
      enabled: json['enabled'] != false,
    );
  }
}

/// Estado de una fuente en `epg.db`: lo que hace falta para decir «Actualizada
/// para N canales el…» y para decidir si toca volver a pedirla.
class EpgSourceStatus {
  const EpgSourceStatus({
    required this.sourceId,
    this.lastSuccess,
    this.lastAttempt,
    this.retryAfter,
    this.error,
    this.failures = 0,
    this.cancels = 0,
    this.channels = 0,
    this.matched = 0,
    this.programmes = 0,
    this.signature = '',
  });

  final String sourceId;
  final DateTime? lastSuccess, lastAttempt, retryAfter;

  /// Código de `EpgRefreshException`, o null si el último intento fue bien.
  final String? error;

  /// Fallos seguidos: cuantos más, más se espera para volver a preguntar.
  final int failures;

  /// Descargas cortadas seguidas (alguien se puso a ver algo).
  final int cancels;

  /// Canales que declara la guía y, de ellos, los que casan con la lista.
  final int channels, matched;
  final int programmes;

  /// Huella de los canales para los que se filtró.
  final String signature;
}
