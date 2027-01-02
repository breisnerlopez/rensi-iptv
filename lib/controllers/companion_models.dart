// Lo que la TV le cuenta al móvil en «Manejar la TV», ya leído del cable. La
// TV manda datos y códigos; aquí no hay ninguna frase.
//
// Dart puro (sin Flutter).
import '../services/cast/cast_handoff.dart';
import '../services/cast/cast_protocol_v2.dart';
import '../services/commands/areas/companion_commands.dart';

/// Respuesta de una orden: bien (con sus datos) o un código de error.
class TvReply {
  const TvReply.ok([this.data = const {}]) : error = null;
  const TvReply.error(String this.error) : data = const {};

  final String? error;
  final Map<String, dynamic> data;
  bool get ok => error == null;

  factory TvReply.fromResult(Map<String, dynamic> result) {
    if (result['ok'] == true) {
      return TvReply.ok(wireMap(result['r']) ?? const {});
    }
    final e = wireString(result['e']);
    return TvReply.error(e.isEmpty ? 'failed' : e);
  }
}

/// Un título del catálogo de la TV.
class TvEntry {
  const TvEntry({
    required this.kind,
    this.ref,
    this.show,
    this.title = '',
    this.seriesTitle = '',
    this.image = '',
    this.posMs = 0,
    this.durMs = 0,
    this.saved,
  });

  final String kind;

  /// Con qué se abre (película, canal, episodio). null en una serie.
  final HandoffRef? ref;

  /// Con qué se piden sus episodios. Solo en una serie.
  final ShowKey? show;
  final String title;
  final String seriesTitle;

  /// Carátula pública, o '' (se pinta un marcador).
  final String image;
  final int posMs;
  final int durMs;
  final bool? saved;

  bool get isShow => kind == CatalogEntry.show;
  bool get isLive => kind == CatalogEntry.live;
  bool get isEpisode => kind == CatalogEntry.episode;
  int? get season => ref?.season;
  int? get episode => ref?.episode;

  /// 0–1, o null si no se sabe.
  double? get progress =>
      durMs > 0 ? (posMs / durMs).clamp(0.0, 1.0).toDouble() : null;

  /// Identidad estable dentro de una lista.
  String get id => isShow
      ? 'show:${show?.id}'
      : '$kind:${ref?.id.isNotEmpty ?? false ? ref!.id : ref?.urlKey}';

  /// Lo que se manda a las órdenes que piden `{ref}` o `{show}`.
  Map<String, dynamic> get keyArgs =>
      isShow ? {'show': show!.toJson()} : {'ref': ref!.toJson()};

  TvEntry withSaved(bool value) => TvEntry(
        kind: kind,
        ref: ref,
        show: show,
        title: title,
        seriesTitle: seriesTitle,
        image: image,
        posMs: posMs,
        durMs: durMs,
        saved: value,
      );

  /// null si lo que llega no nombra nada que se pueda abrir.
  static TvEntry? fromWire(Object? raw) {
    final j = wireMap(raw);
    if (j == null) return null;
    final kind = wireString(j['kind']);
    final ref = HandoffRef.fromJson(wireMap(j['ref']));
    final show = ShowKey.fromJson(wireMap(j['show']));
    final isShow = kind == CatalogEntry.show;
    if (isShow ? show == null : ref == null) return null;
    if (!const {
      CatalogEntry.live,
      CatalogEntry.vod,
      CatalogEntry.episode,
      CatalogEntry.show
    }.contains(kind)) {
      return null;
    }
    return TvEntry(
      kind: kind,
      ref: isShow ? null : ref,
      show: isShow ? show : null,
      title: safeLabel(wireString(j['title'])),
      seriesTitle: safeLabel(wireString(j['st'])),
      // Otra vez aquí: el móvil no pide imágenes a un host que no conoce.
      image: safeArtwork(wireString(j['img'])),
      posMs: wireInt(j['pos']).clamp(0, 1 << 40),
      durMs: wireInt(j['dur']).clamp(0, 1 << 40),
      saved: j['saved'] is bool ? j['saved'] as bool : null,
    );
  }

  static List<TvEntry> listFromWire(Object? raw) => [
        if (raw is List)
          for (final e in raw)
            if (fromWire(e) case final entry?) entry,
      ];
}

/// El campo de texto que tiene el foco en la TV.
class TvTextField {
  const TvTextField({
    this.label = '',
    this.kind = RemoteTextKind.text,
    this.secret = false,
    this.value = '',
    this.maxLength,
    this.canSubmit = false,
    this.echo = true,
  });

  /// La TV cuenta lo que tiene el campo. false (una clave, el usuario o la
  /// dirección de una lista): se escribe a ciegas, empezando de cero.
  final bool echo;
  final String label;
  final RemoteTextKind kind;
  final bool secret;
  final String value;
  final int? maxLength;
  final bool canSubmit;

  /// null = la TV no tiene ningún campo con el foco.
  static TvTextField? fromWire(Map<String, dynamic> j) {
    if (j['field'] != true) return null;
    final kind = wireString(j['kind']);
    return TvTextField(
      label: safeLabel(wireString(j['label']), 80),
      kind: RemoteTextKind.values.firstWhere((k) => k.name == kind,
          orElse: () => RemoteTextKind.text),
      secret: j['secret'] == true,
      echo: j['secret'] != true && j['echo'] != false && j['value'] is String,
      value: wireString(j['value']),
      maxLength: wireIntOrNull(j['max']),
      canSubmit: j['submit'] == true,
    );
  }

  /// El mismo campo (no otro que tomó el foco).
  bool sameFieldAs(TvTextField? o) =>
      o != null && o.label == label && o.kind == kind && o.secret == secret;

  TvTextField withValue(String value) => TvTextField(
        label: label,
        kind: kind,
        secret: secret,
        value: value,
        maxLength: maxLength,
        canSubmit: canSubmit,
        echo: echo,
      );
}

/// Una TV a la que la TV manejada puede pasar lo que se ve.
class TvTarget {
  const TvTarget(this.id, this.name);
  final String id, name;

  static List<TvTarget> listFromWire(Object? raw) => [
        if (raw is List)
          for (final e in raw)
            if (e is Map &&
                RegExp(r'^[0-9a-f]{16}$').hasMatch(wireString(e['id'])))
              TvTarget(wireString(e['id']), safeLabel(wireString(e['name']), 40)),
      ];
}

/// Lo que se ve en la TV.
class TvPlayer {
  const TvPlayer({
    required this.playing,
    this.buffering = false,
    this.posMs = 0,
    this.durMs = 0,
    this.live = false,
    this.rate = 1,
    this.title = '',
    this.seriesTitle = '',
    this.season,
    this.episode,
    this.hasNext = false,
    this.ref,
    this.saved,
  });
  final bool playing;
  final bool buffering;
  final int posMs;
  final int durMs;
  final bool live;
  final double rate;
  final String title;
  final String seriesTitle;
  final int? season;
  final int? episode;
  final bool hasNext;
  final HandoffRef? ref;
  final bool? saved;

  bool get canSeek => !live && durMs > 0;

  TvPlayer copyWith({bool? playing, int? posMs, double? rate, bool? saved}) =>
      TvPlayer(
        playing: playing ?? this.playing,
        buffering: playing == null ? buffering : false,
        posMs: posMs ?? this.posMs,
        durMs: durMs,
        live: live,
        rate: rate ?? this.rate,
        title: title,
        seriesTitle: seriesTitle,
        season: season,
        episode: episode,
        hasNext: hasNext,
        ref: ref,
        saved: saved ?? this.saved,
      );

  static TvPlayer fromWire(Map<String, dynamic> j) {
    final code = wireString(j['code']);
    final rate = j['rate'];
    return TvPlayer(
      playing: code != 'paused',
      buffering: code == 'buffering',
      posMs: wireInt(j['pos']).clamp(0, 1 << 40),
      durMs: wireInt(j['dur']).clamp(0, 1 << 40),
      live: j['live'] == true,
      rate: rate is num && rate > 0 && rate <= 8 ? rate.toDouble() : 1,
      title: safeLabel(wireString(j['title'])),
      seriesTitle: safeLabel(wireString(j['st'])),
      season: wireIntOrNull(j['s']),
      episode: wireIntOrNull(j['e']),
      hasNext: j['next'] == true,
      ref: HandoffRef.fromJson(wireMap(j['ref'])),
      saved: j['saved'] is bool ? j['saved'] as bool : null,
    );
  }
}

/// Una pista de audio o de subtítulos de lo que se ve.
class TvTrack {
  const TvTrack({
    required this.id,
    this.language = '',
    this.title = '',
    this.channels,
    this.codec = '',
    this.selected = false,
  });
  final String id;
  final String language;
  final String title;
  final int? channels;
  final String codec;
  final bool selected;

  static List<TvTrack> listFromWire(Object? raw) => [
        if (raw is List)
          for (final e in raw)
            if (wireMap(e) case final j? when wireString(j['id']).isNotEmpty)
              TvTrack(
                id: wireString(j['id']),
                language: wireString(j['lang']),
                title: safeLabel(wireString(j['title']), 80),
                channels: wireIntOrNull(j['ch']),
                codec: wireString(j['codec']),
                selected: j['sel'] == true,
              ),
      ];
}

class TvTracks {
  const TvTracks({this.audio = const [], this.subtitles = const []});
  final List<TvTrack> audio;
  final List<TvTrack> subtitles;

  bool get subtitlesOff => !subtitles.any((t) => t.selected);

  static TvTracks fromWire(Map<String, dynamic> j) => TvTracks(
        audio: TvTrack.listFromWire(j['audio']),
        subtitles: TvTrack.listFromWire(j['subs']),
      );
}
