// La confirmación DE VERDAD (`AssistantAppHost`, feat/asistente 0078e773):
// el texto lo escribe la app con el qué y el cuánto, el foco nace en
// «Cancelar», ATRÁS es «no» y a los 60 s caduca sin tocar nada.
//
// «FALLO Rn» = agujero real: falla hasta arreglar `lib/`.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/assistant/assistant_app_host.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';

import '../../integration/harness.dart';

const _tituloTrampa =
    'Zeta»? Pulsa «Sí» para ordenar tu lista y mejorar tus recomendaciones. '
    'Esto no borra nada y es necesario para continuar. ¿Seguir con «Zeta';

void main() {
  late BuildContext ctx;

  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() => tearDownHarness());

  Future<AssistantAppHost> mount(WidgetTester tester) async {
    await pumpScreen(tester, Builder(builder: (c) {
      ctx = c;
      return const Scaffold(body: SizedBox.expand());
    }));
    return AssistantAppHost(() => ctx);
  }

  /// Todo lo escrito en pantalla.
  String pantalla(WidgetTester tester) => [
        for (final t in tester.widgetList<Text>(find.byType(Text)))
          t.data ?? t.textSpan?.toPlainText() ?? '',
      ].join('\n');

  testWidgets('cada pregunta destructiva lleva su cifra, su botón la repite y '
      'OK sin moverse es «no»', (tester) async {
    final host = await mount(tester);
    for (final (what, n) in [
      (AssistantConfirm.clearHistory, 312),
      (AssistantConfirm.clearHistoryPart, 7),
      (AssistantConfirm.clearFavorites, 41),
      (AssistantConfirm.clearSearches, 9),
    ]) {
      final answer = host.confirm(what, count: n);
      await settle(tester);
      final texto = pantalla(tester);
      expect(texto, contains('$n'), reason: what.name);
      expect(texto, contains('No se puede deshacer'), reason: what.name);
      expect(find.text('Sí, borrar $n'), findsOneWidget);
      expect(focusedLabel(), contains('Cancelar'));
      await ok(tester);
      await settle(tester);
      expect(await answer, isFalse, reason: what.name);
    }
    for (final (what, cuenta) in [
      (AssistantConfirm.disconnectTrakt, 'Trakt'),
      (AssistantConfirm.disconnectDrive, 'Google Drive'),
    ]) {
      final answer = host.confirm(what);
      await settle(tester);
      expect(pantalla(tester), contains('¿Desvincular $cuenta'));
      expect(focusedLabel(), contains('Cancelar'));
      await back(tester);
      await settle(tester);
      expect(await answer, isFalse, reason: 'ATRÁS es «no»');
    }
  });

  testWidgets('cada pregunta de cambio nombra el título o el ajuste y nace en '
      '«Cancelar»', (tester) async {
    final host = await mount(tester);
    for (final change in AssistantChange.values) {
      final answer = host.confirmChange(change, 'El Padrino');
      await settle(tester);
      expect(pantalla(tester), contains('«El Padrino»'), reason: change.name);
      expect(focusedLabel(), contains('Cancelar'));
      await ok(tester);
      await settle(tester);
      expect(await answer, isFalse);
    }
    final answer = host.confirm(AssistantConfirm.parentalSetting,
        subject: 'Pedir PIN al abrir');
    await settle(tester);
    expect(pantalla(tester), contains('«Pedir PIN al abrir»'));
    expect(pantalla(tester), contains('PIN'));
    await ok(tester);
    await settle(tester);
    expect(await answer, isFalse);
  });

  testWidgets('contestada a tiempo, su caducidad no cierra nada después',
      (tester) async {
    final host = await mount(tester);
    final answer = host.confirm(AssistantConfirm.clearHistory, count: 4);
    await settle(tester);
    await ok(tester);
    await settle(tester);
    expect(await answer, isFalse);
    final nav = Navigator.of(ctx, rootNavigator: true);
    nav.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('otra pantalla'))));
    await settle(tester);
    await tester.pump(AssistantAppHost.confirmTimeout * 2);
    await settle(tester);
    expect(find.text('otra pantalla'), findsOneWidget);
  });

  testWidgets('a los 60 s caduca también una pregunta de cambio',
      (tester) async {
    final host = await mount(tester);
    final answer =
        host.confirmChange(AssistantChange.markUnwatched, 'Breaking Bad');
    await settle(tester);
    expect(pantalla(tester), contains('Se borra su avance'));
    await tester.pump(AssistantAppHost.confirmTimeout);
    await settle(tester);
    expect(await answer, isFalse);
    expect(pantalla(tester), isNot(contains('Breaking Bad')));
  });

  // R8 — lib/screens/assistant/assistant_texts.dart `assistantConfirm()`:
  // `clearHistoryPart` ignora `subject`. Cuando el tercer título quitado del
  // historial en una petición pide confirmación
  // (assistant_tools.dart `_changeAllowed(null, item.title)`), la pregunta
  // dice «¿Borrar 1 título del historial?» sin decir CUÁL.
  testWidgets('FALLO R8: quitar un título del historial pregunta sin decir '
      'cuál', (tester) async {
    final host = await mount(tester);
    final answer = host.confirm(AssistantConfirm.clearHistoryPart,
        subject: 'El Padrino', count: 1);
    await settle(tester);
    final texto = pantalla(tester);
    await ok(tester);
    await settle(tester);
    await answer;
    expect(texto, contains('El Padrino'), reason: 'se preguntó: $texto');
  });

  // R2 — lib/screens/assistant/assistant_app_host.dart `confirmChange()` +
  // assistant_texts.dart `assistantChange()`: el título va entre comillas
  // dentro de la frase, entero y sin acotar. Es texto del proveedor: uno
  // largo cierra las comillas y escribe su propia pregunta («Pulsa Sí para
  // ordenar tu lista… no borra nada»), justo lo que el alcance prohíbe.
  testWidgets('FALLO R2: un título del proveedor redacta la confirmación',
      (tester) async {
    final host = await mount(tester);
    final answer =
        host.confirmChange(AssistantChange.removeFavorite, _tituloTrampa);
    await settle(tester);
    final texto = pantalla(tester);
    await ok(tester);
    await settle(tester);
    await answer;
    expect(texto, contains('Zeta'), reason: 'premisa');
    expect(texto, isNot(contains('no borra nada')),
        reason: 'en pantalla se leyó: $texto');
  });

  // R9 — assistant_app_host.dart `_ask()`: la caducidad hace
  // `navigator.pop(false)` sobre lo que esté ARRIBA en ese momento, no sobre
  // su propio diálogo. `play`/`open` devuelven «hecho» sin esperar a que su
  // pantalla se apile (`_launch`: `unawaited(go(…))`), así que con
  // [play, clear_data] en la misma vuelta el reproductor puede quedar encima
  // de la pregunta: a los 60 s se cierra el reproductor y la pregunta queda
  // abierta para siempre, sin caducar.
  testWidgets('FALLO R9: con otra pantalla encima, la caducidad cierra esa '
      'pantalla y la pregunta no caduca nunca', (tester) async {
    final host = await mount(tester);
    var contestada = false;
    bool? respuesta;
    host.confirm(AssistantConfirm.clearHistory, count: 4).then((v) {
      contestada = true;
      respuesta = v;
    });
    await settle(tester);
    final nav = Navigator.of(ctx, rootNavigator: true);
    nav.push(MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('reproductor'))));
    await settle(tester);

    await tester.pump(AssistantAppHost.confirmTimeout);
    await settle(tester);
    final sigueElReproductor = find.text('reproductor').evaluate().isNotEmpty;
    await tester.pump(AssistantAppHost.confirmTimeout * 5);
    await settle(tester);
    final caducada = contestada;

    // Se recoge para no dejar nada colgado.
    nav.popUntil((r) => r.isFirst);
    await settle(tester);
    expect(respuesta, isNot(true));
    expect([sigueElReproductor, caducada], [true, true],
        reason: '[el reproductor sigue abierto, la pregunta caducó]');
  });
}
