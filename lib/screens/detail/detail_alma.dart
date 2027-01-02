import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/screens/detail/detail_widgets.dart';

/// Toda la línea de la ficha (también la hora de fin) obedece al interruptor
/// «Detalles sobre lo que ves» y calla con la app cerrada con PIN.
bool get detailAlmaOn => AlmaDetalle.shows(AlmaPieza.detalles);

/// La línea de «Detalles con alma» de una ficha, junto al botón principal.
///
/// Con el interruptor apagado no ocupa nada: la ficha queda como estaba.
/// Encendido, reserva su alto haya frase o no, para que nada se mueva cuando
/// llega. El lector de pantalla la oye con el botón ([detailAlmaHint]), no
/// suelta.
class DetailAlmaLine extends StatelessWidget {
  const DetailAlmaLine(
    this.text, {
    super.key,
    this.lines = 1,
    this.center = false,
    this.padding = EdgeInsets.zero,
  });

  final String? text;

  /// Líneas que se reservan y a las que se corta.
  final int lines;
  final bool center;

  /// Solo se aplica encendido.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    if (!detailAlmaOn) return const SizedBox.shrink();
    final style = RensiType.of(
      context,
    ).label.copyWith(color: RensiTone.of(context).secondary);
    final text = this.text;
    return Padding(
      padding: padding,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: linesHeight(context, style, lines),
        ),
        child: text == null
            ? null
            : AlmaVisible(
                child: ExcludeSemantics(
                  child: Text(
                    text,
                    key: const ValueKey('ficha:alma'),
                    maxLines: lines,
                    overflow: TextOverflow.ellipsis,
                    textAlign: center ? TextAlign.center : TextAlign.start,
                    style: style,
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
Widget detailAlmaHint(String? text, Widget button) => MergeSemantics(
  child: Semantics(hint: text, child: button),
);

/// Lee los interruptores dentro de la carga del historial que la ficha ya
/// hace (tres consultas a preferencias en memoria). Si falla, apagado.
Future<void> readDetailAlma() async {
  try {
    await AlmaSwitches.read();
  } catch (_) {
    /* sin preferencias: sin detalles */
  }
}
