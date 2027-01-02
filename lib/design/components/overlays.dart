// Diálogo, panel lateral / hoja, menú contextual y aviso (toast).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/components/buttons.dart';
import 'package:rensi_iptv/design/components/list_row.dart';
import 'package:rensi_iptv/design/rensi_focus.dart';
import 'package:rensi_iptv/design/rensi_icons.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';
import 'package:rensi_iptv/design/rensi_typography.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

/// Raíz común de todo lo que se abre en una ruta propia.
Widget _surface(Widget child, {required bool overVideo}) {
  final content = RensiTextScale(
    child: FocusTraversalGroup(
      policy: RensiTraversalPolicy(),
      child: Material(
        type: MaterialType.transparency,
        child: Builder(
          builder: (context) => DefaultTextStyle.merge(
            style: RensiType.of(context)
                .body
                .heritable
                .copyWith(color: RensiColors.of(context).text),
            child: child,
          ),
        ),
      ),
    ),
  );
  return overVideo ? RensiDarkScope(child: content) : content;
}

class _FadeRoute<T> extends PopupRoute<T> {
  _FadeRoute({
    required this.builder,
    required this.barrier,
    required this.label,
    required this.inDuration,
    required this.outDuration,
    this.slide,
    this.dismissible = true,
  });

  final WidgetBuilder builder;
  final Color? barrier;
  final String label;
  final Duration inDuration, outDuration;

  /// Desplazamiento inicial en fracciones del hijo.
  final Offset? slide;
  final bool dismissible;

  @override
  Color? get barrierColor => barrier;
  @override
  bool get barrierDismissible => dismissible;
  @override
  String get barrierLabel => label;
  @override
  Duration get transitionDuration => inDuration;
  @override
  Duration get reverseTransitionDuration => outDuration;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation,
          Animation<double> secondaryAnimation) =>
      Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          child: RensiModalFocus(child: builder(context)));

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    final curved = CurvedAnimation(
        parent: animation,
        curve: RensiMotion.enter,
        reverseCurve: RensiMotion.exit);
    final faded = FadeTransition(opacity: curved, child: child);
    if (slide == null) return faded;
    return SlideTransition(
      position: Tween(begin: slide, end: Offset.zero).animate(curved),
      textDirection: Directionality.of(context),
      child: faded,
    );
  }
}

/// Mientras el diálogo, el menú o el panel esté encima, el foco es suyo. Si la
/// pantalla de debajo lo pide (se rehace al llegar datos y enfoca una tarjeta),
/// se recupera en el acto: si no, el mando movería lo de debajo y los botones
/// de aquí no se alcanzarían.
///
/// Lo llevan ya el diálogo, el menú y el panel de Rensi. Un diálogo que aún se
/// abre con `showDialog` lo pone como raíz de su `builder`.
class RensiModalFocus extends StatefulWidget {
  const RensiModalFocus({super.key, required this.child});
  final Widget child;
  @override
  State<RensiModalFocus> createState() => _RensiModalFocusState();
}

class _RensiModalFocusState extends State<RensiModalFocus> {
  bool _queued = false;

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_check);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_check);
    super.dispose();
  }

  /// El ámbito de foco de la ruta.
  FocusScopeNode? _scope;
  ModalRoute<dynamic>? _route;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scope = FocusScope.of(context);
    _route = ModalRoute.of(context);
  }

  bool get _stolen {
    final route = _route;
    final scope = _scope;
    final at = FocusManager.instance.primaryFocus?.context;
    // Una capa suelta con foco propio (sin pantalla: un panel sobre todo, un
    // aviso con botones) no es «lo de debajo»: el foco es suyo.
    if (at != null && at.mounted && ModalRoute.of(at) == null) return false;
    return mounted &&
        scope != null &&
        route != null &&
        route.isCurrent &&
        route.isActive &&
        scope.context != null &&
        FocusManager.instance.primaryFocus != null &&
        !scope.hasFocus;
  }

  void _check() {
    if (_queued || !_stolen) return;
    _queued = true;
    // Aparte: el gestor del foco está avisando de este mismo cambio.
    scheduleMicrotask(() {
      _queued = false;
      if (_stolen) _scope!.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<T?> _open<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  required bool overVideo,
  Color? barrier,
  Offset? slide,
  bool panel = false,
  bool dismissible = true,
}) {
  final tv = RensiFormFactor.of(context).isTv;
  final (enter, exit) = !panel
      ? (RensiMotion.fade, RensiMotion.fade)
      : tv
          ? (RensiMotion.panelIn, RensiMotion.panelOut)
          : (RensiMotion.panelInTouch, RensiMotion.panelOutTouch);
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return navigator.push(_FadeRoute<T>(
    label: AppLocalizations.of(context)?.dis_close ?? '',
    barrier: barrier ?? Colors.transparent,
    inDuration: RensiMotion.resolve(context, enter),
    outDuration: RensiMotion.resolve(context, exit),
    slide: slide,
    dismissible: dismissible,
    builder: (context) =>
        themes.wrap(_surface(Builder(builder: builder), overVideo: overVideo)),
  ));
}

// ---------------------------------------------------------------------------
// Diálogo
// ---------------------------------------------------------------------------

/// Botón de un diálogo. Al pulsarlo se cierra y devuelve [value].
@immutable
class RensiDialogAction<T> {
  const RensiDialogAction({
    required this.label,
    required this.value,
    this.style = RensiButtonStyle.secondary,
    this.autofocus = false,
  });

  final String label;
  final T value;
  final RensiButtonStyle style;
  final bool autofocus;
}

/// Confirmaciones con una acción destructiva («Borrar», «Restaurar»…) que
/// solo se contestan delante de la TV: las que se abren mientras [tvOnly]
/// dice que sí (una orden del asistente). La app lo apunta en sus preguntas
/// solo-TV (lib/widgets/tv_only_checks.dart). Las demás aceptan el mando del
/// móvil, como siempre.
abstract final class RensiDestructivePrompts {
  static int _open = 0;
  static bool get open => _open > 0;

  /// Lo pone la app: true mientras lo que se abra deba ser solo-TV.
  static bool Function()? tvOnly;
}

/// Diálogo modal. ATRÁS lo cierra y devuelve null. El foco empieza en la acción
/// marcada con `autofocus`; si hay una destructiva, en la primera que NO lo es;
/// si no, en la primera.
Future<T?> showRensiDialog<T>(
  BuildContext context, {
  required String title,
  String? message,
  Widget? content,
  required List<RensiDialogAction<T>> actions,
  bool dismissible = true,
  bool overVideo = false,
}) {
  assert(actions.isNotEmpty, 'un diálogo sin botones deja atrapado al mando');
  var first = actions.indexWhere((a) => a.autofocus);
  if (first < 0) {
    first = actions.indexWhere((a) => a.style != RensiButtonStyle.destructive);
  }
  if (first < 0) first = 0;
  final counted =
      actions.any((a) => a.style == RensiButtonStyle.destructive) &&
          (RensiDestructivePrompts.tvOnly?.call() ?? false);
  final Future<T?> shown;
  if (counted) RensiDestructivePrompts._open++;
  try {
    shown = _open<T>(
    context,
    overVideo: overVideo,
    barrier: RensiColors.of(context).scrimDialog,
    dismissible: dismissible,
    builder: (context) {
      final c = RensiColors.of(context);
      final t = RensiType.of(context);
      final m = RensiMetrics.of(context);
      final size = MediaQuery.sizeOf(context);
      final maxWidth = m.isTv
          ? RensiPanelWidth.dialog
          : math.min(size.width - 48, m.formFactor == RensiFormFactor.phone ? 360.0 : 440.0);
      return SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxWidth: maxWidth, maxHeight: size.height - 2 * m.marginV),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: RensiRadius.containerAll,
                border: Border.all(color: c.hairline),
              ),
              child: _DialogScroll(
                // Un [content] con foco propio se recorre foco a foco.
                enabled: content == null,
                builder: (scroll) => Padding(
                padding: const EdgeInsets.all(RensiSpace.s5),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Semantics(
                      header: true,
                      namesRoute: true,
                      child: Text(title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: t.title.copyWith(color: c.text)),
                    ),
                    Flexible(
                      child: SingleChildScrollView(
                        controller: scroll,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (message != null)
                              Padding(
                                padding:
                                    const EdgeInsets.only(top: RensiSpace.s2),
                                child: Text(message,
                                    style: t.bodyLarge
                                        .copyWith(color: c.text2)),
                              ),
                            if (content != null)
                              Padding(
                                padding:
                                    const EdgeInsets.only(top: RensiSpace.s4),
                                child: content,
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: RensiSpace.s5),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: RensiSpace.s2,
                      runSpacing: RensiSpace.s2,
                      children: [
                        for (final (i, a) in actions.indexed)
                          RensiButton(
                            key: ValueKey('f:dialogo:$i'),
                            label: a.label,
                            style: a.style,
                            maxLines: 2,
                            autofocus: i == first,
                            onPressed: () => Navigator.of(context).pop(a.value),
                          ),
                      ],
                    ),
                  ],
                ),
              )),
            ),
          ),
        ),
      );
    },
    );
  } catch (_) {
    // No llegó a abrirse: no queda contada.
    if (counted) RensiDestructivePrompts._open--;
    rethrow;
  }
  return shown.whenComplete(() {
    if (counted) RensiDestructivePrompts._open--;
  });
}

/// ARRIBA y ABAJO desplazan el mensaje mientras quede algo oculto; después, la
/// tecla sigue su camino. Sin esto, un mensaje largo no se podría leer: el foco
/// vive en los botones y el texto no lo recibe.
class _DialogScroll extends StatefulWidget {
  const _DialogScroll({required this.enabled, required this.builder});
  final bool enabled;
  final Widget Function(ScrollController) builder;
  @override
  State<_DialogScroll> createState() => _DialogScrollState();
}

class _DialogScrollState extends State<_DialogScroll> {
  static const double _step = 88;
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final sign = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowUp => -1,
      LogicalKeyboardKey.arrowDown => 1,
      _ => 0,
    };
    if (!widget.enabled ||
        sign == 0 ||
        event is KeyUpEvent ||
        !_scroll.hasClients) {
      return KeyEventResult.ignored;
    }
    final p = _scroll.position;
    final to = (p.pixels + sign * _step)
        .clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < 0.5) return KeyEventResult.ignored;
    p.jumpTo(to);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _onKey,
        child: widget.builder(_scroll),
      );
}

// ---------------------------------------------------------------------------
// Panel lateral (TV) / hoja (móvil)
// ---------------------------------------------------------------------------

/// En TV, panel flotante a la derecha; en móvil, hoja inferior; en tableta,
/// hoja centrada. [builder] recibe un contexto dentro del panel y pone filas,
/// normalmente un `ListView(shrinkWrap: true)`; alguna debe llevar `autofocus`.
/// ATRÁS lo cierra y el foco vuelve a donde estaba.
Future<T?> showRensiPanel<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
  double width = RensiPanelWidth.side,
  bool overVideo = false,
}) {
  final m = RensiMetrics.of(context);
  return _open<T>(
    context,
    overVideo: overVideo,
    panel: true,
    barrier: overVideo ? null : RensiColors.of(context).scrim,
    slide: m.isTv ? const Offset(0.08, 0) : const Offset(0, 0.2),
    builder: (context) {
      final c = RensiColors.of(context);
      final t = RensiType.of(context);
      final size = MediaQuery.sizeOf(context);
      final body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!m.isTv)
            Center(
              child: Container(
                width: 32,
                height: 4,
                margin: const EdgeInsets.only(top: RensiSpace.s2),
                decoration: BoxDecoration(
                    color: c.surface3, borderRadius: RensiRadius.fullAll),
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
                RensiSpace.s5, RensiSpace.s5, RensiSpace.s5, RensiSpace.s3),
            child: Semantics(
              header: true,
              namesRoute: true,
              child: Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.title.copyWith(color: c.text)),
            ),
          ),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  RensiSpace.s3, 0, RensiSpace.s3, RensiSpace.s3),
              child: Builder(builder: builder),
            ),
          ),
        ],
      );
      final color = overVideo ? c.overVideo : c.surface;
      if (m.isTv) {
        return Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Container(
            width: width,
            margin: EdgeInsetsDirectional.only(
                end: m.marginH, top: m.marginV, bottom: m.marginV),
            constraints: BoxConstraints(maxHeight: size.height - 2 * m.marginV),
            decoration: BoxDecoration(
              color: color,
              borderRadius: RensiRadius.containerAll,
              border: Border.all(color: c.hairline),
            ),
            child: body,
          ),
        );
      }
      return Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: size.width >= 600 ? RensiPanelWidth.tabletSheet : size.width,
            maxHeight: size.height * 0.9,
          ),
          decoration: BoxDecoration(
              color: color, borderRadius: RensiRadius.sheetTopOnly),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom),
              child: body,
            ),
          ),
        ),
      );
    },
  );
}

/// Panel con una lista de opciones excluyentes. Devuelve la elegida, o null con
/// ATRÁS. El foco empieza en la activa.
Future<T?> showRensiChoice<T>(
  BuildContext context, {
  required String title,
  required List<(T value, String label)> options,
  required T current,
  double width = RensiPanelWidth.side,
  bool overVideo = false,
}) {
  final active = math.max(0, options.indexWhere((o) => o.$1 == current));
  return showRensiPanel<T>(
    context,
    title: title,
    width: width,
    overVideo: overVideo,
    builder: (context) => _ActiveList(
      activeIndex: active,
      itemCount: options.length,
      itemBuilder: (context, i) => RensiListRow.radio(
        key: ValueKey('f:opcion:$i'),
        title: options[i].$2,
        on: options[i].$1 == current,
        autofocus: i == active,
        onPressed: () => Navigator.of(context).pop(options[i].$1),
      ),
    ),
  );
}

/// Lista que arranca con la opción activa a la vista (si no, `autofocus` no la
/// encontraría en una lista larga).
class _ActiveList extends StatefulWidget {
  const _ActiveList({
    required this.activeIndex,
    required this.itemCount,
    required this.itemBuilder,
  });
  final int activeIndex, itemCount;
  final IndexedWidgetBuilder itemBuilder;
  @override
  State<_ActiveList> createState() => _ActiveListState();
}

class _ActiveListState extends State<_ActiveList> {
  ScrollController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _controller ??= ScrollController(
      initialScrollOffset: math.max(0, widget.activeIndex - 3) *
          RensiMetrics.of(context).rowHeight,
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListView.builder(
        controller: _controller,
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: widget.itemCount,
        itemBuilder: widget.itemBuilder,
      );
}

// ---------------------------------------------------------------------------
// Menú contextual
// ---------------------------------------------------------------------------

@immutable
class RensiMenuItem<T> {
  const RensiMenuItem({
    required this.label,
    required this.value,
    this.icon,
    this.destructive = false,
    this.enabled = true,
  });
  final String label;
  final T value;
  final IconData? icon;
  final bool destructive, enabled;
}

/// Menú contextual (OK largo o MENU). [context] es el del elemento: en TV se
/// abre a su lado; en móvil, como hoja. El foco empieza en la primera opción no
/// destructiva.
Future<T?> showRensiMenu<T>(
  BuildContext context, {
  required List<RensiMenuItem<T>> items,
  String? title,
  bool overVideo = false,
}) {
  final m = RensiMetrics.of(context);
  // La primera que no destruye; si no hay, la primera que admite foco: sin foco
  // el mando se queda sin menú.
  var first = items.indexWhere((i) => i.enabled && !i.destructive);
  if (first < 0) first = items.indexWhere((i) => i.enabled);
  Widget rows(BuildContext context) => ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          for (final (i, item) in items.indexed)
            RensiListRow(
              key: ValueKey('f:menu:$i'),
              title: item.label,
              icon: item.icon,
              destructive: item.destructive,
              enabled: item.enabled,
              autofocus: i == first,
              onPressed: () => Navigator.of(context).pop(item.value),
            ),
        ],
      );
  if (!m.isTv) {
    return showRensiPanel<T>(context,
        title: title ?? '', overVideo: overVideo, builder: rows);
  }

  final box = context.findRenderObject();
  final anchor = box is RenderBox && box.hasSize
      ? box.localToGlobal(Offset.zero) & box.size
      : null;
  return _open<T>(
    context,
    overVideo: overVideo,
    barrier: overVideo ? null : RensiColors.of(context).scrim,
    builder: (context) {
      final c = RensiColors.of(context);
      return CustomSingleChildLayout(
        delegate: _MenuLayout(anchor, m, Directionality.of(context)),
        child: Semantics(
          namesRoute: title != null,
          label: title,
          explicitChildNodes: true,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: overVideo ? c.overVideo : c.surface,
              borderRadius: RensiRadius.containerAll,
              border: Border.all(color: c.hairline),
            ),
            child: Padding(
              padding: const EdgeInsets.all(RensiSpace.s1),
              child: rows(context),
            ),
          ),
        ),
      );
    },
  );
}

class _MenuLayout extends SingleChildLayoutDelegate {
  _MenuLayout(this.anchor, this.m, this.direction);
  final Rect? anchor;
  final RensiMetrics m;
  final TextDirection direction;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        minWidth: RensiPanelWidth.contextMenu,
        maxWidth: RensiPanelWidth.contextMenu,
        maxHeight: constraints.maxHeight - 2 * m.marginV,
      );

  @override
  Offset getPositionForChild(Size size, Size child) {
    final a = anchor ??
        Rect.fromCenter(
            center: size.center(Offset.zero), width: child.width, height: 0);
    final maxX = size.width - m.marginH - child.width;
    final maxY = size.height - m.marginV - child.height;
    final end = a.right + RensiSpace.s2;
    final start = a.left - RensiSpace.s2 - child.width;
    // Al lado del elemento; si no cabe, al otro; si tampoco, encima.
    double x;
    if (direction == TextDirection.ltr) {
      x = end <= maxX ? end : (start >= m.marginH ? start : maxX);
    } else {
      x = start >= m.marginH ? start : (end <= maxX ? end : m.marginH);
    }
    return Offset(x.clamp(m.marginH, math.max(m.marginH, maxX)),
        a.top.clamp(m.marginV, math.max(m.marginV, maxY)));
  }

  @override
  bool shouldRelayout(_MenuLayout old) => old.anchor != anchor;
}

// ---------------------------------------------------------------------------
// Aviso (toast)
// ---------------------------------------------------------------------------

/// Aviso breve. En TV, arriba y centrado, nunca enfocable y sin acción (una
/// acción pide un diálogo). En móvil, abajo y admite UNA acción. Uno a la vez.
abstract final class RensiToast {
  static OverlayEntry? _entry;
  static Timer? _timer;

  static void show(
    BuildContext context,
    String message, {
    IconData? icon,
    bool isError = false,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    hide();
    // Sin pantalla a mano se pasa el contexto del propio Overlay, y `maybeOf`
    // solo mira hacia arriba: no se encontraría a sí mismo.
    final own = context is StatefulElement ? context.state : null;
    final overlay =
        own is OverlayState ? own : Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    final themes = InheritedTheme.capture(from: context, to: overlay.context);
    final entry = OverlayEntry(
      builder: (context) => themes.wrap(RensiTextScale(
        child: _Toast(
          message: message,
          icon: icon ?? (isError ? RensiIcons.error : null),
          isError: isError,
          actionLabel: actionLabel,
          onAction: onAction,
        ),
      )),
    );
    _entry = entry;
    overlay.insert(entry);
    // Con lector de pantalla hace falta tiempo para oírlo y llegar al botón.
    final slow = MediaQuery.maybeOf(context)?.accessibleNavigation ?? false;
    _timer = Timer(
        (isError ? RensiMotion.toastError : RensiMotion.toast) *
            (slow ? 3 : 1),
        hide);
  }

  static void hide() {
    _timer?.cancel();
    _timer = null;
    final e = _entry;
    _entry = null;
    if (e != null && e.mounted) e.remove();
  }
}

class _Toast extends StatelessWidget {
  const _Toast({
    required this.message,
    required this.icon,
    required this.isError,
    this.actionLabel,
    this.onAction,
  });
  final String message;
  final IconData? icon;
  final bool isError;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final hasAction = !m.isTv && onAction != null && actionLabel != null;
    final card = Container(
      constraints: BoxConstraints(
          minHeight: m.isTv ? 44 : 48,
          maxWidth: m.isTv ? 560 : double.infinity),
      padding: const EdgeInsets.symmetric(
          horizontal: RensiSpace.s4, vertical: RensiSpace.s2),
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: RensiRadius.controlAll,
        border: Border.all(color: c.hairline2),
      ),
      child: Row(
        mainAxisSize: m.isTv ? MainAxisSize.min : MainAxisSize.max,
        children: [
          if (icon != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: RensiSpace.s2),
              child: Icon(icon,
                  size: 20, color: isError ? c.errorText : c.accentText),
            ),
          Flexible(
            fit: m.isTv ? FlexFit.loose : FlexFit.tight,
            child: Text(message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(color: c.text)),
          ),
          if (hasAction)
            TextButton(
              onPressed: () {
                RensiToast.hide();
                onAction!();
              },
              child: Text(actionLabel!,
                  style: t.bodyStrong.copyWith(color: c.accentText)),
            ),
        ],
      ),
    );
    final live = Semantics(liveRegion: true, child: card);
    return Positioned.fill(
      child: IgnorePointer(
        ignoring: !hasAction,
        child: SafeArea(
          child: Align(
            alignment: m.isTv ? Alignment.topCenter : Alignment.bottomCenter,
            child: Padding(
              padding: m.isTv
                  ? EdgeInsets.only(top: m.marginV)
                  // Por encima de la barra de navegación (64).
                  : const EdgeInsets.fromLTRB(12, 0, 12, 76),
              child: Material(
                type: MaterialType.transparency,
                child: _FadeIn(child: live),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FadeIn extends StatelessWidget {
  const _FadeIn({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: RensiMotion.resolve(context, RensiMotion.fade),
        builder: (context, v, child) => Opacity(opacity: v, child: child),
        child: child,
      );
}
