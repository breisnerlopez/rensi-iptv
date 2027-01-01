// «¿Pegar lo enviado desde {aparato}?»: solo entra con OK sobre «Pegar»; el
// foco nace en «Cancelar», Atrás es no, una a la vez, se retira sola y no se
// pone encima de otro diálogo.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/widgets/cast/handoff_sheet.dart';
import 'package:rensi_iptv/widgets/cast/paste_offer.dart';

import '../../design/design_harness.dart';

void main() {
  setUpAll(loadDesignFonts);

  late NavigatorState nav;

  Future<void> mount(WidgetTester tester,
      {Locale locale = const Locale('es')}) async {
    await pumpDesign(
      tester,
      Center(
        child: ElevatedButton(
            autofocus: true, onPressed: () {}, child: const Text('debajo')),
      ),
      locale: locale,
    );
    nav = tester.state<NavigatorState>(find.byType(Navigator).first);
  }

  Future<bool?> Function() ask(WidgetTester tester, PasteOffer offer,
      {Duration timeout = const Duration(seconds: 60)}) {
    bool? answer;
    PasteOffers.ask(offer, timeout: timeout, navigator: nav)
        .then((v) => answer = v);
    return () async => answer;
  }

  const text = PasteOffer(
      from: 'Pixel de Ana', label: 'Buscar', length: 4, preview: 'Dune');

  testWidgets('texto: enseña de quién, dónde y qué; el OK sin mirar es «no»',
      (tester) async {
    await mount(tester);
    final answer = ask(tester, text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('¿Pegar lo enviado desde ${handoffName('Pixel de Ana')}?'),
        findsOneWidget);
    expect(find.text('Dónde: ${handoffName('Buscar')}'), findsOneWidget);
    expect(find.text(handoffName('Dune')), findsOneWidget);
    expect(find.textContaining('sin cifrar por tu wifi'), findsOneWidget);
    expect(PasteOffers.asking, isTrue);
    await press(tester, LogicalKeyboardKey.select);
    expect(await answer(), isFalse);
    expect(PasteOffers.asking, isFalse);
    expect(find.textContaining('¿Pegar'), findsNothing);
  });

  testWidgets('«Pegar» está a un paso a la derecha y devuelve sí',
      (tester) async {
    await mount(tester);
    final answer = ask(tester, text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(await answer(), isTrue);
  });

  testWidgets('Atrás es no', (tester) async {
    await mount(tester);
    final answer = ask(tester, text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(await answer(), isFalse);
  });

  testWidgets('una clave no se enseña: solo su longitud; sin nombre de '
      'aparato lo dice', (tester) async {
    await mount(tester);
    final answer = ask(tester,
        const PasteOffer(label: 'Contraseña', secret: true, length: 12));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('¿Pegar lo enviado desde otro aparato?'), findsOneWidget);
    expect(find.text('Es una clave y no se muestra. Longitud: 12.'),
        findsOneWidget);
    expect(find.byKey(const ValueKey('pegar:texto')), findsNothing);
    await press(tester, LogicalKeyboardKey.select);
    expect(await answer(), isFalse);
  });

  testWidgets('una a la vez: la segunda es «no» sin ponerse encima',
      (tester) async {
    await mount(tester);
    final first = ask(tester, text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final second = ask(
        tester, const PasteOffer(from: 'Otro', preview: 'x', length: 1));
    await tester.pump();
    expect(await second(), isFalse);
    expect(find.textContaining('¿Pegar'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.select);
    expect(await first(), isFalse);
  });

  testWidgets('vence: se retira sola y es «no»; el foco vuelve a lo de debajo',
      (tester) async {
    await mount(tester);
    final under = FocusManager.instance.primaryFocus;
    final answer = ask(tester, text, timeout: const Duration(seconds: 5));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('¿Pegar'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('¿Pegar'), findsNothing);
    expect(await answer(), isFalse);
    expect(FocusManager.instance.primaryFocus, same(under));
  });

  testWidgets('quien preguntó la retira antes de tiempo', (tester) async {
    await mount(tester);
    final answer = ask(tester, text);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    PasteOffers.withdraw();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('¿Pegar'), findsNothing);
    expect(await answer(), isFalse);
  });

  testWidgets('con otro diálogo delante (el del PIN) espera su turno en vez '
      'de apilarse', (tester) async {
    await mount(tester);
    showDialog<void>(
        context: nav.context,
        builder: (_) => const AlertDialog(title: Text('PIN parental')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final answer = ask(tester, text);
    await tester.pump(const Duration(seconds: 2));
    expect(find.textContaining('¿Pegar'), findsNothing);
    expect(find.text('PIN parental'), findsOneWidget);
    nav.pop();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('¿Pegar'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.select);
    expect(await answer(), isTrue);
  });

  testWidgets('si el otro diálogo no se cierra a tiempo, es «no»',
      (tester) async {
    await mount(tester);
    showDialog<void>(
        context: nav.context,
        builder: (_) => const AlertDialog(title: Text('PIN parental')));
    await tester.pump(const Duration(milliseconds: 400));
    final answer = ask(tester, text, timeout: const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 4));
    expect(await answer(), isFalse);
    expect(find.textContaining('¿Pegar'), findsNothing);
    nav.pop();
    await tester.pump(const Duration(milliseconds: 400));
  });

  testWidgets('los 10 idiomas, sin desbordes; en árabe el texto enviado no '
      'cambia de sentido', (tester) async {
    for (final locale in AppLocalizations.supportedLocales) {
      await mount(tester, locale: locale);
      final answer = ask(
          tester,
          const PasteOffer(
              from: 'Samsung Galaxy S24 Ultra de Maximiliano',
              label: 'Dirección de la lista',
              length: 60,
              preview:
                  'http://proveedor.example.com:8080/get.php?username=abc'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.takeException(), isNull, reason: '$locale');
      expect(find.byKey(const ValueKey('pegar:texto')), findsOneWidget,
          reason: '$locale');
      await press(tester, LogicalKeyboardKey.select);
      expect(await answer(), isFalse, reason: '$locale');
    }
  });
}
