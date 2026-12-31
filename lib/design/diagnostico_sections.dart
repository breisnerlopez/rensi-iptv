import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/design/design.dart';

/// Una sección de [RensiSectionsScreen].
@immutable
class RensiSection {
  const RensiSection({
    required this.id,
    required this.icon,
    required this.title,
    required this.builder,
    this.subtitle,
  });

  final String id, title;
  final String? subtitle;
  final IconData icon;

  /// Contenido, sin desplazamiento propio: lo pone la pantalla.
  final WidgetBuilder builder;
}

/// Índice a un lado y contenido al otro (TV y tableta ancha); en el móvil, una
/// lista que abre cada sección en su propia página.
///
/// Con el mando: ARRIBA y ABAJO en el índice cambian el contenido; OK o el lado
/// del contenido entran en él; ATRÁS o el lado contrario vuelven a la sección
/// de la que se vino, y otro ATRÁS sale.
class RensiSectionsScreen extends StatefulWidget {
  const RensiSectionsScreen({
    super.key,
    required this.title,
    required this.sections,
    this.initial,
  });

  final String title;
  final List<RensiSection> sections;

  /// [RensiSection.id] con el que se abre.
  final String? initial;

  @override
  State<RensiSectionsScreen> createState() => _RensiSectionsScreenState();
}

class _RensiSectionsScreenState extends State<RensiSectionsScreen> {
  late String _selected = widget.initial ?? widget.sections.first.id;
  final Map<String, FocusNode> _nodes = {};
  final _pane = FocusNode(
    debugLabel: 'dia-pane',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _scroll = ScrollController();
  bool _cameFromPane = false, _paneFocused = false;

  FocusNode _node(String id) =>
      _nodes.putIfAbsent(id, () => FocusNode(debugLabel: 'dia-index-$id'));

  @override
  void didUpdateWidget(RensiSectionsScreen old) {
    super.didUpdateWidget(old);
    if (!widget.sections.any((s) => s.id == _selected)) {
      _selected = widget.sections.first.id;
    }
  }

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    _pane.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onIndexFocus(String id, bool focused) {
    if (!focused) return;
    if (_cameFromPane) {
      _cameFromPane = false;
      // La geometría elige la fila que cae enfrente; se vuelve a la propia.
      if (id != _selected) return _node(_selected).requestFocus();
    }
    _select(id);
  }

  void _select(String id) {
    if (id == _selected) return;
    setState(() => _selected = id);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _enterPane() {
    for (final n in _pane.descendants) {
      if (n.canRequestFocus && !n.skipTraversal && n.context != null) {
        n.requestFocus();
        return;
      }
    }
  }

  /// Hacia el contenido se entra siempre por el principio, no por lo que caiga
  /// a la altura de la fila del índice.
  KeyEventResult _onIndexKey(FocusNode node, KeyEvent event) {
    final towardsPane = Directionality.of(context) == TextDirection.ltr
        ? LogicalKeyboardKey.arrowRight
        : LogicalKeyboardKey.arrowLeft;
    if (event is KeyUpEvent || event.logicalKey != towardsPane) {
      return KeyEventResult.ignored;
    }
    _enterPane();
    return KeyEventResult.handled;
  }

  void _openPage(RensiSection s) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => _SectionPage(title: s.title, builder: s.builder),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final wide = m.isTv || MediaQuery.sizeOf(context).width >= 720;
    return wide ? _wide(context, m) : _narrow(context, m);
  }

  Widget _narrow(BuildContext context, RensiMetrics m) => RensiScreen(
    appBar: AppBar(title: Text(widget.title)),
    child: SafeArea(
      child: ListView(
        padding: m.screenPadding,
        children: [
          for (final s in widget.sections)
            RensiListRow(
              key: ValueKey('f:seccion:${s.id}'),
              icon: s.icon,
              title: s.title,
              subtitle: s.subtitle,
              chevron: true,
              onPressed: () => _openPage(s),
            ),
        ],
      ),
    ),
  );

  Widget _wide(BuildContext context, RensiMetrics m) {
    final t = RensiType.of(context);
    final section = widget.sections.firstWhere((s) => s.id == _selected);
    return PopScope<Object?>(
      canPop: !_paneFocused,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _paneFocused) _node(_selected).requestFocus();
      },
      child: RensiScreen(
        appBar: m.isTv ? null : AppBar(title: Text(widget.title)),
        child: SafeArea(
          child: Padding(
            padding: EdgeInsetsDirectional.only(
              start: m.marginH,
              end: m.marginH,
              top: m.marginV,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: RensiPanelWidth.settingsIndex,
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: _onIndexKey,
                    child: RensiFocusZone(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (m.isTv)
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: RensiSpace.s4,
                              ),
                              child: Semantics(
                                header: true,
                                child: Text(
                                  widget.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.title,
                                ),
                              ),
                            ),
                          Expanded(
                            child: ListView(
                              padding: EdgeInsets.only(bottom: m.marginV),
                              children: [
                                for (final s in widget.sections)
                                  RensiListRow(
                                    key: ValueKey('f:seccion:${s.id}'),
                                    focusNode: _node(s.id),
                                    autofocus: s.id == _selected,
                                    icon: s.icon,
                                    title: s.title,
                                    selected: s.id == _selected,
                                    onFocusChange: (f) =>
                                        _onIndexFocus(s.id, f),
                                    onPressed: () {
                                      _select(s.id);
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) {
                                            if (mounted) _enterPane();
                                          });
                                    },
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: RensiSpace.s5),
                Expanded(
                  child: Focus(
                    focusNode: _pane,
                    onFocusChange: (f) {
                      if (f) _cameFromPane = true;
                      setState(() => _paneFocused = f);
                    },
                    child: RensiFocusZone(
                      child: SingleChildScrollView(
                        controller: _scroll,
                        padding: EdgeInsets.only(bottom: m.marginV),
                        child: KeyedSubtree(
                          key: ValueKey(section.id),
                          child: Builder(builder: section.builder),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SectionPage extends StatelessWidget {
  const _SectionPage({required this.title, required this.builder});
  final String title;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    return RensiScreen(
      appBar: AppBar(title: Text(title)),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: m.screenPadding,
          child: Builder(builder: builder),
        ),
      ),
    );
  }
}

/// Dato: rótulo y valor. Recibe el foco para poder bajar por la lista con el
/// mando; OK enseña el valor entero cuando no cabe.
class RensiInfoRow extends StatelessWidget {
  const RensiInfoRow({
    super.key,
    required this.label,
    required this.value,
    this.warning = false,
    this.closeLabel = 'OK',
    this.autofocus = false,
  });

  final String label, value, closeLabel;
  final bool warning, autofocus;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    return RensiFocusable(
      autofocus: autofocus,
      isButton: false,
      semanticLabel: '$label: $value',
      onPressed: () => showRensiDialog<void>(
        context,
        title: label,
        message: value,
        actions: [RensiDialogAction(label: closeLabel, value: null)],
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: m.isTv ? 36 : 48),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: m.rowPadding,
            vertical: RensiSpace.s1,
          ),
          child: Builder(
            builder: (context) {
              final tone = RensiTone.of(context);
              final bad = tone.onPlate ? c.errorInk : c.errorText;
              return ExcludeSemantics(
                child: Row(
                  children: [
                    if (warning)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          end: RensiSpace.s2,
                        ),
                        child: Icon(RensiIcons.warning, size: 18, color: bad),
                      ),
                    Expanded(
                      flex: 2,
                      child: Text(
                        label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.body.copyWith(color: tone.secondary),
                      ),
                    ),
                    const SizedBox(width: RensiSpace.s3),
                    Expanded(
                      flex: 3,
                      child: Text(
                        value,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: t.bodyStrong.copyWith(
                          color: warning ? bad : tone.primary,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Párrafo que el mando puede enfocar para desplazar un texto largo.
class RensiReadable extends StatelessWidget {
  const RensiReadable(this.text, {super.key, this.heading});
  final String text;
  final String? heading;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    final c = RensiColors.of(context);
    final content = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: m.isTv ? m.rowPadding : 0,
        vertical: RensiSpace.s2,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (heading != null)
            Padding(
              padding: const EdgeInsets.only(bottom: RensiSpace.s1),
              child: Text(heading!, style: t.heading.copyWith(color: c.text)),
            ),
          Text(text, style: t.bodyLarge.copyWith(color: c.text2)),
        ],
      ),
    );
    if (!m.isTv) return content;
    // Sin placa: un párrafo no se pulsa. Una barra dice dónde se está.
    return Focus(
      onFocusChange: (f) {
        if (f) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.3,
            duration: RensiMotion.resolve(context, RensiMotion.scroll),
          );
        }
      },
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasPrimaryFocus;
          return DecoratedBox(
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(
                  width: 3,
                  color: focused ? c.focus : Colors.transparent,
                ),
              ),
            ),
            child: content,
          );
        },
      ),
    );
  }
}

/// Código QR sobre crema con margen de 4 módulos, que es lo que piden los
/// lectores: sobre el fondo oscuro de la app no se leería.
class RensiQr extends StatelessWidget {
  const RensiQr(this.data, {super.key, this.size = 180});
  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.dark();
    final code = QrCode.fromData(
      data: data,
      errorCorrectLevel: QrErrorCorrectLevel.L,
    );
    final module = size / (code.moduleCount + 8);
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(module * 4),
      decoration: BoxDecoration(
        color: c.focus,
        borderRadius: RensiRadius.imageAll,
      ),
      child: QrImageView.withQr(
        qr: code,
        padding: EdgeInsets.zero,
        eyeStyle: QrEyeStyle(eyeShape: QrEyeShape.square, color: c.bg),
        dataModuleStyle: QrDataModuleStyle(
          dataModuleShape: QrDataModuleShape.square,
          color: c.bg,
        ),
      ),
    );
  }
}

/// Código corto en casillas, para teclearlo en el teléfono.
class RensiCodeBoxes extends StatelessWidget {
  const RensiCodeBoxes(this.code, {super.key});
  final String code;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    return Semantics(
      label: code.split('').join(' '),
      excludeSemantics: true,
      child: Row(
        textDirection: TextDirection.ltr,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final digit in code.characters)
            Container(
              width: 40,
              height: 48,
              margin: const EdgeInsetsDirectional.only(end: RensiSpace.s2),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: RensiRadius.controlAll,
              ),
              child: Text(digit, style: t.title.copyWith(color: c.text)),
            ),
        ],
      ),
    );
  }
}
