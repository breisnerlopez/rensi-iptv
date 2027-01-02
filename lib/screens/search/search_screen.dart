import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/assistant/assistant_screen.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/services/live/live_zap_queue.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/global_search_result.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/tmdb_search_result.dart';
import 'package:rensi_iptv/redesign/search_detail_sheet.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/screens/search/search_cards.dart';
import 'package:rensi_iptv/screens/search/search_focus.dart';
import 'package:rensi_iptv/screens/search/search_keyboard.dart';
import 'package:rensi_iptv/screens/search/search_listening.dart';
import 'package:rensi_iptv/screens/search/search_model.dart';
import 'package:rensi_iptv/screens/search/search_results.dart';
import 'package:rensi_iptv/screens/search/tmdb_key_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/commands/areas/text_commands.dart';
import 'package:rensi_iptv/services/voice_search_service.dart';
import 'package:rensi_iptv/widgets/cast/handoff_notice.dart';
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart' show handoffName;

/// Buscar, a pantalla completa.
///
/// TV: teclado propio a la izquierda y resultados a la derecha, que cambian con
/// cada letra. Teléfono y tableta: campo con el teclado del sistema y rejilla.
///
/// ATRÁS sale de la capa de arriba: el campo en edición, luego la filmografía o
/// el género en que se haya entrado, y luego la búsqueda.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    super.key,
    required this.onOpen,
    this.initialPerson,
    this.initialQuery,
    this.startWithVoice = false,
  });

  /// Abre la ficha o el canal. Puede devolver un `Future` que termine al volver.
  final void Function(ContentItem) onOpen;

  /// Abre directamente la filmografía de esta persona.
  final TmdbPerson? initialPerson;

  /// Empieza con esto escrito (Asistente, «Buscar por nombre»).
  final String? initialQuery;

  /// Empieza escuchando (botón de búsqueda por voz del mando).
  final bool startWithVoice;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

@visibleForTesting
void voiceReasonsForgotten() => _SearchScreenState._explained.clear();

class _SearchScreenState extends State<SearchScreen>
    with WidgetsBindingObserver
    implements SearchActions {
  final SearchModel _model = SearchModel();
  final TextEditingController _text = TextEditingController();
  final FocusNode _field = FocusNode(debugLabel: 'buscar:campo');
  final ScrollController _scroll = ScrollController();

  final FocusNode _keyboardColumn = FocusNode(debugLabel: 'buscar:teclado');
  final FocusNode _resultsColumn = FocusNode(debugLabel: 'buscar:resultados');

  /// Último elemento enfocado de cada columna: cruzar y volver no pierde sitio.
  FocusNode? _lastKey;
  FocusNode? _lastResult;

  /// Se salió de los resultados a propósito. Si no, y el foco aparece en una
  /// tecla, es que Flutter lo devolvió allí al desaparecer la tarjeta.
  bool _leftResults = true;

  /// Tarjeta del último resultado enfocado, para reencontrarla si la lista se
  /// rehace debajo.
  Key? _lastResultKey;

  /// Se llegó al filtro actual con «Ver todo».
  bool _fromSeeAll = false;

  final ValueNotifier<Object?> _focused = ValueNotifier(null);
  final ValueNotifier<Duration?> _focusedDuration = ValueNotifier(null);
  Timer? _durationTimer;

  bool _voiceAvailable = false;
  bool _voiceBusy = false;

  /// Recién cerrado un dictado: el OK que se le estaba dando a la pantalla de
  /// Google no debe abrir otro ni el primer resultado.
  Timer? _voiceEcho;
  static const _voiceEchoTime = Duration(milliseconds: 600);

  /// El foco va camino de los resultados de lo que se acaba de dictar.
  bool _voiceLanding = false;

  /// La tecla Voz no admite otra pulsación: se está escuchando, o lo dictado
  /// aún no tiene resultados. Otro dictado los taparía.
  bool get _voiceHeld =>
      _voiceBusy ||
      (_voiceEcho?.isActive ?? false) ||
      (_voiceLanding && _goToResults);
  StreamSubscription<String>? _injected;

  /// TV: se está escribiendo con el teclado del sistema.
  bool _editing = false;

  /// Al llegar los resultados, llevar el foco al primero (tras dictar o al
  /// terminar con el teclado del sistema).
  bool _goToResults = false;

  /// De qué tarjeta se entró a una filmografía, para volver a ella.
  Key? _drillOrigin;

  /// Se llegó aquí directamente a una filmografía: ATRÁS vuelve a la ficha.
  bool _enteredByPerson = false;

  /// La lista activa al abrir. Reproducir algo de otra fuente no la cambia.
  final Playlist? _activePlaylist = AppState.currentPlaylist;
  Playlist? _borrowedPlaylist;

  String _shownQuery = '';

  bool get _isTv => RensiFormFactor.of(context).isTv;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _model.addListener(_onModel);
    _field.addListener(_onFieldFocus);
    _probeVoice();
    _injected = voiceSearchService.injected.listen(_useDictation);
    voiceSearchService.searchOnTop = _isOnTop;
    _enteredByPerson = widget.initialPerson != null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_model.start());
      final person = widget.initialPerson;
      final query = widget.initialQuery?.trim() ?? '';
      if (person != null) {
        openDrill(SearchDrill.person(person), const ValueKey('inicial'));
      } else if (query.isNotEmpty) {
        _setQuery(query);
        _typed = false;
        _goToResults = _isTv;
      }
      if (widget.startWithVoice) unawaited(_startVoice());
      _started = true;
      if (_routeIsCurrent) _offerRemoteText();
    });
  }

  bool _started = false;

  void _withdrawRemoteText() {
    final handle = _remoteText;
    if (handle == null) return;
    _remoteText = null;
    RemoteTextTargets.remove(handle);
  }

  Object? _remoteText;

  /// En la TV el texto se compone con el teclado en pantalla, sin campo real:
  /// se apunta para que el móvil conectado pueda escribir aquí.
  void _offerRemoteText() {
    if (!_isTv || _remoteText != null) return;
    _remoteText = RemoteTextTargets.push(RemoteTextTarget(
      identity: this,
      kind: RemoteTextKind.search,
      // Lo buscado no es secreto: el móvil ve lo que se va escribiendo.
      echo: true,
      label: context.loc.search,
      read: () => _model.query,
      write: (value, {required from}) {
        if (!mounted) return;
        _setQuery(value);
        if (from.isNotEmpty) {
          AppHandoffNotices.instance.info(
              (c) => c.loc.env_phone_typing(handoffName(from)));
        }
      },
      submit: () {
        if (mounted) _enterResults();
      },
    ));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _model.locale = Localizations.localeOf(context);
    // Con otra pantalla encima, lo que escriba el móvil no debe caer en esta
    // búsqueda que ya no se ve: se retira y se vuelve a apuntar al volver.
    if (ModalRoute.isCurrentOf(context) ?? true) {
      if (_started) _offerRemoteText();
    } else {
      _withdrawRemoteText();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // El reconocedor puede haberse instalado o activado entretanto.
    if (state == AppLifecycleState.resumed && !_voiceBusy) _probeVoice();
    if (state == AppLifecycleState.paused) voiceSearchService.stopListening();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _withdrawRemoteText();
    _injected?.cancel();
    if (voiceSearchService.searchOnTop == _isOnTop) {
      voiceSearchService.searchOnTop = null;
    }
    _durationTimer?.cancel();
    _voiceEcho?.cancel();
    // Fuera de este fotograma: avisa a quien esté pintando la escucha.
    if (_voiceBusy) scheduleMicrotask(voiceSearchService.stopListening);
    _model
      ..removeListener(_onModel)
      ..dispose();
    _text.dispose();
    _field.dispose();
    _scroll.dispose();
    _keyboardColumn.dispose();
    _resultsColumn.dispose();
    _focused.dispose();
    _focusedDuration.dispose();
    _returnPlaylist();
    super.dispose();
  }

  /// Quien se va a los resultados deja de editar: ATRÁS no debe gastarse en
  /// cerrar un campo que ya no se está usando.
  void _onFieldFocus() {
    if (_editing && !_field.hasFocus && _resultsColumn.hasFocus) {
      setState(() => _editing = false);
    }
  }

  // --- Reaccionar al modelo ---------------------------------------------------

  void _onModel() {
    if (!mounted) return;
    // El móvil conectado ve lo que se escribe aquí con el mando.
    if (_remoteText != null) RemoteTextTargets.notifyChanged();
    final hadFocus = _resultsColumn.hasFocus;
    final focused = FocusManager.instance.primaryFocus;
    final spot = hadFocus && focused?.context != null ? focused!.rect : null;
    final key = _lastResultKey;
    if (_shownQuery != _model.answeredQuery) {
      _shownQuery = _model.answeredQuery;
      _lastResult = null;
      _lastResultKey = null;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
    setState(() {});
    if (!_isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_goToResults) {
        _tryGoToResults();
      } else if (hadFocus) {
        // En una microtarea: si en este mismo fotograma se acaba de pedir el
        // foco para una tarjeta, todavía no consta.
        scheduleMicrotask(() => _rescueFocus(key, spot));
      }
    });
  }

  /// La tarjeta enfocada desapareció (cambió el catálogo, llegó TMDb, se quitó
  /// un reciente): se vuelve a la misma si sigue ahí; si no, a la más cercana.
  void _rescueFocus(Key? key, Rect? spot) {
    if (!mounted ||
        _resultsColumn.hasFocus ||
        _leftResults ||
        !_routeIsCurrent) {
      return;
    }
    final target = (key == null
            ? null
            : SearchColumn.withKey(_resultsColumn, key)) ??
        (spot == null ? null : SearchColumn.nearestResult(_resultsColumn, spot));
    if (target != null) {
      target.requestFocus();
    } else if (!_enterResults()) {
      _focusKeyboard();
    }
  }

  bool _isOnTop() => mounted && _routeIsCurrent;

  bool get _routeIsCurrent => ModalRoute.of(context)?.isCurrent ?? true;

  void _tryGoToResults() {
    if (!_goToResults || !_routeIsCurrent) return;
    if (_voiceEcho?.isActive ?? false) return; // lo repite él al acabar
    final first = SearchColumn.firstResult(_resultsColumn);
    final drill = _model.drill != null;
    final waiting = drill
        ? _model.listing == null
        : !_model.localSettled || (first == null && _model.remotePending);
    if (waiting) return;
    _goToResults = false;
    if (_voiceLanding) setState(() => _voiceLanding = false);
    if (first != null) {
      first.requestFocus();
    } else if (!_enterResults()) {
      _focusKeyboard();
    }
  }

  // --- Escribir --------------------------------------------------------------

  /// Lo buscado se escribió aquí; no llegó puesto desde otra pantalla.
  bool _typed = false;

  void _setQuery(String value) {
    voiceSearchService.stopListening(); // quien escribe ya no dicta
    _typed = true;
    if (_text.text != value) {
      _text.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    }
    _enteredByPerson = false;
    _model.setQuery(value);
  }

  void _append(String text) => _setQuery(_model.query + text);

  void _backspace() {
    final runes = _model.query.runes.toList();
    if (runes.isEmpty) return;
    _setQuery(String.fromCharCodes(runes..removeLast()));
  }

  void _editWithSystemKeyboard() {
    voiceSearchService.stopListening();
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _field.requestFocus();
    });
  }

  void _stopEditing({required bool goToResults}) {
    if (!_editing) return;
    setState(() => _editing = false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusKeyboard();
      if (goToResults) {
        _goToResults = true;
        _tryGoToResults();
      }
    });
  }

  /// Teclas de un teclado físico, de la app Google TV del teléfono o de los
  /// dígitos de otros mandos: escriben aunque el foco esté en una tecla.
  KeyEventResult _onRootKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event is KeyDownEvent && _goToResults) {
      _goToResults = false;
      if (_voiceLanding) setState(() => _voiceLanding = false);
    }
    if (_editing || !_isTv) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      _backspace();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.mediaPlay) {
      if (event is KeyDownEvent && _keyboardColumn.hasFocus) _enterResults();
      return KeyEventResult.handled;
    }
    final ch = event.character;
    if (ch != null && _printable.hasMatch(ch)) {
      _append(ch);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static final RegExp _printable = RegExp(r'^[\p{L}\p{N}\p{P} ]$', unicode: true);

  // --- Voz -------------------------------------------------------------------

  Future<void> _probeVoice() async {
    final available =
        await voiceSearchService.listenState() != ListenState.none ||
            await voiceSearchService.isAvailable();
    if (mounted && available != _voiceAvailable) {
      setState(() => _voiceAvailable = available);
    }
  }

  Future<void> _startVoice() async {
    if (_voiceHeld) return;
    setState(() => _voiceBusy = true);
    if (_isTv) {
      // Con la tecla de voz del mando el foco podía estar en una letra, y un OK
      // la escribiría en mitad del dictado.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_routeIsCurrent) return;
        SearchColumn.withKey(
                _keyboardColumn, const ValueKey('f:buscar:voz'))
            ?.requestFocus();
      });
    }
    final VoiceResult? result;
    try {
      if (_field.hasFocus || _editing) await _closeSystemKeyboard();
      result = mounted ? await _dictate() : null;
    } finally {
      if (mounted) setState(() => _voiceBusy = false);
    }
    if (!mounted || result == null) return;
    setState(() => _voiceLanding =
        _isTv && result!.outcome == VoiceOutcome.recognized);
    switch (result.outcome) {
      case VoiceOutcome.recognized:
        _useDictation(result.text!);
      case VoiceOutcome.cancelled:
        // Google también vuelve así cuando no oye nada: callar parecería que
        // la tecla no funciona.
        if (_routeIsCurrent) {
          RensiToast.show(context, context.loc.nav_voice_empty);
        }
      case VoiceOutcome.nothingHeard:
        RensiToast.show(context, context.loc.bus_voice_nothing);
      case VoiceOutcome.offline:
        RensiToast.show(context, context.loc.bus_voice_offline, isError: true);
      case VoiceOutcome.failed:
        RensiToast.show(context, context.loc.bus_voice_failed, isError: true);
    }
  }

  /// Antes de escuchar: el teclado del sistema tiene su propio micrófono y
  /// escribiría en el campo por detrás.
  Future<void> _closeSystemKeyboard() async {
    _field.unfocus();
    _stopEditing(goToResults: false);
    WidgetsBinding.instance.ensureVisualUpdate();
    await WidgetsBinding.instance.endOfFrame;
  }

  /// Por qué se ha usado ya la pantalla del sistema. Se explica una vez por
  /// motivo; después lo recuerda el texto que enseña esa pantalla.
  static final Set<String> _explained = {};

  /// Escucha aquí mismo. Sin servicio de voz, sin permiso o si falla, abre la
  /// pantalla de dictado del sistema y dice por qué. Null si no hay nada que
  /// decir.
  Future<VoiceResult?> _dictate() async {
    final service = voiceSearchService;
    final l = context.loc;
    final tag = _speechTag(Localizations.localeOf(context));
    var state = await service.listenState();
    final system = await service.isAvailable();
    if (!mounted) return null;

    var chosen = false;
    if (state == ListenState.ask) {
      final go = await _askVoice(l.nav_voice_mic_title, l.nav_voice_mic_body, [
        (l.nav_voice_mic_allow, true),
        (system ? l.nav_voice_use_system : l.nav_voice_mic_later, false),
      ]);
      if (go == null || !mounted) return null;
      if (go) {
        state = await service.askMicrophone()
            ? ListenState.granted
            : ListenState.denied;
        if (!mounted) return null;
      } else if (system) {
        chosen = true;
      } else {
        return null;
      }
    }

    if (state == ListenState.granted) {
      final heard = await service.listen(localeTag: tag);
      if (!mounted || heard.outcome == VoiceOutcome.cancelled) return null;
      if (heard.outcome != VoiceOutcome.failed) return heard;
    }

    final denied = state == ListenState.denied;
    if (!system) {
      if (!denied) return const VoiceResult(VoiceOutcome.failed);
      RensiToast.show(context, l.nav_voice_mic_denied, isError: true);
      return null;
    }
    final why = switch (state) {
      ListenState.denied => l.nav_voice_system_denied,
      ListenState.granted => l.nav_voice_system_failed,
      _ => null,
    };
    if (why != null && !chosen && _explained.add(state.name)) {
      final go = await _askVoice(l.nav_voice_mic_title,
          denied ? '$why ${l.nav_voice_system_fix}' : why,
          [(l.nav_voice_use_system, true)]);
      if (go == null || !mounted) return null;
    }
    final result = await service.dictate(
      localeTag: tag,
      prompt: why ?? l.search_placeholder,
    );
    _voiceEcho = Timer(_voiceEchoTime, () {
      if (!mounted) return;
      setState(() {});
      _tryGoToResults();
    });
    return result;
  }

  /// Null si se cierra con ATRÁS: no se hace nada.
  Future<bool?> _askVoice(
          String title, String message, List<(String, bool)> options) =>
      remoteNavigable(context, () => showRensiDialog<bool>(
        context,
        title: title,
        message: message,
        actions: [
          for (final (i, (label, value)) in options.indexed)
            RensiDialogAction(
              label: label,
              value: value,
              autofocus: i == 0,
              style:
                  i == 0 ? RensiButtonStyle.primary : RensiButtonStyle.secondary,
            ),
        ],
      ));

  /// La app sabe el idioma pero no el país; el reconocedor acierta más con el
  /// acento del equipo («es-PE» en vez de «es»).
  String _speechTag(Locale locale) {
    if (locale.countryCode != null) return locale.toLanguageTag();
    for (final device in WidgetsBinding.instance.platformDispatcher.locales) {
      if (device.languageCode == locale.languageCode &&
          device.countryCode != null) {
        return '${device.languageCode}-${device.countryCode}';
      }
    }
    return locale.languageCode;
  }

  void _useDictation(String text) {
    if (!mounted) return;
    if (_editing) _stopEditing(goToResults: false);
    _setQuery(text);
    _model.searchNow();
    _model.rememberIfFound(text);
    if (_isTv) {
      _goToResults = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tryGoToResults();
      });
      // Repetir la misma frase no cambia nada y no pediría fotograma.
      WidgetsBinding.instance.ensureVisualUpdate();
    } else {
      _field.unfocus();
    }
  }

  // --- Foco ------------------------------------------------------------------

  bool _usable(FocusNode? node, FocusNode column) =>
      node != null &&
      node.context != null &&
      node.canRequestFocus &&
      node.ancestors.contains(column);

  /// Va a los resultados: al último visitado o al primero. Falso si no hay nada.
  bool _enterResults() {
    final target = _usable(_lastResult, _resultsColumn)
        ? _lastResult
        : SearchColumn.firstResult(_resultsColumn) ??
            SearchColumn.focusables(_resultsColumn)
                .where((n) => !_isFilter(n))
                .firstOrNull ??
            SearchColumn.focusables(_resultsColumn).firstOrNull;
    target?.requestFocus();
    return target != null;
  }

  bool _isFilter(FocusNode n) =>
      n.context?.findAncestorWidgetOfExactType<_FilterBar>() != null;

  void _focusKeyboard() {
    _leftResults = true;
    final target = _usable(_lastKey, _keyboardColumn)
        ? _lastKey
        : SearchColumn.focusables(_keyboardColumn).firstOrNull;
    target?.requestFocus();
  }

  @override
  void focusItem(Object? item, bool focused) {
    if (!focused) {
      if (identical(_focused.value, item)) _focused.value = null;
      return;
    }
    _focused.value = item;
    _focusedDuration.value = null;
    _durationTimer?.cancel();
    if (item is! LocalContentMatch) return;
    _durationTimer = Timer(const Duration(milliseconds: 200), () async {
      final known = await SearchRepository.instance.knownDuration(item);
      if (mounted && identical(_focused.value, item)) {
        _focusedDuration.value = known;
      }
    });
  }

  // --- Acciones --------------------------------------------------------------

  /// Apunta el estado global a la lista de origen y abre, en el mismo turno:
  /// `navigateByContentType` lee la lista activa al construir la ruta.
  @override
  void openLocal(LocalContentMatch match) {
    unawaited(_model.remember());
    _field.unfocus();
    _model.service.openLocalMatch(match);
    _borrowedPlaylist = match.playlist;
    if (match.content.contentType == ContentType.liveStream) {
      // CH± recorre los resultados, no la categoría del canal.
      LiveZapQueue.openingFromChannels([
        for (final m in _model.section(ContentType.liveStream).items)
          (m.playlist, m.content.m3uItem?.id ?? m.content.id),
      ]);
    }
    // Las pantallas pasan `(it) => navigateByContentType(…)`: el tipo dice
    // `void`, pero el valor es el futuro que termina al volver.
    final Object? opened = (widget.onOpen as dynamic)(match.content);
    if (opened is Future) {
      unawaited(opened.whenComplete(() {
        LiveZapQueue.openingFrom(null);
        if (mounted) _returnPlaylist();
      }));
    }
  }

  /// Devuelve la lista activa de antes de abrir algo de otra fuente. No toca
  /// nada si entretanto alguien eligió otra.
  void _returnPlaylist() {
    final borrowed = _borrowedPlaylist;
    final active = _activePlaylist;
    _borrowedPlaylist = null;
    if (borrowed == null || active == null || borrowed.id == active.id) return;
    final now = AppState.currentPlaylist;
    // Con el zapeo se puede haber pasado a un canal de otra de las listas.
    if (now == null ||
        now.id != borrowed.id &&
            !(LiveZapQueue.current?.reaches(now) ?? false)) {
      return;
    }
    _model.service.repointTo(active);
  }

  @override
  void openResult(GlobalSearchResult result) {
    if (result.localMatches.length == 1) {
      openLocal(result.localMatches.single);
      return;
    }
    unawaited(_model.remember());
    SearchDetailSheet.show(
      context,
      result: result,
      service: _model.service,
      onPlayLocal: openLocal,
      onToggleWishlist: () => _toggle(result),
      onActorTap: (credit) => openDrill(
        SearchDrill.person(TmdbPerson(
          id: credit.id,
          name: credit.name,
          profilePath: credit.profilePath,
        )),
        ValueKey('tm:${result.tmdb.id}|${result.tmdb.mediaType.name}'),
      ),
    );
  }

  Future<bool> _toggle(GlobalSearchResult result) async {
    final saved = await _model.toggleWishlist(result.tmdb);
    if (saved != null) return saved;
    if (mounted) {
      RensiToast.show(context, context.loc.search_tmdb_error, isError: true);
    }
    return result.isWishlisted;
  }

  @override
  void toggleSaved(GlobalSearchResult result) async {
    final before = result.isWishlisted;
    final saved = await _toggle(result);
    if (!mounted || saved == before) return;
    RensiToast.show(
      context,
      saved
          ? context.loc.search_saved_confirm
          : context.loc.search_removed_confirm,
      icon: RensiIcons.check,
    );
  }

  @override
  void openDrill(SearchDrill drill, Key origin) {
    if (_model.query.trim().isNotEmpty) unawaited(_model.remember());
    _drillOrigin = origin;
    _field.unfocus();
    _lastResultKey = null;
    _goToResults = _isTv;
    unawaited(_model.openDrill(drill));
    if (_scroll.hasClients) _scroll.jumpTo(0);
    if (!_isTv) return;
    // Mientras carga, el foco espera en «Volver»; al llegar, al primer título.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_goToResults) return;
      SearchColumn.withKey(
              _resultsColumn, const ValueKey('f:buscar:volver'))
          ?.requestFocus();
      _tryGoToResults();
    });
  }

  @override
  void closeDrill() {
    if (_enteredByPerson) {
      Navigator.of(context).maybePop();
      return;
    }
    _goToResults = false;
    final origin = _drillOrigin;
    _drillOrigin = null;
    _model.closeDrill();
    if (!_isTv || origin == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final back = SearchColumn.withKey(_resultsColumn, origin);
      if (back != null) {
        back.requestFocus();
      } else if (!_enterResults()) {
        _focusKeyboard();
      }
    });
  }

  @override
  void useRecent(String query) {
    _setQuery(query);
    unawaited(_model.remember(query));
    if (_isTv) _goToResults = true;
    _field.unfocus();
  }

  @override
  void clearQuery() {
    _setQuery('');
    if (_isTv) {
      _focusKeyboard();
    } else {
      _field.requestFocus();
    }
  }

  @override
  void forgetAll() async {
    final sure = await showRensiDialog<bool>(
      context,
      title: context.loc.search_clear_history,
      message: context.loc.search_clear_history_confirm,
      actions: [
        RensiDialogAction(label: context.loc.dis_cancel, value: false),
        RensiDialogAction(
          label: context.loc.bus_recent_clear,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (sure == true && mounted) await _model.forgetAll();
  }

  @override
  void showAllOf(SearchFilter filter) {
    showFilter(filter);
    setState(() => _fromSeeAll = true);
  }

  @override
  void showFilter(SearchFilter filter) {
    _fromSeeAll = false;
    _enteredByPerson = false;
    _model.setFilter(filter);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// La clave de TMDb se pide aquí mismo: en Ajustes había que buscarla entre
  /// treinta opciones.
  @override
  void openSettings() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const TmdbKeyScreen()),
    );
    if (saved == true && mounted) _model.retry();
  }

  Future<void> _chooseSource() async {
    final picked = await remoteNavigable(context, () => showRensiChoice<String>(
      context,
      title: context.loc.bus_sources_all,
      current: _model.source?.id ?? '',
      options: [
        ('', context.loc.bus_sources_all),
        for (final p in _model.sources) (p.id, p.name),
      ],
    ));
    if (picked == null || !mounted) return;
    _model.setSource(
        _model.sources.where((p) => p.id == picked).firstOrNull);
  }

  // --- Interfaz --------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final drillIsRoute = _enteredByPerson && _model.drill != null;
    return ValueListenableBuilder(
      valueListenable: voiceSearchService.listening,
      builder: (context, heard, _) =>
          _page(context, drillIsRoute, _voiceBusy ? heard : null),
    );
  }

  Widget _page(
      BuildContext context, bool drillIsRoute, VoiceListening? heard) {
    return PopScope(
      canPop: heard == null &&
          !_editing &&
          !_keepsQuery &&
          !_backToAll &&
          (_model.drill == null || drillIsRoute),
      onPopInvokedWithResult: (popped, _) {
        if (popped) {
          _returnPlaylist();
        } else if (heard != null) {
          voiceSearchService.stopListening();
        } else if (_editing) {
          _stopEditing(goToResults: false);
        } else if (_model.drill == null && _backToAll) {
          showFilter(SearchFilter.all);
        } else if (_model.drill == null && _keepsQuery) {
          // Con el mando, escribir cuesta: ATRÁS vuelve antes a lo escrito.
          if (_resultsColumn.hasFocus) {
            _focusKeyboard();
          } else {
            Navigator.of(context).pop();
          }
        } else {
          closeDrill();
        }
      },
      child: RemoteActionScope(
        onlyWithFocus: true,
        actions: {
          RensiAction.voiceSearch: (_) {
            unawaited(_startVoice());
            return true;
          },
        },
        child: _root(context, heard),
      ),
    );
  }

  Widget _root(BuildContext context, VoiceListening? heard) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onRootKey,
        child: RensiScreen(
          child: Builder(
            builder: (context) => 
                _isTv ? _tv(context, heard) : _touch(context, heard),
          ),
        ),
      );

  /// TV, con algo escrito: ATRÁS desde los resultados va al teclado.
  bool get _keepsQuery => _isTv && _typed && _model.query.trim().isNotEmpty;

  bool get _backToAll => _fromSeeAll && _model.onlyType != null;

  bool get _isGrid =>
      _model.drill != null ||
      _model.filter == SearchFilter.wishlist ||
      (_model.onlyType != null && _model.query.trim().isNotEmpty);

  Widget _results(double width) => SearchResultsView(
        model: _model,
        actions: this,
        focused: _focused,
        focusedDuration: _focusedDuration,
        width: width,
        scroll: _scroll,
      );

  Widget _filters({required double start, required double end}) => _FilterBar(
        current: _model.filter,
        source: _model.source?.name,
        onSource: _model.sources.length > 1 && _model.isTextFilter
            ? _chooseSource
            : null,
        onFilter: showFilter,
        start: start,
        end: end,
      );

  Widget _tv(BuildContext context, VoiceListening? heard) {
    final m = RensiMetrics.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: m.marginH),
        SearchColumn(
          node: _keyboardColumn,
          crossing: rtl ? TraversalDirection.left : TraversalDirection.right,
          onCross: _enterResults,
          child: _RememberFocus(
            onFocus: (n) => _lastKey = n,
            child: Padding(
              padding: EdgeInsets.only(top: m.marginV),
              // Con el texto al 130 % la columna no cabe entera: se desplaza.
              child: SingleChildScrollView(
                padding: EdgeInsets.only(bottom: m.marginV),
                child: SearchKeyboard(
                  query: heard?.text ?? _model.query,
                  onKey: (c) => _append(c.toLowerCase()),
                  onBackspace: _backspace,
                  onClear: () => _setQuery(''),
                  onVoice: _voiceAvailable && !_voiceHeld ? _startVoice : null,
                  voiceBusy: _voiceHeld,
                  onSystemKeyboard: _editWithSystemKeyboard,
                  onResults: _enterResults,
                  onAssistant: AssistantSettings.instance.enabled.value
                      ? () => openAssistant(context, request: _model.query)
                      : null,
                  editor: _editing ? _tvEditor(context) : null,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: RensiSpace.s4),
        Expanded(
          child: SearchColumn(
            node: _resultsColumn,
            crossing: rtl ? TraversalDirection.right : TraversalDirection.left,
            onCross: _focusKeyboard,
            isFixed: _isFilter,
            child: _RememberFocus(
              onFocus: (n) {
                _leftResults = false;
                if (_isFilter(n)) return;
                _lastResult = n;
                _lastResultKey = n.context
                        ?.findAncestorWidgetOfExactType<SearchOwnedCard>()
                        ?.key ??
                    n.context
                        ?.findAncestorWidgetOfExactType<SearchTmdbCard>()
                        ?.key;
              },
              child: Column(
                children: [
                  SizedBox(height: m.marginV),
                  _filters(start: 8, end: m.marginH),
                  const SizedBox(height: RensiSpace.s2),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (_, box) => heard == null
                          ? _results(box.maxWidth)
                          : SearchListening(heard: heard),
                    ),
                  ),
                  // Los carriles llevan su línea de datos debajo; una rejilla,
                  // una sola y fija, para no moverla con cada fila.
                  if (_isGrid && heard == null)
                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                          8, RensiSpace.s1, m.marginH, m.marginV),
                      child: ListenableBuilder(
                        listenable:
                            Listenable.merge([_focused, _focusedDuration]),
                        builder: (_, __) => SearchDataLine(
                          focused: _focused.value,
                          duration: _focusedDuration.value,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// El campo real, solo mientras se usa el teclado del sistema.
  Widget _tvEditor(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        // Con el teclado del sistema ya cerrado, ABAJO vuelve a las letras.
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowDown) {
          _stopEditing(goToResults: false);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Container(
        height: 44,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: RensiSpace.s3),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: RensiRadius.controlAll,
          border: Border.all(color: c.focus, width: 2),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: TextField(
            controller: _text,
            focusNode: _field,
            textInputAction: TextInputAction.search,
            onChanged: _setQuery,
            onSubmitted: (_) => _stopEditing(goToResults: true),
            style: t.bodyLarge.weight(600).copyWith(color: c.text),
            cursorColor: c.accent,
            decoration: const InputDecoration(
              isCollapsed: true,
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
            ),
          ),
        ),
      ),
    );
  }

  Widget _touch(BuildContext context, VoiceListening? heard) {
    final m = RensiMetrics.of(context);
    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          _touchHeader(context),
          _filters(start: m.marginH, end: m.marginH),
          const SizedBox(height: RensiSpace.s2),
          Expanded(
            child: LayoutBuilder(
              builder: (_, box) => heard == null
                  ? _results(box.maxWidth)
                  : SearchListening(heard: heard),
            ),
          ),
        ],
      ),
    );
  }

  Widget _touchHeader(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final l = context.loc;
    Widget action(IconData icon, String label, VoidCallback? onPressed) =>
        IconButton(
          icon: Icon(icon, size: 22, color: c.text2),
          tooltip: label,
          onPressed: onPressed,
        );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(4, 8, 16, 8),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            BackButton(color: c.text),
            Expanded(
              child: Container(
                height: 48,
                padding: const EdgeInsetsDirectional.only(start: 14),
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: RensiRadius.controlAll,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _text,
                        focusNode: _field,
                        autofocus: widget.initialPerson == null &&
                            widget.initialQuery == null,
                        textInputAction: TextInputAction.search,
                        onChanged: _setQuery,
                        onSubmitted: _model.rememberIfFound,
                        style: t.bodyLarge.copyWith(color: c.text),
                        cursorColor: c.accent,
                        decoration: InputDecoration(
                          isCollapsed: true,
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          hintText: l.search_placeholder,
                          hintMaxLines: 1,
                          hintStyle: t.bodyLarge.copyWith(color: c.text3),
                        ),
                      ),
                    ),
                    if (_model.query.isNotEmpty)
                      action(RensiIcons.close, l.bus_clear_query, clearQuery),
                    if (_voiceAvailable)
                      action(RensiIcons.mic, l.search_voice,
                          _voiceHeld ? null : _startVoice),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Avisa de qué elemento concreto recibe el foco dentro de [child].
class _RememberFocus extends StatefulWidget {
  const _RememberFocus({required this.onFocus, required this.child});

  final ValueChanged<FocusNode> onFocus;
  final Widget child;

  @override
  State<_RememberFocus> createState() => _RememberFocusState();
}

class _RememberFocusState extends State<_RememberFocus> {
  final FocusNode _node =
      FocusNode(canRequestFocus: false, skipTraversal: true);

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    _node.dispose();
    super.dispose();
  }

  void _onFocus() {
    final focused = FocusManager.instance.primaryFocus;
    if (focused != null && focused.ancestors.contains(_node)) {
      widget.onFocus(focused);
    }
  }

  @override
  Widget build(BuildContext context) =>
      Focus(focusNode: _node, child: widget.child);
}

/// Qué se busca y en qué lista.
class _FilterBar extends StatelessWidget {
  const _FilterBar({
    required this.current,
    required this.source,
    required this.onSource,
    required this.onFilter,
    required this.start,
    required this.end,
  });

  final SearchFilter current;
  final String? source;
  final VoidCallback? onSource;
  final ValueChanged<SearchFilter> onFilter;
  final double start, end;

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final filters = <(SearchFilter, String)>[
      (SearchFilter.all, l.search_filter_all),
      (SearchFilter.movies, l.bus_row_movies),
      (SearchFilter.tv, l.bus_filter_series),
      (SearchFilter.live, l.bus_row_channels),
      (SearchFilter.people, l.bus_row_people),
      (SearchFilter.studio, l.search_filter_studios),
      (SearchFilter.genre, l.search_filter_genre),
      (SearchFilter.wishlist, l.dp5_filter_wishlist),
    ];
    final text = RensiType.of(context).label;
    final line = MediaQuery.textScalerOf(context).scale(text.fontSize!) *
        text.height!;
    final height = m.isTv
        ? (line + 8 > m.chipHeight ? line + 8 : m.chipHeight)
        : m.minTarget;
    return SizedBox(
      height: height,
      child: _EdgeFade(
        width: end,
        child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsetsDirectional.only(start: start, end: end),
        child: Row(
          children: [
            if (onSource != null) ...[
              RensiPill(
                key: const ValueKey('f:buscar:fuente'),
                label: source ?? l.bus_sources_all,
                icon: RensiIcons.source,
                selected: source != null,
                onPressed: onSource,
              ),
              const SizedBox(width: RensiSpace.s2),
            ],
            for (final (filter, label) in filters) ...[
              RensiPill(
                key: ValueKey('f:buscar:filtro:${filter.name}'),
                label: label,
                selected: filter == current,
                dense: m.isTv,
                onPressed: () => onFilter(filter),
              ),
              if (filter != filters.last.$1)
                SizedBox(width: m.isTv ? RensiSpace.s1 : RensiSpace.s2),
            ],
          ],
        ),
        ),
      ),
    );
  }
}

/// Funde el final de una tira con el fondo: una píldora partida en seco parece un
/// fallo; desvanecida, que hay más.
class _EdgeFade extends StatelessWidget {
  const _EdgeFade({required this.width, required this.child});

  final double width;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final bg = RensiColors.of(context).bg;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child,
        PositionedDirectional(
          end: 0,
          top: 0,
          bottom: 0,
          width: width,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: AlignmentDirectional.centerStart,
                  end: AlignmentDirectional.centerEnd,
                  colors: [bg.withValues(alpha: 0), bg],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
