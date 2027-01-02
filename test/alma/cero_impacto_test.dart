// «Cero impacto» en ejecución: con los interruptores apagados no se monta ni
// se calcula ningún detalle, y la compuerta no deja temporizadores, motores de
// fotogramas, oyentes ni imágenes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/player_state.dart';

import 'cero_impacto.dart';

// ignore: invalid_use_of_protected_member
bool _oyentes(ChangeNotifier n) => n.hasListeners;

void main() {
  tearDown(() {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    AppLock.set(false);
  });

  Widget pantalla(void Function() alCalcular) => Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [
          for (final pieza in AlmaPieza.values)
            AlmaDetalle(
              pieza: pieza,
              builder: (_) {
                alCalcular();
                return Text('detalle ${pieza.name}');
              },
            ),
        ]),
      );

  testWidgets('con todo apagado no se monta ni se calcula nada',
      (tester) async {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    var calculos = 0;
    final imagenes = imageCache.currentSize;
    await tester.pumpWidget(pantalla(() => calculos++));
    expect(calculos, 0);
    expect(find.textContaining('detalle'), findsNothing);
    expectAlmaApagada(tester);
    expect(imageCache.currentSize, imagenes);
    // Al terminar la prueba, flutter_test falla si queda un Timer pendiente.
  });

  testWidgets('antes de la primera lectura cuenta como apagado',
      (tester) async {
    expect(AlmaSwitches.now, AlmaSwitches.off);
    await tester.pumpWidget(pantalla(() {}));
    expectAlmaApagada(tester);
  });

  testWidgets('cada interruptor apaga solo su pieza', (tester) async {
    AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
    await tester.pumpWidget(pantalla(() {}));
    expect(find.text('detalle detalles'), findsOneWidget);
    expect(find.text('detalle sorpresas'), findsNothing);
    expect(find.text('detalle juegos'), findsNothing);
    expect(find.byType(AlmaVisible), findsOneWidget);

    AlmaSwitches.debugSet(const AlmaSwitches(sorpresas: true, juegos: true));
    await tester.pumpWidget(pantalla(() {}));
    expect(find.text('detalle detalles'), findsNothing);
    expect(find.byType(AlmaVisible), findsNWidgets(2));
  });

  testWidgets('con la app cerrada con PIN no se pinta ni se calcula nada',
      (tester) async {
    AlmaSwitches.debugSet(
        const AlmaSwitches(detalles: true, sorpresas: true, juegos: true));
    AppLock.set(true);
    var calculos = 0;
    await tester.pumpWidget(pantalla(() => calculos++));
    expect(calculos, 0);
    expectAlmaApagada(tester);
  });

  testWidgets('un builder sin nada que decir no deja marca', (tester) async {
    AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
    await tester.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: AlmaDetalle(builder: (_) => null),
    ));
    expect(find.byType(AlmaVisible), findsNothing);
  });

  testWidgets('encendida tampoco deja motores ni oyentes', (tester) async {
    AlmaSwitches.debugSet(
        const AlmaSwitches(detalles: true, sorpresas: true, juegos: true));
    final bloqueo = _oyentes(AppLock.locked as ChangeNotifier);
    final incognito = _oyentes(PlayerState.incognito);
    await tester.pumpWidget(pantalla(() {}));
    await tester.pump(const Duration(minutes: 2));
    expect(tester.binding.transientCallbackCount, 0);
    expect(_oyentes(AppLock.locked as ChangeNotifier), bloqueo);
    expect(_oyentes(PlayerState.incognito), incognito);
    expectSinJuegos(tester);
  });
}
