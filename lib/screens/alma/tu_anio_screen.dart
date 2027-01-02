import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/alma_recuerdos.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// Abre «Tu año». Enseña hábitos de quien ve (cuánto y cuándo): si hay PIN,
/// lo pide antes, con el mismo diálogo y la misma gracia que el resto de la
/// app. Sin PIN configurado, entra sin más.
Future<void> abrirTuAnio(BuildContext context) async {
  if (!await showParentalPinDialog(context) || !context.mounted) return;
  await Navigator.of(context)
      .push<void>(MaterialPageRoute(builder: (_) => const TuAnioScreen()));
}

/// «Tu año»: lo que se terminó, por año y por mes, según el historial.
///
/// Se llega desde Ajustes › Apariencia › Pequeños detalles. Todo se calcula
/// una vez al abrirla, con el historial local (`AlmaRecuerdos.anio`, que ya
/// aplica `AlmaPrivacy` y no para la interfaz), y se tira al cerrarla: no guarda nada, no envía nada, no
/// carga imágenes y no tiene temporizadores ni animaciones propias.
///
/// Con el mando: a la izquierda los periodos (al pasar por uno, el resumen
/// cambia); DERECHA entra en el resumen, que se recorre fila a fila; ATRÁS
/// sale. Al tacto, los periodos son una tira sobre el resumen.
class TuAnioScreen extends StatefulWidget {
  const TuAnioScreen({super.key, this.load, this.now});

  /// Los datos, ya calculados. Por defecto, del historial de este aparato.
  final Future<AlmaAnioDatos> Function(DateTime now, bool sorpresas)? load;

  /// Reloj para pruebas.
  final DateTime Function()? now;

  @override
  State<TuAnioScreen> createState() => _TuAnioScreenState();
}

class _TuAnioScreenState extends State<TuAnioScreen> {
  AlmaAnioDatos? _datos;
  int? _year, _month;

  bool _pedido = false;

  // Al volver de segundo plano con la gracia del PIN vencida, se cierra.
  late final _vida = AppLifecycleListener(
      onResume: () => AlmaRecuerdos.cerrarSiCaduco(context));

  @override
  void initState() {
    super.initState();
    _vida; // creado ya: un `late` sin usar no escucharía
  }

  @override
  void dispose() {
    _vida.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Una vez, y aquí (no en initState): el reloj de alma mira el contexto.
    if (!_pedido) {
      _pedido = true;
      _load();
    }
  }

  Future<void> _load() async {
    var datos = const AlmaAnioDatos();
    try {
      if (Alma.permite(AlmaPieza.titulo)) {
        final now = _alma.now();
        final sorpresas = Alma.permite(AlmaPieza.sorpresa);
        final load = widget.load;
        datos = load != null
            ? await load(now, sorpresas)
            : await AlmaRecuerdos.anio(now: now, sorpresas: sorpresas);
      }
    } catch (e) {
      debugPrint('Tu año: sin historial (${e.runtimeType})');
    }
    if (!mounted) return;
    setState(() {
      _datos = datos;
      _year = datos.periods.keys.firstOrNull;
      _month = null;
    });
  }

  void _select(int year, int? month) {
    if (year == _year && month == _month) return;
    setState(() {
      _year = year;
      _month = month;
    });
  }

  String _periodName(BuildContext context, int year, int? month) =>
      month == null
          ? '$year'
          : MaterialLocalizations.of(context)
              .formatMonthYear(DateTime(year, month));

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    final datos = _datos;
    final year = _year;
    // La app se cerró con PIN, o se apagaron los detalles, con esto abierto.
    final summary = year != null && Alma.permite(AlmaPieza.titulo)
        ? datos?.resumen(year, _month)
        : null;
    final sorpresas = Alma.permite(AlmaPieza.sorpresa)
        ? datos?.sorpresas ?? const AlmaSorpresas()
        : const AlmaSorpresas();

    final Widget body;
    if (datos == null) {
      body = Center(
        child: Semantics(label: loc.loading, child: const RensiLoadingDots()),
      );
    } else if (summary == null) {
      body = RensiStateView.empty(
        title: loc.anio_empty_title,
        // Dos frases enteras: cuánto falta y qué no entra nunca.
        message: '${loc.anio_empty('${AlmaAnioDatos.minimo}')} '
            '${loc.anio_private}',
        actionLabel: loc.dis_close,
        onAction: () => Navigator.of(context).maybePop(),
      );
    } else if (m.isTv) {
      body = Padding(
        padding: m.screenPadding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: RensiPanelWidth.settingsIndex,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: EdgeInsetsDirectional.only(
                        start: m.rowPadding, bottom: RensiSpace.s3),
                    child: Semantics(
                      header: true,
                      child: Text(loc.anio_title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: RensiType.of(context).title),
                    ),
                  ),
                  Expanded(
                    child: ListView(children: _periodRows(context, tv: true)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: RensiSpace.s6),
            Expanded(child: _TuAnioResumen(summary, sorpresas, _alma)),
          ],
        ),
      );
    } else {
      body = SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              children: [
                SizedBox(
                  height: m.minTarget + RensiSpace.s2,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: EdgeInsets.symmetric(horizontal: m.marginH),
                    children: _periodRows(context, tv: false),
                  ),
                ),
                Expanded(child: _TuAnioResumen(summary, sorpresas, _alma)),
              ],
            ),
          ),
        ),
      );
    }
    return RensiScreen(
      appBar: m.isTv ? null : AppBar(title: Text(loc.anio_title)),
      child: body,
    );
  }

  Alma get _alma => Alma.of(context, now: widget.now);

  List<Widget> _periodRows(BuildContext context, {required bool tv}) {
    var first = true;
    final out = <Widget>[];
    for (final e in _datos!.periods.entries) {
      for (final month in [null, ...e.value]) {
        final selected = e.key == _year && month == _month;
        final name = _periodName(context, e.key, month);
        final key = ValueKey('f:anio:${e.key}:${month ?? 0}');
        if (tv) {
          out.add(RensiListRow(
            key: key,
            title: name,
            selected: selected,
            autofocus: first,
            // Con el mando basta pasar por encima: el resumen acompaña.
            onFocusChange: (focused) {
              if (focused) _select(e.key, month);
            },
            onPressed: () => _select(e.key, month),
          ));
        } else {
          out.add(Padding(
            padding: const EdgeInsetsDirectional.only(end: RensiSpace.s2),
            child: Center(
              child: RensiButton(
                key: key,
                label: name,
                compact: true,
                selected: selected,
                onPressed: () => _select(e.key, month),
              ),
            ),
          ));
        }
        first = false;
      }
    }
    return out;
  }
}

/// El resumen de un periodo: una lista de filas que se recorre con el mando
/// (cada dato es una parada, como las filas de información de Ajustes).
class _TuAnioResumen extends StatelessWidget {
  const _TuAnioResumen(this.s, this.sorpresas, this.alma);

  final AlmaAnio s;
  final AlmaSorpresas sorpresas;
  final Alma alma;

  String _time(AppLocalizations loc, Duration d) =>
      alma.duration(d) ??
      (d > Duration.zero ? loc.alma_dur_h(d.inHours) : '—');

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final dates = MaterialLocalizations.of(context);
    final m = RensiMetrics.of(context);
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    String day(DateTime d) => dates.formatShortMonthDay(d);
    Widget info(String title, {String? value, String? subtitle}) =>
        RensiListRow(
          title: title,
          value: value,
          subtitle: subtitle,
          // Un rótulo largo se parte.
          titleLines: 6,
          onPressed: null,
        );

    final marathon = s.marathon, best = s.bestMonth;
    final first = sorpresas.first, mile = sorpresas.milestone;
    final owl = sorpresas.owl;
    return ListView(
      // Otra lista al cambiar de periodo: vuelve arriba.
      key: ValueKey('anio:${s.year}:${s.month ?? 0}'),
      padding: m.isTv ? null : EdgeInsets.only(bottom: m.marginV),
      children: [
        _TuAnioCabecera(s),
        RensiRowGroup(flat: true, title: loc.anio_figures, children: [
          // Lo que estas cifras no saben, dicho junto a ellas.
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
                m.rowPadding, 0, m.rowPadding, RensiSpace.s2),
            child: Text(loc.anio_note,
                style: t.caption.copyWith(color: c.text2)),
          ),
          if (s.movies > 0) info(loc.movies, value: '${s.movies}'),
          if (s.episodes > 0) info(loc.anio_episodes, value: '${s.episodes}'),
          if (s.series > 0) info(loc.series_plural, value: '${s.series}'),
          info(loc.anio_time, value: _time(loc, s.time)),
        ]),
        if (s.top.isNotEmpty)
          RensiRowGroup(flat: true, title: loc.anio_top, children: [
            for (final top in s.top) info(top.title, value: '${top.n}'),
          ]),
        if (s.genres.isNotEmpty)
          RensiRowGroup(
            flat: true,
            title: loc.search_detail_genres,
            children: [
              for (final (name, n) in s.genres) info(name, value: '$n'),
            ],
          ),
        RensiRowGroup(flat: true, title: loc.anio_moments, children: [
          info(loc.anio_last, subtitle: s.last.title, value: day(s.lastAt)),
          if (marathon != null)
            info(loc.anio_marathon,
                subtitle: '${marathon.title} · ${day(marathon.day)}',
                value: '${marathon.n}'),
          if (best != null)
            // El mes va debajo: el rótulo se queda con todo el ancho.
            info(loc.anio_best_month,
                subtitle: dates.formatMonthYear(DateTime(s.year, best))),
        ]),
        if (!sorpresas.isEmpty)
          AlmaDetalle(
            pieza: AlmaPieza.sorpresa,
            builder: (context) => RensiRowGroup(
              flat: true,
              title: loc.sor_title,
              children: [
                // La fecha va debajo, con el título: el rótulo (largo en
                // algunos idiomas) se queda con todo el ancho.
                if (first != null)
                  info(
                    loc.sor_first,
                    subtitle: '${first.row.title} · '
                        '${dates.formatCompactDate(first.row.at)}',
                  ),
                if (mile > 0) info(loc.sor_milestone('$mile')),
                if (owl != null)
                  info(
                    loc.sor_owl,
                    subtitle: '${owl.row.title} · '
                        '${dates.formatCompactDate(owl.row.at)} · '
                        '${alma.hora(owl.row.at)}',
                  ),
              ],
            ),
          ),
        Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
              m.rowPadding, RensiSpace.s5, m.rowPadding, RensiSpace.s5),
          child: Text('${loc.anio_local} ${loc.anio_private}',
              style: t.caption.copyWith(color: c.text3)),
        ),
      ],
    );
  }
}

/// El periodo en grande y, en el año entero, los doce meses en barras.
class _TuAnioCabecera extends StatelessWidget {
  const _TuAnioCabecera(this.s);
  final AlmaAnio s;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final month = s.month;
    final name = month == null
        ? '${s.year}'
        : MaterialLocalizations.of(context)
            .formatMonthYear(DateTime(s.year, month));
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
          m.rowPadding, m.isTv ? 0 : RensiSpace.s3, m.rowPadding, 0),
      // Lo dicen las filas de debajo: el lector no lo oye dos veces.
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: (month == null ? t.display : t.title)
                          .copyWith(color: c.text)),
                ),
                if (s.months.isNotEmpty) ...[
                  const SizedBox(width: RensiSpace.s4),
                  SizedBox(
                    width: m.isTv ? 216 : 132,
                    height: 56,
                    child: CustomPaint(
                      painter: _TuAnioMeses(
                        s.months,
                        best: s.bestMonth,
                        bar: c.surface3,
                        strong: c.accent,
                        empty: c.hairline,
                        rtl: Directionality.of(context) == TextDirection.rtl,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            // Qué cuentan las barras, dicho junto a ellas.
            if (s.months.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: RensiSpace.s1),
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(context.loc.anio_months,
                      style: t.caption.copyWith(color: c.text2)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Doce barras, una por mes (títulos terminados); la del mes con más, en
/// acento. Dibujo quieto:
/// se pinta una vez por periodo.
class _TuAnioMeses extends CustomPainter {
  const _TuAnioMeses(
    this.months, {
    required this.best,
    required this.bar,
    required this.strong,
    required this.empty,
    required this.rtl,
  });

  final List<int> months;
  final int? best;
  final Color bar, strong, empty;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    var max = 1;
    for (final v in months) {
      if (v > max) max = v;
    }
    final step = size.width / 12, width = step * 0.62;
    final paint = Paint();
    for (var i = 0; i < 12; i++) {
      final v = months[i];
      final h = v == 0 ? 2.0 : 4 + (size.height - 4) * v / max;
      final slot = rtl ? 11 - i : i;
      final left = slot * step + (step - width) / 2;
      paint.color = v == 0
          ? empty
          : i + 1 == best
              ? strong
              : bar;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(left, size.height - h, width, h),
          const Radius.circular(RensiRadius.badge / 2),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_TuAnioMeses old) =>
      old.months != months ||
      old.best != best ||
      old.bar != bar ||
      old.strong != strong ||
      old.rtl != rtl;
}
