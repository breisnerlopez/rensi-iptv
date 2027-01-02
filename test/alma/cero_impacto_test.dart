// «Cero impacto» en ejecución: con los interruptores apagados no se monta ni
// se calcula ningún detalle, y la compuerta no deja temporizadores, motores de
// fotogramas, oyentes ni imágenes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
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
    expect(find.text('detalle hora'), findsOneWidget);
    expect(find.text('detalle titulo'), findsOneWidget);
    expect(find.text('detalle sorpresa'), findsNothing);
    expect(find.text('detalle juego'), findsNothing);
    expect(find.byType(AlmaVisible), findsNWidgets(2));

    AlmaSwitches.debugSet(const AlmaSwitches(sorpresas: true, juegos: true));
    await tester.pumpWidget(pantalla(() {}));
    expect(find.text('detalle hora'), findsNothing);
    expect(find.text('detalle titulo'), findsNothing);
    expect(find.byType(AlmaVisible), findsNWidgets(2));
  });

  testWidgets(
      'con la app cerrada con PIN solo quedan las horas; lo que lleva título '
      'ni se calcula', (tester) async {
    AlmaSwitches.debugSet(
        const AlmaSwitches(detalles: true, sorpresas: true, juegos: true));
    AppLock.set(true);
    var calculos = 0;
    await tester.pumpWidget(pantalla(() => calculos++));
    expect(calculos, 1);
    expect(find.text('detalle hora'), findsOneWidget);
    expect(find.byType(AlmaVisible), findsOneWidget);
    expectSinJuegos(tester);
  });

  testWidgets(
      'una frase pintada FUERA de la compuerta tampoco sale: apagada, la '
      'fachada devuelve null', (tester) async {
    final loc = await AppLocalizations.delegate.load(const Locale('es'));
    final alma = Alma(
      loc: loc,
      hora: (t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}',
      now: () => DateTime(2027, 1, 8, 20),
    );
    // Un autor despistado: sin AlmaDetalle.
    Widget descuido() => Directionality(
          textDirection: TextDirection.ltr,
          child: Column(children: [
            for (final frase in [
              alma.leftOff(DateTime(2027, 1, 5, 22)),
              alma.seenAgo(DateTime(2026, 1, 3)),
              alma.episodesLeft(2),
              alma.endsAt(const Duration(hours: 1)),
            ])
              if (frase != null) Text(frase),
          ]),
        );

    AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
    await tester.pumpWidget(descuido());
    expect(find.byType(Text), findsNWidgets(4));

    AlmaSwitches.debugSet(AlmaSwitches.off);
    await tester.pumpWidget(descuido());
    expect(find.byType(Text), findsNothing);
    expectAlmaApagada(tester);

    // Bloqueada: solo queda la hora.
    AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
    AppLock.set(true);
    await tester.pumpWidget(descuido());
    expect(find.byType(Text), findsOneWidget);
    expect(find.textContaining('Termina'), findsOneWidget);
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
