// Comprobaciones de «cero impacto» para las pruebas de widgets de cualquier
// pieza de «Detalles con alma». Uso, tras pintar la pantalla:
//
//   AlmaSwitches.debugSet(AlmaSwitches.off);
//   await tester.pumpWidget(miPantalla);
//   expectAlmaApagada(tester);
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';

/// Ningún detalle a la vista, ningún motor de fotogramas vivo y nada de
/// `lib/alma/juegos` en el árbol.
void expectAlmaApagada(WidgetTester tester) {
  expect(find.byType(AlmaVisible), findsNothing,
      reason: 'hay un detalle montado con su interruptor apagado');
  expectSinJuegos(tester);
  expect(SchedulerBinding.instance.transientCallbackCount, 0,
      reason: 'queda un motor de fotogramas o una animación en marcha');
}

/// Nada de `lib/alma/juegos` está montado.
void expectSinJuegos(WidgetTester tester) {
  final juegos = [
    for (final e in tester.allElements)
      if (_deJuegos(e.widget)) e.widget.runtimeType,
  ];
  expect(juegos, isEmpty, reason: 'hay widgets de un juego en el árbol');
}

/// Los widgets de los juegos llevan el prefijo `Juego` (convención de
/// `docs/dev/detalles-con-alma.md`, vigilada en `estructura_test.dart`).
bool _deJuegos(Widget w) => '${w.runtimeType}'.startsWith('Juego');
