// Una hora no envejece con la pantalla quieta, y sin temporizadores: se
// recalcula al mover el foco y al volver a la ruta.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';

void main() {
  var reloj = DateTime(2027, 1, 5, 21, 30);
  var pintados = 0;
  late FocusNode uno, dos;

  setUp(() {
    reloj = DateTime(2027, 1, 5, 21, 30);
    pintados = 0;
    uno = FocusNode();
    dos = FocusNode();
    AlmaSwitches.debugSet(const AlmaSwitches(detalles: true));
  });
  tearDown(() => AlmaSwitches.debugSet(AlmaSwitches.off));

  Widget ficha() => MaterialApp(
        locale: const Locale('es'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        home: Scaffold(
          body: AlmaFresca(
            now: () => reloj,
            builder: (context, alma) {
              pintados++;
              return Column(children: [
                TextButton(
                    focusNode: uno, onPressed: () {}, child: const Text('A')),
                TextButton(
                    focusNode: dos,
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                            builder: (_) => const Scaffold(body: Text('otra')))),
                    child: const Text('B')),
                Text(alma.endsAt(const Duration(hours: 1)) ?? 'sin hora'),
              ]);
            },
          ),
        ),
      );

  testWidgets('al mover el foco, la hora se pone al día', (tester) async {
    await tester.pumpWidget(ficha());
    uno.requestFocus();
    await tester.pump();
    expect(find.text('Termina a las 22:30'), findsOneWidget);

    // Pasan siete minutos con la pantalla quieta: nada se repinta solo.
    reloj = reloj.add(const Duration(minutes: 7));
    final antes = pintados;
    await tester.pump(const Duration(minutes: 7));
    expect(pintados, antes);
    expect(find.text('Termina a las 22:30'), findsOneWidget);

    // ABAJO en el mando: el foco pasa al otro botón y la hora se corrige.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, dos);
    expect(find.text('Termina a las 22:37'), findsOneWidget);
  });

  testWidgets('quien ya tiene su onFocusChange lo pide con refrescar',
      (tester) async {
    await tester.pumpWidget(ficha());
    reloj = reloj.add(const Duration(minutes: 3));
    AlmaFresca.refrescar(tester.element(find.text('A')));
    await tester.pump();
    expect(find.text('Termina a las 22:33'), findsOneWidget);
    // Fuera de una AlmaFresca no hace nada (ni falla).
    AlmaFresca.refrescar(tester.element(find.byType(Scaffold)));
  });

  testWidgets('mover el foco dentro del mismo minuto no repinta',
      (tester) async {
    await tester.pumpWidget(ficha());
    uno.requestFocus();
    await tester.pump();
    final antes = pintados;
    reloj = reloj.add(const Duration(seconds: 20));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, dos);
    expect(pintados, antes);
  });

  testWidgets('al volver a la ruta, la hora se pone al día', (tester) async {
    await tester.pumpWidget(ficha());
    expect(find.text('Termina a las 22:30'), findsOneWidget);
    await tester.tap(find.text('B'));
    await tester.pumpAndSettle();
    expect(find.text('otra'), findsOneWidget);

    reloj = reloj.add(const Duration(minutes: 50)); // lo que duró el vídeo
    Navigator.of(tester.element(find.text('otra'))).pop();
    await tester.pumpAndSettle();
    expect(find.text('Termina a las 23:20'), findsOneWidget);
  });

  testWidgets('no entra en el recorrido del foco ni deja motores',
      (tester) async {
    await tester.pumpWidget(ficha());
    uno.requestFocus();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, uno);
    FocusManager.instance.primaryFocus!.nextFocus();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, dos);
    // Las teclas pasan de largo: OK sigue llegando al botón.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('otra'), findsOneWidget);
    Navigator.of(tester.element(find.text('otra'))).pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(minutes: 5));
    expect(tester.binding.transientCallbackCount, 0);
    // Y flutter_test falla si quedara un Timer pendiente al acabar.
  });

  testWidgets('con los detalles apagados no hay hora que refrescar',
      (tester) async {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    await tester.pumpWidget(ficha());
    expect(find.text('sin hora'), findsOneWidget);
  });
}
