import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/repositories/prefs/asistente_prefs.dart';
import 'package:rensi_iptv/screens/assistant/assistant_key_screen.dart';
import 'package:rensi_iptv/screens/assistant/assistant_runtime.dart';
import 'package:rensi_iptv/screens/assistant/assistant_texts.dart';
import 'package:rensi_iptv/screens/assistant/assistant_voice.dart';
import 'package:rensi_iptv/screens/settings/settings_dialogs.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:rensi_iptv/services/assistant/assistant_provider.dart';
import 'package:rensi_iptv/input/rensi_action.dart';
import 'package:rensi_iptv/services/assistant/assistant_session.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';
import 'package:rensi_iptv/utils/navigate_by_content_type.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// Para `KeyBindings.unavailable`: con el asistente apagado en Ajustes, su
/// acción no se ofrece en la lista de teclas asignables del mando.
Set<RensiAction> assistantUnavailableActions() =>
    _assistantOn ? const {} : const {RensiAction.goAssistant};

/// El interruptor de Ajustes: apagado, ninguna de estas puertas abre nada.
bool get _assistantOn => AssistantSettings.instance.on.value;

/// Abre el apartado «Asistente», con [request] ya pedida si se da.
Future<void> openAssistant(BuildContext context, {String? request}) async {
  if (!_assistantOn) return;
  await Navigator.of(context).push<void>(MaterialPageRoute(
    settings: const RouteSettings(name: AssistantScreen.routeName),
    builder: (_) => AssistantScreen(initialRequest: request),
  ));
}

/// El asistente en un panel lateral sobre el vídeo: se pide sin salir de lo
/// que se está viendo. Reproducir otra cosa desde aquí cierra la actual.
Future<void> openAssistantPanel(BuildContext context) async {
  if (!_assistantOn) return;
  await showRensiPanel<void>(
    context,
    title: context.loc.asi_title,
    overVideo: true,
    builder: (_) => const AssistantScreen(panel: true),
  );
}

/// Lo mismo desde donde no hay contexto (una tecla del mando).
void openAssistantFromAnywhere() {
  final navigator = appNavigatorKey.currentState;
  // Con la app cerrada por PIN, ningún botón del mando lo abre.
  if (navigator == null || AppLock.locked.value || !_assistantOn) return;
  var already = false;
  navigator.popUntil((r) {
    already = r.settings.name == AssistantScreen.routeName;
    return true;
  });
  if (already) return;
  navigator.push<void>(MaterialPageRoute(
    settings: const RouteSettings(name: AssistantScreen.routeName),
    builder: (_) => const AssistantScreen(),
  ));
}

/// El apartado «Asistente»: se pide con la voz, con una petición hecha o
/// escribiendo, y contesta con una o dos líneas y una fila de títulos del
/// catálogo propio. No es un chat: cada petición es un bloque, y ARRIBA recorre
/// las anteriores.
class AssistantScreen extends StatefulWidget {
  const AssistantScreen({
    super.key,
    this.initialRequest,
    this.session,
    this.host,
    this.settings,
    this.dictate,
    this.limitReached,
    this.tv,
    this.panel = false,
  });

  static const routeName = 'asistente';

  /// Aviso de «tarda más de lo normal».
  static const slowAfter = Duration(seconds: 8);

  /// Lo que dura «Deshacer» junto a lo hecho.
  static const undoFor = Duration(seconds: 8);

  final String? initialRequest;

  /// Para las pruebas; si no, la conversación de la app.
  final AssistantSession? session;

  /// El tope del día si ya se alcanzó. Para los tests.
  final Future<int?> Function()? limitReached;

  final AssistantHost? host;
  final AssistantSettings? settings;
  final Future<String?> Function(BuildContext context)? dictate;
  final bool? tv;

  /// Dentro de un panel lateral (sobre el reproductor): sin página propia,
  /// estrecho y con los títulos en lista.
  final bool panel;

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  late final AssistantSession _session =
      widget.session ?? AssistantRuntime.instance.session;
  late final AssistantHost _host = widget.host ?? AssistantRuntime.instance.host;
  late final AssistantSettings _settings =
      widget.settings ?? AssistantSettings.instance;

  final ScrollController _scroll = ScrollController();
  final TextEditingController _field = TextEditingController();
  final FocusNode _firstCard = FocusNode(debugLabel: 'asistente:tarjeta');
  final FocusNode _ask = FocusNode(debugLabel: 'asistente:pedir');

  AssistantConfig? _config;
  List<String> _recent = const [];

  /// El servicio elegido viajó en una copia, pero su clave no.
  bool _keyMissingHere = false;
  Timer? _slowTimer;
  bool _slow = false;

  /// El rato que se ofrece deshacer cada cosa hecha, y las que ya pasaron.
  final Map<AssistantDone, Timer> _undoTimers = {};
  final Set<AssistantDone> _undoGone = {};
  TurnState? _lastState;

  bool get _tv => widget.tv ?? ResponsiveHelper.isTelevisionDevice;

  /// Poco ancho: teléfono o panel. Los títulos van en lista.
  bool get _narrow => !_tv || widget.panel;

  @override
  void initState() {
    super.initState();
    if (widget.session == null) AssistantRuntime.instance.anchor = context;
    // Lo hecho en una visita anterior ya no se ofrece deshacer.
    for (final turn in _session.turns) {
      _undoGone.addAll(turn.done);
    }
    _session.addListener(_onSession);
    _settings.revision.addListener(_load);
    _load().then((_) {
      final first = widget.initialRequest?.trim() ?? '';
      if (first.isNotEmpty && mounted) _send(first);
    });
  }

  @override
  void dispose() {
    _slowTimer?.cancel();
    for (final t in _undoTimers.values) {
      t.cancel();
    }
    _session.removeListener(_onSession);
    _settings.revision.removeListener(_load);
    if (widget.session == null &&
        AssistantRuntime.instance.anchor == context) {
      AssistantRuntime.instance.anchor = null;
    }
    _scroll.dispose();
    _field.dispose();
    _firstCard.dispose();
    _ask.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await _settings.load();
    final recent = await assistantRecent.read();
    final chosen = await assistantProvider.readOrNull();
    if (widget.host == null) await AssistantRuntime.instance.host.prepare();
    if (!mounted) return;
    setState(() {
      _config = config;
      _recent = recent;
      _keyMissingHere = !config.hasKey && (chosen != null || recent.isNotEmpty);
    });
  }

  /// «Deshacer» se ofrece un rato y se retira solo.
  void _watchUndo() {
    for (final turn in _session.turns) {
      for (final d in turn.done) {
        if (d.undo == null || _undoTimers.containsKey(d)) continue;
        _undoTimers[d] = Timer(AssistantScreen.undoFor, () {
          if (!mounted) return;
          // Si el foco estaba en el botón que se va, vuelve a «Dictar».
          final onUndo = FocusManager.instance.primaryFocus?.context
                  ?.findAncestorWidgetOfExactType<RensiButton>()
                  ?.key
                  .toString()
                  .contains('deshacer') ??
              false;
          setState(() => _undoGone.add(d));
          if (onUndo && _tv) _ask.requestFocus();
        });
      }
    }
  }

  bool _canUndo(AssistantDone d) => d.undo != null && !_undoGone.contains(d);

  void _onSession() {
    if (!mounted) return;
    _watchUndo();
    final last = _session.turns.lastOrNull;
    final state = last?.state;
    if (state != _lastState) {
      final finished = _lastState != null &&
          state != null &&
          !(last?.isOpen ?? true) &&
          (_lastState == TurnState.thinking ||
              _lastState == TurnState.working ||
              _lastState == TurnState.writing);
      _lastState = state;
      if (finished) {
        _slowTimer?.cancel();
        _slow = false;
        // El foco va a lo que se puede pulsar: la primera tarjeta.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (last!.cards.isNotEmpty && _tv) {
            _firstCard.requestFocus();
          } else if (_tv && last.error == null) {
            _ask.requestFocus();
          }
        });
      }
    }
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scroll.hasClients && (last?.isOpen ?? false)) {
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      }
    });
  }

  // --- Pedir ------------------------------------------------------------------

  Future<void> _send(String text) async {
    final phrase = text.trim();
    if (phrase.isEmpty || _session.busy) return;
    if (!await _mayAsk()) return;
    _field.clear();
    _slowTimer?.cancel();
    _slow = false;
    _slowTimer = Timer(AssistantScreen.slowAfter, () {
      if (mounted && _session.busy) setState(() => _slow = true);
    });
    unawaited(AssistantRuntime.remember(phrase).then((_) async {
      final recent = await assistantRecent.read();
      if (mounted) setState(() => _recent = recent);
    }));
    await _session.ask(phrase);
  }

  /// El tope del día. Lo que cuenta son las llamadas al servicio, y las
  /// apunta la sesión (`AssistantSession.onServiceCall`) al hacerlas: aquí
  /// solo se mira antes de empezar una petición, también la repetida.
  Future<bool> _mayAsk() async {
    if (widget.session == null || widget.limitReached != null) {
      final cap = await (widget.limitReached ??
          AssistantRuntime.instance.limitReached)();
      if (!mounted) return false;
      if (cap != null) {
        RensiToast.show(context, context.loc.asi_cap_reached(cap),
            isError: true);
        return false;
      }
    }
    return mounted && !_session.busy;
  }

  /// «Reintentar» vuelve a llamar al servicio: respeta el tope.
  Future<void> _retry() async {
    if (!await _mayAsk()) return;
    await _session.retry();
  }

  Future<void> _dictate() async {
    final text =
        await (widget.dictate ?? dictateToAssistant).call(context);
    if (text != null && mounted) await _send(text);
  }

  Future<void> _type() async {
    final loc = context.loc;
    final text = await askSettingText(context,
        title: loc.asi_title, hint: loc.asi_type_hint);
    if (text != null && mounted) await _send(text);
  }

  Future<void> _clear() async {
    _session.clear();
    await AssistantRuntime.forgetRecent();
    if (mounted) {
      setState(() => _recent = const []);
      _ask.requestFocus();
    }
  }

  Future<void> _putKey() async {
    final preset = _config?.preset ?? AssistantPreset.deepseek;
    // Poner o cambiar la clave es cosa de Ajustes: con su PIN, también aquí.
    if (!await parentalAllows(context, ParentalScope.settings)) return;
    if (!mounted) return;
    await Navigator.of(context).push<bool>(MaterialPageRoute(
        builder: (_) => AssistantKeyScreen(preset: preset)));
    await _load();
  }

  void _searchByHand(String query) {
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (context) => SearchRedesign(
        initialQuery: query,
        onOpen: (item) => navigateByContentType(context, item),
      ),
    ));
  }

  // --- Pintar -----------------------------------------------------------------

  // Gasta la clave y el tope del dueño y borra la conversación sin preguntar:
  // desde fuera (el móvil o la página) se puede escribir la pregunta, pero la
  // envía quien está delante.
  @override
  Widget build(BuildContext context) =>
      TvOnlyScreen(reason: 'asistente', allowsText: true, child: _page(context));

  Widget _page(BuildContext context) {
    final loc = context.loc;
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final config = _config;
    final service = config?.preset.name ?? '';
    final hasKey = config?.hasKey ?? false;
    final turns = _session.turns;

    final Widget body;
    if (config == null) {
      body = const Center(child: RensiLoadingDots());
    } else if (!hasKey) {
      body = _noKey(loc, c, t);
    } else if (turns.isEmpty) {
      body = _empty(loc, c, t);
    } else {
      body = ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.only(bottom: RensiSpace.s4),
        itemCount: turns.length,
        itemBuilder: (context, i) => _turn(
            context, turns[i], i == turns.length - 1, service, loc, c, t),
      );
    }

    final content = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_tv && !widget.panel)
                  Padding(
                    padding: const EdgeInsets.only(bottom: RensiSpace.s3),
                    child: Row(
                      children: [
                        Icon(RensiIcons.assistant, color: c.accentText, size: 28),
                        const SizedBox(width: RensiSpace.s3),
                        Text(loc.asi_title,
                            style: t.title.copyWith(color: c.text)),
                        const SizedBox(width: RensiSpace.s3),
                        if (hasKey)
                          Text(service,
                              style: t.caption.copyWith(color: c.text3)),
                      ],
                    ),
                  ),
                Expanded(child: body),
                if (hasKey) _bar(loc, turns.isNotEmpty),
              ],
            );

    return PopScope(
      // ATRÁS con una petición en curso la cancela; después, sale.
      canPop: !_session.busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _session.cancel();
      },
      child: widget.panel
          ? Padding(
              padding: const EdgeInsets.all(RensiSpace.s3),
              child: content,
            )
          : RensiScreen(
              appBar: _tv ? null : AppBar(title: Text(loc.asi_title)),
              child: SafeArea(
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: _tv ? RensiSpace.s7 : RensiSpace.s4,
                    vertical: _tv ? RensiSpace.s5 : RensiSpace.s2,
                  ),
                  child: content,
                ),
              ),
            ),
    );
  }

  Widget _noKey(AppLocalizations loc, RensiColors c, RensiType t) => Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(RensiIcons.assistant, size: 48, color: c.text3),
              const SizedBox(height: RensiSpace.s4),
              Text(
                _keyMissingHere ? loc.asi_err_no_key_here : loc.asi_err_no_key,
                key: const ValueKey('asistente_sin_clave'),
                style: t.bodyLarge.copyWith(color: c.text),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: RensiSpace.s2),
              Text(loc.asi_settings_hint,
                  style: t.body.copyWith(color: c.text2),
                  textAlign: TextAlign.center),
              const SizedBox(height: RensiSpace.s5),
              RensiButton.primary(
                key: const ValueKey('f:asistente:poner-clave'),
                label: loc.asi_put_key,
                autofocus: true,
                onPressed: _putKey,
              ),
            ],
          ),
        ),
      );

  List<String> _suggestions(AppLocalizations loc) => [
        loc.asi_sug_tonight,
        loc.asi_sug_short,
        loc.asi_sug_continue,
        loc.asi_sug_like_last,
        loc.asi_sug_two,
        loc.asi_sug_family,
        loc.asi_sug_new,
        loc.asi_sug_unfinished,
      ];

  Widget _pills(List<String> phrases, String group, {bool autofocus = false}) =>
      Wrap(
        spacing: RensiSpace.s3,
        runSpacing: RensiSpace.s3,
        children: [
          for (final (i, p) in phrases.indexed)
            RensiPill(
              key: ValueKey('f:asistente:$group-$i'),
              label: p,
              autofocus: autofocus && i == 0,
              onPressed: () => _send(p),
            ),
        ],
      );

  Widget _empty(AppLocalizations loc, RensiColors c, RensiType t) =>
      SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: RensiSpace.s4),
            Text(loc.asi_empty_title,
                style: t.display.copyWith(color: c.text)),
            const SizedBox(height: RensiSpace.s5),
            Text(loc.asi_what, style: t.label.copyWith(color: c.text3)),
            const SizedBox(height: RensiSpace.s3),
            _pills(_suggestions(loc), 'pedir', autofocus: _tv),
            if (_recent.isNotEmpty) ...[
              const SizedBox(height: RensiSpace.s5),
              Text(loc.asi_recent, style: t.label.copyWith(color: c.text3)),
              const SizedBox(height: RensiSpace.s3),
              _pills(_recent, 'reciente'),
            ],
            const SizedBox(height: RensiSpace.s5),
          ],
        ),
      );

  Widget _turn(BuildContext context, AssistantTurn turn, bool last,
      String service, AppLocalizations loc, RensiColors c, RensiType t) {
    final error = turn.error;
    final open = turn.isOpen;
    return Padding(
      padding: const EdgeInsets.only(bottom: RensiSpace.s6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // En la TV la cabecera coge foco: ARRIBA recorre los turnos aunque
          // sean solo texto, y OK vuelve a pedir lo mismo.
          if (_tv)
            RensiFocusable(
              key: ValueKey('f:asistente:turno-${_session.turns.indexOf(turn)}'),
              semanticLabel:
                  '${loc.asi_understood(turn.question)}. ${loc.asi_repeat}',
              onPressed: _session.busy ? () {} : () => _send(turn.question),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    horizontal: RensiSpace.s2, vertical: RensiSpace.s1),
                child: Text(
                  loc.asi_understood(turn.question),
                  style: t.body.copyWith(color: c.text3),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            )
          else
            Text(
              loc.asi_understood(turn.question),
              style: t.body.copyWith(color: c.text3),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          const SizedBox(height: RensiSpace.s2),
          if (open && turn.text.isEmpty)
            Row(
              children: [
                const SizedBox(width: 40, child: RensiLoadingDots()),
                const SizedBox(width: RensiSpace.s3),
                Flexible(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      _slow
                          ? loc.asi_slow
                          : turn.state == TurnState.working
                              ? loc.asi_working
                              : loc.asi_thinking,
                      key: const ValueKey('asistente_estado'),
                      style: t.bodyLarge.copyWith(color: c.text2),
                    ),
                  ),
                ),
              ],
            ),
          if (turn.text.isNotEmpty)
            Semantics(
              liveRegion: last && !open,
              child: Text(
                turn.text,
                key: last ? const ValueKey('asistente_respuesta') : null,
                style: t.heading.copyWith(color: c.text),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          if (turn.state == TurnState.cancelled)
            Text(loc.asi_cancelled, style: t.body.copyWith(color: c.text3)),
          if (turn.capped)
            Padding(
              padding: const EdgeInsets.only(top: RensiSpace.s1),
              child: Text(loc.asi_capped,
                  style: t.caption.copyWith(color: c.text3)),
            ),
          for (final d in turn.done) _done(turn, d, loc, c, t),
          if (turn.cards.isNotEmpty) ...[
            const SizedBox(height: RensiSpace.s3),
            _cards(context, turn, last),
          ],
          if (error != null) ...[
            const SizedBox(height: RensiSpace.s2),
            Semantics(
              liveRegion: true,
              child: Text(
                loc.assistantError(error, service),
                key: last ? const ValueKey('asistente_error') : null,
                style: t.bodyLarge.copyWith(color: c.errorText),
              ),
            ),
            if (last) ...[
              const SizedBox(height: RensiSpace.s3),
              Wrap(
                spacing: RensiSpace.s3,
                runSpacing: RensiSpace.s3,
                children: [
                  if (error == AssistantErrorKind.unauthorized ||
                      error == AssistantErrorKind.noKey)
                    RensiButton.primary(
                      key: const ValueKey('f:asistente:poner-clave'),
                      label: loc.asi_put_key,
                      autofocus: true,
                      onPressed: _putKey,
                    )
                  else if (error != AssistantErrorKind.quota &&
                      error != AssistantErrorKind.forbidden)
                    RensiButton.primary(
                      key: const ValueKey('f:asistente:reintentar'),
                      label: loc.asi_retry,
                      autofocus: true,
                      onPressed: _retry,
                    ),
                  RensiButton(
                    key: const ValueKey('f:asistente:a-mano'),
                    icon: RensiIcons.search,
                    label: loc.asi_search_by_hand,
                    autofocus: error == AssistantErrorKind.quota ||
                        error == AssistantErrorKind.forbidden,
                    onPressed: () => _searchByHand(turn.question),
                  ),
                ],
              ),
            ],
          ],
          if (last &&
              turn.state == TurnState.done &&
              turn.cards.length > 1) ...[
            const SizedBox(height: RensiSpace.s3),
            _pills([
              loc.asi_more_other,
              loc.asi_more_shorter,
              loc.asi_more_seen,
            ], 'seguir'),
          ],
        ],
      ),
    );
  }

  Widget _done(AssistantTurn turn, AssistantDone d, AppLocalizations loc,
      RensiColors c, RensiType t) {
    final undone = turn.undone.contains(d);
    final bad = d.kind == AssistantDoneKind.declined ||
        d.kind == AssistantDoneKind.blocked;
    final what = loc.assistantDone(d);
    return Padding(
      padding: const EdgeInsets.only(top: RensiSpace.s2),
      child: Row(
        children: [
          Icon(bad ? RensiIcons.info : RensiIcons.check,
              size: 20, color: bad ? c.text3 : c.ok),
          const SizedBox(width: RensiSpace.s2),
          Flexible(
            child: Text(
              undone ? '$what · ${loc.asi_undone}' : what,
              style: t.body.copyWith(color: undone ? c.text3 : c.text2),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_canUndo(d) && !undone) ...[
            const SizedBox(width: RensiSpace.s3),
            RensiButton(
              key: ValueKey('f:asistente:deshacer-${turn.done.indexOf(d)}'),
              label: loc.asi_undo,
              compact: true,
              onPressed: () => _session.undo(turn, d),
            ),
          ],
        ],
      ),
    );
  }

  /// Año, género y nota: lo que cabe bajo el título en una fila.
  static String? _facts(AssistantItem item) {
    final parts = [
      if (item.year != null) '${item.year}',
      if ((item.genre ?? '').isNotEmpty) item.genre!,
      if (item.rating != null && item.rating! > 0)
        '★ ${item.rating!.toStringAsFixed(1)}',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Widget _cardList(AssistantTurn turn, bool last) => RensiRowGroup(
        flat: true,
        children: [
          for (final (i, item) in turn.cards.indexed)
            RensiListRow(
              key: ValueKey('f:asistente:tarjeta-${item.ref}'),
              title: item.title,
              subtitle: _facts(item),
              icon: switch (item.kind) {
                AssistantKind.live => RensiIcons.live,
                AssistantKind.series => RensiIcons.series,
                AssistantKind.movie => RensiIcons.movies,
              },
              chevron: true,
              focusNode: last && i == 0 ? _firstCard : null,
              onPressed: () => unawaited(_openCard(item)),
              onLongPress: () => unawaited(_playCard(item)),
            ),
        ],
      );

  /// Reproducir desde una tarjeta respeta lo mismo que la orden `play`: con
  /// todas las conexiones de la cuenta ocupadas no se abre otra.
  /// Una tarjeta que lleva un rato en pantalla pasa por el mismo filtro que
  /// las órdenes: si lo suyo se ocultó o se cerró después, se retira.
  Future<bool> _gone(AssistantItem item) async {
    if (await _session.toolbox.stillVisible(item)) return false;
    if (!mounted) return true;
    setState(() {
      for (final turn in _session.turns) {
        turn.cards.removeWhere((c) => c.ref == item.ref);
      }
    });
    return true;
  }

  Future<void> _playCard(AssistantItem item) async {
    if (await _gone(item)) return;
    if (await _full(item)) return;
    await _host.play(item);
  }

  /// Abrir un canal (o algo de una lista sin fichas) ya es reproducir.
  Future<void> _openCard(AssistantItem item) async {
    if (await _gone(item)) return;
    if (AssistantToolbox.opensPlayer(item) && await _full(item)) return;
    await _host.open(item);
  }

  /// La misma puerta que las órdenes: [AssistantToolbox.playbackGate].
  Future<bool> _full(AssistantItem item) async {
    if (await AssistantToolbox.playbackGate(_host, item) == null) return false;
    if (mounted) RensiToast.show(context, context.loc.asi_done_connections);
    return true;
  }

  Widget _cards(BuildContext context, AssistantTurn turn, bool last) {
    if (_narrow) return _cardList(turn, last);
    final poster = RensiPosterCard.sizeOf(context);
    final wide = RensiLandscapeCard.sizeOf(context);
    final height = turn.cards.any((c) => c.kind != AssistantKind.live)
        ? poster.height
        : wide.height;
    return SizedBox(
      height: height + RensiSpace.s4,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        padding: const EdgeInsets.symmetric(vertical: RensiSpace.s2),
        itemCount: turn.cards.length,
        separatorBuilder: (_, __) => const SizedBox(width: RensiSpace.s3),
        itemBuilder: (context, i) {
          final item = turn.cards[i];
          final node = last && i == 0 ? _firstCard : null;
          final key = ValueKey('f:asistente:tarjeta-${item.ref}');
          void open() => unawaited(_openCard(item));
          void play() => unawaited(_playCard(item));
          return Align(
            alignment: AlignmentDirectional.topStart,
            child: item.kind == AssistantKind.live
                ? RensiLandscapeCard(
                    key: key,
                    title: item.title,
                    imageUrl: item.image.isEmpty ? null : item.image,
                    logo: true,
                    isLive: true,
                    favorite: item.favorite,
                    focusNode: node,
                    onPressed: play,
                  )
                : RensiPosterCard(
                    key: key,
                    title: item.title,
                    imageUrl: item.image.isEmpty ? null : item.image,
                    rating: item.rating != null && item.rating! > 0
                        ? item.rating!.toStringAsFixed(1)
                        : null,
                    watched: item.watched,
                    favorite: item.favorite,
                    progress: item.progress,
                    focusNode: node,
                    onPressed: open,
                    onLongPress: play,
                  ),
          );
        },
      ),
    );
  }

  Widget _bar(AppLocalizations loc, bool hasTurns) {
    final busy = _session.busy;
    if (!_tv) {
      return Padding(
        padding: const EdgeInsets.only(top: RensiSpace.s2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasTurns)
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const ValueKey('f:asistente:borrar'),
                  onPressed: busy ? null : _clear,
                  child: Text(loc.asi_clear),
                ),
              ),
            Row(
              children: [
                IconButton(
                  key: const ValueKey('f:asistente:dictar'),
                  icon: const Icon(RensiIcons.mic),
                  tooltip: loc.asi_dictate,
                  constraints:
                      const BoxConstraints.tightFor(width: 48, height: 48),
                  onPressed: busy ? null : _dictate,
                ),
                Expanded(
                  child: TextField(
                    key: const ValueKey('asistente_campo'),
                    controller: _field,
                    enabled: !busy,
                    textInputAction: TextInputAction.send,
                    maxLength: 300,
                    decoration: InputDecoration(
                      hintText: loc.asi_type_hint,
                      counterText: '',
                    ),
                    onSubmitted: _send,
                  ),
                ),
                IconButton(
                  key: const ValueKey('f:asistente:enviar'),
                  icon: Icon(busy ? RensiIcons.close : RensiIcons.chevronEnd),
                  tooltip: busy ? loc.asi_cancel : loc.asi_send,
                  constraints:
                      const BoxConstraints.tightFor(width: 48, height: 48),
                  onPressed: busy ? _session.cancel : () => _send(_field.text),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: RensiSpace.s3),
      child: Wrap(
        spacing: RensiSpace.s3,
        runSpacing: RensiSpace.s3,
        children: [
          RensiButton.primary(
            key: const ValueKey('f:asistente:dictar'),
            icon: RensiIcons.mic,
            label: loc.asi_dictate,
            focusNode: _ask,
            loading: busy,
            onPressed: busy ? () {} : _dictate,
          ),
          RensiButton(
            key: const ValueKey('f:asistente:escribir'),
            icon: RensiIcons.keyboard,
            label: loc.asi_type,
            onPressed: busy ? () {} : _type,
          ),
          if (hasTurns) ...[
            RensiButton(
              key: const ValueKey('f:asistente:nueva'),
              icon: RensiIcons.add,
              label: loc.asi_new,
              onPressed: busy
                  ? () {}
                  : () {
                      _session.clear();
                      _ask.requestFocus();
                    },
            ),
            RensiButton(
              key: const ValueKey('f:asistente:borrar'),
              icon: RensiIcons.delete,
              label: loc.asi_clear,
              onPressed: busy ? () {} : _clear,
            ),
          ],
        ],
      ),
    );
  }
}
