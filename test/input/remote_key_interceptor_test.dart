import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/event_bus.dart';

import 'support.dart';

void main() {
  final store = RemoteBindingsStore.instance;
  late List<String> seen;

  /// Pantalla que apunta cada tecla que le llega y consume las de [handles].
  Widget probe(
    RemoteContext context, {
    Set<LogicalKeyboardKey> handles = const {},
    bool controls = false,
    Map<RensiAction, RemoteActionHandler> actions = const {},
  }) =>
      remoteApp(RemoteActionScope(
        actions: actions,
        child: RemoteContextScope(
          remoteContext: context,
          controls: controls,
          child: Focus(
            autofocus: true,
            onKeyEvent: (_, e) {
              final kind = switch (e) {
                KeyDownEvent() => 'v',
                KeyRepeatEvent() => '=',
                _ => '^',
              };
              seen.add('$kind${e.logicalKey.debugName}');
              return handles.contains(e.logicalKey)
                  ? KeyEventResult.handled
                  : KeyEventResult.ignored;
            },
            child: const SizedBox.expand(),
          ),
        ),
      ));

  setUp(() async {
    seen = [];
    await setUpRemote();
    RemoteKeyInterceptor.instance.install();
    addTearDown(RemoteKeyInterceptor.instance.uninstall);
  });

  testWidgets('sin cambios, cada tecla pasa intacta', (tester) async {
    await tester.pumpWidget(probe(RemoteContext.vodPlayer));
    await tester.pump();
    final ok = RemoteButton.of(RemoteKeys.ok);
    expect(ok.down(), isFalse, reason: 'el evento sigue su camino normal');
    await tester.pump(const Duration(milliseconds: 600));
    expect(ok.repeat(), isFalse);
    expect(ok.up(), isFalse);
    expect(seen, ['vSelect', '=Select', '^Select'],
        reason: 'el reproductor conserva su propio OK largo');
  });

  testWidgets('tecla cambiada → tecla lógica de su acción', (tester) async {
    store.assign(RemoteContext.vodPlayer, RemoteKeys.star, KeyPress.short,
        RensiAction.togglePlay);
    await tester.pumpWidget(probe(RemoteContext.vodPlayer));
    await tester.pump();
    final star = RemoteButton.of(RemoteKeys.star);
    expect(star.down(), isTrue);
    expect(star.repeat(), isTrue);
    expect(star.up(), isTrue);
    expect(seen, ['vMedia Play Pause', '^Media Play Pause'],
        reason: 'pausar no se repite al mantener');
  });

  testWidgets('una acción repetible se repite al mantener', (tester) async {
    store.assign(RemoteContext.vodPlayer, RemoteKeys.star, KeyPress.short,
        RensiAction.seekForward);
    await tester.pumpWidget(probe(RemoteContext.vodPlayer));
    await tester.pump();
    RemoteButton.of(RemoteKeys.star)
      ..down()
      ..repeat()
      ..repeat()
      ..up();
    expect(seen, [
      'vMedia Fast Forward',
      '=Media Fast Forward',
      '=Media Fast Forward',
      '^Media Fast Forward',
    ]);
  });

  testWidgets('el botón Netflix (265) ejecuta la acción registrada',
      (tester) async {
    var runs = 0;
    store.assign(RemoteContext.vodPlayer, RemoteKeys.netflix, KeyPress.short,
        RensiAction.statistics);
    await tester.pumpWidget(probe(RemoteContext.vodPlayer, actions: {
      RensiAction.statistics: (_) {
        runs++;
        return true;
      },
    }));
    await tester.pump();
    await tester.pressButton(RemoteButton(265));
    expect(runs, 1);
    expect(seen, isEmpty);
  });

  testWidgets('una tecla solo con código de exploración también se remapea',
      (tester) async {
    final key = RemoteKey.fromAndroid(0, 745);
    await store.learn(key);
    store.assign(RemoteContext.vodPlayer, key, KeyPress.short,
        RensiAction.togglePlay);
    await tester.pumpWidget(probe(RemoteContext.vodPlayer));
    await tester.pump();
    await tester.pressButton(RemoteButton(0, scan: 745));
    expect(seen.first, 'vMedia Play Pause');
    seen.clear();
    await tester.pressButton(RemoteButton(0, scan: 746));
    expect(seen.first, isNot('vMedia Play Pause'));
  });

  group('corta y larga', () {
    setUp(() => store.assign(RemoteContext.vodPlayer, RemoteKeys.star,
        KeyPress.long, RensiAction.togglePlay));

    testWidgets('la larga salta al cumplirse el umbral, sin soltar',
        (tester) async {
      await tester.pumpWidget(probe(RemoteContext.vodPlayer));
      await tester.pump();
      final star = RemoteButton.of(RemoteKeys.star)..down();
      await tester.pump(const Duration(milliseconds: 440));
      expect(seen, isEmpty);
      await tester.pump(const Duration(milliseconds: 20));
      expect(seen, ['vMedia Play Pause', '^Media Play Pause']);
      star.up();
      expect(seen, hasLength(2), reason: 'soltar no añade la corta');
    });

    testWidgets('la corta, al soltar, sigue siendo la tecla de siempre',
        (tester) async {
      await tester.pumpWidget(probe(RemoteContext.vodPlayer,
          handles: {LogicalKeyboardKey.browserFavorites}));
      await tester.pump();
      final star = RemoteButton.of(RemoteKeys.star)..down();
      await tester.pump(const Duration(milliseconds: 100));
      expect(seen, isEmpty);
      star.up();
      expect(seen, ['vBrowser Favorites', '^Browser Favorites']);
    });

    testWidgets('input keyevent --longpress: bajar, repetir y soltar seguidos',
        (tester) async {
      await tester.pumpWidget(probe(RemoteContext.vodPlayer));
      await tester.pump();
      RemoteButton.of(RemoteKeys.star)
        ..down()
        ..repeat()
        ..up();
      expect(seen, ['vMedia Play Pause', '^Media Play Pause']);
    });
  });

  testWidgets('«Ignorar» se traga la tecla', (tester) async {
    store.assign(RemoteContext.vodPlayer, RemoteKeys.guide, KeyPress.short,
        RensiAction.none);
    await tester.pumpWidget(probe(RemoteContext.vodPlayer));
    await tester.pump();
    final guide = RemoteButton.of(RemoteKeys.guide);
    expect(guide.down(), isTrue);
    expect(guide.up(), isTrue);
    expect(seen, isEmpty);
  });

  testWidgets('cambiar un contexto no toca los demás', (tester) async {
    store.assign(RemoteContext.vodPlayer, RemoteKeys.channelUp, KeyPress.short,
        RensiAction.togglePlay);
    await tester.pumpWidget(probe(RemoteContext.livePlayer));
    await tester.pump();
    await tester.tapKey(RemoteKeys.channelUp);
    expect(seen, ['vChannel Up', '^Channel Up']);
  });

  testWidgets('sobre los controles, la cruceta y OK no se remapean',
      (tester) async {
    store.assign(RemoteContext.vodPlayer, RemoteKeys.up, KeyPress.short,
        RensiAction.togglePlay);
    await tester.pumpWidget(probe(RemoteContext.vodPlayer, controls: true));
    await tester.pump();
    await tester.tapKey(RemoteKeys.up);
    expect(seen.first, 'vArrow Up');
    await tester.pumpWidget(probe(RemoteContext.vodPlayer));
    seen.clear();
    await tester.tapKey(RemoteKeys.up);
    expect(seen.first, 'vMedia Play Pause');
  });

  testWidgets('mientras se escribe no se toca nada', (tester) async {
    store.assign(RemoteContext.navigation, RemoteKeys.digit5, KeyPress.short,
        RensiAction.goHome);
    await tester
        .pumpWidget(remoteApp(const Scaffold(body: TextField(autofocus: true))));
    await tester.pump();
    expect(RemoteContextInfo.current().context, RemoteContext.text);
    final five = RemoteButton.of(RemoteKeys.digit5);
    expect(five.down(), isFalse);
    five.up();
  });

  group('acciones de fábrica que nadie atiende', () {
    testWidgets('GUIDE en una película abre Audio y subtítulos',
        (tester) async {
      final events = <Object?>[];
      final sub = EventBus()
          .on<Object?>('toggle_video_settings')
          .listen(events.add);
      addTearDown(sub.cancel);
      await tester.pumpWidget(probe(RemoteContext.vodPlayer));
      await tester.pump();
      final guide = RemoteButton.of(RemoteKeys.guide);
      expect(guide.down(), isTrue, reason: 'no debe seguir hacia el sistema');
      expect(guide.up(), isTrue);
      await tester.pump();
      expect(events, [true]);
      expect(seen.first, contains('Guide'),
          reason: 'primero se ofrece a los widgets');
    });

    testWidgets('si un widget la usa, no se ejecuta dos veces', (tester) async {
      final events = <Object?>[];
      final sub = EventBus()
          .on<Object?>('toggle_video_settings')
          .listen(events.add);
      addTearDown(sub.cancel);
      await tester.pumpWidget(probe(RemoteContext.vodPlayer,
          handles: {LogicalKeyboardKey.guide}));
      await tester.pump();
      await tester.tapKey(RemoteKeys.guide);
      expect(events, isEmpty);
    });

    testWidgets('sin nadie que la ejecute, se deja al sistema', (tester) async {
      await tester.pumpWidget(probe(RemoteContext.navigation));
      await tester.pump();
      final guide = RemoteButton.of(RemoteKeys.guide);
      expect(guide.down(), isFalse);
      expect(guide.up(), isFalse);
    });

    testWidgets('GUIDE en menús va a la acción que registre el raíl',
        (tester) async {
      var opened = 0;
      await tester.pumpWidget(probe(RemoteContext.navigation, actions: {
        RensiAction.goGuide: (_) {
          opened++;
          return true;
        },
      }));
      await tester.pump();
      await tester.tapKey(RemoteKeys.guide);
      expect(opened, 1);
    });
  });

  group('ATRÁS', () {
    Future<void> pushSecond(WidgetTester tester) async {
      await tester.pumpWidget(remoteApp(const Scaffold(body: Text('inicio'))));
      for (final name in ['ficha', 'detalle']) {
        appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => Scaffold(
              body: Focus(autofocus: true, child: Text(name))),
        ));
        await tester.pumpAndSettle();
      }
    }

    testWidgets('corta: intacta, la atiende el sistema', (tester) async {
      await pushSecond(tester);
      final back = RemoteButton.of(RemoteKeys.back);
      expect(back.down(), isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      expect(back.up(), isFalse);
      await tester.pumpAndSettle();
      expect(find.text('detalle'), findsOneWidget);
    });

    testWidgets('mantenida: al Inicio, y soltar no cuenta como otro ATRÁS',
        (tester) async {
      await pushSecond(tester);
      final back = RemoteButton.of(RemoteKeys.back)..down();
      await tester.pump(const Duration(milliseconds: 460));
      expect(back.up(), isTrue);
      await tester.pumpAndSettle();
      expect(find.text('inicio'), findsOneWidget);
      expect(find.text('detalle'), findsNothing);
    });

    testWidgets('otra tecla con «Atrás» cierra la pantalla', (tester) async {
      store.assign(RemoteContext.navigation, RemoteKeys.star, KeyPress.short,
          RensiAction.back);
      await pushSecond(tester);
      await tester.tapKey(RemoteKeys.star);
      // El mensaje del sistema viaja por el canal real, fuera del reloj falso.
      await tester
          .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      expect(find.text('detalle'), findsNothing);
      expect(find.text('ficha'), findsOneWidget);
    });

    testWidgets('mantenida 5 s: vuelve todo a fábrica y avisa', (tester) async {
      store.assign(RemoteContext.vodPlayer, RemoteKeys.star, KeyPress.short,
          RensiAction.sleepTimer);
      await pushSecond(tester);
      final back = RemoteButton.of(RemoteKeys.back)..down();
      await tester.pump(const Duration(milliseconds: 4900));
      expect(store.bindings.hasUserChanges, isTrue);
      await tester.pump(const Duration(milliseconds: 200));
      expect(store.bindings.hasUserChanges, isFalse);
      await tester.pump();
      expect(find.textContaining('configuración original'), findsOneWidget);
      back.up();
      await tester.pump(const Duration(seconds: 3));
      expect(find.textContaining('configuración original'), findsNothing);
    });

    testWidgets('mantenida en el reproductor: lo cierra con lo que tenga encima',
        (tester) async {
      await tester.pumpWidget(remoteApp(const Scaffold(body: Text('ficha'))));
      appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
        builder: (_) => PopScope(
          canPop: false,
          child: RemoteContextScope(
            remoteContext: RemoteContext.vodPlayer,
            child: Focus(autofocus: true, child: const Text('vídeo')),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.hold(RemoteKeys.back);
      await tester.pumpAndSettle();
      expect(find.text('vídeo'), findsNothing);
      expect(find.text('ficha'), findsOneWidget);
    });
  });

  testWidgets('al ir a segundo plano no queda ninguna larga pendiente',
      (tester) async {
    await tester.pumpWidget(probe(RemoteContext.navigation));
    await tester.pump();
    final back = RemoteButton.of(RemoteKeys.back)..down();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(seconds: 6));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(back.up(), isFalse);
  });
}
