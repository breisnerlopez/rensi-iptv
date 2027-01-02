import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';

/// Toda la línea de la ficha (también la hora de fin) obedece al interruptor
/// «Detalles sobre lo que ves». Con la app cerrada con PIN, `Alma` calla lo
/// que habla del título y deja la hora.
bool get detailAlmaOn => Alma.permite(AlmaPieza.hora);

/// El reloj de las frases de la ficha. Solo las pruebas lo cambian.
@visibleForTesting
DateTime Function()? debugDetailAlmaNow;

/// Las frases con el idioma, el formato de hora y el reloj del aparato.
Alma detailAlma(BuildContext context) =>
    Alma.of(context, now: debugDetailAlmaNow);

/// Recuerda en qué minuto se pintó la hora de la ficha, para repintarla solo
/// cuando de verdad ha cambiado (al recuperar el foco el botón principal o
/// al volver a la pantalla). No hay temporizador: con la ficha quieta, nada.
class DetailAlmaClock {
  int _minute = -1;

  static int _minuteOf(DateTime t) => t.millisecondsSinceEpoch ~/ 60000;

  /// Las frases, anotando el minuto en que se piden.
  Alma of(BuildContext context) {
    final alma = detailAlma(context);
    _minute = _minuteOf(alma.now());
    return alma;
  }

  /// La hora pintada ya no es la de ahora.
  bool stale(BuildContext context) =>
      detailAlmaOn && _minuteOf(detailAlma(context).now()) != _minute;
}

/// Lee los interruptores dentro de la carga que la ficha ya hace (tres
/// consultas a preferencias en memoria), ANTES de pedir el historial: el
/// hueco de la línea se reserva desde el principio y nada salta cuando el
/// historial llega. Si falla, apagado.
Future<void> readDetailAlma() async {
  try {
    await AlmaSwitches.read();
  } catch (_) {
    /* sin preferencias: sin detalles */
  }
}

/// La línea de «Detalles con alma» de una ficha, junto al botón principal.
///
/// Con el interruptor apagado no ocupa nada: la ficha queda como estaba.
/// Encendido, reserva su alto haya frase o no, para que nada se mueva cuando
/// llega. De [texts] (de la más completa a la más corta) pinta la primera que
/// cabe entera: nunca una frase cortada con puntos suspensivos si hay una más
/// corta. El lector de pantalla la oye con el botón ([detailAlmaHint]), no
/// suelta.
class DetailAlmaLine extends StatefulWidget {
  const DetailAlmaLine(
    this.texts, {
    super.key,
    required this.onReturn,
    this.lines = 2,
    this.center = false,
    this.padding = EdgeInsets.zero,
  });

  /// La pantalla vuelve a estar delante (se cerró lo que tenía encima): la
  /// ficha decide si la hora hay que repintarla. Al taparla no se llama.
  final VoidCallback onReturn;

  final List<String> texts;

  /// Líneas que se reservan y en las que tiene que caber.
  final int lines;
  final bool center;

  /// Solo se aplica encendido.
  final EdgeInsetsGeometry padding;

  /// La primera de [texts] que cabe en [lines] líneas de [width]; si ninguna,
  /// la última (la más corta), que se cortará.
  static String? fit(
    List<String> texts, {
    required TextStyle style,
    required double width,
    required int lines,
    required TextScaler scaler,
    required TextDirection direction,
  }) {
    if (texts.isEmpty) return null;
    for (final text in texts.take(texts.length - 1)) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        maxLines: lines,
        textScaler: scaler,
        textDirection: direction,
      )..layout(maxWidth: width);
      final fits = !painter.didExceedMaxLines;
      painter.dispose();
      if (fits) return text;
    }
    return texts.last;
  }

  @override
  State<DetailAlmaLine> createState() => _DetailAlmaLineState();
}

class _DetailAlmaLineState extends State<DetailAlmaLine> {
  bool _current = true;

  List<String> get texts => widget.texts;
  int get lines => widget.lines;
  bool get center => widget.center;
  EdgeInsetsGeometry get padding => widget.padding;

  @override
  Widget build(BuildContext context) {
    if (!detailAlmaOn) return const SizedBox.shrink();
    // Solo esta línea depende de la ruta: al empujar el reproductor no se
    // repinta la ficha, y al volver se avisa una vez.
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current && !_current) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onReturn();
      });
    }
    _current = current;
    final style = RensiType.of(
      context,
    ).label.copyWith(color: RensiTone.of(context).secondary);
    return Padding(
      padding: padding,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: linesHeight(context, style, lines),
        ),
        child: texts.isEmpty
            ? null
            : LayoutBuilder(
                builder: (context, box) => AlmaVisible(
                  child: ExcludeSemantics(
                    child: Text(
                      DetailAlmaLine.fit(
                        texts,
                        style: style,
                        width: box.maxWidth,
                        lines: lines,
                        scaler: MediaQuery.textScalerOf(context),
                        direction: Directionality.of(context),
                      )!,
                      key: const ValueKey('ficha:alma'),
                      maxLines: lines,
                      overflow: TextOverflow.ellipsis,
                      textAlign: center ? TextAlign.center : TextAlign.start,
                      style: style,
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

/// El botón principal con la frase como parte de lo que se lee de él. Siempre
/// envuelve igual (con o sin frase) para que el botón no se remonte ni pierda
/// el foco cuando la frase llega.
Widget detailAlmaHint(List<String> texts, Widget button) => MergeSemantics(
  child: Semantics(hint: texts.isEmpty ? null : texts.first, child: button),
);
