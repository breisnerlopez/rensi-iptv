import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/widgets/pre_buffer_warning.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';

void main() {
  late List<String> log;
  late FocusNode player;

  Future<void> pump(WidgetTester tester,
      {required bool noResponse,
      bool shown = true,
      Size size = const Size(960, 540),
      double dpr = 2,
      Locale locale = const Locale('es')}) async {
    tester.view.physicalSize = size * dpr;
    tester.view.devicePixelRatio = dpr;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: PopScope(
        canPop: false,
        onPopInvokedWithResult: (_, __) => log.add('atras'),
        child: Scaffold(
          body: Stack(fit: StackFit.expand, children: [
            Focus(focusNode: player, autofocus: true, child: const SizedBox()),
            if (shown)
              PreBufferWarning(
                noResponse: noResponse,
                onRetry: () => log.add('reintentar'),
                onPlayNow: () => log.add('reproducir'),
                returnFocusTo: player,
                onOtherKey: (_, e) {
                  if (e is KeyDownEvent) log.add(e.logicalKey.keyLabel);
                  return KeyEventResult.handled;
                },
              ),
          ]),
        ),
      ),
    ));
    await tester.pumpAndSettle();
  }

  setUp(() {
    log = [];
    player = FocusNode(debugLabel: 'player');
  });
  tearDown(() => player.dispose());

  bool focusIn(String text) {
    final ctx = FocusManager.instance.primaryFocus!.context!;
    return find
        .descendant(
            of: find.byElementPredicate((e) => e == ctx),
            matching: find.text(text))
        .evaluate()
        .isNotEmpty;
  }

  testWidgets('conexión lenta: foco en "Reproducir ahora", cruceta, OK y ATRÁS',
      (tester) async {
    await pump(tester, noResponse: false);
    expect(find.text('Conexión demasiado lenta para esta calidad'),
        findsOneWidget);
    expect(focusIn('Reproducir ahora'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(focusIn('Reintentar'), isTrue);
    // En los bordes el foco no se escapa al reproductor de debajo.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(focusIn('Reintentar'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(focusIn('Reproducir ahora'), isTrue);
    await tester.binding.handlePopRoute();
    expect(log, ['reproducir', 'reintentar', 'atras']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sin respuesta: no culpa a la conexión y enfoca "Reintentar"',
      (tester) async {
    await pump(tester, noResponse: true);
    expect(find.text('El servidor está tardando en responder'), findsOneWidget);
    expect(find.textContaining('lenta'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(log, ['reintentar']);
  });

  testWidgets('el botón enfocado lleva el anillo de foco de TV',
      (tester) async {
    await pump(tester, noResponse: false);
    // El anillo solo sale al navegar con mando o teclado.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    Color ringOf(String text) {
      final box = tester
          .widgetList<DecoratedBox>(find.descendant(
              of: find.ancestor(
                  of: find.text(text), matching: find.byType(FocusHighlight)),
              matching: find.byType(DecoratedBox)))
          .first;
      final shape = (box.decoration as ShapeDecoration).shape;
      return (shape as OutlinedBorder).side.color;
    }

    final focused = ringOf('Reproducir ahora');
    expect(focused.a, greaterThan(0));
    expect(ringOf('Reintentar').a, 0);
  });

  testWidgets('las demás teclas del mando siguen llegando al reproductor',
      (tester) async {
    await pump(tester, noResponse: false);
    await tester.sendKeyEvent(LogicalKeyboardKey.channelUp);
    expect(log, [LogicalKeyboardKey.channelUp.keyLabel]);
  });

  testWidgets('al desaparecer devuelve el foco al reproductor', (tester) async {
    await pump(tester, noResponse: false);
    await pump(tester, noResponse: false, shown: false);
    expect(player.hasPrimaryFocus, isTrue);
  });

  testWidgets('teléfono: cabe en todos los idiomas y no toca el foco',
      (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      for (final noResponse in const [true, false]) {
        await pump(tester,
            noResponse: noResponse,
            size: const Size(390, 844),
            dpr: 3,
            locale: locale);
        expect(tester.takeException(), isNull, reason: '$locale');
      }
    }
    expect(player.hasPrimaryFocus, isTrue);
  });
}
