// El remapeo de punta a punta: lo que se elige en «Mando» (pantallas reales)
// es lo que hace el botón en el reproductor de TV real, con el interceptor de
// teclas de la aplicación en medio.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/player_remote_actions.dart';
import 'package:rensi_iptv/screens/remote/remote_context_screen.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_panels.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controller.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_player_controls.dart';

import '../widgets/player/controls/fake_controls_delegate.dart';
import 'support.dart';

void main() {
  final store = RemoteBindingsStore.instance;
  const short = KeyPress.short;
  const long = KeyPress.long;
  const vod = RemoteContext.vodPlayer;
  const live = RemoteContext.livePlayer;
  Finder k(String id) => find.byKey(ValueKey(id));

  late TvPlayerController c;
  late FakeControlsDelegate d;

  setUp(() async {
    await setUpRemote();
    RemoteKeyInterceptor.instance.install();
    addTearDown(RemoteKeyInterceptor.instance.uninstall);
  });

  /// «Ajustes › Mando › [context]», abierto con el mando.
  Future<void> openSettings(WidgetTester tester, RemoteContext context) async {
    tester.useTv();
    await tester.pumpWidget(remoteApp(Builder(
      builder: (ctx) => Scaffold(
        body: TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<void>(
              builder: (_) => RemoteContextScreen(remoteContext: context))),
          child: const Text('abrir'),
        ),
      ),
    )));
    await tester.pump();
    await tester.tapKey(RemoteKeys.ok);
    await tester.pumpAndSettle();
  }

  /// Elige [action] en «Por acción» y deja el diálogo «Pulsa el botón».
  Future<void> choose(WidgetTester tester, RensiAction action) async {
    await tester.focusDownTo(k('remoteByAction:${action.name}'));
    await tester.tapKey(RemoteKeys.ok);
    await tester.pump();
    expect(find.text('Pulsa el botón'), findsOneWidget);
  }

  /// Sale de Ajustes; la app «se reinicia» y relee lo guardado.
  Future<void> restart(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await store.refreshIfChanged();
    await store.reload();
  }

  /// El reproductor de TV, montado como en la aplicación.
  Future<void> openPlayer(
    WidgetTester tester, {
    bool isLive = false,
    LiveShift? shift,
    bool shiftOn = false,
  }) async {
    tester.useTv();
    d = isLive ? FakeControlsDelegate.live() : FakeControlsDelegate.series();
    if (isLive) {
      d
        ..shiftEnabled = shiftOn
        ..liveShift.value = shift;
    }
    c = TvPlayerController(delegate: d, clock: () => tester.binding.clock.now());
    final detach = PlayerRemoteActions.attach(c);
    await tester.pumpWidget(remoteApp(Scaffold(
      body: RemoteContextScope(
        remoteContext: isLive ? live : vod,
        child: Focus(
          autofocus: true,
          onKeyEvent: (_, e) => c.handleKey(e),
          child: TvPlayerControls(controller: c),
        ),
      ),
    )));
    await tester.pump();
    addTearDown(detach);
    d.log.clear();
  }

  Future<void> closePlayer(WidgetTester tester) async {
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await tester.pump(const Duration(seconds: 5));
  }

  /// Cierra lo que el botón haya abierto, para probar el siguiente.
  Future<void> clear(WidgetTester tester) async {
    for (var i = 0; i < 4 && c.layer != TvPlayerLayer.none; i++) {
      await tester.tapKey(RemoteKeys.back);
    }
    await tester.pump(const Duration(seconds: 4));
    d.log.clear();
  }

  LiveShift saved({int behind = 0}) => LiveShift(
        window: const Duration(minutes: 30),
        available: const Duration(minutes: 20),
        behind: Duration(seconds: behind),
        liveAt: DateTime(2027, 1, 1, 21, 30),
      );

  Iterable<String> shifts() => d.log.where((l) => l.startsWith('shiftTo'));

  testWidgets('asignar en «Mando» → el botón lo hace en la película, también '
      'tras reiniciar, y solo en esa pantalla', (tester) async {
    await openSettings(tester, vod);
    await choose(tester, RensiAction.streamInfo);
    await tester.tapKey(RemoteKeys.netflix);
    await tester.pumpAndSettle();
    await restart(tester);
    expect(store.bindings.actionOf(vod, RemoteKeys.netflix, short),
        RensiAction.streamInfo);

    await openPlayer(tester);
    await tester.tapKey(RemoteKeys.netflix);
    expect(c.panelKind, TvPanelKind.info);
    await closePlayer(tester);

    // En directo, el mismo botón sigue como venía.
    await openPlayer(tester, isLive: true);
    final netflix = RemoteButton.of(RemoteKeys.netflix);
    expect(netflix.down(), isFalse, reason: 'sin cambiar: no es de la app');
    netflix.up();
    await tester.pump();
    expect(c.layer, TvPlayerLayer.none);
    await closePlayer(tester);
  });

  testWidgets('pulsación larga: mantener hace lo nuevo y la corta sigue '
      'siendo la de siempre', (tester) async {
    await openSettings(tester, vod);
    await choose(tester, RensiAction.streamInfo);
    await tester.hold(RemoteKeys.star);
    await tester.pumpAndSettle();
    await restart(tester);
    expect(store.bindings.resolve(vod, RemoteKeys.star, long).isUser, isTrue);
    expect(store.bindings.resolve(vod, RemoteKeys.star, short).isUser, isFalse);

    await openPlayer(tester);
    await tester.tapKey(RemoteKeys.star);
    expect(d.log, contains('favorite'), reason: 'corta: Mi lista, de fábrica');
    expect(c.panelKind, isNot(TvPanelKind.info));
    await clear(tester);

    await tester.hold(RemoteKeys.star);
    expect(c.panelKind, TvPanelKind.info);
    expect(d.log, isNot(contains('favorite')),
        reason: 'mantener no dispara además la corta');
    await closePlayer(tester);
  });

  testWidgets('conflicto: al intercambiar, cada botón hace lo del otro',
      (tester) async {
    await openSettings(tester, vod);
    // «Elegir audio» está en TV/guía; se pulsa la estrella (Mi lista).
    await choose(tester, RensiAction.audioPicker);
    await tester.tapKey(RemoteKeys.star);
    await tester.pumpAndSettle();
    expect(find.text('Ese botón ya se usa'), findsOneWidget);
    await tester.tapKey(RemoteKeys.right);
    expect(tester.hasFocus(k('remoteConflictSwap')), isTrue);
    await tester.tapKey(RemoteKeys.ok);
    await tester.pumpAndSettle();
    await restart(tester);

    await openPlayer(tester);
    await tester.tapKey(RemoteKeys.star);
    expect(c.panelKind, TvPanelKind.audio);
    expect(d.log, isNot(contains('favorite')));
    await clear(tester);
    await tester.tapKey(RemoteKeys.guide);
    expect(d.log, contains('favorite'));
    expect(c.panelKind, isNot(TvPanelKind.audio));
    await closePlayer(tester);
  });

  testWidgets('conflicto: al cancelar no cambia nada', (tester) async {
    await openSettings(tester, vod);
    await choose(tester, RensiAction.audioPicker);
    await tester.tapKey(RemoteKeys.star);
    await tester.pumpAndSettle();
    expect(tester.hasFocus(find.text('Cancelar')), isTrue);
    await tester.tapKey(RemoteKeys.ok);
    await tester.pumpAndSettle();
    await restart(tester);
    expect(store.bindings.hasUserChanges, isFalse);

    await openPlayer(tester);
    await tester.tapKey(RemoteKeys.star);
    expect(d.log, contains('favorite'));
    await clear(tester);
    await tester.tapKey(RemoteKeys.guide);
    expect(c.panelKind, TvPanelKind.audio);
    await closePlayer(tester);
  });

  testWidgets('restaurar: una pulsación, un botón, una pantalla y todo',
      (tester) async {
    store
      ..assign(vod, RemoteKeys.star, short, RensiAction.streamInfo)
      ..assign(vod, RemoteKeys.star, long, RensiAction.subtitlePicker)
      ..assign(vod, RemoteKeys.guide, short, RensiAction.subtitlePicker)
      ..assign(live, RemoteKeys.star, short, RensiAction.showOptions);

    // 1. Solo la larga de la estrella.
    expect(store.resetKey(vod, RemoteKeys.star, long), AssignResult.ok);
    await openPlayer(tester);
    await tester.hold(RemoteKeys.star);
    expect(c.panelKind, isNot(TvPanelKind.subtitles));
    await clear(tester);
    await tester.tapKey(RemoteKeys.star);
    expect(c.panelKind, TvPanelKind.info, reason: 'la corta no se ha tocado');
    await clear(tester);

    // 2. El botón entero.
    expect(store.resetKey(vod, RemoteKeys.star), AssignResult.ok);
    await tester.tapKey(RemoteKeys.star);
    expect(d.log, contains('favorite'));
    await clear(tester);
    await tester.tapKey(RemoteKeys.guide);
    expect(c.panelKind, TvPanelKind.subtitles, reason: 'los demás siguen');
    await clear(tester);

    // 3. La pantalla «Película o serie».
    await store.resetContext(vod);
    await tester.tapKey(RemoteKeys.guide);
    expect(c.panelKind, TvPanelKind.audio, reason: 'de fábrica');
    await closePlayer(tester);

    // …y el directo conserva lo suyo.
    await openPlayer(tester, isLive: true);
    await tester.tapKey(RemoteKeys.star);
    expect(c.layer, TvPlayerLayer.options);
    await clear(tester);

    // 4. Todo.
    await store.resetAll();
    expect(store.bindings.hasUserChanges, isFalse);
    await tester.tapKey(RemoteKeys.star);
    expect(c.layer, isNot(TvPlayerLayer.options));
    expect(d.log, contains('favorite'));
    await closePlayer(tester);

    // Y así queda guardado.
    await store.refreshIfChanged();
    await store.reload();
    expect(store.bindings.hasUserChanges, isFalse);
  });

  group('◀ ▶ en directo: lo que elige el usuario frente al retroceso', () {
    testWidgets('de fábrica y con el retroceso encendido, son del retroceso',
        (tester) async {
      await openPlayer(tester, isLive: true, shift: saved());
      await tester.tapKey(RemoteKeys.left);
      expect(c.isShifting, isTrue);
      expect(c.layer, isNot(TvPlayerLayer.panel), reason: 'no abre la lista');
      await tester.pump(const Duration(seconds: 2));
      expect(shifts(), isNotEmpty);
      await closePlayer(tester);
    });

    testWidgets('con otra acción puesta en ◀, manda la del usuario; ▶ sigue '
        'siendo del retroceso; y al restaurar ◀ vuelve a serlo',
        (tester) async {
      expect(store.assign(live, RemoteKeys.left, short, RensiAction.streamInfo),
          AssignResult.ok);
      await openPlayer(tester, isLive: true, shift: saved(behind: 60));
      await tester.tapKey(RemoteKeys.left);
      expect(c.panelKind, TvPanelKind.info);
      expect(c.isShifting, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(shifts(), isEmpty, reason: 'el retroceso no se ha movido');
      await clear(tester);

      await tester.tapKey(RemoteKeys.right);
      expect(c.isShifting, isTrue);
      await tester.pump(const Duration(seconds: 2));
      expect(shifts(), isNotEmpty);
      await clear(tester);

      expect(store.resetKey(live, RemoteKeys.left), AssignResult.ok);
      await tester.tapKey(RemoteKeys.left);
      expect(c.panelKind, isNot(TvPanelKind.info));
      expect(c.isShifting, isTrue);
      await tester.pump(const Duration(seconds: 2));
      await closePlayer(tester);
    });

    testWidgets('«Último canal» puesto a mano en ◀ gana al retroceso',
        (tester) async {
      // De fábrica ▶ ya es «último canal», y con el retroceso encendido cede.
      // Puesto en ◀ es una elección: se respeta.
      expect(
          store.assign(live, RemoteKeys.left, short, RensiAction.lastChannel),
          AssignResult.ok);
      await openPlayer(tester, isLive: true, shift: saved());
      await tester.tapKey(RemoteKeys.left);
      await tester.pump(const Duration(seconds: 2));
      expect(c.isShifting, isFalse);
      expect(shifts(), isEmpty);
      await tester.pump(const Duration(seconds: 4));
      await closePlayer(tester);
    });

    testWidgets('otro botón con «Retroceder» mueve el retroceso',
        (tester) async {
      expect(store.assign(live, RemoteKeys.star, short, RensiAction.seekBack),
          AssignResult.ok);
      await openPlayer(tester, isLive: true, shift: saved());
      await tester.tapKey(RemoteKeys.star);
      expect(c.isShifting, isTrue);
      await tester.pump(const Duration(seconds: 2));
      expect(shifts(), isNotEmpty);
      await closePlayer(tester);
    });

    testWidgets('con el retroceso apagado, ◀ del usuario también manda',
        (tester) async {
      expect(store.assign(live, RemoteKeys.left, short, RensiAction.streamInfo),
          AssignResult.ok);
      await openPlayer(tester, isLive: true);
      await tester.tapKey(RemoteKeys.left);
      expect(c.panelKind, TvPanelKind.info);
      await clear(tester);
      // ▶ de fábrica: último canal (aún no hay otro, lo dice).
      await tester.tapKey(RemoteKeys.right);
      expect(c.isShifting, isFalse);
      await tester.pump(const Duration(seconds: 4));
      await closePlayer(tester);
    });

    testWidgets('con los controles abiertos, ◀ ▶ navegan aunque estén cambiadas',
        (tester) async {
      store
        ..assign(live, RemoteKeys.left, short, RensiAction.streamInfo)
        ..assign(live, RemoteKeys.right, short, RensiAction.audioPicker);
      await openPlayer(tester, isLive: true, shift: saved());
      await tester.tapKey(RemoteKeys.ok);
      expect(c.layer, TvPlayerLayer.options);
      final at = c.focusId;
      await tester.tapKey(RemoteKeys.right);
      expect(c.layer, TvPlayerLayer.options);
      expect(c.focusId, isNot(at), reason: 'recorre las fichas');
      await tester.tapKey(RemoteKeys.left);
      expect(c.focusId, at);
      expect(c.panelKind, isNot(TvPanelKind.info));
      await closePlayer(tester);
    });
  });

  group('botón sin acción', () {
    testWidgets('«Ignorar» elegido por el usuario: no hace nada y no pasa al '
        'sistema', (tester) async {
      expect(store.assign(vod, RemoteKeys.guide, short, RensiAction.none),
          AssignResult.ok);
      await openPlayer(tester);
      final guide = RemoteButton.of(RemoteKeys.guide);
      expect(guide.down(), isTrue, reason: 'la app se la queda');
      await tester.pump(const Duration(milliseconds: 40));
      expect(guide.up(), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.layer, TvPlayerLayer.none);
      expect(c.panelKind, isNot(TvPanelKind.audio));
      expect(d.log, isEmpty);
      await closePlayer(tester);
    });

    testWidgets('«Ignorar» solo en la larga: la corta sigue, mantener no hace '
        'nada', (tester) async {
      // INFO mantenida enseña de fábrica los datos de la emisión.
      expect(store.assign(live, RemoteKeys.info, long, RensiAction.none),
          AssignResult.ok);
      await openPlayer(tester, isLive: true);
      await tester.hold(RemoteKeys.info);
      expect(c.layer, TvPlayerLayer.none);
      expect(c.panelKind, isNot(TvPanelKind.info));
      await tester.tapKey(RemoteKeys.info);
      expect(c.layer, isNot(TvPlayerLayer.none), reason: 'la corta, de fábrica');
      await closePlayer(tester);
    });

    testWidgets('rebobinar y avanzar del mando mueven el retroceso en directo',
        (tester) async {
      await openPlayer(tester, isLive: true, shift: saved(behind: 120));
      await tester.tapKey(RemoteKeys.rewind);
      expect(c.isShifting, isTrue);
      await tester.pump(const Duration(seconds: 2));
      expect(shifts(), isNotEmpty);
      final atras = int.parse(shifts().last.split(':').last);
      expect(atras, greaterThan(120));
      d.log.clear();
      await tester.tapKey(RemoteKeys.fastForward);
      await tester.pump(const Duration(seconds: 2));
      expect(int.parse(shifts().last.split(':').last), lessThan(atras));
      await closePlayer(tester);
    });

    testWidgets('con las opciones abiertas, rebobinar no es de esta capa ni '
        'mueve el retroceso', (tester) async {
      await openPlayer(tester, isLive: true, shift: saved(behind: 120));
      await tester.tapKey(RemoteKeys.ok);
      expect(c.layer, TvPlayerLayer.options);
      final rewind = RemoteButton.of(RemoteKeys.rewind);
      expect(rewind.down(), isFalse, reason: 'no se consume sin hacer nada');
      rewind.up();
      await tester.pump(const Duration(seconds: 2));
      expect(c.isShifting, isFalse);
      expect(shifts(), isEmpty);
      expect(c.layer, TvPlayerLayer.options);
      await closePlayer(tester);
    });

    testWidgets('sin retroceso, rebobinar en directo no hace nada',
        (tester) async {
      await openPlayer(tester, isLive: true);
      await tester.tapKey(RemoteKeys.rewind);
      await tester.pump(const Duration(seconds: 2));
      expect(c.isShifting, isFalse);
      expect(d.log.where((l) => l.startsWith('seek')), isEmpty);
      expect(shifts(), isEmpty);
      await closePlayer(tester);
    });

    testWidgets('un botón que la app no conoce y nadie ha asignado se deja al '
        'sistema', (tester) async {
      await openPlayer(tester);
      final raro = RemoteButton(291);
      expect(raro.down(), isFalse);
      expect(raro.up(), isFalse);
      await tester.pump(const Duration(milliseconds: 400));
      expect(c.layer, TvPlayerLayer.none);
      expect(d.log, isEmpty);
      await closePlayer(tester);
    });

    testWidgets('un botón añadido sin acción tampoco molesta; con acción, la '
        'hace', (tester) async {
      final raro = RemoteKey.fromAndroid(291, 0);
      await store.learn(raro);
      await openPlayer(tester);
      final button = RemoteButton(291);
      expect(button.down(), isFalse);
      expect(button.up(), isFalse);
      await tester.pump(const Duration(milliseconds: 400));
      expect(d.log, isEmpty);

      expect(store.assign(vod, raro, short, RensiAction.streamInfo),
          AssignResult.ok);
      await tester.pressButton(button);
      expect(c.panelKind, TvPanelKind.info);
      await closePlayer(tester);
    });

    testWidgets('inicio, volumen y encendido no se pueden asignar ni se tocan',
        (tester) async {
      for (final key in [
        RemoteKeys.home,
        RemoteKeys.volumeUp,
        RemoteKeys.power,
      ]) {
        expect(store.assign(vod, key, short, RensiAction.streamInfo),
            AssignResult.systemKey);
      }
      expect(store.bindings.hasUserChanges, isFalse);
      await openPlayer(tester);
      final volume = RemoteButton.of(RemoteKeys.volumeUp);
      expect(volume.down(), isFalse);
      expect(volume.up(), isFalse);
      await closePlayer(tester);
    });
  });
}
