import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/detail/detail_title.dart';
import 'package:rensi_iptv/utils/remaining_time.dart';

/// Piezas compartidas por la ficha de película y la de serie.

// ---------------------------------------------------------------------------
// Textos
// ---------------------------------------------------------------------------

/// «2 h 5 min», «47 min». Nunca «0 min»: por debajo de uno, uno.
String formatRuntime(AppLocalizations loc, Duration d) {
  final total = math.max(1, (d.inSeconds / 60).round());
  final h = total ~/ 60, m = total % 60;
  if (h == 0) return loc.fic_m(m);
  if (m == 0) return loc.fic_h(h);
  return loc.fic_h_m(h, m);
}

/// Lo que queda por ver, para `fic_time_left` y `fic_resume_left`: el texto
/// («34 min», «1 h 5 min») y el número que decide su plural. Redondea hacia
/// arriba, como la tarjeta de «Seguir viendo»: las dos dicen lo mismo.
({String time, int n}) formatRemaining(AppLocalizations loc, Duration left) {
  final minutes = math.max(
      1, (left.inMilliseconds / Duration.millisecondsPerMinute).ceil());
  return (
    time: formatRuntime(loc, Duration(minutes: minutes)),
    n: splitRemaining(minutes).plural,
  );
}

/// Posición exacta: «1:07:32» o «47:12».
String formatClock(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
}

/// Alto que ocupan [lines] líneas de [style] con el tamaño de texto elegido.
double linesHeight(BuildContext context, TextStyle style, int lines) =>
    MediaQuery.textScalerOf(context).scale(style.fontSize!) *
    (style.height ?? 1.2) *
    lines;

// ---------------------------------------------------------------------------
// Imágenes
// ---------------------------------------------------------------------------

/// Imagen del tamaño pedido; si falta, la carátula tipográfica de Rensi con el
/// título ya limpio de etiquetas del proveedor.
class DetailImage extends StatelessWidget {
  const DetailImage({
    super.key,
    required this.url,
    required this.width,
    required this.height,
    required this.fallbackTitle,
    this.radius = RensiRadius.image,
  });

  final String? url;
  final double width, height;
  final String fallbackTitle;
  final double radius;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: RensiArtwork(
      url: url,
      title: parseProviderTitle(fallbackTitle).title,
      radius: radius,
    ),
  );
}

/// Fondo 16:9 fundido con el color de la pantalla. Sin desenfoque: en la TV
/// `BackdropFilter` cuesta fotogramas y además esconde la imagen.
class DetailBackdrop extends StatelessWidget {
  const DetailBackdrop({
    super.key,
    required this.url,
    this.textUntil,
    this.dim = 0,
  });

  final String? url;

  /// Fracción del ancho, desde el lado del texto, que queda opaca. El texto que
  /// pisa la imagen tiene que leerse también sobre un fondo blanco, así que el
  /// fundido empieza donde acaba el texto y no antes.
  final double? textUntil;

  /// Velo uniforme adicional 0–1, cuando hay texto encima de toda la imagen.
  final double dim;

  @override
  Widget build(BuildContext context) {
    final bg = RensiColors.of(context).bg;
    final clear = bg.withValues(alpha: 0);
    final u = url;
    return ExcludeSemantics(
      child: AnimatedSwitcher(
        duration: RensiMotion.resolve(context, RensiMotion.backdrop),
        child: u == null
            ? const SizedBox.expand()
            : Stack(
                key: ValueKey(u),
                fit: StackFit.expand,
                children: [
                  LayoutBuilder(
                    builder: (context, box) => CachedNetworkImage(
                      imageUrl: u,
                      fit: BoxFit.cover,
                      alignment: Alignment.topCenter,
                      // Tope de 960 px: en 2,4 GB de RAM un fondo a 4K vacía
                      // la caché de imágenes entera.
                      memCacheWidth: math.min(
                        960,
                        (box.maxWidth * MediaQuery.devicePixelRatioOf(context))
                            .round(),
                      ),
                      fadeInDuration: RensiMotion.resolve(
                        context,
                        RensiMotion.backdrop,
                      ),
                      errorWidget: (_, __, ___) => const SizedBox.shrink(),
                    ),
                  ),
                  if (dim > 0) ColoredBox(color: bg.withValues(alpha: dim)),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [clear, clear, bg],
                        stops: const [0, 0.45, 1],
                      ),
                    ),
                  ),
                  if (textUntil != null)
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: AlignmentDirectional.centerStart,
                          end: AlignmentDirectional.centerEnd,
                          colors: [bg, bg, clear],
                          stops: [
                            0,
                            textUntil!,
                            math.min(1, textUntil! + 0.4),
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

// ---------------------------------------------------------------------------
// Datos en línea
// ---------------------------------------------------------------------------

/// «★ 7,4 · 2024 · 2 h 5 min · Drama» + insignias, con salto de línea.
class DetailMetaLine extends StatelessWidget {
  const DetailMetaLine({
    super.key,
    this.rating,
    this.texts = const [],
    this.badges = const [],
    this.alignment = WrapAlignment.start,
  });

  final double? rating;
  final List<String> texts;
  final List<String> badges;
  final WrapAlignment alignment;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final tone = RensiTone.of(context);
    final style = t.label.copyWith(color: tone.secondary);
    final r = rating;
    final stars = r == null
        ? ''
        : NumberFormat(
            '0.0',
            Localizations.localeOf(context).toLanguageTag(),
          ).format(r);
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      alignment: alignment,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (r != null)
          Semantics(
            label: '$stars/10',
            excludeSemantics: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(RensiIcons.favoriteOn, size: 16, color: tone.gold),
                const SizedBox(width: 3),
                Text(
                  stars,
                  style: t.label.weight(700).copyWith(color: tone.primary),
                ),
              ],
            ),
          ),
        if (texts.isNotEmpty) Text(texts.join('  ·  '), style: style),
        for (final b in badges) RensiBadge(b),
      ],
    );
  }
}

/// Línea bajo la sinopsis: quién la hizo y quién sale, o que ya no está.
class DetailCredits extends StatelessWidget {
  const DetailCredits({
    super.key,
    this.director,
    this.cast,
    this.warning,
    this.maxLines = 1,
  });

  final String? director;

  /// Reparto del panel, cuando no hay carril con fotos.
  final String? cast;
  final String? warning;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final loc = context.loc;
    final w = warning;
    if (w != null) {
      return Semantics(
        liveRegion: true,
        child: Row(
          children: [
            Icon(RensiIcons.error, size: 18, color: c.errorText),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                w,
                key: const ValueKey('ficha:aviso'),
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: t.label.weight(700).copyWith(color: c.errorText),
              ),
            ),
          ],
        ),
      );
    }
    final parts = [
      if (director != null) (loc.director, director!),
      if (cast != null) (loc.cast, cast!),
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Text.rich(
      key: const ValueKey('ficha:creditos'),
      TextSpan(
        children: [
          for (final (i, (label, value)) in parts.indexed) ...[
            if (i > 0) const TextSpan(text: '  ·  '),
            TextSpan(text: '$label: '),
            TextSpan(
              text: value,
              style: TextStyle(color: c.text),
            ),
          ],
        ],
      ),
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      style: t.label.copyWith(color: c.text2),
    );
  }
}

/// Barra de avance fina con lo que queda al lado.
class DetailProgress extends StatelessWidget {
  const DetailProgress({
    super.key,
    required this.fraction,
    this.label,
    this.width = 160,
  });

  final double fraction;
  final String? label;
  final double width;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      RensiProgressBar(value: fraction, width: width),
      if (label != null) ...[
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            label!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: RensiType.of(
              context,
            ).label.copyWith(color: RensiTone.of(context).secondary),
          ),
        ),
      ],
    ],
  );
}

// ---------------------------------------------------------------------------
// Botones
// ---------------------------------------------------------------------------

/// Acción secundaria táctil: icono sobre rótulo, todas del mismo ancho.
class DetailTouchAction extends StatelessWidget {
  const DetailTouchAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) => Expanded(
    child: RensiFocusable(
      onPressed: onPressed,
      child: Builder(
        builder: (context) {
          final tone = RensiTone.of(context);
          return ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Column(
              children: [
                // Desde arriba: con un rótulo de dos líneas, los iconos de la
                // fila siguen a la misma altura.
                const SizedBox(height: RensiSpace.s2),
                Icon(
                  icon,
                  size: 24,
                  color: selected ? tone.accent : tone.primary,
                ),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: RensiType.of(
                    context,
                  ).caption.copyWith(color: tone.secondary),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Sinopsis
// ---------------------------------------------------------------------------

/// Sinopsis recortada a [maxLines]. En TV, si no cabe, es enfocable y OK abre
/// el texto entero; si cabe no roba una parada a la cruceta. En táctil se
/// despliega en el sitio con «Leer más».
class DetailSynopsis extends StatefulWidget {
  const DetailSynopsis({
    super.key,
    required this.text,
    required this.maxLines,
    required this.style,
    required this.loading,
    required this.onOpen,
    this.reserve = false,
    this.focusNode,
    this.onTruncated,
  });

  final String? text;
  final int maxLines;
  final TextStyle style;
  final bool loading;
  final VoidCallback onOpen;

  /// Ocupar siempre [maxLines] para que los botones no salten al llegar datos.
  final bool reserve;
  final FocusNode? focusNode;

  /// Avisa de si el bloque es enfocable (la ficha de serie lleva su cruceta).
  final ValueChanged<bool>? onTruncated;

  @override
  State<DetailSynopsis> createState() => _DetailSynopsisState();
}

class _DetailSynopsisState extends State<DetailSynopsis> {
  bool _expanded = false;
  bool? _reported;

  void _report(bool truncated) {
    if (_reported == truncated) return;
    _reported = truncated;
    final cb = widget.onTruncated;
    if (cb == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) cb(truncated);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tv = RensiFormFactor.of(context).isTv;
    final tone = RensiTone.of(context);
    final text = widget.text;
    final height = linesHeight(context, widget.style, widget.maxLines);

    if (text == null) {
      _report(false);
      final child = widget.loading
          ? _SkeletonLines(lines: widget.maxLines, style: widget.style)
          : Align(
              alignment: AlignmentDirectional.topStart,
              child: Text(
                context.loc.fic_no_synopsis,
                style: widget.style.copyWith(color: tone.tertiary),
              ),
            );
      return widget.reserve || widget.loading
          ? SizedBox(height: height, child: child)
          : child;
    }

    return LayoutBuilder(
      builder: (context, box) {
        // Relleno horizontal de la placa, para que el texto no toque el borde.
        final inset = tv ? 8.0 : 0.0;
        final width = box.maxWidth;
        final painter = TextPainter(
          text: TextSpan(text: text, style: widget.style),
          maxLines: widget.maxLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          locale: Localizations.maybeLocaleOf(context),
        )..layout(maxWidth: width);
        final truncated = painter.didExceedMaxLines;
        painter.dispose();
        _report(truncated);

        Widget body(Color color) => Text(
          text,
          maxLines: _expanded ? null : widget.maxLines,
          overflow: _expanded ? null : TextOverflow.ellipsis,
          style: widget.style.copyWith(color: color),
        );

        Widget result;
        if (!truncated) {
          result = body(tone.secondary);
        } else if (tv) {
          // La placa sobresale [inset] a cada lado: el texto conserva su margen
          // y no se recoloca al enfocar.
          result = OverflowBox(
            minWidth: width + inset * 2,
            maxWidth: width + inset * 2,
            fit: OverflowBoxFit.deferToChild,
            child: RensiFocusable(
              key: const ValueKey('f:ficha:sinopsis'),
              focusNode: widget.focusNode,
              onPressed: widget.onOpen,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                child: Builder(
                  builder: (context) => body(RensiTone.of(context).secondary),
                ),
              ),
            ),
          );
        } else {
          result = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              body(tone.secondary),
              RensiFocusable(
                onPressed: () => setState(() => _expanded = !_expanded),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    _expanded
                        ? context.loc.fic_read_less
                        : context.loc.fic_read_more,
                    style: RensiType.of(context).bodyStrong.copyWith(
                      color: RensiColors.of(context).accentText,
                    ),
                  ),
                ),
              ),
            ],
          );
        }
        return widget.reserve
            ? SizedBox(
                height: height,
                child: Align(
                  alignment: AlignmentDirectional.topStart,
                  child: result,
                ),
              )
            : result;
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Esqueletos
// ---------------------------------------------------------------------------

class _SkeletonLines extends StatelessWidget {
  const _SkeletonLines({required this.lines, required this.style});
  final int lines;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => RensiSkeleton(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < lines; i++)
          SizedBox(
            height: linesHeight(context, style, 1),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: i == lines - 1 ? 0.6 : 0.96,
                child: const RensiSkeletonBox(height: 10),
              ),
            ),
          ),
      ],
    ),
  );
}

// ---------------------------------------------------------------------------
// Aviso, menú, confirmación y panel de información
// ---------------------------------------------------------------------------

class DetailMenuItem {
  const DetailMenuItem({
    this.selected = false,
    required this.id,
    required this.icon,
    required this.label,
    required this.onSelected,
  });
  final String id;
  final IconData icon;
  final String label;
  final VoidCallback onSelected;
  final bool selected;
}

/// Las acciones del menú de la ficha que solo se pulsan delante de la TV.
const tvOnlyDetailActions = {'descargar', 'descargar-temporada', 'externo'};

/// Menú de acciones con cabecera: panel lateral en TV, hoja en táctil. Los
/// rótulos de la ficha no caben en el menú contextual estrecho. Al elegir se
/// cierra primero y actúa después: así el foco ya volvió a su sitio.
Future<void> showDetailMenu(
  BuildContext context, {
  required String title,
  String? subtitle,
  required List<DetailMenuItem> items,
}) async {
  final chosen = await showDetailPanel<DetailMenuItem>(
    context,
    title: title,
    subtitle: subtitle,
    builder: (context) => ListView(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [
        for (final (i, item) in items.indexed)
          // Descargar o abrir fuera gasta disco y una conexión del
          // proveedor: desde el móvil se pasa de largo, no se pulsa.
          TvOnlyScreen.action(
            reason: 'ficha:${item.id}',
            enabled: tvOnlyDetailActions.contains(item.id),
            child: RensiListRow(
              key: ValueKey('f:menu:${item.id}'),
              title: item.label,
              icon: item.icon,
              selected: item.selected,
              autofocus: i == 0,
              onPressed: () => Navigator.of(context).pop(item),
            ),
          ),
      ],
    ),
  );
  chosen?.onSelected();
}

/// Una fila «Etiqueta: valor» del panel de información.
typedef DetailFact = ({String label, String value});

/// Sinopsis completa y datos. En TV la cruceta desplaza el texto.
Future<void> showDetailInfo(
  BuildContext context, {
  required String title,
  String? subtitle,
  String? text,
  List<DetailFact> facts = const [],
}) => showDetailPanel<void>(
  context,
  title: title,
  subtitle: subtitle,
  width: 480,
  builder: (context) => _InfoBody(text: text, facts: facts),
);

class _InfoBody extends StatefulWidget {
  const _InfoBody({required this.text, required this.facts});
  final String? text;
  final List<DetailFact> facts;

  @override
  State<_InfoBody> createState() => _InfoBodyState();
}

class _InfoBodyState extends State<_InfoBody> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final down = k == LogicalKeyboardKey.arrowDown;
    if (down || k == LogicalKeyboardKey.arrowUp) {
      if (_scroll.hasClients) {
        final p = _scroll.position;
        final to = (p.pixels + (down ? 88 : -88)).clamp(
          p.minScrollExtent,
          p.maxScrollExtent,
        );
        if (RensiMotion.reduced(context) || e is KeyRepeatEvent) {
          p.jumpTo(to);
        } else {
          p.animateTo(
            to,
            duration: RensiMotion.scroll,
            curve: RensiMotion.enter,
          );
        }
      }
      return KeyEventResult.handled;
    }
    // OK cierra: no hay nada que activar dentro.
    if (e is KeyDownEvent &&
        (k == LogicalKeyboardKey.select || k == LogicalKeyboardKey.enter)) {
      Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final tone = RensiTone.of(context);
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scrollbar(
        controller: _scroll,
        thumbVisibility: RensiFormFactor.of(context).isTv,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsetsDirectional.only(start: 12, end: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.text ?? context.loc.fic_no_synopsis,
                style: t.bodyLarge.copyWith(color: tone.primary),
              ),
              const SizedBox(height: 16),
              for (final f in widget.facts)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        f.label,
                        style: t.label.copyWith(color: tone.tertiary),
                      ),
                      Text(
                        f.value,
                        style: t.body.copyWith(color: tone.primary),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Diálogo de confirmación. El foco nace en Cancelar.
Future<bool> confirmDetail(
  BuildContext context, {
  required String title,
  required String body,
  required String confirm,
}) async =>
    await showRensiDialog<bool>(
      context,
      title: title,
      message: body,
      actions: [
        RensiDialogAction(
          label: context.loc.cancel,
          value: false,
          autofocus: true,
        ),
        RensiDialogAction(label: confirm, value: true),
      ],
    ) ??
    false;

/// Panel de Rensi con una línea de contexto bajo el título.
Future<T?> showDetailPanel<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  double width = RensiPanelWidth.side,
  required WidgetBuilder builder,
}) => remoteNavigable(context, () => showRensiPanel<T>(
  context,
  title: title,
  width: width,
  builder: (context) {
    final content = builder(context);
    if (subtitle == null || subtitle.isEmpty) return content;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
          child: Text(
            subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: RensiType.of(
              context,
            ).label.copyWith(color: RensiColors.of(context).text2),
          ),
        ),
        Flexible(child: content),
      ],
    );
  },
));

/// Esqueleto táctil común: cabecera 16:9 que se pliega, bloque de título con
/// póster, contenido en slivers y la acción principal anclada abajo.
class DetailTouchScaffold extends StatefulWidget {
  const DetailTouchScaffold({
    super.key,
    required this.title,
    required this.backdrop,
    required this.poster,
    required this.header,
    required this.slivers,
    this.bottom,
    this.scroll,
  });

  final String title;
  final String? backdrop, poster;
  final List<Widget> header;
  final List<Widget> slivers;
  final Widget? bottom;
  final ScrollController? scroll;

  @override
  State<DetailTouchScaffold> createState() => _DetailTouchScaffoldState();
}

class _DetailTouchScaffoldState extends State<DetailTouchScaffold> {
  /// La fila de acciones y lo que la sigue en su bloque.
  final _content = FocusNode(
    debugLabel: 'ficha:contenido',
    canRequestFocus: false,
    skipTraversal: true,
  );

  @override
  void dispose() {
    _content.dispose();
    super.dispose();
  }

  /// La acción principal está anclada abajo: con teclado o mando, por geometría
  /// ABAJO se saltaría las acciones, que quedan por encima.
  void _toActions() {
    final first = _content.traversalDescendants.firstOrNull;
    if (first == null) return;
    focusExplicitly(first);
    if (first.context case final BuildContext c) {
      unawaited(Scrollable.ensureVisible(c, alignment: 0.5));
    }
  }

  @override
  Widget build(BuildContext context) {
    final DetailTouchScaffold(
      :title,
      :backdrop,
      :poster,
      :header,
      :slivers,
      :bottom,
      :scroll,
    ) = widget;
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final size = MediaQuery.sizeOf(context);
    // En apaisado 16:9 a todo el ancho no dejaría ver nada más.
    final headerHeight = backdrop == null
        ? kToolbarHeight
        : math.min(size.width * 9 / 16, size.height * 0.42);
    // Tope de ancho legible en tableta.
    final side = math.max(0.0, (size.width - 840) / 2);
    final tablet = m.formFactor == RensiFormFactor.tablet;
    final posterWidth = tablet ? 160.0 : 96.0;

    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            controller: scroll,
            slivers: [
              SliverAppBar(
                pinned: true,
                backgroundColor: c.bg,
                surfaceTintColor: Colors.transparent,
                foregroundColor: c.text,
                expandedHeight: headerHeight,
                leading: Padding(
                  padding: const EdgeInsets.all(4),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: c.bg.withValues(alpha: 0.6),
                      shape: BoxShape.circle,
                    ),
                    child: BackButton(color: c.text),
                  ),
                ),
                flexibleSpace: FlexibleSpaceBar(
                  background: backdrop == null
                      ? null
                      : DetailBackdrop(url: backdrop),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: side),
                sliver: SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(m.marginH, 12, m.marginH, 0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DetailImage(
                          url: poster,
                          width: posterWidth,
                          height: posterWidth * 1.5,
                          fallbackTitle: title,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: header,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              for (final (i, s) in slivers.indexed)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  sliver: i > 0
                      ? s
                      : Focus(
                          focusNode: _content,
                          canRequestFocus: false,
                          skipTraversal: true,
                          // Una caja de semántica no cabe entre slivers.
                          includeSemantics: false,
                          child: s,
                        ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 16)),
            ],
          ),
        ),
        if (bottom != null)
          DecoratedBox(
            decoration: BoxDecoration(
              color: c.bg,
              border: Border(top: BorderSide(color: c.hairline)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  m.marginH + side,
                  10,
                  m.marginH + side,
                  10,
                ),
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowDown):
                        _toActions,
                  },
                  child: bottom,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Cruceta dentro de un grupo de botones: los lados no se escapan a otra zona
/// que esté a distinta altura, y salir por un lado es una acción explícita. Con
/// [trapVertical], ARRIBA y ABAJO tampoco salen.
class DetailKeys extends StatefulWidget {
  const DetailKeys({
    super.key,
    this.node,
    required this.child,
    this.onLeft,
    this.onRight,
    this.trapVertical = true,
  });
  final FocusNode? node;
  final bool trapVertical;
  final Widget child;
  final VoidCallback? onLeft, onRight;

  @override
  State<DetailKeys> createState() => _DetailKeysState();
}

class _DetailKeysState extends State<DetailKeys> {
  late final FocusNode _own = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
  );
  FocusNode get _node => widget.node ?? _own;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    final (dx, dy) = switch (e.logicalKey) {
      LogicalKeyboardKey.arrowUp => (0, -1),
      LogicalKeyboardKey.arrowDown => (0, 1),
      LogicalKeyboardKey.arrowLeft => (-1, 0),
      LogicalKeyboardKey.arrowRight => (1, 0),
      _ => (0, 0),
    };
    if (dx == 0 && (dy == 0 || !widget.trapVertical)) {
      return KeyEventResult.ignored;
    }
    if (e is KeyUpEvent) return KeyEventResult.handled;
    final current = FocusManager.instance.primaryFocus;
    if (current == null) return KeyEventResult.ignored;
    final from = current.rect;
    FocusNode? best;
    var bestCost = double.infinity;
    for (final n in _node.traversalDescendants) {
      if (identical(n, current)) continue;
      final r = n.rect;
      final double cost;
      if (dy != 0) {
        final gap = dy > 0 ? r.top - from.bottom : from.top - r.bottom;
        if (gap < -4) continue;
        cost =
            gap * 4 +
            (r.center.dx - from.center.dx).abs() / 4 +
            // A igual fila, el primero en sentido de lectura.
            (r.left - from.left).abs() / 100;
      } else {
        final gap = dx > 0 ? r.left - from.right : from.left - r.right;
        final overlaps = r.top < from.bottom && r.bottom > from.top;
        if (gap < -4 || !overlaps) continue;
        cost = gap;
      }
      if (cost < bestCost) {
        bestCost = cost;
        best = n;
      }
    }
    if (best != null) {
      focusExplicitly(best);
    } else if (dx != 0) {
      // «Salir» es hacia el resto de columnas: en árabe, el lado contrario.
      final rtl = Directionality.of(context) == TextDirection.rtl;
      ((dx > 0) != rtl ? widget.onRight : widget.onLeft)?.call();
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    canRequestFocus: false,
    skipTraversal: true,
    onKeyEvent: _onKey,
    child: widget.child,
  );
}

/// Enfoca [node] y olvida el recorrido anterior. La cruceta de Flutter recuerda
/// por dónde vino para deshacerlo con la dirección contraria; tras un salto
/// propio, ese recuerdo la dejaría parada en el sitio.
void focusExplicitly(FocusNode node) {
  node.requestFocus();
  final context = node.context;
  final scope = node.nearestScope;
  if (context != null && scope != null) {
    FocusTraversalGroup.maybeOf(context)?.invalidateScopeData(scope);
  }
}
