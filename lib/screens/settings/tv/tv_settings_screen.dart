import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/navigation/section_back.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/widgets/tv/tv_page_focus.dart' show focusAfresh;

import '../registry/settings_category.dart';
import '../registry/settings_entry.dart';
import '../registry/settings_registry.dart';
import '../settings_entry_list.dart';
import '../settings_search.dart';
import '../settings_store.dart';

/// Ajustes en dos paneles: índice a la izquierda y, a la vez, lo que hay en la
/// sección enfocada. Lo usan la TV y las pantallas táctiles anchas.
///
/// Con el mando: enfocar una sección ya enseña su contenido; DERECHA u OK
/// entran en la fila donde se estuvo; IZQUIERDA o ATRÁS vuelven al índice. En
/// el índice, ATRÁS es de quien aloja la pantalla.
/// Los ÚNICOS apartados de Ajustes que se manejan desde fuera (las teclas del
/// móvil): interruptores y desplegables inocuos. Lista blanca: un apartado
/// nuevo nace solo de la TV. El resto (cuentas y claves, fuentes, control
/// parental, conectar el móvil, inicio de TV, mando, descargas, copia,
/// avanzado y actualización) solo se maneja con el mando de la TV, igual que
/// el buscador de ajustes, por el que se llega a cualquiera.
const remoteSettings = {
  SettingsCategory.playback,
  SettingsCategory.audioSubtitles,
  SettingsCategory.live,
  SettingsCategory.appearance,
};

/// Dentro de esos apartados, las filas que actúan sin preguntar (piden datos
/// fuera, abren las grabaciones o el explorador de archivos): desde fuera se
/// pasa de largo, no se pulsan.
const tvOnlySettingRows = {'epg_refresh', 'recordings', 'rec_location'};

class TwoPaneSettings extends StatefulWidget {
  const TwoPaneSettings({super.key, required this.store, this.initial});

  final SettingsStore store;

  /// Sección con la que se abre; por defecto, la última visitada.
  final SettingsCategory? initial;

  @override
  State<TwoPaneSettings> createState() => _TwoPaneSettingsState();
}

class _TwoPaneSettingsState extends State<TwoPaneSettings> {
  SettingsStore get _store => widget.store;

  late SettingsCategory _category =
      widget.initial ?? SettingsCategory.byName(_store.read(settingsLastSection));

  final Map<SettingsCategory, FocusNode> _index = {};
  final Map<String, FocusNode> _slots = {};

  /// Por sección: la fila donde estuvo el foco y cuál de sus controles.
  final Map<SettingsCategory, (String, int)> _memory = {};

  final _root = FocusNode(
      debugLabel: 'ajustes', canRequestFocus: false, skipTraversal: true);
  final _detail = FocusNode(
      debugLabel: 'ajustes:detalle', canRequestFocus: false, skipTraversal: true);
  final _scroll = ScrollController();

  /// El foco estaba dentro de Ajustes antes del cambio que se está avisando.
  bool _inside = false;

  bool _inDetail = false;
  SettingsEntry? _focused;
  String _query = '';

  bool get _tv => RensiFormFactor.of(context).isTv;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onPrimaryFocus);
    // Sin `autofocus`: los datos llegan tarde y le quitaría el foco al raíl.
    // Aquí solo se recoge si ya se lo habían dado a este ámbito.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onPrimaryFocus());
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onPrimaryFocus);
    for (final n in [..._index.values, ..._slots.values, _root, _detail]) {
      n.dispose();
    }
    _passing?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  FocusNode _indexNode(SettingsCategory c) => _index.putIfAbsent(
      c, () => FocusNode(debugLabel: 'ajustes:indice:${c.name}'));

  FocusNode _slotNode(String id) => _slots.putIfAbsent(
      id,
      () => FocusNode(
          debugLabel: 'ajustes:fila:$id',
          canRequestFocus: false,
          skipTraversal: true));

  // ── Foco ──────────────────────────────────────────────────────────────────

  List<FocusNode> _stops(FocusNode node) => node.context == null
      ? const []
      : [
          for (final n in node.traversalDescendants)
            if (n is! FocusScopeNode && n.context != null) n,
        ];

  void _onPrimaryFocus() {
    if (!mounted || !_tv) return;
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return;
    _inside = primary.ancestors.contains(_root);

    if (primary.ancestors.contains(_detail)) {
      for (final MapEntry(key: id, value: slot) in _slots.entries) {
        if (!primary.ancestors.contains(slot)) continue;
        _memory[_category] = (id, _stops(slot).indexOf(primary));
        final entry =
            SettingsRegistry.entries.where((e) => e.id == id).firstOrNull;
        if (entry is CardEntry) {
          // Sus controles no saben de este panel: se llevan a la vista aquí.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final target = primary.context;
            if (mounted && primary.hasFocus && target != null) {
              const RensiReveal.minimal().apply(target);
            }
          });
        }
        if (entry != _focused) _later(() => _focused = entry);
        break;
      }
      return;
    }

    // El foco cayó en el ámbito entero: lo acaba de dar el armazón, o el
    // control enfocado ya no existe.
    if (primary is FocusScopeNode && identical(primary, _root.nearestScope)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !primary.hasPrimaryFocus ||
            !(ModalRoute.of(context)?.isCurrent ?? true)) {
          return;
        }
        if (!_inDetail || !_enterDetail()) _toIndex();
      });
      WidgetsBinding.instance.scheduleFrame();
    }
  }

  /// `setState` fuera del aviso de foco, que puede llegar en plena construcción.
  void _later(VoidCallback change) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(change);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  /// Entra en el detalle por donde se estuvo, o por la primera fila. Falso si
  /// no hay nada que enfocar.
  bool _enterDetail() {
    if (_stale != null || (_rows?.currentState?.growing ?? false)) {
      _show();
      _rows?.currentState?.finish();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _enterDetail();
      });
      return true;
    }
    final stops = _stops(_detail);
    if (stops.isEmpty) return false;
    var target = stops.first;
    if (_memory[_category] case (final id, final i)) {
      final slot = _slots[id];
      final own = slot == null ? const <FocusNode>[] : _stops(slot);
      if (own.isNotEmpty) target = own[i.clamp(0, own.length - 1)];
    }
    focusAfresh(target);
    return true;
  }

  void _toIndex() => focusAfresh(_indexNode(_category));

  void _onIndexFocus(SettingsCategory c) {
    if (_inDetail) setState(() => _inDetail = false);
    if (!_inside && c != _category) {
      // Viene de fuera (el armazón enfoca la primera fila; el raíl, la que le
      // queda a la altura): se vuelve a la sección en la que se estuvo.
      _toIndex();
      return;
    }
    _select(c, moving: true);
  }

  /// Pasando deprisa por el índice (tecla mantenida) el panel espera a que se pare:
  /// montar uno entero en cada paso se come el cuadro. Una pulsación suelta no espera.
  static const _settle = Duration(milliseconds: 150);
  Timer? _passing;

  /// El último paso por el índice fue una repetición. La primera llega medio segundo
  /// después de pulsar, con el plazo de [_settle] ya vencido, y tampoco debe montar.
  bool _repeating = false;

  /// Las filas del panel, que al cambiar de sección se montan por tandas. Una clave por
  /// sección; nula en la primera, que se monta entera.
  GlobalKey<GradualColumnState>? _rows;

  /// El panel que se queda puesto mientras tanto; nulo si ya es el de [_category].
  Widget? _stale;
  Widget? _pane;

  void _select(SettingsCategory c, {bool moving = false}) {
    if (c == _category) return;
    final wait = moving && (_repeating || (_passing?.isActive ?? false));
    if (_tv) _rows = GlobalKey();
    setState(() {
      _category = c;
      _focused = null;
      _stale = wait ? _stale ?? _pane : null;
    });
    _passing?.cancel();
    _passing = Timer(_settle, _show);
    if (!wait) _opened();
  }

  /// Monta el panel que estaba esperando.
  void _show() {
    if (_stale == null) return;
    setState(() => _stale = null);
    _opened();
  }

  void _opened() {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _store.write(settingsLastSection.name, _category.name);
  }

  bool _isForward(LogicalKeyboardKey key) =>
      key ==
      (Directionality.of(context) == TextDirection.rtl
          ? LogicalKeyboardKey.arrowLeft
          : LogicalKeyboardKey.arrowRight);

  bool _isBackward(LogicalKeyboardKey key) =>
      (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) &&
      !_isForward(key);

  KeyEventResult _onIndexKey(FocusNode _, KeyEvent event) {
    _repeating = event is KeyRepeatEvent;
    if (!_isForward(event.logicalKey)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) _enterDetail();
    return KeyEventResult.handled;
  }

  KeyEventResult _onDetailKey(FocusNode _, KeyEvent event) {
    if (!_tv) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.goBack || key == LogicalKeyboardKey.escape) {
      // Se atiende como tecla para que el sistema no la convierta además en un
      // ATRÁS de ruta. La repetición no debe seguir hasta salir de la app.
      if (event is KeyDownEvent) _toIndex();
      return KeyEventResult.handled;
    }
    if (!_isBackward(key) || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    // Dentro de una tarjeta puede haber algo más al lado.
    final current = FocusManager.instance.primaryFocus;
    if (current?.context == null) return KeyEventResult.ignored;
    final from = current!.rect;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final beside = _stops(_detail).any((n) {
      final r = n.rect;
      return n != current &&
          r.top < from.bottom &&
          r.bottom > from.top &&
          (rtl ? r.left >= from.right : r.right <= from.left);
    });
    if (beside) return KeyEventResult.ignored;
    if (event is KeyDownEvent) _toIndex();
    return KeyEventResult.handled;
  }

  // ── Dibujo ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    _store.tv = m.isTv;
    final categories = SettingsRegistry.categories(_store, tv: m.isTv);
    if (!categories.contains(_category) && categories.isNotEmpty) {
      _category = categories.first;
    }
    // El raíl ya deja 16 dp a la izquierda en TV.
    final start = m.isTv ? RensiSpace.s4 : m.marginH;
    return SectionBack(
      enabled: _inDetail && _tv,
      onBack: () {
        _toIndex();
        return true;
      },
      child: Focus(
        focusNode: _root,
        canRequestFocus: false,
        skipTraversal: true,
        child: Padding(
          padding: EdgeInsetsDirectional.only(
              start: start, end: m.marginH, top: m.isTv ? m.marginV : 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: RensiPanelWidth.settingsIndex,
                child: _indexPane(context, categories),
              ),
              const SizedBox(width: RensiSpace.s5),
              Expanded(child: _stale ?? (_pane = _detailPane(context))),
            ],
          ),
        ),
      ),
    );
  }

  Widget _indexPane(BuildContext context, List<SettingsCategory> categories) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // En TV, sin título: con él la última sección caía fuera de la zona
        // segura.
        if (!m.isTv)
          Padding(
            padding: const EdgeInsets.only(bottom: RensiSpace.s3),
            child: SettingsSearchField(
                onChanged: (q) => setState(() => _query = q)),
          ),
        Expanded(
          child: RensiFocusZone(
            child: _MoreBelow(
              safeArea: m.isTv ? m.marginV : 0,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final c in categories)
                    RensiListRow(
                      key: ValueKey('f:ajustes:indice:${c.name}'),
                      focusNode: _indexNode(c),
                      icon: c.icon,
                      title: c.title(loc),
                      selected: c == _category,
                      onFocusChange: (focused) {
                        if (focused && m.isTv) _onIndexFocus(c);
                      },
                      onKeyEvent: m.isTv ? _onIndexKey : null,
                      onPressed: () {
                        if (m.isTv) {
                          _enterDetail();
                        } else {
                          _select(c);
                        }
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _detailPane(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final searching = _query.trim().isNotEmpty;
    final all = SettingsRegistry.visible(_store, _category, tv: m.isTv);
    bool isPinned(SettingsEntry e) => e is CardEntry && e.pinned;
    final entries = [for (final e in all) if (!isPinned(e)) e];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsetsDirectional.only(
              start: m.rowPadding, bottom: RensiSpace.s3),
          child: Text(
              searching ? loc.aju_search_results : _category.title(loc),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.heading),
        ),
        if (!searching)
          for (final e in all.where(isPinned))
            Padding(
              padding: const EdgeInsets.only(bottom: RensiSpace.s2),
              child: ListenableBuilder(
                listenable: _store,
                builder: (context, _) =>
                    (e as CardEntry).builder(context, _store),
              ),
            ),
        Expanded(
          child: Focus(
            focusNode: _detail,
            canRequestFocus: false,
            skipTraversal: true,
            onKeyEvent: _onDetailKey,
            onFocusChange: (focused) {
              if (focused && !_inDetail) _later(() => _inDetail = true);
            },
            child: RensiFocusZone(
              child: SingleChildScrollView(
                controller: _scroll,
                padding: EdgeInsets.only(bottom: m.marginV),
                // Lo que concede o protege solo se maneja con el mando de la
                // TV: desde el móvil no se entra en estos apartados.
                child: TvOnlyScreen(
                  reason: searching ? 'ajustes:buscar' : 'ajustes:${_category.name}',
                  whileFocused: true,
                  enabled: searching || !remoteSettings.contains(_category),
                  child: searching
                    ? SettingsSearchResults(store: _store, query: _query)
                    : SettingsEntryList(
                        // Cada sección empieza de cero: ni desplegables ni
                        // tarjetas de la anterior.
                        key: ValueKey(_category),
                        entries: entries,
                        store: _store,
                        gradual: _rows,
                        slot: (e, child) => Focus(
                          focusNode: _slotNode(e.id),
                          canRequestFocus: false,
                          skipTraversal: true,
                          child: TvOnlyScreen.action(
                            reason: 'ajustes:fila:${e.id}',
                            enabled: tvOnlySettingRows.contains(e.id),
                            child: child,
                          ),
                        ),
                      ),
                ),
              ),
            ),
          ),
        ),
        if (m.isTv) _help(context),
      ],
    );
  }

  /// Lo que hace la fila enfocada. Alto fijo: la lista no se mueve al pasar de
  /// una fila con ayuda a otra sin ella. Tres líneas: con dos, las ayudas largas
  /// salían cortadas con «…» en la TV.
  Widget _help(BuildContext context) {
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final entry = _inDetail ? _focused : null;
    Widget line(BuildContext context) => Text(
        entry?.help?.call(context.loc) ?? '',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: t.label.copyWith(color: c.text2));
    final changes = entry?.changes;
    return Container(
      key: const ValueKey('ajustes:ayuda'),
      height: 62 + m.marginV,
      padding: EdgeInsetsDirectional.fromSTEB(
          m.rowPadding, RensiSpace.s2, m.rowPadding, m.marginV),
      alignment: AlignmentDirectional.topStart,
      decoration:
          BoxDecoration(border: Border(top: BorderSide(color: c.hairline))),
      // Una ayuda que cambia sola (dónde se guarda ahora) repinta solo esta
      // línea: la lista y el foco del mando no se enteran.
      child: changes == null
          ? line(context)
          : ListenableBuilder(
              listenable: changes, builder: (context, _) => line(context)),
    );
  }
}

/// Desplaza [child] y, si queda algo por debajo, lo dice con una flecha.
/// [safeArea]: lo que hay que dejar libre al pie de la pantalla.
class _MoreBelow extends StatefulWidget {
  const _MoreBelow({required this.safeArea, required this.child});

  final double safeArea;
  final Widget child;

  @override
  State<_MoreBelow> createState() => _MoreBelowState();
}

class _MoreBelowState extends State<_MoreBelow> {
  static const double _mark = RensiSpace.s4;

  /// No cabe entero: se reserva sitio para la flecha, que así no tapa la fila
  /// enfocada.
  bool _overflows = false;
  bool _more = false;

  bool _measure(ScrollMetrics metrics) {
    final overflows =
        metrics.maxScrollExtent - (_overflows ? _mark : 0) > 1;
    final more = overflows && metrics.extentAfter > 1;
    if (more != _more || overflows != _overflows) {
      // La medida puede llegar en plena construcción.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          _overflows = overflows;
          _more = more;
        });
      });
      WidgetsBinding.instance.scheduleFrame();
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: widget.safeArea),
        child: Column(
          children: [
            Expanded(
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (n) => _measure(n.metrics),
                child: NotificationListener<ScrollUpdateNotification>(
                  onNotification: (n) => _measure(n.metrics),
                  child: SingleChildScrollView(child: widget.child),
                ),
              ),
            ),
            if (_overflows)
              SizedBox(
                height: _mark,
                child: _more
                    ? Icon(RensiIcons.chevronDown,
                        key: const ValueKey('ajustes:indice:sigue'),
                        size: _mark,
                        color: RensiColors.of(context).text2)
                    : null,
              ),
          ],
        ),
      );
}
