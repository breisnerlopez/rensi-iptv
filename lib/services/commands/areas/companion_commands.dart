// Órdenes del «compañero del móvil»: lo que la app del teléfono (y la página
// del QR) le piden a la TV para escribir, buscar y manejar lo que se ve. Aquí
// está lo común a las cinco áreas y la lista completa; cada área vive en su
// archivo (`text_`, `nav_`, `search_`, `library_`, `playback_commands.dart`).
//
// Reglas que cumplen todas:
// - La TV resuelve; quien pide solo nombra. Ninguna respuesta lleva el
//   servidor, el usuario, la clave ni una dirección del proveedor: las
//   carátulas solo viajan si son de un catálogo público ([safeArtwork]).
// - Devuelven códigos y datos, nunca frases.
// - Con la app cerrada con PIN, todas contestan `locked`.
//
// Dart puro (sin Flutter). Contrato: docs/dev/servicio-de-control.md
import '../../cast/cast_handoff.dart';
import '../../cast/cast_protocol_v2.dart';
import '../app_commands.dart';
import 'library_commands.dart';
import 'nav_commands.dart';
import 'playback_commands.dart';
import 'search_commands.dart';
import 'text_commands.dart';

export 'library_commands.dart';
export 'nav_commands.dart';
export 'playback_commands.dart';
export 'search_commands.dart';
export 'text_commands.dart';
export 'tv_only_screens.dart';

/// Códigos propios del compañero (además de los de [CommandError]).
abstract final class CompanionCode {
  /// No hay ningún campo de texto con el foco en la TV.
  static const noField = 'no_field';

  /// El campo es de una clave: solo se escribe desde la app (canal cifrado).
  static const secret = 'secret';

  /// «Atrás» en la primera pantalla: desde fuera no se sale de la app.
  static const atRoot = 'at_root';

  /// «Atrás» saldría del vídeo: eso se decide delante de la TV o con «Detener».
  static const inPlayer = 'in_player';

  /// No hay nada reproduciéndose.
  static const nothing = 'nothing';

  /// Esto no se puede en un canal en directo (saltar, velocidad).
  static const live = 'live';

  /// No hay episodio siguiente.
  static const last = 'last';

  /// La TV no tiene ninguna lista activa.
  static const noSource = 'no_source';

  /// Ese título ya no está en la lista de la TV.
  static const notFound = 'not_found';

  /// Protegido por el control parental: se desbloquea en la TV.
  static const parental = 'parental';
}

/// Hosts de los que pueden venir las carátulas: catálogos públicos. La imagen
/// de un proveedor lleva su dirección (y a veces usuario y clave): no viaja.
const _artworkHosts = {'image.tmdb.org'};

/// [url] si es una carátula pública; si no, ''.
String safeArtwork(String? url) {
  if (url == null || url.isEmpty || url.length > 300) return '';
  final uri = Uri.tryParse(url);
  if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
    return '';
  }
  if (!_artworkHosts.contains(uri.host) || uri.hasQuery || uri.hasFragment) {
    return '';
  }
  return url;
}

/// Un texto para enseñar (título, rótulo): acotado y nunca una dirección.
String safeLabel(String? text, [int max = 300]) {
  final s = (text ?? '').trim();
  if (s.contains('://') || RegExp(r'\bwww\.', caseSensitive: false).hasMatch(s)) {
    return '';
  }
  return s.length > max ? s.substring(0, max) : s;
}

/// El permiso del pase que piden todas las órdenes del compañero
/// (`HubPermission.control`).
const companionPermission = 'control';

/// Envuelve [commands] para que contesten `locked` con la app cerrada con PIN
/// ([locked]) y `off` con el interruptor apagado ([enabled]).
List<AppCommand> guarded(
  List<AppCommand> commands, {
  bool Function()? enabled,
  bool Function()? locked,
}) =>
    [
      for (final c in commands)
        AppCommand(
          name: c.name,
          roles: c.roles,
          mutates: c.mutates,
          args: c.args,
          // Todo lo del compañero es «manejar»: un pase al que el dueño solo
          // dejó enviar o traer no escribe, ni busca, ni mueve nada.
          permission: c.permission ?? companionPermission,
          yieldsToPrompts: c.yieldsToPrompts,
          enabled: enabled,
          run: (context, args) {
            if (locked?.call() ?? false) {
              return const CommandResult.error(CommandError.locked);
            }
            return c.run(context, args);
          },
        ),
    ];

/// Un título del catálogo de la TV como se le cuenta al móvil.
class CatalogEntry {
  const CatalogEntry({
    required this.kind,
    this.ref,
    this.showId = '',
    this.source = '',
    this.title = '',
    this.seriesTitle = '',
    this.image = '',
    this.posMs = 0,
    this.durMs = 0,
    this.saved,
  });

  static const live = 'live', vod = 'vod', episode = 'episode', show = 'show';

  /// [live], [vod], [episode] (se pueden abrir: llevan [ref]) o [show] (una
  /// serie entera: lleva [showId] y se abre eligiendo episodio).
  final String kind;
  final HandoffRef? ref;

  /// Id de la serie en el catálogo y huella de su lista (solo [show]).
  final String showId;
  final String source;
  final String title;
  final String seriesTitle;

  /// Como la tiene la TV; al viajar pasa por [safeArtwork].
  final String image;

  /// Por dónde se quedó y cuánto dura (solo en «Seguir viendo»).
  final int posMs;
  final int durMs;

  /// Está en «Ver después». null = no se sabe.
  final bool? saved;

  /// Como viaja, o null si no queda nada que se pueda nombrar.
  Map<String, dynamic>? toWire() {
    final ref = this.ref;
    final isShow = kind == show;
    if (isShow ? !ShowKey(showId, source).isValid : !(ref?.isValid ?? false)) {
      return null;
    }
    final image = safeArtwork(this.image);
    return {
      'kind': kind,
      if (isShow) 'show': ShowKey(showId, source).toJson() else 'ref': ref!.toJson(),
      if (safeLabel(title).isNotEmpty) 'title': safeLabel(title),
      if (safeLabel(seriesTitle).isNotEmpty) 'st': safeLabel(seriesTitle),
      if (image.isNotEmpty) 'img': image,
      if (posMs > 0) 'pos': posMs,
      if (durMs > 0) 'dur': durMs,
      if (saved != null) 'saved': saved,
    };
  }
}

List<Map<String, dynamic>> entriesToWire(Iterable<CatalogEntry> entries) =>
    [for (final e in entries) if (e.toWire() case final w?) w];

/// Una serie entera: su id del catálogo y la huella de su lista.
class ShowKey {
  const ShowKey(this.id, this.source);
  final String id;
  final String source;

  bool get isValid =>
      RegExp(r'^[A-Za-z0-9_.\-]{1,64}$').hasMatch(id) &&
      RegExp(r'^[0-9a-f]{32}$').hasMatch(source);

  Map<String, dynamic> toJson() => {'sid': id, 'src': source};

  static ShowKey? fromJson(Map<String, dynamic>? j) {
    if (j == null) return null;
    final k = ShowKey(wireString(j['sid']), wireString(j['src']));
    return k.isValid ? k : null;
  }
}

/// A qué título se refiere una orden: uno que se abre ([ref]) o una serie
/// ([show]). Exactamente uno de los dos.
class CatalogKey {
  const CatalogKey.ref(HandoffRef this.ref) : show = null;
  const CatalogKey.show(ShowKey this.show) : ref = null;
  final HandoffRef? ref;
  final ShowKey? show;

  /// De los argumentos `{ref}` o `{show}`; null si no hay uno válido.
  static CatalogKey? fromArgs(Map<String, dynamic> a) {
    final ref = HandoffRef.fromJson(wireMap(a['ref']));
    if (ref != null) return CatalogKey.ref(ref);
    final show = ShowKey.fromJson(wireMap(a['show']));
    return show == null ? null : CatalogKey.show(show);
  }

  static const args = {
    'ref': CommandArg(ArgType.map, max: 16),
    'show': CommandArg(ArgType.map, max: 4),
  };
}

/// Huellas de direcciones con la clave de la conexión; por una puerta sin
/// cifrar no hay, y ninguna dirección coincide.
String Function(String url) urlKeyOf(CommandContext c) => c.urlKey ?? (_) => '';

/// Lo que hace la app de la TV por cada área. Las pruebas ponen unos de mentira.
class CompanionHosts {
  const CompanionHosts({
    required this.text,
    required this.nav,
    required this.search,
    required this.library,
    required this.playback,
  });
  final RemoteTextTarget? Function() text;
  final NavHost nav;
  final SearchHost search;
  final LibraryHost library;
  final PlaybackHost playback;
}

abstract final class CompanionCommands {
  static const names = [
    ...TextCommands.names,
    ...NavCommands.names,
    ...SearchCommands.names,
    ...LibraryCommands.names,
    ...PlaybackCommands.names,
  ];
}

/// Todas las órdenes del compañero sobre [hosts]. [enabled] es el interruptor
/// de Ajustes; [locked], la app cerrada con PIN.
List<AppCommand> companionCommands(
  CompanionHosts hosts, {
  bool Function()? enabled,
  bool Function()? locked,
}) =>
    guarded(
      [
        ...textCommands(hosts.text),
        ...navCommands(hosts.nav),
        ...searchCommands(hosts.search),
        ...libraryCommands(hosts.library),
        ...playbackCommands(hosts.playback),
      ],
      enabled: enabled,
      locked: locked,
    );
