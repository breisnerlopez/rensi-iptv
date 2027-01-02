import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Variable;
import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/repositories/favorites_repository.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/live/live_rules.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/recent_searches_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/provider_title.dart';

import 'assistant_provider.dart';

/// Película, serie o canal.
enum AssistantKind {
  movie(ContentType.vod),
  series(ContentType.series),
  live(ContentType.liveStream);

  const AssistantKind(this.type);
  final ContentType type;

  static AssistantKind of(ContentType t) => switch (t) {
        ContentType.vod => movie,
        ContentType.series => series,
        ContentType.liveStream => live,
      };

  static AssistantKind? parse(Object? raw) =>
      raw is String ? values.asNameMap()[raw] : null;
}

/// Cuánto puede cambiar una orden.
enum CommandLevel {
  /// Solo consulta.
  read,

  /// Abre o reproduce: nada guardado cambia.
  act,

  /// Cambia algo que se puede deshacer.
  change,

  /// Borra o desvincula: pide confirmación en pantalla.
  destructive,
}

/// Un título del catálogo tal como lo maneja el asistente: lo que se pinta en
/// su tarjeta y cómo llegar al ítem reproducible. Al modelo solo le llega
/// [ref] y los datos de [toModel]; nunca direcciones ni identificadores del
/// proveedor.
class AssistantItem {
  AssistantItem({
    required this.ref,
    required this.kind,
    required this.playlist,
    required this.id,
    required this.title,
    required this.image,
    required Future<ContentItem?> Function() resolve,
    this.year,
    this.rating,
    this.genre,
    this.language,
    this.categoryId,
    this.watched = false,
    this.favorite = false,
    this.progress,
    this.reason,
    this.channelKey,
  }) : _resolve = resolve;

  /// Clave del canal en las reglas de En vivo; null si no es un canal.
  final String? channelKey;

  /// Nombre corto que usa el modelo («t7»). Vale lo que dura la conversación.
  final String ref;
  final AssistantKind kind;
  final Playlist playlist;
  final String id;
  final String title;

  /// Solo para pintar la tarjeta en el aparato.
  final String image;
  final int? year;
  final double? rating;
  final String? genre;
  final String? language;
  final String? categoryId;
  bool watched;
  bool favorite;
  final double? progress;

  /// Por qué se recomienda («porque ves drama»).
  final String? reason;

  final Future<ContentItem?> Function() _resolve;
  ContentItem? _content;

  /// La fila completa, para abrir o reproducir. Null si ya no está.
  Future<ContentItem?> content() async => _content ??= await _resolve();

  Map<String, Object?> toModel() => {
        'ref': ref,
        'type': kind.name,
        'title': title,
        if (year != null) 'year': year,
        if (rating != null && rating! > 0) 'rating': rating,
        if (genre != null && genre!.isNotEmpty) 'genre': genre,
        if (language != null) 'language': language,
        if (watched) 'watched': true,
        if (progress != null) 'progress_percent': (progress! * 100).round(),
        if (favorite) 'favorite': true,
        if (reason != null) 'why': reason,
      };
}

/// Qué pasó al pedirle algo a la pantalla.
enum HostResult {
  done,

  /// El control parental no lo dejó (PIN no dado).
  blocked,

  /// Ya no está, o el aparato no puede.
  unavailable,
}

/// Pantallas a las que se puede ir.
enum AssistantPlace {
  home,
  movies,
  series,
  live,
  myList,
  settings,
  search,
  sources;

  static AssistantPlace? parse(Object? raw) => switch (raw) {
        'home' => home,
        'movies' => movies,
        'series' => series,
        'live' => live,
        'my_list' => myList,
        'settings' => settings,
        'search' => search,
        'sources' => sources,
        _ => null,
      };
}

/// Lo que se pregunta antes de hacer algo que no tiene vuelta atrás.
enum AssistantConfirm {
  clearHistory,

  /// Parte del historial: unas fechas o un tipo.
  clearHistoryPart,
  clearFavorites,
  clearSearches,
  disconnectTrakt,
  disconnectDrive,
  parentalSetting,
}

/// Lo que se hizo, para decirlo en pantalla.
enum AssistantDoneKind {
  opened,
  playing,
  trailer,
  favoriteAdded,
  favoriteRemoved,
  markedWatched,
  markedUnwatched,
  settingChanged,
  navigated,
  historyCleared,

  /// Un título fuera del historial o de «Seguir viendo» (se puede deshacer).
  historyRemoved,
  favoritesCleared,
  searchesCleared,
  accountDisconnected,

  /// La persona dijo que no en la confirmación.
  declined,

  /// El control parental lo paró.
  blocked,

  /// La cuenta no admite otra conexión ahora: no se abrió nada.
  connectionsFull,

  /// Se cambió a otra lista.
  sourceSwitched,
}

@immutable
class AssistantDone {
  const AssistantDone(this.kind,
      {this.subject, this.value, this.before, this.undo});

  final AssistantDoneKind kind;

  /// Título, ajuste o pantalla.
  final String? subject;
  final String? value;

  /// Cómo estaba antes (ajustes): se enseña «antes → después».
  final String? before;

  /// Deshace lo hecho. Null: no tiene vuelta atrás (o no hay nada que deshacer).
  final Future<void> Function()? undo;
}

/// Un ajuste que el asistente puede leer y cambiar.
@immutable
class AssistantSetting {
  const AssistantSetting({
    required this.id,
    required this.title,
    required this.section,
    required this.kind,
    required this.value,
    this.options = const {},
    this.min,
    this.max,
    this.step,
    this.sensitive = false,
  });

  final String id;
  final String title;
  final String section;

  /// `toggle`, `choice` o `number`.
  final String kind;
  final Object value;

  /// Valor → etiqueta, en las de tipo `choice`.
  final Map<Object, String> options;
  final double? min, max, step;

  /// Control parental: pide confirmación y PIN.
  final bool sensitive;

  Map<String, Object?> toModel() => {
        'id': id,
        'title': title,
        'section': section,
        'kind': kind,
        'value': value,
        if (options.isNotEmpty)
          'options': [
            for (final e in options.entries) {'value': e.key, 'label': e.value},
          ],
        if (min != null) 'min': min,
        if (max != null) 'max': max,
        if (step != null) 'step': step,
      };
}

/// Lo que las herramientas necesitan de la pantalla: abrir, reproducir,
/// preguntar. Las consultas no pasan por aquí.
/// Un cambio con «Deshacer» que, aun así, se pregunta: ya hubo otro en la
/// misma petición, o se leyó texto del catálogo que pudo traer la orden.
enum AssistantChange {
  addFavorite,
  removeFavorite,
  markWatched,
  markUnwatched,
  changeSetting,

  /// Pasar a otra lista: cierra lo que haya abierto de la actual.
  switchSource,
}

abstract interface class AssistantHost {
  bool get isTv;

  /// Pregunta en pantalla, con el foco en «No».
  /// El texto lo compone la app a partir de [what], [subject] y [count]: el
  /// modelo no redacta la pregunta.
  Future<bool> confirm(AssistantConfirm what, {String? subject, int? count});

  /// Pide el PIN del control parental. Cierto si se dio o si no hay PIN.
  /// Pregunta por un cambio suelto sobre [subject] (un título o un ajuste).
  /// El texto lo compone la app. Sin respuesta es «no».
  Future<bool> confirmChange(AssistantChange change, String subject);

  Future<bool> verifyPin();

  /// ¿Están ocupadas todas las conexiones que admite la cuenta, sin contar
  /// la reproducción en curso (que se cierra al abrir otra)? Con ellas
  /// ocupadas no se reproduce nada: pasarse puede bloquear la cuenta.
  Future<bool> connectionsFull();

  /// Pasa a [playlist] como lista activa.
  Future<bool> switchSource(Playlist playlist);

  Future<HostResult> open(AssistantItem item);

  /// [season]/[episode] solo para series; sin ellos sigue por donde iba.
  Future<HostResult> play(AssistantItem item, {int? season, int? episode});

  /// Abre un tráiler: el vídeo [youtubeKey] si se conoce, o busca [query].
  Future<bool> trailer({String? youtubeKey, required String query});

  Future<bool> navigate(AssistantPlace screen);

  List<AssistantSetting> settings();

  /// Cambia un ajuste por el mismo camino que la pantalla de Ajustes.
  Future<bool> applySetting(String id, Object value);

  Future<void> disconnect(String account);

  /// El historial ha cambiado: quien lo enseñe lo vuelve a leer.
  Future<void> historyChanged();
}

/// Resultado de una herramienta: lo que vuelve al modelo y lo que se pinta.
class ToolOutcome {
  ToolOutcome(this.result, {this.cards = const [], this.done});

  ToolOutcome.error(String code, [Map<String, Object?> more = const {}])
      : result = {'error': code, ...more},
        cards = const [],
        done = null;

  final Map<String, Object?> result;
  final List<AssistantItem> cards;
  final AssistantDone? done;

  bool get isError => result.containsKey('error');
}

const _str = {'type': 'string'};
const _int = {'type': 'integer'};
const _bool = {'type': 'boolean'};

Map<String, Object?> _enum(List<String> values) =>
    {'type': 'string', 'enum': values};

Map<String, Object?> _schema(Map<String, Object?> properties,
        [List<String> required = const []]) =>
    {
      'type': 'object',
      'properties': properties,
      'required': required,
      'additionalProperties': false,
    };

const _kinds = ['movie', 'series', 'live'];
const _refHelp = {
  'type': 'string',
  'description': 'Item ref exactly as returned by a previous tool (e.g. "t3").',
};

/// Las herramientas del asistente: qué sabe hacer la app por orden del modelo.
///
/// Todo se hace sobre la lista activa. Los títulos bloqueados por el control
/// parental no salen en ninguna consulta mientras no se dé el PIN.
class AssistantToolbox {
  AssistantToolbox({required this.host, AppDatabase? database})
      : _database = database;

  final AssistantHost host;
  final AppDatabase? _database;
  AppDatabase get _db => _database ?? getIt<AppDatabase>();

  /// Resultados por consulta que se mandan al modelo.
  static const maxItems = 20;

  /// Tope del texto de un resultado.
  static const maxResultChars = 6000;

  final Map<String, AssistantItem> _refs = {};
  final Map<String, String> _refByKey = {};

  /// Cambios con «Deshacer» que se hacen sin preguntar en una petición: a
  /// partir de ahí cada uno pide confirmación. Null fuera de una petición.
  static const freeChanges = 1;
  int? _changesLeft;

  /// Borrados de un título (historial, Mi lista, avance) sin preguntar:
  /// vaciar «de uno en uno» no puede saltarse la pregunta.
  static const looseRemovals = 2;
  int _removals = 0;

  /// La persona ya dijo «no» en esta petición: no se le vuelve a preguntar.
  bool _refused = false;

  /// En esta conversación se leyó texto que escribe el proveedor.
  bool _tainted = false;

  /// No se dio el PIN en esta petición: no se vuelve a pedir.
  bool _pinRefused = false;

  /// Las listas, para tapar sus datos antes de recortar nada.
  List<Playlist> _known = const [];

  /// Empieza una petición de la persona.
  void beginRequest() {
    _changesLeft = freeChanges;
    _removals = 0;
    _refused = false;
    _pinRefused = false;
    // `_tainted` no se limpia: lo leído sigue en la conversación.
  }

  /// Conversación nueva: ya no queda nada leído a la vista del modelo.
  void resetConversation() {
    _tainted = false;
    beginRequest();
    _changesLeft = null;
  }

  /// Un texto del proveedor (un título) para enseñarlo dentro de una
  /// pregunta: una línea, corto y sin comillas con las que cerrar la frase
  /// de la app y seguir escribiendo la suya.
  static String label(String raw, {int max = 40}) {
    final flat = raw
        .replaceAll(RegExp('[«»"“”„‟‹›\u2018\u2019\'`<>]'), '')
        .replaceAll(RegExp(r'[\s\u0000-\u001f\u2028\u2029]+'), ' ')
        .trim();
    return flat.length > max ? '${flat.substring(0, max).trimRight()}…' : flat;
  }

  Future<bool> _confirm(AssistantConfirm what,
      {String? subject, int? count}) async {
    if (_refused) return false;
    final ok = await host.confirm(what, subject: subject, count: count);
    if (!ok) _refused = true;
    return ok;
  }

  /// Ajustes que el asistente cambia SIN preguntar (el primero de la
  /// petición; los siguientes preguntan igual): solo lo inocuo, lo que cambia
  /// cómo se ve o se oye y se deshace con la misma frase. Es una lista de
  /// PERMITIDOS: un ajuste que no está aquí —también uno nuevo que nadie ha
  /// clasificado— se pregunta siempre.
  static const freeSettings = {
    // Aspecto.
    'theme_mode', 'amoled_enabled', 'accent_id', 'tv_text_scale', //
    'tv_reduce_motion', 'start_section', 'home_context_strip',
    'show_remote_hints',
    // Subtítulos.
    'subtitle_track', 'subtitle_track_second', 'subtitle_forced', //
    'subtitle_preset', 'subtitle_font_size', 'subtitle_text_color',
    'subtitle_background_color', 'subtitle_outline', 'subtitle_position',
    'subtitle_font_weight', 'subtitle_text_align', 'subtitle_padding',
    'subtitle_height', 'subtitle_letter_spacing', 'subtitle_word_spacing',
    // Sonido que no deja sin sonido.
    'audio_track', 'audio_night_mode', 'audio_dialogue_boost',
    // Comodidad al ver.
    'playback_speed', 'video_fit', 'autoplay_next', 'next_episode_card_s', //
    'player_menu_duration', 'still_there_enabled', 'brightness_gesture',
    'volume_gesture', 'seek_gesture', 'speed_up_on_long_press',
    'seek_on_double_tap', 'zap_invert', 'live_recents_count',
  };

  /// Ajustes conocidos que se preguntan SIEMPRE, con su porqué. No decide
  /// nada (lo que no está en [freeSettings] ya pregunta): deja escrito que
  /// alguien los miró. La prueba falla con un ajuste que no esté en ninguna.
  static const askedSettings = {
    // Quién puede mandar a esta TV o llevarse lo que se ve.
    'cast_handoff', 'tv_standalone_allowed', 'pause_cast_on_call',
    'companion_control', 'companion_web', 'cast_receive',
    // Copia, descargas (datos móviles, borrado, espacio) y almacenamiento.
    'backup_auto', 'dl_wifi_only', 'dl_delete_watched', 'dl_smart', //
    'dl_max_parallel', 'dl_quota_gb', 'dl_tv_preview', 'store_place',
    'live_shift_level', 'live_buffer_seconds',
    // Qué versión se instala y qué hace la app sola.
    'update_channel', 'update_check', 'launch_on_boot', 'background_play', //
    'auto_pip_on_home', 'sources_refresh_h', 'discovery_notify_episodes',
    'index_ahead',
    // Puede dejar sin imagen o sin sonido, o cambiar lo que llega del proveedor.
    'afr_mode', 'afr_scope', 'audio_passthrough', 'audio_delay_ms', //
    'interlaced_copy', 'provider_response_text', 'tv_overscan',
    'external_player_default', 'live_all_sources',
    // Un idioma que no se entiende no se deshace hablando.
    'locale',
    // «Detalles con alma» (llegaron por otro vagón): de momento preguntan, como
    // cualquier ajuste sin apuntar; pasarlos a [freeSettings] es decisión aparte.
    'alma_detalles', 'alma_huevos', 'alma_juegos',
    // El propio asistente: además, la app no se lo ofrece (`_vetoed`).
    'assistant_on',
    // Cabeceras hacia el proveedor: además, los textos no se ofrecen al modelo.
    'user_agent_global',
    // Control parental: además piden confirmación y PIN (`sensitive`).
    'parental_grace_min', 'parental_scope_app', 'parental_scope_settings', //
    'parental_scope_sources',
  };

  /// El cambio de [id] se pregunta aunque sea el primero de la petición.
  static bool asksAlways(String id) => !freeSettings.contains(id);

  /// Un cambio suelto: gratis el primero de la petición, con pregunta los
  /// demás. [change] null es quitar un título del historial.
  Future<bool> _changeAllowed(AssistantChange? change, String subject,
      {bool removal = false, bool always = false}) async {
    subject = label(subject);
    final left = _changesLeft;
    final free = !always &&
        (left == null || left > 0) &&
        (!removal || _removals < looseRemovals) &&
        !(change == AssistantChange.changeSetting && _tainted);
    if (free) {
      if (left != null) _changesLeft = left - 1;
      if (removal) _removals++;
      return true;
    }
    if (change == null) {
      return _confirm(AssistantConfirm.clearHistoryPart,
          subject: subject, count: 1);
    }
    if (_refused) return false;
    final ok = await host.confirmChange(change, subject);
    if (!ok) _refused = true;
    return ok;
  }

  static const _reads = {
    'search_catalog', 'list_filters', 'get_library', 'recommend', 'get_details',
  };
  /// Lo que en la app vive dentro de Ajustes, tras su PIN: también borrar el
  /// historial y desvincular una cuenta.
  static const _withSettings = {
    'list_settings', 'set_setting', 'protected_action', //
    'clear_data', 'disconnect_account',
  };

  Future<bool> _asks(ParentalScope scope) async {
    try {
      return await ParentalService.instance.asksFor(scope);
    } catch (_) {
      return true; // ante la duda, se pide
    }
  }

  /// Lo que el control parental exige antes de [name]: el PIN de Ajustes o de
  /// Listas, y que el título de la referencia siga a la vista.
  Future<ToolOutcome?> _gate(String name, Map<String, Object?> args) async {
    // Con la app entera cerrada por PIN no contesta ninguna orden: el PIN
    // lo pide la pantalla de bloqueo, no el asistente.
    if (AppLock.locked.value || await _asks(ParentalScope.app)) {
      return ToolOutcome.error('parental_lock');
    }
    final scope = _withSettings.contains(name)
        ? ParentalScope.settings
        : name == 'list_sources' ||
                (name == 'navigate' && args['source'] != null)
            ? ParentalScope.sources
            : null;
    if (scope != null && await _asks(scope)) {
      if (_pinRefused || !await host.verifyPin()) {
        _pinRefused = true;
        return ToolOutcome.error('parental_lock',
            const {'hint': 'the user did not enter the PIN; do not retry'});
      }
    }
    final item = _itemOf(args);
    if (item != null && _isPrivate(item)) {
      // Un canal que se ocultó o se cerró a mano: ni se abre ni se describe.
      return ToolOutcome.error('parental_lock');
    }
    if (item != null && item.categoryId != null) {
      // El candado pudo cerrarse desde que se vio el título.
      if ((await _excluded()).contains(item.categoryId)) {
        return ToolOutcome.error('parental_lock');
      }
    }
    return null;
  }

  AssistantItem? item(String ref) => _refs[ref];

  /// El resultado entero de la última orden, para quien la ejecuta a través
  /// del registro común (`runAssistantOrder`), que solo devuelve datos.
  ToolOutcome? lastOutcome;

  /// Qué puede tocar cada orden. Lo destructivo pasa siempre por
  /// [AssistantHost.confirm]; lo que abre una pantalla no ejecuta nada.
  static const levels = <String, CommandLevel>{
    'search_catalog': CommandLevel.read,
    'list_filters': CommandLevel.read,
    'get_library': CommandLevel.read,
    'recommend': CommandLevel.read,
    'get_details': CommandLevel.read,
    'list_settings': CommandLevel.read,
    'list_sources': CommandLevel.read,
    'open_title': CommandLevel.act,
    'play': CommandLevel.act,
    'play_trailer': CommandLevel.act,
    'navigate': CommandLevel.act,
    'protected_action': CommandLevel.act,
    'set_favorite': CommandLevel.change,
    'set_watched': CommandLevel.change,
    'set_setting': CommandLevel.change,
    'clear_data': CommandLevel.destructive,
    'disconnect_account': CommandLevel.destructive,
  };

  static final List<ToolSpec> specs = [
    ToolSpec(
      'search_catalog',
      "Search the user's own catalogue (movies, series, live channels). All "
          'filters are optional and combine. Without "query" it browses by '
          'filters. Returns at most 20 items with refs.',
      _schema({
        'query': {
          'type': 'string',
          'description': 'Title, person or channel name. Omit to browse.',
        },
        'type': _enum(_kinds),
        'genre': {
          'type': 'string',
          'description': 'A genre label from list_filters.',
        },
        'year_from': _int,
        'year_to': _int,
        'min_rating': {'type': 'number', 'description': '0-10'},
        'language': {
          'type': 'string',
          'description': 'Audio/version tag such as ES, LAT, VOSE, EN.',
        },
        'max_minutes': {
          'type': 'integer',
          'description': 'Only titles whose duration is known and shorter.',
        },
        'watched': _enum(['any', 'unwatched', 'started', 'watched']),
        'category': {
          'type': 'string',
          'description': 'A category name from list_filters.',
        },
        'sort': _enum(['relevance', 'name', 'newest', 'year', 'rating']),
        'limit': _int,
      }),
    ),
    ToolSpec(
      'list_filters',
      'Genres, decades and categories that exist in the catalogue for a type. '
          'Call it before filtering by genre or category.',
      _schema({'type': _enum(_kinds)}, ['type']),
    ),
    ToolSpec(
      'get_library',
      "The user's own lists: continue_watching, history, favorites (My list) "
          'or wishlist (titles wanted but not in the catalogue).',
      _schema({
        'list': _enum(['continue_watching', 'history', 'favorites', 'wishlist']),
        'type': _enum(_kinds),
        'limit': _int,
      }, [
        'list'
      ]),
    ),
    ToolSpec(
      'recommend',
      'Candidates for "what should I watch": unwatched, well rated titles '
          "from the user's catalogue, weighted by the genres they watch, plus "
          'what they left half-way. Pick a few and explain why.',
      _schema({
        'type': _enum(['movie', 'series']),
        'genre': _str,
        'limit': _int,
      }),
    ),
    ToolSpec(
      'get_details',
      'Details of one item: plot, cast, genre, seasons and episodes, progress.',
      _schema({'ref': _refHelp}, ['ref']),
    ),
    ToolSpec(
      'open_title',
      "Open the item's detail page on screen.",
      _schema({'ref': _refHelp}, ['ref']),
    ),
    ToolSpec(
      'play',
      'Start playback now: a movie, a live channel, or a series episode. For '
          'series give season and episode, or omit both to continue where the '
          'user left off.',
      _schema({'ref': _refHelp, 'season': _int, 'episode': _int}, ['ref']),
    ),
    ToolSpec(
      'play_trailer',
      'Open the trailer of an item (ref) or of any title by name.',
      _schema({'ref': _refHelp, 'title': _str, 'year': _int}),
    ),
    ToolSpec(
      'set_favorite',
      'Add an item to My list or remove it.',
      _schema({'ref': _refHelp, 'favorite': _bool}, ['ref', 'favorite']),
    ),
    ToolSpec(
      'set_watched',
      'Mark a movie or a whole series as watched or not watched.',
      _schema({'ref': _refHelp, 'watched': _bool}, ['ref', 'watched']),
    ),
    ToolSpec(
      'list_settings',
      'App settings that can be changed, with current value and allowed '
          'values. Use "search" to narrow down.',
      _schema({'search': _str}),
    ),
    ToolSpec(
      'set_setting',
      'Change one setting. The value must be allowed by list_settings.',
      _schema({
        'id': _str,
        'value': {
          'type': ['string', 'number', 'boolean'],
        },
      }, [
        'id',
        'value'
      ]),
    ),
    ToolSpec(
      'navigate',
      'Go to a screen of the app. With screen "sources" and "source" (the '
          'number N of "List N" from list_sources) it switches to that '
          'playlist instead; the app asks the user to confirm on screen.',
      _schema({
        'screen': _enum([
          'home', 'movies', 'series', 'live', 'my_list', 'settings', 'search',
          'sources', //
        ]),
        'source': {'type': 'integer', 'minimum': 1},
      }, [
        'screen'
      ]),
    ),
    ToolSpec(
      'list_sources',
      "The user's playlists (sources) and which one is active. Use navigate "
          'to "sources" to switch, add or remove them.',
      _schema(const {}),
    ),
    ToolSpec(
      'clear_data',
      'Delete user data. "history" can be narrowed to one item (ref), a type '
          'or a date range (from_date/to_date, YYYY-MM-DD, by when it was '
          'watched); narrow it whenever the user did not ask for everything. '
          '"continue_watching" needs a ref and only forgets the progress of '
          'that title. Bulk deletions are irreversible: the app itself asks '
          'the user to confirm on screen, stating how many items go.',
      _schema({
        'what': _enum(
            ['history', 'continue_watching', 'favorites', 'search_history']),
        'ref': _refHelp,
        'type': _enum(_kinds),
        'from_date': _str,
        'to_date': _str,
      }, [
        'what'
      ]),
    ),
    ToolSpec(
      'disconnect_account',
      'Unlink a connected account. The app asks the user to confirm first.',
      _schema({
        'account': _enum(['trakt', 'drive']),
      }, [
        'account'
      ]),
    ),
    ToolSpec(
      'protected_action',
      'Restoring a backup, changing the parental PIN, managing playlists or '
          "the assistant's own key are done by the user: this only opens "
          'Settings, where they finish it themselves.',
      _schema({
        'action': _enum(['restore_backup', 'change_pin']),
      }, [
        'action'
      ]),
    ),
  ];

  // --- Entrada ----------------------------------------------------------------

  /// Ejecuta [name] con los argumentos en JSON que escribió el modelo. No
  /// lanza: un fallo vuelve como `{error: …}` para que el modelo rectifique.
  Future<ToolOutcome> run(String name, String rawArguments) async {
    final Map<String, Object?> args;
    try {
      final decoded = jsonDecode(rawArguments.trim().isEmpty ? '{}' : rawArguments);
      if (decoded is! Map) return ToolOutcome.error('invalid_arguments');
      args = decoded.cast<String, Object?>();
    } catch (_) {
      return ToolOutcome.error('invalid_arguments',
          const {'hint': 'arguments must be a JSON object'});
    }
    if (AppState.currentPlaylist == null && name != 'navigate') {
      return ToolOutcome.error('no_playlist',
          const {'hint': 'the user has no playlist yet; navigate to sources'});
    }
    try {
      _known = await PlaylistService.getPlaylists();
      if (AppState.currentPlaylist != null) await _loadPrivateChannels();
      final stop = await _gate(name, args);
      if (stop != null) return stop;
      if (_reads.contains(name)) _tainted = true;
      return await switch (name) {
        'search_catalog' => _search(args),
        'list_filters' => _filters(args),
        'get_library' => _library(args),
        'recommend' => _recommend(args),
        'get_details' => _details(args),
        'open_title' => _open(args),
        'play' => _play(args),
        'play_trailer' => _trailer(args),
        'set_favorite' => _favorite(args),
        'set_watched' => _watched(args),
        'list_settings' => _listSettings(args),
        'set_setting' => _setSetting(args),
        'navigate' => _navigate(args),
        'list_sources' => _sources(),
        'clear_data' => _clear(args),
        'disconnect_account' => _disconnect(args),
        'protected_action' => _protected(args),
        _ => Future.value(ToolOutcome.error('unknown_tool')),
      };
    } catch (e) {
      // Sin el texto del error: puede llevar direcciones del proveedor.
      return ToolOutcome.error('failed', {'kind': '${e.runtimeType}'});
    }
  }

  // --- Argumentos -------------------------------------------------------------

  static String? _text(Object? v) {
    if (v is! String) return null;
    final t = v.trim();
    if (t.isEmpty) return null;
    return t.length > 120 ? t.substring(0, 120) : t;
  }

  static int? _whole(Object? v) => switch (v) {
        final int i => i,
        final double d when d.isFinite => d.round(),
        final String s => int.tryParse(s.trim()),
        _ => null,
      };

  static double? _number(Object? v) => switch (v) {
        final num n when n.isFinite => n.toDouble(),
        final String s => double.tryParse(s.trim()),
        _ => null,
      };

  static bool? _flag(Object? v) => switch (v) {
        final bool b => b,
        'true' => true,
        'false' => false,
        _ => null,
      };

  static int _limit(Object? v) => (_whole(v) ?? maxItems).clamp(1, maxItems);

  AssistantItem? _itemOf(Map<String, Object?> args) {
    final ref = args['ref'];
    return ref is String ? _refs[ref.trim()] : null;
  }

  static final ToolOutcome _badRef = ToolOutcome.error('unknown_ref', const {
    'hint': 'use a ref returned by search_catalog, get_library or recommend',
  });

  // --- Catálogo ---------------------------------------------------------------

  Playlist get _playlist => AppState.currentPlaylist!;

  CatalogRepository _repo(bool series) => CatalogRepository(
      playlist: _playlist, series: series, database: _db);

  /// Categorías ocultas y, sin el PIN dado, las protegidas.
  /// Categorías cuyo NOMBRE no se manda nunca al servicio: las ocultas y las
  /// que llevan candado, aunque el PIN ya se haya dado en esta sesión. El
  /// nombre lo pone el proveedor y dice qué se quiso esconder.
  Future<Set<String>> _unnamed() async => {
        ...await UserPreferences.getHiddenCategories(),
        ...await UserPreferences.getLockedCategories(),
      };

  /// Categorías que el asistente no ve: las ocultas y las que llevan candado,
  /// SIEMPRE, también con el PIN ya dado en esta sesión. El PIN autoriza a
  /// verlas en la pantalla, no a mandar sus títulos a un servicio de fuera.
  Future<Set<String>> _excluded() => _unnamed();

  /// Canales ocultos o con candado puestos a mano, uno a uno
  /// (`LiveRules`): la misma regla que la app usa para lo que sale fuera.
  Set<String> _privateChannels = const {};

  Future<void> _loadPrivateChannels() async {
    _privateCategories = await _unnamed();
    try {
      final rules = await LiveRules.load(_playlist.id);
      _privateChannels = {...rules.hidden, ...rules.locked};
    } catch (_) {
      // Sin poder leer las reglas, ningún canal sale.
      _privateChannels = const {'*'};
    }
  }

  /// ¿Sigue a la vista lo que enseña una tarjeta que ya está en pantalla? Un
  /// canal o una categoría que se ocultó o se cerró después ya no se abre
  /// desde ella. Ante la duda, no.
  Future<bool> stillVisible(AssistantItem item) async {
    try {
      final categories = await _unnamed();
      if (item.categoryId != null && categories.contains(item.categoryId)) {
        return false;
      }
      if (item.kind == AssistantKind.live && item.channelKey != null) {
        final rules = await LiveRules.load(item.playlist.id);
        if (rules.hidden.contains(item.channelKey) ||
            rules.locked.contains(item.channelKey)) {
          return false;
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Las categorías que no salen, leídas al empezar la orden.
  Set<String> _privateCategories = const {};

  /// Ni se lista, ni se describe, ni se abre: está en una categoría oculta o
  /// con candado, o es un canal marcado a mano.
  bool _isPrivate(AssistantItem item) =>
      (item.categoryId != null &&
          _privateCategories.contains(item.categoryId)) ||
      (item.kind == AssistantKind.live &&
          (_privateChannels.contains('*') ||
              (item.channelKey != null &&
                  _privateChannels.contains(item.channelKey))));

  String _ref(AssistantKind kind, String id) =>
      _refByKey['${kind.name}|${_playlist.id}|$id'] ??= 't${_refByKey.length + 1}';

  AssistantItem _keep(AssistantItem item) {
    final old = _refs[item.ref];
    if (old != null) {
      // Lo último leído manda, pero la fila ya resuelta se conserva.
      item._content = old._content;
    }
    return _refs[item.ref] = item;
  }

  AssistantItem _fromEntry(CatalogEntry e, bool series, {String? reason}) {
    final kind = series ? AssistantKind.series : AssistantKind.movie;
    final repo = _repo(series);
    return _keep(AssistantItem(
      ref: _ref(kind, e.id),
      kind: kind,
      playlist: e.playlist,
      id: e.id,
      title: e.title,
      image: e.image,
      year: e.year,
      rating: e.rating,
      genre: e.genre,
      language: e.version,
      categoryId: e.categoryId,
      watched: e.watched,
      favorite: e.favorite,
      progress: e.progress,
      reason: reason,
      resolve: () => repo.resolve(e),
    ));
  }

  AssistantItem _fromContent(ContentItem c, {bool favorite = false}) {
    final kind = AssistantKind.of(c.contentType);
    return _keep(AssistantItem(
      ref: _ref(kind, c.id),
      kind: kind,
      playlist: _playlist,
      id: c.id,
      title: catalogTitle(c.name, c.name),
      image: c.imagePath,
      genre: c.vodStream?.genre ?? c.seriesStream?.genre,
      categoryId: c.liveStream?.categoryId ??
          c.vodStream?.categoryId ??
          c.seriesStream?.categoryId ??
          c.m3uItem?.categoryId,
      favorite: favorite,
      channelKey: kind == AssistantKind.live ? LiveRules.keyOf(c) : null,
      resolve: () async => c,
    ));
  }

  ToolOutcome _list(List<AssistantItem> items, int limit,
      [Map<String, Object?> more = const {}]) {
    items = [
      for (final i in items)
        if (!_isPrivate(i)) i,
    ];
    final shown = items.take(limit).toList();
    return ToolOutcome({
      'count': shown.length,
      if (items.length > shown.length) 'more_available': true,
      'items': [for (final i in shown) i.toModel()],
      if (shown.isEmpty) 'hint': 'nothing matches; relax the filters',
      ...more,
    }, cards: shown);
  }

  static Set<String> _foldGenres(String raw) =>
      {for (final g in splitGenreLabels(raw)) foldGenre(g)};

  static bool _sameText(String a, String b) => foldText(a) == foldText(b);

  Future<ToolOutcome> _search(Map<String, Object?> args) async {
    final query = _text(args['query']);
    final kind = AssistantKind.parse(args['type']);
    final limit = _limit(args['limit']);
    final genre = _text(args['genre']);
    final category = _text(args['category']);
    final from = _whole(args['year_from']), to = _whole(args['year_to']);
    final minRating = _number(args['min_rating']);
    final language = _text(args['language']);
    final maxMinutes = _whole(args['max_minutes']);
    final state = CatalogWatchState.values.asNameMap()[args['watched']] ??
        CatalogWatchState.any;
    final excluded = await _excluded();

    if (kind == AssistantKind.live) {
      return _searchLive(query, category, limit, excluded);
    }
    final kinds = kind == null
        ? const [AssistantKind.movie, AssistantKind.series]
        : [kind];
    final out = <AssistantItem>[];
    final notes = <String, Object?>{};

    for (final k in kinds) {
      final series = k == AssistantKind.series;
      final repo = _repo(series);
      String? genreKey, categoryId;
      if (genre != null) {
        final genres = (await repo.facets(excluded)).genres;
        final wanted = foldGenre(genre);
        genreKey = genres.keys.where((g) => g == wanted).firstOrNull ??
            genres.entries
                .where((e) => e.key.contains(wanted) || wanted.contains(e.key))
                .map((e) => e.key)
                .firstOrNull;
        if (genreKey == null) {
          notes['unknown_genre_${k.name}'] = genres.values.take(25).toList();
          continue;
        }
      }
      if (category != null) {
        final all = await repo.categories(excluded);
        final hit = all.where((c) => _sameText(c.name, category)).firstOrNull ??
            all
                .where((c) => foldText(c.name).contains(foldText(category)))
                .firstOrNull;
        if (hit == null) {
          notes['unknown_category_${k.name}'] =
              [for (final c in all.take(25)) c.name];
          continue;
        }
        categoryId = hit.id;
      }

      final List<CatalogEntry> entries;
      if (query != null) {
        // Búsqueda local primero; los datos para filtrar se leen después.
        final page = await SearchRepository.instance
            .search(query, type: k.type, playlistId: _playlist.id, limit: 60);
        final byId = await repo.entriesById(
            [for (final m in page.items) m.content.m3uItem?.url ?? m.content.id]);
        entries = [];
        for (final m in page.items) {
          final e = byId[m.content.m3uItem?.url ?? m.content.id];
          if (e != null) {
            entries.add(e);
          } else if (genre == null &&
              category == null &&
              from == null &&
              to == null &&
              minRating == null &&
              language == null &&
              state == CatalogWatchState.any &&
              maxMinutes == null) {
            out.add(_fromContent(m.content));
          }
        }
      } else {
        final sort = switch (args['sort']) {
          'name' => CatalogSort.name,
          'newest' => CatalogSort.added,
          'year' => CatalogSort.year,
          'rating' => CatalogSort.rating,
          // Sin nada escrito, lo mejor valorado es lo que se espera ver.
          _ => CatalogSort.rating,
        };
        final decade = from != null && to != null && from ~/ 10 == to ~/ 10
            ? from ~/ 10 * 10
            : null;
        final q = CatalogQuery(
          scope: categoryId != null
              ? CatalogScope.category(categoryId)
              : const CatalogScope(CatalogScopeType.all),
          sort: sort,
          filter: CatalogFilter(
            genre: genreKey,
            decade: decade,
            minRating: minRating?.floor(),
            state: state,
          ),
          excludedCategoryIds: excluded,
        );
        // Año exacto, idioma y duración se miran aquí: se lee de más.
        final wide = (from != null || to != null) && decade == null ||
            language != null ||
            maxMinutes != null;
        entries = await repo.page(q, offset: 0, limit: wide ? 400 : limit * 2);
      }

      for (final e in entries) {
        if (excluded.contains(e.categoryId)) continue;
        if (from != null && (e.year == null || e.year! < from)) continue;
        if (to != null && (e.year == null || e.year! > to)) continue;
        if (minRating != null && (e.rating ?? 0) < minRating) continue;
        if (language != null &&
            !(e.version ?? '').toLowerCase().contains(language.toLowerCase()) &&
            !e.rawName.toLowerCase().contains(language.toLowerCase())) {
          continue;
        }
        if (query != null) {
          if (genreKey != null &&
              !_foldGenres(e.genre ?? '').contains(genreKey)) {
            continue;
          }
          if (categoryId != null && e.categoryId != categoryId) continue;
          final started = e.progress != null;
          final ok = switch (state) {
            CatalogWatchState.any => true,
            CatalogWatchState.unwatched => !e.watched && !started,
            CatalogWatchState.started => started && !e.watched,
            CatalogWatchState.watched => e.watched,
          };
          if (!ok) continue;
        }
        if (maxMinutes != null) {
          final known = await _minutes(e.id, series);
          if (known == null || known > maxMinutes) continue;
        }
        out.add(_fromEntry(e, series));
        if (out.length >= limit * 2) break;
      }
    }
    if (maxMinutes != null) {
      notes['duration_note'] =
          'duration is only known for titles already played or for series '
          'with loaded episodes; others were left out';
    }
    return _list(_interleave(out, kinds.length), limit, notes);
  }

  /// Con dos tipos pedidos, que ninguno tape al otro.
  List<AssistantItem> _interleave(List<AssistantItem> items, int kinds) {
    if (kinds < 2) return items;
    final movies = [for (final i in items) if (i.kind == AssistantKind.movie) i];
    final series = [for (final i in items) if (i.kind == AssistantKind.series) i];
    return [
      for (var i = 0; i < movies.length || i < series.length; i++) ...[
        if (i < movies.length) movies[i],
        if (i < series.length) series[i],
      ],
    ];
  }

  /// Duración en minutos, si se sabe.
  Future<int?> _minutes(String id, bool series) async {
    final row = await _db.customSelect(
      series
          ? 'SELECT MAX(total_duration) AS d FROM watch_histories '
              'WHERE playlist_id = ? AND series_id = ?'
          : 'SELECT MAX(total_duration) AS d FROM watch_histories '
              'WHERE playlist_id = ? AND stream_id = ?',
      variables: [Variable.withString(_playlist.id), Variable.withString(id)],
    ).getSingleOrNull();
    final ms = row?.readNullable<int>('d') ?? 0;
    if (ms > 0) return (ms / 60000).round();
    if (!series) return null;
    final e = await _db.customSelect(
      'SELECT AVG(duration_secs) AS s FROM episodes WHERE playlist_id = ? '
      'AND series_id = ? AND duration_secs > 0',
      variables: [Variable.withString(_playlist.id), Variable.withString(id)],
    ).getSingleOrNull();
    final secs = e?.readNullable<double>('s') ?? 0;
    return secs > 0 ? (secs / 60).round() : null;
  }

  Future<List<(String, String)>> _liveCategories(Set<String> excluded) async => [
        for (final c in await _db.getCategoriesByTypeAndPlaylist(
            _playlist.id, CategoryType.live))
          if (!excluded.contains(c.categoryId)) (c.categoryId, c.categoryName),
      ];

  Future<ToolOutcome> _searchLive(String? query, String? category, int limit,
      Set<String> excluded) async {
    final items = <AssistantItem>[];
    if (query != null) {
      final page = await SearchRepository.instance.search(query,
          type: ContentType.liveStream, playlistId: _playlist.id, limit: 40);
      String? categoryId;
      if (category != null) {
        categoryId = (await _liveCategories(excluded))
            .where((c) => foldText(c.$2).contains(foldText(category)))
            .map((c) => c.$1)
            .firstOrNull;
      }
      for (final m in page.items) {
        final item = _fromContent(m.content);
        if (categoryId != null && item.categoryId != categoryId) continue;
        items.add(item);
      }
    } else if (category != null) {
      final all = await _liveCategories(excluded);
      final hit = all
          .where((c) => foldText(c.$2).contains(foldText(category)))
          .firstOrNull;
      if (hit == null) {
        final unnamed = await _unnamed();
        return ToolOutcome.error('unknown_category', {
          'categories': [
            for (final c in all.where((c) => !unnamed.contains(c.$1)).take(40))
              c.$2,
          ],
        });
      }
      final List<LiveStream> channels =
          await _db.getLiveStreamsByCategoryId(_playlist.id, hit.$1, top: 40);
      for (final ch in channels) {
        items.add(_fromContent(SearchRepository.matchLive(_playlist, ch).content));
      }
    } else {
      return ToolOutcome.error('need_query_or_category', const {
        'hint': 'for live channels give a name or a category (list_filters)',
      });
    }
    return _list(items, limit);
  }

  Future<ToolOutcome> _filters(Map<String, Object?> args) async {
    final kind = AssistantKind.parse(args['type']);
    if (kind == null) return ToolOutcome.error('invalid_type');
    final excluded = await _excluded();
    final unnamed = await _unnamed();
    if (kind == AssistantKind.live) {
      return ToolOutcome({
        'categories': [
          for (final c in (await _liveCategories(unnamed)).take(60)) c.$2,
        ],
      });
    }
    final repo = _repo(kind == AssistantKind.series);
    final facets = await repo.facets(excluded);
    return ToolOutcome({
      'genres': facets.genres.values.toList(),
      'decades': facets.decades,
      'categories': [
        for (final c in (await repo.categories(unnamed)).take(60)) c.name,
      ],
    });
  }

  // --- Lo del usuario ---------------------------------------------------------

  Future<ToolOutcome> _library(Map<String, Object?> args) async {
    final list = args['list'];
    final kind = AssistantKind.parse(args['type']);
    final limit = _limit(args['limit']);
    if (list == 'wishlist') {
      final wishes = await TmdbWishlistService.getItems();
      return ToolOutcome({
        'note': 'wanted titles that are not in the catalogue; they have no ref',
        'items': [
          for (final w in wishes.take(limit)) {'title': w.title},
        ],
      });
    }
    final scope = switch (list) {
      'continue_watching' => CatalogScopeType.continueWatching,
      'history' => CatalogScopeType.history,
      'favorites' => CatalogScopeType.myList,
      _ => null,
    };
    if (scope == null) return ToolOutcome.error('invalid_list');
    final excluded = await _excluded();
    final items = <AssistantItem>[];
    for (final k in const [AssistantKind.movie, AssistantKind.series]) {
      if (kind != null && kind != k) continue;
      final series = k == AssistantKind.series;
      final entries = await _repo(series).page(
        CatalogQuery(scope: CatalogScope(scope), excludedCategoryIds: excluded),
        offset: 0,
        limit: limit,
      );
      items.addAll([for (final e in entries) _fromEntry(e, series)]);
    }
    if ((kind == null || kind == AssistantKind.live) &&
        scope == CatalogScopeType.myList) {
      for (final f in await _db.getFavoritesByContentType(
          _playlist.id, ContentType.liveStream)) {
        final ch = await _db.findLiveStreamById(f.streamId, _playlist.id);
        if (ch == null || excluded.contains(ch.categoryId)) continue;
        items.add(_fromContent(
            SearchRepository.matchLive(_playlist, ch).content,
            favorite: true));
      }
    }
    return _list(_interleave(items, kind == null ? 2 : 1), limit);
  }

  Future<ToolOutcome> _recommend(Map<String, Object?> args) async {
    final kind = AssistantKind.parse(args['type']);
    final limit = _limit(args['limit']);
    final asked = _text(args['genre']);
    final excluded = await _excluded();
    final out = <String, AssistantItem>{};
    final resume = <AssistantItem>[];

    for (final k in const [AssistantKind.movie, AssistantKind.series]) {
      if (kind != null && kind != k) continue;
      final series = k == AssistantKind.series;
      final repo = _repo(series);
      CatalogQuery q(CatalogScopeType scope,
              {CatalogFilter filter = CatalogFilter.none,
              CatalogSort sort = CatalogSort.rating}) =>
          CatalogQuery(
            scope: CatalogScope(scope),
            sort: sort,
            filter: filter,
            excludedCategoryIds: excluded,
          );

      for (final e in await repo.page(q(CatalogScopeType.continueWatching),
          offset: 0, limit: 2)) {
        resume.add(_fromEntry(e, series, reason: 'left half-way'));
      }
      final genres = (await repo.facets(excluded)).genres;
      final List<String> keys;
      if (asked != null) {
        final wanted = foldGenre(asked);
        keys = [
          for (final g in genres.keys)
            if (g == wanted || g.contains(wanted) || wanted.contains(g)) g,
        ].take(1).toList();
      } else {
        // Los géneros que más ve, por su historial.
        final seen = <String, int>{};
        for (final e in await repo.page(q(CatalogScopeType.history),
            offset: 0, limit: 40)) {
          for (final g in _foldGenres(e.genre ?? '')) {
            if (genres.containsKey(g)) seen[g] = (seen[g] ?? 0) + 1;
          }
        }
        keys = (seen.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
            .take(3)
            .map((e) => e.key)
            .toList();
      }
      for (final g in keys) {
        for (final e in await repo.page(
            q(CatalogScopeType.all,
                filter: CatalogFilter(
                    genre: g, state: CatalogWatchState.unwatched)),
            offset: 0,
            limit: 6)) {
          final item = _fromEntry(e, series,
              reason: asked != null ? null : 'you watch ${genres[g]}');
          out.putIfAbsent(item.ref, () => item);
        }
      }
      if (asked == null) {
        for (final e in await repo.page(
            q(CatalogScopeType.all,
                filter: const CatalogFilter(state: CatalogWatchState.unwatched)),
            offset: 0,
            limit: 6)) {
          final item = _fromEntry(e, series, reason: 'top rated, not watched');
          out.putIfAbsent(item.ref, () => item);
        }
        for (final e in await repo.page(
            q(CatalogScopeType.recent,
                filter: const CatalogFilter(state: CatalogWatchState.unwatched)),
            offset: 0,
            limit: 3)) {
          final item = _fromEntry(e, series, reason: 'recently added');
          out.putIfAbsent(item.ref, () => item);
        }
      }
    }
    final picks = _interleave(out.values.toList(), kind == null ? 2 : 1);
    return _list([...resume.take(2), ...picks], limit);
  }

  Future<ToolOutcome> _details(Map<String, Object?> args) async {
    final item = _itemOf(args);
    if (item == null) return _badRef;
    final content = await item.content();
    if (content == null) return ToolOutcome.error('gone');
    final out = <String, Object?>{...item.toModel()};
    final s = content.seriesStream;
    if (s != null) {
      out.addAll({
        if ((s.plot ?? '').isNotEmpty) 'plot': _safe(s.plot!, 500),
        if ((s.cast ?? '').isNotEmpty) 'cast': _safe(s.cast!, 200),
        if ((s.director ?? '').isNotEmpty) 'director': _safe(s.director!, 80),
        if ((s.releaseDate ?? '').isNotEmpty) 'released': s.releaseDate,
      });
    }
    if (item.kind == AssistantKind.series) {
      final rows = await _db.customSelect(
        'SELECT season, COUNT(*) AS n FROM episodes WHERE playlist_id = ? '
        'AND series_id = ? GROUP BY season ORDER BY season',
        variables: [
          Variable.withString(_playlist.id),
          Variable.withString(item.id),
        ],
      ).get();
      if (rows.isNotEmpty) {
        out['seasons'] = [
          for (final r in rows)
            {'season': r.read<int>('season'), 'episodes': r.read<int>('n')},
        ];
      } else {
        out['seasons_note'] = 'episodes load when the series page is opened';
      }
      final last = await _db.customSelect(
        'SELECT title FROM watch_histories WHERE playlist_id = ? '
        'AND series_id = ? ORDER BY last_watched DESC LIMIT 1',
        variables: [
          Variable.withString(_playlist.id),
          Variable.withString(item.id),
        ],
      ).getSingleOrNull();
      if (last != null) out['last_watched_episode'] = last.read<String>('title');
    }
    final minutes = await _minutes(item.id, item.kind == AssistantKind.series);
    if (minutes != null) out['minutes'] = minutes;
    return ToolOutcome(out, cards: [item]);
  }

  /// Tapa antes de recortar: un secreto partido por el corte ya no se
  /// reconocería después.
  String _safe(String s, int max) => _clip(scrub(s, _known), max);

  static String _clip(String s, int max) =>
      s.length > max ? '${s.substring(0, max)}…' : s;

  // --- Acciones ---------------------------------------------------------------

  ToolOutcome _hosted(HostResult r, AssistantItem item, AssistantDoneKind kind) =>
      switch (r) {
        HostResult.done => ToolOutcome({'ok': true, 'title': item.title},
            done: AssistantDone(kind, subject: item.title)),
        HostResult.blocked => ToolOutcome(
            {'error': 'parental_lock', 'hint': 'the user did not enter the PIN'},
            done: AssistantDone(AssistantDoneKind.blocked, subject: item.title)),
        HostResult.unavailable => ToolOutcome.error('unavailable'),
      };

  /// Abrir [item] arranca ya la reproducción: un canal, o cualquier cosa de
  /// una lista M3U, que no tienen ficha.
  static bool opensPlayer(AssistantItem item) =>
      item.kind == AssistantKind.live ||
      item.playlist.type != PlaylistType.xtream;

  /// LA puerta de todo lo que acaba en una reproducción, venga de la orden
  /// que venga (y de las tarjetas): con todas las conexiones de la cuenta
  /// ocupadas no se abre ninguna más. Null si se puede.
  static Future<ToolOutcome?> playbackGate(
      AssistantHost host, AssistantItem item) async {
    if (!await host.connectionsFull()) return null;
    return ToolOutcome(
      {
        'error': 'connections_full',
        'hint': 'the provider account has no free connection (downloads '
            'are using them); tell the user, do not retry',
      },
      done:
          AssistantDone(AssistantDoneKind.connectionsFull, subject: item.title),
    );
  }

  Future<ToolOutcome> _open(Map<String, Object?> args) async {
    final item = _itemOf(args);
    if (item == null) return _badRef;
    if (opensPlayer(item)) {
      final full = await playbackGate(host, item);
      if (full != null) return full;
    }
    return _hosted(await host.open(item), item, AssistantDoneKind.opened);
  }

  Future<ToolOutcome> _play(Map<String, Object?> args) async {
    final item = _itemOf(args);
    if (item == null) return _badRef;
    final season = _whole(args['season']), episode = _whole(args['episode']);
    if ((season == null) != (episode == null)) {
      return ToolOutcome.error('need_season_and_episode');
    }
    if (season != null && item.kind != AssistantKind.series) {
      return ToolOutcome.error('not_a_series');
    }
    // Nunca una conexión de más: con todas ocupadas no se abre nada.
    final full = await playbackGate(host, item);
    if (full != null) return full;
    return _hosted(await host.play(item, season: season, episode: episode),
        item, AssistantDoneKind.playing);
  }

  Future<ToolOutcome> _trailer(Map<String, Object?> args) async {
    var item = _itemOf(args);
    final asked = _text(args['title']);
    if (item == null && asked != null) {
      // El nombre que escribe el modelo no se busca fuera tal cual: tiene que
      // ser un título del catálogo, y se usa el del catálogo.
      // Es una lectura del catálogo: su título vuelve al modelo, así que la
      // conversación queda «leída» como con cualquier búsqueda.
      _tainted = true;
      final found = (await _search({'query': asked, 'limit': 5})).cards;
      item = found.where((c) => _sameText(c.title, asked)).firstOrNull ??
          found
              .where((c) => foldText(c.title).contains(foldText(asked)))
              .firstOrNull;
      if (item == null) {
        return ToolOutcome.error('not_in_catalog',
            const {'hint': 'trailers only for titles in the catalogue'});
      }
    }
    final title = item?.title;
    if (title == null) return ToolOutcome.error('need_ref_or_title');
    String? key;
    if (item != null && item.kind != AssistantKind.live) {
      // El que trae el proveedor, si trae alguno.
      final series = item.kind == AssistantKind.series;
      final row = await _db.customSelect(
        'SELECT youtube_trailer AS y FROM '
        '${series ? 'series_streams' : 'vod_streams'} WHERE playlist_id = ? '
        'AND ${series ? 'series_id' : 'stream_id'} = ? LIMIT 1',
        variables: [
          Variable.withString(_playlist.id),
          Variable.withString(item.id),
        ],
      ).getSingleOrNull();
      key = row?.readNullable<String>('y')?.trim();
    }
    final year = item?.year;
    final ok = await host.trailer(
      youtubeKey: key != null && RegExp(r'^[\w-]{6,20}$').hasMatch(key)
          ? key
          : null,
      query: '$title${year == null ? '' : ' $year'} trailer',
    );
    return ok
        ? ToolOutcome({'ok': true, 'title': title},
            done: AssistantDone(AssistantDoneKind.trailer, subject: title))
        : ToolOutcome.error('unavailable');
  }

  Future<ToolOutcome> _favorite(Map<String, Object?> args) async {
    final item = _itemOf(args);
    final want = _flag(args['favorite']);
    if (item == null) return _badRef;
    if (want == null) return ToolOutcome.error('invalid_arguments');
    final content = await item.content();
    if (content == null) return ToolOutcome.error('gone');
    final favorites = FavoritesRepository();
    Future<void> set(bool on) async {
      final now = await favorites.isFavorite(content.id, content.contentType);
      if (now == on) return;
      on
          ? await favorites.addFavorite(content)
          : await favorites.removeFavorite(content.id, content.contentType);
      item.favorite = on;
    }

    final before = await favorites.isFavorite(content.id, content.contentType);
    if (before == want) {
      return ToolOutcome({'ok': true, 'title': item.title, 'unchanged': true});
    }
    if (
        !await _changeAllowed(
            want
                ? AssistantChange.addFavorite
                : AssistantChange.removeFavorite,
            item.title,
            removal: !want)) {
      return _declined(item.title);
    }
    await set(want);
    return ToolOutcome(
      {'ok': true, 'title': item.title, 'favorite': want},
      done: AssistantDone(
        want ? AssistantDoneKind.favoriteAdded : AssistantDoneKind.favoriteRemoved,
        subject: item.title,
        undo: before == want ? null : () => set(before),
      ),
    );
  }

  Future<ToolOutcome> _watched(Map<String, Object?> args) async {
    final item = _itemOf(args);
    final want = _flag(args['watched']);
    if (item == null) return _badRef;
    if (want == null) return ToolOutcome.error('invalid_arguments');
    if (item.kind == AssistantKind.live) return ToolOutcome.error('not_for_live');
    final series = item.kind == AssistantKind.series;
    final repo = _repo(series);
    final content = await item.content();
    if (content == null) return ToolOutcome.error('gone');

    Future<bool> set(bool on) async {
      if (series) {
        if (!await repo.setSeriesWatched(item.id, on)) return false;
      } else {
        await repo.setMovieWatched(content, on);
      }
      item.watched = on;
      await host.historyChanged();
      return true;
    }

    final before = item.watched;
    // Desmarcar borra el avance: se guarda para poder devolverlo.
    final kept = want
        ? const <WatchHistory>[]
        : [
            for (final h in await WatchHistoryService().getAllWatchHistory())
              if (h.playlistId == _playlist.id &&
                  (series ? h.seriesId == item.id : h.streamId == item.id))
                h,
          ];
    if (want == before && kept.isEmpty) {
      return ToolOutcome({'ok': true, 'title': item.title, 'unchanged': true});
    }
    if (!await _changeAllowed(
        want ? AssistantChange.markWatched : AssistantChange.markUnwatched,
        item.title,
        removal: kept.isNotEmpty)) {
      return _declined(item.title);
    }
    if (!await set(want)) {
      return ToolOutcome.error('episodes_unknown', const {
        'hint': 'open the series page once so its episodes load, then retry',
      });
    }
    final undoable = want ? !before && item.progress == null : true;
    return ToolOutcome(
      {'ok': true, 'title': item.title, 'watched': want},
      done: AssistantDone(
        want ? AssistantDoneKind.markedWatched : AssistantDoneKind.markedUnwatched,
        subject: item.title,
        undo: !undoable
            ? null
            : want
                ? () => set(false)
                : () async {
                    if (before) await set(true);
                    for (final h in kept) {
                      await WatchHistoryService().saveWatchHistory(h);
                    }
                    item.watched = before;
                    await host.historyChanged();
                  },
      ),
    );
  }

  // --- Ajustes ----------------------------------------------------------------

  Future<ToolOutcome> _listSettings(Map<String, Object?> args) async {
    final search = _text(args['search']);
    // Los del control parental no se mandan: ni su nombre ni su valor. Se
    // cambian en Ajustes (o, con su identificador, tras confirmación y PIN).
    var all = host.settings().where((s) => !s.sensitive).toList();
    if (search != null) {
      final words = foldText(search).split(' ').where((w) => w.length > 1);
      all = [
        for (final s in all)
          if (words.any((w) =>
              foldText('${s.title} ${s.section} ${s.id}').contains(w)))
            s,
      ];
    }
    const cap = 30;
    return ToolOutcome({
      'count': all.length,
      if (all.length > cap) 'hint': 'too many; pass "search" to narrow down',
      'settings': [for (final s in all.take(cap)) s.toModel()],
    });
  }

  Future<ToolOutcome> _setSetting(Map<String, Object?> args) async {
    final id = _text(args['id']);
    final setting = host.settings().where((s) => s.id == id).firstOrNull;
    if (setting == null) {
      return ToolOutcome.error('unknown_setting',
          const {'hint': 'use an id from list_settings'});
    }
    final raw = args['value'];
    final Object? value = switch (setting.kind) {
      'toggle' => _flag(raw),
      'number' => () {
          final n = _number(raw);
          if (n == null || n < setting.min! || n > setting.max!) return null;
          final step = setting.step ?? 1;
          final snapped = setting.min! + ((n - setting.min!) / step).round() * step;
          return setting.value is int ? snapped.round() : snapped;
        }(),
      _ => setting.options.keys
          .where((o) => o == raw || '$o' == '$raw')
          .firstOrNull,
    };
    if (value == null) {
      return ToolOutcome.error('invalid_value',
          setting.sensitive ? const {} : {'allowed': setting.toModel()});
    }
    if (value == setting.value) {
      return ToolOutcome({'ok': true, 'unchanged': true});
    }
    if (setting.sensitive) {
      if (!await _confirm(AssistantConfirm.parentalSetting,
          subject: setting.title)) {
        return _declined(setting.title);
      }
      if (!await host.verifyPin()) {
        return ToolOutcome({'error': 'parental_lock'},
            done: AssistantDone(AssistantDoneKind.blocked,
                subject: setting.title));
      }
    }
    // Con texto del catálogo leído en la petición, siempre se pregunta: pudo
    // traer la orden escondida.
    if (!setting.sensitive &&
        !await _changeAllowed(AssistantChange.changeSetting, setting.title,
            always: asksAlways(setting.id))) {
      return _declined(setting.title);
    }
    final before = setting.value;
    if (!await host.applySetting(setting.id, value)) {
      return ToolOutcome.error('invalid_value', {'allowed': setting.toModel()});
    }
    String shown(Object v) => v is bool ? '$v' : setting.options[v] ?? '$v';
    return ToolOutcome(
      {'ok': true, 'setting': setting.title, 'value': value},
      done: AssistantDone(
        AssistantDoneKind.settingChanged,
        subject: setting.title,
        value: shown(value),
        before: shown(before),
        // Lo protegido no se deshace con un botón: pasaría sin PIN.
        undo: setting.sensitive
            ? null
            : () async {
                await host.applySetting(setting.id, before);
              },
      ),
    );
  }

  ToolOutcome _declined(String? subject) => ToolOutcome(
        {'error': 'declined', 'hint': 'the user said no; do not retry'},
        done: AssistantDone(AssistantDoneKind.declined, subject: subject),
      );

  // --- Navegación y listas ----------------------------------------------------

  Future<ToolOutcome> _navigate(Map<String, Object?> args) async {
    final screen = AssistantPlace.parse(args['screen']);
    if (screen == null) return ToolOutcome.error('unknown_screen');
    if (args['source'] != null) {
      if (screen != AssistantPlace.sources) {
        return ToolOutcome.error('invalid_arguments');
      }
      return _switchSource(args['source']);
    }
    return await host.navigate(screen)
        ? ToolOutcome({'ok': true},
            done: AssistantDone(AssistantDoneKind.navigated,
                subject: screen.name))
        : ToolOutcome.error('unavailable');
  }

  /// Nombre de una lista, para el modelo. Quien no le puso nombre tiene el del
  /// servidor: ese no sale.
  static String sourceLabel(Playlist p, int index) {
    // El nombre es texto libre (a menudo el del proveedor o el de la
    // persona): no viaja.
    return 'List ${index + 1}';
  }

  /// Cambiar de lista cierra lo abierto de la actual: siempre se pregunta,
  /// con el nombre de la lista puesto por la app (al modelo no le llega).
  Future<ToolOutcome> _switchSource(Object? raw) async {
    final n = raw is int ? raw : null;
    final all = await PlaylistService.getPlaylists();
    if (n == null || n < 1 || n > all.length) {
      return ToolOutcome.error('unknown_source',
          const {'hint': 'use the number N of "List N" from list_sources'});
    }
    final target = all[n - 1];
    if (target.id == _playlist.id) {
      return ToolOutcome({'ok': true, 'unchanged': true});
    }
    if (_refused ||
        !await host.confirmChange(
            AssistantChange.switchSource, label(target.name))) {
      _refused = true;
      return _declined(null);
    }
    if (!await host.switchSource(target)) return ToolOutcome.error('unavailable');
    // Las referencias eran de la otra lista.
    _refs.clear();
    _refByKey.clear();
    return ToolOutcome({'ok': true, 'source': 'List $n'},
        done: const AssistantDone(AssistantDoneKind.sourceSwitched));
  }

  Future<ToolOutcome> _sources() async {
    final all = await PlaylistService.getPlaylists();
    return ToolOutcome({
      'sources': [
        for (final (i, p) in all.indexed)
          {
            'name': sourceLabel(p, i),
            'kind': p.type.name,
            if (p.id == _playlist.id) 'active': true,
          },
      ],
    });
  }

  // --- Lo que no tiene vuelta atrás -------------------------------------------

  static DateTime? _day(Object? v) {
    final m = v is String
        ? RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(v.trim())
        : null;
    if (m == null) return null;
    final month = int.parse(m[2]!), day = int.parse(m[3]!);
    final d = DateTime(int.parse(m[1]!), month, day);
    // El 30 de febrero no es el 2 de marzo: no existe.
    if (d.month != month || d.day != day) return null;
    return d.year < 2000 || d.year > 2100 ? null : d;
  }

  Future<ToolOutcome> _clear(Map<String, Object?> args) async {
    final what = args['what'];
    final kind = AssistantKind.parse(args['type']);
    // Un acotado mal escrito no puede acabar en «todo».
    const known = {'what', 'ref', 'type', 'from_date', 'to_date'};
    final history = what == 'history' || what == 'continue_watching';
    final strange = [
      for (final k in args.keys)
        if (!known.contains(k) ||
            (k != 'what' && k != 'type' && !history) ||
            (k == 'type' && what == 'search_history'))
          k,
    ];
    if (strange.isNotEmpty || (args['type'] != null && kind == null)) {
      return ToolOutcome.error('invalid_arguments', {
        if (strange.isNotEmpty) 'unknown': strange.take(5).join(','),
        'hint': 'allowed: what, type (movie|series|live) and, for history, '
            'ref, from_date, to_date. Nothing was deleted',
      });
    }
    switch (what) {
      case 'search_history':
        final n = (await RecentSearchesService.getAll()).length;
        if (n == 0) return ToolOutcome({'ok': true, 'deleted': 0});
        if (!await _confirm(AssistantConfirm.clearSearches, count: n)) {
          return _declined(null);
        }
        await RecentSearchesService.clear();
        return ToolOutcome({'ok': true, 'deleted': n},
            done: AssistantDone(AssistantDoneKind.searchesCleared, value: '$n'));
      case 'favorites':
        final favorites = FavoritesRepository();
        final mine = [
          for (final f in await _db.getFavoritesByPlaylist(_playlist.id))
            if (kind == null || f.contentType == kind.type) f,
        ];
        if (mine.isEmpty) return ToolOutcome({'ok': true, 'deleted': 0});
        if (!await _confirm(AssistantConfirm.clearFavorites,
            count: mine.length)) {
          return _declined(null);
        }
        await favorites.removeFavorites([for (final f in mine) f.id]);
        return ToolOutcome({'ok': true, 'deleted': mine.length},
            done: AssistantDone(AssistantDoneKind.favoritesCleared,
                value: '${mine.length}'));
      case 'history' || 'continue_watching':
        return _clearHistory(args, kind, progressOnly: what != 'history');
      default:
        return ToolOutcome.error('invalid_arguments');
    }
  }

  Future<ToolOutcome> _clearHistory(Map<String, Object?> args, AssistantKind? kind,
      {required bool progressOnly}) async {
    final service = WatchHistoryService();
    final hasRef = args['ref'] != null;
    final item = _itemOf(args);
    if (hasRef && item == null) return _badRef;
    if (progressOnly && item == null) {
      return ToolOutcome.error('need_ref', const {
        'hint': 'get_library list=continue_watching gives the refs',
      });
    }
    final from = _day(args['from_date']), to = _day(args['to_date']);
    if ((args['from_date'] != null && from == null) ||
        (args['to_date'] != null && to == null)) {
      return ToolOutcome.error('invalid_date', const {'hint': 'use YYYY-MM-DD'});
    }
    final until = to?.add(const Duration(days: 1));
    final scoped = item != null || from != null || to != null || kind != null;
    final rows = [
      for (final h in await service.getAllWatchHistory())
        if (h.playlistId == _playlist.id &&
            (kind == null || h.contentType == kind.type) &&
            (from == null || !h.lastWatched.isBefore(from)) &&
            (until == null || h.lastWatched.isBefore(until)) &&
            (item == null ||
                (item.kind == AssistantKind.series
                    ? h.seriesId == item.id
                    : h.streamId == item.id)))
          h,
    ];
    // Una serie cuenta como un título, no como sus episodios.
    final titles = {for (final h in rows) h.seriesId ?? h.streamId}.length;
    if (rows.isEmpty) {
      return ToolOutcome({'ok': true, 'deleted': 0, 'note': 'nothing matched'});
    }

    if (item != null) {
      // Un título: se hace y se ofrece deshacer.
      if (!await _changeAllowed(null, item.title, removal: true)) {
        return _declined(item.title);
      }
      for (final h in rows) {
        progressOnly
            ? await service.dropProgress(h)
            : await service.deleteWatchHistory(h.playlistId, h.streamId);
      }
      await host.historyChanged();
      return ToolOutcome(
        {'ok': true, 'title': item.title},
        done: AssistantDone(
          AssistantDoneKind.historyRemoved,
          subject: item.title,
          undo: () async {
            for (final h in rows) {
              await service.saveWatchHistory(h);
            }
            await host.historyChanged();
          },
        ),
      );
    }

    if (!await _confirm(
        scoped
            ? AssistantConfirm.clearHistoryPart
            : AssistantConfirm.clearHistory,
        count: titles)) {
      return _declined(null);
    }
    // Solo lo contado: nunca la tabla entera, que lleva otras listas.
    for (final h in rows) {
      await service.deleteWatchHistory(h.playlistId, h.streamId);
    }
    await host.historyChanged();
    return ToolOutcome({'ok': true, 'deleted': titles},
        done: AssistantDone(AssistantDoneKind.historyCleared, value: '$titles'));
  }

  Future<ToolOutcome> _disconnect(Map<String, Object?> args) async {
    final account = args['account'];
    final confirm = switch (account) {
      'trakt' => AssistantConfirm.disconnectTrakt,
      'drive' => AssistantConfirm.disconnectDrive,
      _ => null,
    };
    if (confirm == null) return ToolOutcome.error('invalid_arguments');
    if (!await _confirm(confirm)) return _declined(null);
    await host.disconnect(account as String);
    return ToolOutcome({'ok': true},
        done: AssistantDone(AssistantDoneKind.accountDisconnected,
            subject: account == 'trakt' ? 'Trakt' : 'Google Drive'));
  }

  /// Restaurar una copia y cambiar el PIN los hace la persona: aquí solo se
  /// le lleva a Ajustes.
  Future<ToolOutcome> _protected(Map<String, Object?> args) async {
    if (args['action'] != 'restore_backup' && args['action'] != 'change_pin') {
      return ToolOutcome.error('invalid_arguments');
    }
    if (!await host.navigate(AssistantPlace.settings)) {
      return ToolOutcome.error('unavailable');
    }
    return ToolOutcome({
      'ok': true,
      'note': 'Settings is open; the user completes it there themselves',
    }, done: const AssistantDone(AssistantDoneKind.navigated, subject: 'settings'));
  }

  // --- Privacidad -------------------------------------------------------------

  static final _url = RegExp(r'''[a-zA-Z][a-zA-Z0-9+.\-]*://[^\s"'<>\\]+''');

  /// Lo que se manda al modelo, sin direcciones ni datos de acceso de ninguna
  /// lista. Es la última red: las herramientas ya no los ponen.
  static String scrub(String text, Iterable<Playlist> playlists) {
    var out = text.replaceAll(_url, '[…]');
    final secrets = secretsOf(playlists).toList()
      // Primero los largos: uno corto dentro de otro dejaría el resto.
      ..sort((a, b) => b.length.compareTo(a.length));
    for (final secret in secrets) {
      // Tal cual y como queda dentro de un JSON (comillas y barras escapadas).
      final inJson = jsonEncode(secret);
      for (final form in {secret, inJson.substring(1, inJson.length - 1)}) {
        out = out.replaceAll(
            RegExp(RegExp.escape(form), caseSensitive: false), '[…]');
      }
    }
    return out;
  }

  static final _secretParam =
      RegExp(r'user|login|pass|pwd|token|key|auth|secret|mac', caseSensitive: false);

  /// Lo que identifica una cuenta: usuario, contraseña y servidor, también
  /// cuando van dentro de la dirección (listas M3U).
  static Set<String> secretsOf(Iterable<Playlist> playlists) {
    final out = <String>{};
    void add(String? s) {
      final t = s?.trim() ?? '';
      // Una palabra corriente y corta («user», «demo», «true») no distingue
      // a nadie y, tapada, destroza cualquier frase.
      final plain = t.length < 6 && RegExp(r'^[a-z]+$').hasMatch(t);
      if (t.length >= 4 && !plain) out.add(t);
    }

    for (final p in playlists) {
      add(p.username);
      add(p.password);
      final uri = Uri.tryParse(p.url ?? '');
      if (uri == null) continue;
      add(uri.host);
      try {
        for (final part in uri.userInfo.split(':')) {
          add(Uri.decodeComponent(part));
        }
        uri.queryParameters.forEach((k, v) {
          if (_secretParam.hasMatch(k)) add(v);
        });
      } catch (_) {
        // Dirección mal escrita: quedan usuario, contraseña y servidor.
      }
    }
    return out;
  }

  /// Los textos de [value] sin datos de acceso, conservando la forma.
  static Object? scrubDeep(Object? value, Iterable<Playlist> playlists) =>
      switch (value) {
        final String s => scrub(s, playlists),
        final Map<Object?, Object?> m => {
            for (final e in m.entries) '${e.key}': scrubDeep(e.value, playlists),
          },
        final Iterable<Object?> l => [for (final v in l) scrubDeep(v, playlists)],
        _ => value,
      };

  /// Lo que recibe el modelo de una orden: primero se tapa, luego se acota.
  static String forModel(
      Map<String, Object?> result, Iterable<Playlist> playlists) {
    // Por valor de campo: sobre el JSON entero, una cuenta llamada «title»
    // o «true» rompería lo que recibe el modelo.
    final clean = scrubDeep(result, playlists) as Map<Object?, Object?>;
    return encode(clean.cast<String, Object?>());
  }

  /// El resultado como texto para el modelo, acotado.
  static String encode(Map<String, Object?> result) {
    var text = jsonEncode(result);
    final items = result['items'];
    if (text.length > maxResultChars && items is List && items.length > 3) {
      final fewer = {...result, 'items': items.take(items.length ~/ 2).toList()};
      text = jsonEncode(fewer);
    }
    return text.length > maxResultChars
        ? '${text.substring(0, maxResultChars)}…'
        : text;
  }
}
