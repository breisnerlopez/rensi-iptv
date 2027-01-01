import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState;
import 'package:rensi_iptv/widgets/player_widget.dart';
import 'package:rensi_iptv/widgets/video_widget.dart';

import 'harness.dart';
import 'live_server_support.dart';
import 'player_e2e_support.dart';

/// Lo opaco y grande que se pinta DESPUÉS del vídeo, es decir, encima: lo que
/// el usuario vería como un bloque negro aunque el vídeo siga debajo.
List<String> coversAbove(WidgetTester tester, Finder video, Finder within) {
  final target = tester.renderObject(video);
  final screen = tester.getSize(within);
  final found = <String>[];
  var after = false;
  void visit(RenderObject o) {
    if (identical(o, target)) {
      after = true;
      return; // lo de dentro del vídeo es el vídeo
    }
    if (after && o is RenderBox && o.hasSize) {
      Color? color;
      if (o is RenderDecoratedBox) {
        final d = o.decoration;
        if (d is BoxDecoration) color = d.color;
      } else if ('${o.runtimeType}' == '_RenderColoredBox') {
        // ignore: avoid_dynamic_calls
        color = (o as dynamic).color as Color?;
      }
      final big = o.size.width * o.size.height >=
          screen.width * screen.height * 0.25;
      if (color != null && color.a > 0.9 && big) {
        found.add('${o.runtimeType} ${o.size} $color');
      }
    }
    // Lo que no se pinta no tapa.
    if (o is RenderOffstage && o.offstage) return;
    if (o is RenderOpacity && o.opacity == 0) return;
    if (o is RenderAnimatedOpacity && o.opacity.value == 0) return;
    o.visitChildren(visit);
  }

  visit(tester.renderObject(within));
  return found;
}

void main() {
  setUpAll(() async {
    await loadFonts();
    MediaKit.ensureInitialized();
  });
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('el detector ve un bloque opaco encima, y no uno traslúcido',
      (t) async {
    Widget tree(Color c) => MaterialApp(
          home: Stack(key: const Key('todo'), fit: StackFit.expand, children: [
            const SizedBox.expand(key: Key('video')),
            Positioned.fill(child: Container(color: c)),
          ]),
        );
    await t.pumpWidget(tree(Colors.black));
    expect(coversAbove(t, find.byKey(const Key('video')),
        find.byKey(const Key('todo'))), hasLength(1));
    await t.pumpWidget(tree(Colors.black54));
    expect(coversAbove(t, find.byKey(const Key('video')),
        find.byKey(const Key('todo'))), isEmpty);
  });

  // El canal de prueba emite 16 s y se queda sin datos: mpv agota lo recibido,
  // pasa por «cargando» con el búfer a cero y el reproductor reabre el canal.
  testWidgets('viéndose y al quedarse sin búfer, nada opaco tapa el vídeo',
      (t) async {
    final d = DirectoDePrueba(t);
    await d.abre();
    final video = find.byType(VideoWidget);
    final player = find.byType(PlayerWidget);
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    expect(video, findsOneWidget);
    final seen = <String>{};
    var looks = 0;
    final clock = Stopwatch()..start();
    // Hasta pasada la primera reapertura, diez miradas por segundo.
    while (clock.elapsed.inSeconds < 40 &&
        !(d.peticiones >= 2 && d.posicion.inSeconds >= 3 && looks > 150)) {
      await d.hasta(() => false, 1, ritmo: 1);
      if (video.evaluate().isEmpty) {
        seen.add('el vídeo ha salido del árbol');
        break;
      }
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 16));
        seen.addAll(coversAbove(t, video, player));
        looks++;
      }
    }
    debugPrint('MIRADAS $looks aperturas=${d.peticiones} tapa=$seen');
    expect(d.peticiones, greaterThanOrEqualTo(2),
        reason: 'no llegó a vaciarse el búfer');
    expect(seen, isEmpty);
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
