import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/assistant/assistant_screen.dart';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/route_guard.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/focus_edge.dart';
import 'package:rensi_iptv/navigation/guide_bridge.dart';
import 'package:rensi_iptv/redesign/live_redesign.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/navigation/mobile/cast_entry.dart';
import 'package:rensi_iptv/navigation/mobile/phone_bars.dart';
import 'package:rensi_iptv/navigation/mobile/section_categories.dart';
import 'package:rensi_iptv/navigation/mobile/shell_shortcuts.dart';
import 'package:rensi_iptv/navigation/mobile/touch_chrome.dart';
import 'package:rensi_iptv/navigation/resume_point.dart';
import 'package:rensi_iptv/navigation/section_back.dart';
import 'package:rensi_iptv/navigation/source_panel.dart';
import 'package:rensi_iptv/navigation/tv_nav_rail.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Armazón único de la app con una lista abierta (Xtream o M3U): raíl en TV y
/// tableta, barra superior e inferior en el teléfono.
///
/// Contrato de foco (TV):
///  - mover el foco por el raíl NO cambia de sección; OK sí, y lleva el foco al
///    contenido;
///  - IZQUIERDA en el borde del contenido cae en la sección activa; DERECHA
///    vuelve al mismo elemento;
///  - cada sección recuerda su estado y su foco.
///
/// Contrato de ATRÁS: capa de la sección → raíl → aviso → salir. En el
/// teléfono y la tableta: capa de la sección → Inicio → salir.
///
/// Al tacto, tocar la sección en la que ya se está sube al principio; tocarla
/// otra vez, ya arriba, abre sus categorías.
class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.playlist,
    required this.sections,
    required this.pageBuilder,
    required this.onSearch,
    required this.onDownloads,
    this.initialSection = AppSection.home,
    this.onSectionChanged,
    this.overlay,
  });

  final Playlist playlist;

  /// Las que se muestran, en orden. Inicio y Ajustes están siempre.
  final List<AppSection> sections;
  final Widget Function(BuildContext context, AppSection section) pageBuilder;
  final VoidCallback onSearch;
  final VoidCallback onDownloads;
  final AppSection initialSection;
  final ValueChanged<AppSection>? onSectionChanged;

  /// Capa fina sobre todo (línea de actualización en segundo plano).
  final Widget? overlay;

  /// Cuánto dura el aviso «pulsa ATRÁS otra vez».
  static const Duration exitWindow = Duration(seconds: 3);

  static HomeShellState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<HomeShellState>();

  @override
  State<HomeShell> createState() => HomeShellState();
}

class HomeShellState extends State<HomeShell>
    with WidgetsBindingObserver
    implements AppNavigationShell {
  late AppSection _current = widget.sections.contains(widget.initialSection)
      ? widget.initialSection
      : AppSection.home;

  /// Secciones abiertas alguna vez. Construirlas todas al entrar es un tirón en
  /// una TV floja; una vez abiertas se quedan montadas, con su estado.
  final Set<AppSection> _visited = {};
  final Map<AppSection, FocusScopeNode> _scopes = {};
  final Map<AppSection, SectionBackController> _backs = {};
  final Map<AppSection, SectionCategoriesController> _categories = {};

  /// Ya se ha vuelto a tocar la sección activa: el toque siguiente, si no queda
  /// nada que subir, abre las categorías.
  bool _reselected = false;
  bool _firstLayout = true;
  final Map<Object, FocusNode> _railNodes = {};

  /// Conserva las secciones al pasar de barra inferior a raíl (rotación).
  final GlobalKey _pagesKey = GlobalKey();

  bool _railFocused = false;

  /// El usuario fue al raíl por su cuenta: una sección que termina de cargar
  /// (y hace `autofocus`) no puede quitarle el foco.
  bool _railOwned = false;

  /// Secciones en las que ya se ha pulsado algo: el foco es del usuario.
  final Set<AppSection> _touched = {};

  /// Vigilancia de la primera entrada en una sección (ver [_settle]).
  int _settleToken = 0;
  Timer? _settleTimer;

  /// Pidieron el foco para el contenido con otra pantalla encima.
  bool _focusOnReturn = false;

  Timer? _exitTimer;
  bool _exitArmed = false;

  AppSection get current => _current;

  @visibleForTesting
  bool get exitArmed => _exitArmed;

  FocusNode _railNode(Object id) => _railNodes.putIfAbsent(
      id, () => FocusNode(debugLabel: 'rail:$id'));

  FocusScopeNode _scope(AppSection s) => _scopes.putIfAbsent(
      s, () => FocusScopeNode(debugLabel: 'section:${s.name}'));

  SectionBackController _back(AppSection s) =>
      _backs.putIfAbsent(s, SectionBackController.new);

  SectionCategoriesController _categoriesOf(AppSection s) =>
      _categories.putIfAbsent(s, SectionCategoriesController.new);

  /// Mando a distancia (3 m) y no «pantalla ancha»: decide foco y ATRÁS.
  bool get _remote => ResponsiveHelper.isTenFoot(context);

  @override
  ModalRoute<Object?>? get route => mounted ? ModalRoute.of(context) : null;

  @override
  void initState() {
    super.initState();
    AppNavigation.attach(this);
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_onAnyKey);
    // Perder el foco no siempre trae otro fotograma en el que mirarlo.
    FocusManager.instance.addListener(_watchFocus);
    AssistantSettings.instance.on.addListener(_assistantChanged);
    ResumePoint.rememberSection(widget.playlist.id, _current);
    // La primera sección toma el foco con su `autofocus`; se vigila igual.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _remote) _settle();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_firstLayout) {
      _firstLayout = false;
      // «Donde lo dejé» en Ajustes, pero en un teléfono: ahí no es una sección.
      if (_current == AppSection.settings &&
          !ResponsiveHelper.useNavigationRail(context)) {
        _current = AppSection.home;
      }
    }
    if ((ModalRoute.isCurrentOf(context) ?? true) && _focusOnReturn) {
      _focusOnReturn = false;
      _focusContent();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Desde aquí Android puede matar el proceso sin avisar más.
    if (state == AppLifecycleState.paused) unawaited(ResumePoint.save());
    if (state == AppLifecycleState.resumed) ResumePoint.reopened();
  }

  /// Solo llega aquí si nadie más ha querido el ATRÁS: en el teléfono, desde
  /// Inicio, el sistema cierra la app.
  @override
  Future<bool> didPopRoute() async {
    if (_current == AppSection.home) await ResumePoint.save(closed: true);
    return false;
  }

  /// Anota que alguien está usando la sección. Solo consume los atajos del
  /// teclado físico, que en TV no existen.
  bool _onAnyKey(KeyEvent event) {
    if (mounted && !_remote && _onShortcut(event)) return true;
    if (event is KeyDownEvent && !_railFocused && _scope(_current).hasFocus) {
      _touched.add(_current);
    }
    return false;
  }

  @override
  void didUpdateWidget(HomeShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Una lista M3U puede quedarse sin películas al recargarse.
    if (!widget.sections.contains(_current)) _current = AppSection.home;
  }

  /// La entrada del menú (y el botón del teléfono) siguen al interruptor de
  /// Ajustes › Cuentas › «Usar el asistente»: aparecen al encenderlo, aún sin
  /// clave (dentro es donde se pone), y se van al apagarlo.
  void _assistantChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    AppNavigation.detach(this);
    ResumePoint.flush();
    WidgetsBinding.instance.removeObserver(this);
    HardwareKeyboard.instance.removeHandler(_onAnyKey);
    FocusManager.instance.removeListener(_watchFocus);
    AssistantSettings.instance.on.removeListener(_assistantChanged);
    _exitTimer?.cancel();
    _settleTimer?.cancel();
    for (final n in _railNodes.values) {
      n.dispose();
    }
    for (final n in _scopes.values) {
      n.dispose();
    }
    super.dispose();
  }

  // --- Cambio de sección ----------------------------------------------------

  bool _onShortcut(KeyEvent event) {
    final shortcut = ShellShortcut.of(event, HardwareKeyboard.instance);
    if (shortcut == null || ModalRoute.of(context)?.isCurrent == false) {
      return false;
    }
    switch (shortcut) {
      case ShortcutSection(:final index):
        final all = _destinations;
        if (index >= all.length) return false;
        goTo(all[index]);
      case ShortcutSearch():
        widget.onSearch();
      case ShortcutSettings():
        goTo(AppSection.settings);
    }
    return true;
  }

  /// Las secciones con pestaña propia.
  List<AppSection> get _destinations => [
        for (final s in widget.sections)
          if (s != AppSection.settings) s,
      ];

  /// Un toque en la barra inferior o en el raíl de la tableta.
  void _tapSection(AppSection section) {
    if (section != _current) return goTo(section);
    final node = _railNodes[section];
    if (node != null &&
        node.hasFocus &&
        FocusManager.instance.highlightMode == FocusHighlightMode.traditional) {
      // INTRO con teclado: entra en el contenido, como el OK del mando.
      return goTo(section);
    }
    final page = _scope(section).context;
    final moved = page != null &&
        scrollSectionToTop(page,
            duration: RensiMotion.resolve(context, RensiMotion.panelIn));
    if (!moved && _reselected) {
      _categoriesOf(section).open();
      return;
    }
    _reselected = true;
  }

  /// Abre [section] y lleva el foco a su contenido.
  void goTo(AppSection section) {
    if (!widget.sections.contains(section)) return;
    if (section == AppSection.settings &&
        !ResponsiveHelper.useNavigationRail(context)) {
      if (_current != AppSection.settings) _openSettingsRoute();
      return;
    }
    _disarmExit();
    if (section != _current) {
      _reselected = false;
      // Al tacto, enfocar un campo abre el teclado: al volver a esta sección no
      // se querrá escribir.
      final last = _scope(_current).focusedChild;
      if (!_remote && last != null && _isField(last)) last.unfocus();
      setState(() => _current = section);
      ResumePoint.rememberSection(widget.playlist.id, section);
      widget.onSectionChanged?.call(section);
    }
    _focusContent();
  }

  @override
  void showHome() => goTo(AppSection.home);

  @override
  void showSection(AppSection section) => goTo(section);

  @override
  void showSearch() => widget.onSearch();

  /// Botones del mando que llevan a una sección, desde cualquier pantalla.
  bool _remoteGoTo(AppSection section, RemoteContextInfo info) {
    final shell = route;
    if (shell == null || !widget.sections.contains(section)) return false;
    if (RouteGuard.popTo(shell, info)) goTo(section);
    return true;
  }

  bool _remoteGuide(RemoteContextInfo info) {
    final shell = route;
    if (shell == null) return false;
    if (info.context != RemoteContext.guide && RouteGuard.popTo(shell, info)) {
      unawaited(GuideBridge.open(context));
    }
    return true;
  }

  late final Map<RensiAction, RemoteActionHandler> _remoteActions = {
    RensiAction.goHome: (i) => _remoteGoTo(AppSection.home, i),
    RensiAction.goMovies: (i) => _remoteGoTo(AppSection.movies, i),
    RensiAction.goSeries: (i) => _remoteGoTo(AppSection.series, i),
    RensiAction.goLive: (i) => _remoteGoTo(AppSection.live, i),
    RensiAction.goMyList: (i) => _remoteGoTo(AppSection.myList, i),
    RensiAction.goSettings: (i) => _remoteGoTo(AppSection.settings, i),
    RensiAction.goGuide: _remoteGuide,
  };

  /// En el teléfono Ajustes no cabe en la barra de cinco: es una pantalla.
  void _openSettingsRoute() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => widget.pageBuilder(context, AppSection.settings),
      ),
    );
  }

  // --- Foco -----------------------------------------------------------------

  /// Otra pantalla encima. Se mira otra vez al ir a pedir el foco: entre medias
  /// ha pasado un fotograma y pudo abrirse el reproductor.
  bool get _covered => ModalRoute.of(context)?.isCurrent == false;

  /// Teclado físico en tableta: una sección que gestiona sus flechas y no tiene
  /// nada más a la izquierda.
  void focusRail() {
    if (ResponsiveHelper.useNavigationRail(context)) _focusRail();
  }

  void _focusContent() {
    _railOwned = false;
    if (!ResponsiveHelper.useNavigationRail(context)) return;
    if (ModalRoute.of(context)?.isCurrent == false) {
      // Pedir el foco ahora se lo quitaría a la pantalla de encima.
      _focusOnReturn = true;
      return;
    }
    final section = _current;
    // Tras el fotograma: la sección que entra aún está excluida del foco.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || section != _current) return;
      if (_covered) {
        _focusOnReturn = true;
        return;
      }
      final scope = _scope(section)..requestFocus();
      if (scope.focusedChild == null) {
        // Una pantalla sin `autofocus`: el foco no puede quedarse en el aire.
        // Un fotograma más, por si la sección acaba de construirse.
        SchedulerBinding.instance.addPostFrameCallback((_) {
          if (!mounted || section != _current || _railOwned || _covered) return;
          if (scope.focusedChild == null) _focusFirst(scope, fields: _remote);
        });
        SchedulerBinding.instance.ensureVisualUpdate();
      }
      _settle();
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// Ocupa sitio en la pantalla.
  static bool _hasBox(FocusNode n) => n.rect.isFinite && !n.rect.isEmpty;

  static bool _isField(FocusNode n) =>
      n.context?.findAncestorStateOfType<EditableTextState>() != null;

  /// [fields]: también vale un campo de texto (con el mando no abre el teclado
  /// hasta el OK).
  static void _focusFirst(FocusScopeNode scope, {bool fields = true}) {
    final context = scope.context;
    if (context == null) return;
    final policy = FocusTraversalGroup.maybeOf(context);
    var first = policy?.findFirstFocus(scope, ignoreCurrentFocus: true);
    if (first == null || first == scope) return;
    if (!_hasBox(first) || (!fields && _isField(first))) {
      // Encogido a cero por una animación: enfocarlo no resaltaría nada.
      final seen = scope.traversalDescendants
          .where((n) => _hasBox(n) && (fields || !_isField(n)))
          .toList()
        ..sort((a, b) => a.rect.top != b.rect.top
            ? a.rect.top.compareTo(b.rect.top)
            : a.rect.left.compareTo(b.rect.left));
      if (seen.isEmpty) return;
      first = seen.first;
    }
    // La política recuerda por dónde vinieron las flechas y las desharía.
    policy?.invalidateScopeData(scope);
    first.requestFocus();
  }

  /// Contrato armazón ↔ sección: al entrar por primera vez, el foco está en un
  /// elemento que SE VE, aunque la sección termine de cargar después.
  ///
  /// Una página que mete contenido por encima de lo ya enfocado lo empuja fuera
  /// de la pantalla: nada resaltado y las flechas sin efecto. Mientras nadie
  /// haya pulsado nada en ella, se vuelve al primer elemento. Después de la
  /// primera pulsación el foco es del usuario y solo se rescata si se ha quedado
  /// en el aire (la sección quitó el elemento que lo tenía).
  void _settle() {
    final token = ++_settleToken;
    if (!_remote) return;
    void check(_) {
      if (!mounted || token != _settleToken) return;
      // Sin pedir fotogramas: solo mira los que haya por otros motivos.
      SchedulerBinding.instance.addPostFrameCallback(check);
      _watchFocus();
    }

    SchedulerBinding.instance.addPostFrameCallback(check);
  }

  void _watchFocus() {
    final section = _current;
    if (!mounted ||
        !_remote ||
        (_settleTimer?.isActive ?? false) ||
        !_lostIn(section)) {
      return;
    }
    // Puede ser un desplazamiento a medias.
    _settleTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted && section == _current && _lostIn(section)) {
        _focusFirst(_scope(section));
      }
    });
  }

  /// El foco es de [section] pero no se ve dónde está.
  bool _lostIn(AppSection section) {
    final scope = _scope(section);
    if (_railOwned || ModalRoute.of(context)?.isCurrent == false) return false;
    final focused = FocusManager.instance.primaryFocus;
    if (!scope.hasFocus) {
      // Arranque en una sección sin `autofocus`: el foco sigue en la ruta y la
      // primera tecla solo serviría para colocarlo. Si lo tiene otro (el raíl,
      // un diálogo), es suyo.
      return (focused == null || scope.ancestors.contains(focused)) &&
          scope.traversalDescendants.any(_hasBox);
    }
    final frame = scope.context?.findRenderObject();
    if (focused == null || frame is! RenderBox || !frame.attached) return false;
    if (focused is FocusScopeNode) return scope.traversalDescendants.isNotEmpty;
    if (!_hasBox(focused)) return scope.traversalDescendants.any(_hasBox);
    if (_touched.contains(section)) return false;
    final view = frame.localToGlobal(Offset.zero) & frame.size;
    return !focused.rect.overlaps(view);
  }

  void _focusRail([Object? id]) {
    _railOwned = true;
    _railNode(id ?? _current).requestFocus();
  }

  void _onRailFocus(bool focused) {
    if (focused) _railOwned = true;
    if (!focused) _disarmExit();
    if (focused != _railFocused) setState(() => _railFocused = focused);
  }

  void _onContentFocus(bool focused) {
    if (!focused || !_railOwned || !_remote) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted && _railOwned) _railNode(_current).requestFocus();
    });
  }

  static final Set<LogicalKeyboardKey> _okKeys = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.gameButtonA,
  };

  KeyEventResult _onShellKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // Mandos y teclados que envían ESCAPE. El ATRÁS de Android no se toca aquí:
    // si nadie consume la tecla, el sistema la convierte en `popRoute`.
    if (key == LogicalKeyboardKey.escape) {
      unawaited(_handleBack());
      return KeyEventResult.handled;
    }
    // Tecla GUÍA: la rejilla.
    if (key == LogicalKeyboardKey.guide) {
      unawaited(GuideBridge.open(context));
      return KeyEventResult.handled;
    }
    // Tecla «Live TV» del mando: TV en vivo, en el último canal.
    if (key == LogicalKeyboardKey.tv) {
      if (!widget.sections.contains(AppSection.live)) {
        return KeyEventResult.ignored;
      }
      LiveRedesign.lastChannelWanted = true;
      goTo(AppSection.live);
      EventBus().emit(LiveRedesign.lastChannelEvent, null);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _onContentKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // El OK que abrió la sección sigue apretado: que no pulse lo primero que
    // encuentre dentro.
    if (event is KeyRepeatEvent && _okKeys.contains(key)) {
      return KeyEventResult.handled;
    }
    final rtl = Directionality.of(context) == TextDirection.rtl;
    if (key !=
        (rtl ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft)) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null) return KeyEventResult.ignored;
    // En un campo de texto la flecha mueve el cursor.
    if (focused.context?.findAncestorStateOfType<EditableTextState>() != null) {
      return KeyEventResult.ignored;
    }
    final edge = focused is FocusScopeNode
        ? const FocusEdgeEnd()
        : focusEdge(focused, toRight: rtl);
    switch (edge) {
      case FocusEdgeNeighbour():
        return KeyEventResult.ignored;
      case FocusEdgeOffBand(:final node):
        node.requestFocus();
      case FocusEdgeEnd():
        // Con la tecla mantenida el borde frena: al raíl se entra a propósito.
        if (event is KeyDownEvent) _focusRail();
    }
    return KeyEventResult.handled;
  }

  // --- ATRÁS ----------------------------------------------------------------

  Future<void> _handleBack() async {
    if (!mounted) return;
    // Un campo de texto está cerrando su teclado con esta misma pulsación.
    if (TvFieldTraversal.ownsBack) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    if (View.of(context).viewInsets.bottom > 0) {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      return;
    }
    if (!_railFocused && _back(_current).handle()) return;

    if (!_remote) {
      if (_current != AppSection.home) {
        goTo(AppSection.home);
      } else {
        await _exit();
      }
      return;
    }
    if (!_railFocused) {
      _focusRail();
      return;
    }
    if (_exitArmed) {
      _disarmExit();
      await _exit();
      return;
    }
    setState(() => _exitArmed = true);
    _exitTimer?.cancel();
    _exitTimer = Timer(HomeShell.exitWindow, _disarmExit);
  }

  Future<void> _exit() async {
    // Salir a propósito no es que Android haya matado la app.
    await ResumePoint.save(closed: true);
    await SystemNavigator.pop();
  }

  void _disarmExit() {
    _exitTimer?.cancel();
    _exitTimer = null;
    if (_exitArmed && mounted) setState(() => _exitArmed = false);
  }

  // --- Construcción ---------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final rail = ResponsiveHelper.useNavigationRail(context);
    final shell = PopScope<Object?>(
      // En el teléfono, desde Inicio, ATRÁS es del sistema (sale sin aviso y
      // con el gesto predictivo).
      canPop: !_remote && _current == AppSection.home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBack());
      },
      child: RemoteActionScope(
        actions: _remoteActions,
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          onKeyEvent: _onShellKey,
          child: rail ? _withRail(context) : _phone(context),
        ),
      ),
    );
    if (_remote) return shell;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: TouchChrome.barsFor(Theme.of(context).brightness),
      child: shell,
    );
  }

  Widget _withRail(BuildContext context) {
    final c = RensiColors.of(context);
    final expandable = _remote;
    final width = expandable ? TvNavRail.width : TvNavRail.tabletWidth;
    final expanded = expandable && _railFocused;
    // Al tacto, el recorte de la cámara (apaisado) o la barra de navegación
    // pueden caer en el lado del raíl: se suma a su ancho. En TV es siempre 0.
    final insets = MediaQuery.paddingOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final lead = _remote ? 0.0 : (rtl ? insets.right : insets.left);
    final dim = Color.alphaBlend(c.scrim, c.bg);
    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(
        children: [
          PositionedDirectional(
            start: width + lead,
            end: 0,
            top: 0,
            bottom: _remote ? 0 : insets.bottom,
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: _onContentFocus,
              onKeyEvent: _onContentKey,
              child: _remote
                  ? _pages()
                  : MediaQuery.removePadding(
                      context: context,
                      removeLeft: !rtl,
                      removeRight: rtl,
                      removeBottom: true,
                      child: _pages(),
                    ),
            ),
          ),
          if (expandable)
            PositionedDirectional(
              start: width,
              end: 0,
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: expanded ? 1 : 0,
                  duration: RensiMotion.resolve(
                      context, expanded ? RensiMotion.panelIn : RensiMotion.panelOut),
                  child: ColoredBox(
                    color: c.scrim,
                    // Junto al raíl abierto, opaco: lo que tapa a medias (los
                    // recuentos del panel de categorías) asomaba suelto.
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Container(
                        width: TvNavRail.expandedWidth - width + 72,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: AlignmentDirectional.centerStart,
                            end: AlignmentDirectional.centerEnd,
                            colors: [dim, dim, dim.withValues(alpha: 0)],
                            stops: const [0, 0.92, 1],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: expanded ? TvNavRail.expandedWidth : width + lead,
            child: FocusScope(
              // Ámbito propio: ni el raíl ve el contenido ni al revés; solo se
              // cruza por donde dice este armazón.
              debugLabel: 'rail',
              onFocusChange: _onRailFocus,
              child: RensiTextScale(child: TvNavRail(
                head: _sourceEntry(context),
                entries: [
                  RailEntry(
                    id: 'search',
                    label: context.loc.search,
                    icon: RensiIcons.search,
                    onSelect: widget.onSearch,
                  ),
                  // Solo con el asistente encendido en Ajustes. Sin clave
                  // también: dentro es donde se pone.
                  if (AssistantSettings.instance.on.value)
                    RailEntry(
                      id: 'assistant',
                      label: context.loc.asi_title,
                      icon: RensiIcons.assistant,
                      onSelect: () => openAssistant(context),
                    ),
                  for (final s in widget.sections)
                    if (s != AppSection.settings) _sectionEntry(context, s),
                  // «Traer aquí»: seguir en esta tele lo que se ve en otra.
                  if (handoffOnNow())
                    RailEntry(
                      id: 'traer',
                      label: context.loc.env_bring,
                      hint: context.loc.env_bring_help,
                      icon: RensiIcons.castOn,
                      onSelect: () => bringHere(context),
                    ),
                  if (!_remote && CastEntry.available)
                    RailEntry(
                      id: 'cast',
                      label: context.loc.mov_cast_short,
                      hint: context.loc.cast_to_tv,
                      icon: CastEntry.activeIn(context)
                          ? RensiIcons.castOn
                          : RensiIcons.cast,
                      onSelect: () => CastEntry.openRemote?.call(context),
                    ),
                ],
                footer: _sectionEntry(context, AppSection.settings),
                nodeFor: _railNode,
                expanded: expanded,
                expandable: expandable,
                onExit: _focusContent,
              )),
            ),
          ),
          if (_exitArmed)
            Positioned(
              left: 0,
              right: 0,
              bottom: RensiSpace.s6,
              child: RensiTextScale(child: Builder(builder: _exitNotice)),
            ),
          if (widget.overlay != null)
            Positioned(top: 0, left: 0, right: 0, child: widget.overlay!),
        ],
      ),
    );
  }

  RailEntry _sectionEntry(BuildContext context, AppSection s) => RailEntry(
        id: s,
        label: s.label(context),
        icon: s.resolve(s == _current),
        selected: s == _current,
        onSelect: () => _remote ? goTo(s) : _tapSection(s),
      );

  RailEntry _sourceEntry(BuildContext context) => RailEntry(
        id: 'source',
        label: widget.playlist.name,
        hint: context.loc.nav_source_active,
        initial: _initial(widget.playlist.name),
        onSelect: _openSources,
      );

  static String _initial(String name) {
    final t = name.trim();
    return t.isEmpty ? '?' : t.characters.first.toUpperCase();
  }

  void _openSources() => unawaited(
      showSourcePanel(context, active: widget.playlist, section: _current));

  Widget _exitNotice(BuildContext context) {
    final c = RensiColors.of(context);
    return Center(
      child: Semantics(
        liveRegion: true,
        child: Container(
          key: const ValueKey('exit_notice'),
          padding: const EdgeInsets.symmetric(
              horizontal: RensiSpace.s5, vertical: RensiSpace.s3),
          decoration: BoxDecoration(
            color: c.surface3,
            borderRadius: RensiRadius.controlAll,
            border: Border.all(color: c.hairline2),
          ),
          child: Text(
            context.loc.nav_exit_again,
            style: RensiType.of(context).bodyLarge.copyWith(color: c.text),
          ),
        ),
      ),
    );
  }

  Widget _phone(BuildContext context) {
    // Una tableta o un plegable que se estrecha con Ajustes abierto: siguen ahí,
    // con su estado. Traen su propio título, así que la barra superior sobra.
    final settings = _current == AppSection.settings;
    return Scaffold(
      body: Stack(
        children: [
          Column(
            children: [
              if (!settings)
                PhoneTopBar(
                  playlist: widget.playlist,
                  onSource: _openSources,
                  onDownloads: widget.onDownloads,
                  onSearch: widget.onSearch,
                  onAssistant: AssistantSettings.instance.on.value
                      ? () => openAssistant(context)
                      : null,
                  onSettings: _openSettingsRoute,
                ),
              Expanded(
                child: MediaQuery.removePadding(
                  context: context,
                  removeTop: !settings,
                  child: _pages(),
                ),
              ),
            ],
          ),
          if (widget.overlay != null)
            Positioned(top: 0, left: 0, right: 0, child: widget.overlay!),
        ],
      ),
      bottomNavigationBar: PhoneBottomBar(
        sections: _destinations,
        current: _current,
        onTap: _tapSection,
      ),
    );
  }

  Widget _pages() {
    _visited.add(_current);
    final index = widget.sections.indexOf(_current);
    if (!_remote) {
      // Teclado físico: el recorrido no se queda encerrado en la sección.
      final rail = ResponsiveHelper.useNavigationRail(context);
      for (final s in widget.sections) {
        _scope(s)
          ..traversalEdgeBehavior = TraversalEdgeBehavior.parentScope
          ..directionalTraversalEdgeBehavior = rail
              ? TraversalEdgeBehavior.stop
              : TraversalEdgeBehavior.parentScope;
      }
    }
    return IndexedStack(
      key: _pagesKey,
      index: index < 0 ? 0 : index,
      sizing: StackFit.expand,
      children: [
        for (final s in widget.sections)
          // Las ocultas siguen montadas, pero fuera del recorrido del foco: si
          // no, la cruceta se mete en una página invisible.
          ExcludeFocus(
            key: ValueKey(s),
            excluding: s != _current,
            child: TickerMode(
              enabled: s == _current,
              child: _visited.contains(s)
                  ? SectionBackScope(
                      controller: _back(s),
                      child: SectionCategoriesScope(
                        controller: _categoriesOf(s),
                        child: FocusScope(
                          node: _scope(s),
                          child: Builder(
                            builder: (context) =>
                                widget.pageBuilder(context, s),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ),
      ],
    );
  }
}
