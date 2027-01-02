import 'dart:async';

// Buscar, manejada como con el mando: cruceta, OK y ATRÁS (el botón del sistema)
// en un lienzo de TV de 960×540 a dpr 2, y al tacto en un teléfono de 390×844.
import 'dart:ui' show PointerDeviceKind;

import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/text_commands.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/redesign/search_redesign.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/screens/search/search_cards.dart';
import 'package:rensi_iptv/screens/search/search_screen.dart'
    show voiceReasonsForgotten;
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/recent_searches_service.dart';
import 'package:rensi_iptv/services/voice_search_service.dart';
import 'package:rensi_iptv/widgets/tv/tv_keyboard.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../integration/harness.dart';

const _tv = Size(960, 540);
const _phone = Size(390, 844);

Playlist _list(String id) => Playlist(
      id: id,
      name: 'Lista $id',
      type: PlaylistType.xtream,
      url: 'https://$id.example',
      username: 'u',
      password: 'p',
      createdAt: DateTime(2026),
    );

/// El servicio de voz del aparato, de mentira.
class _Mic {
  _Mic({this.state = 'granted', this.grants = true});

  String state;
  bool grants;
  int asked = 0, started = 0;

  /// La sesión con el micrófono abierto, o null si está suelto.
  int? open;
  final calls = <String>[];

  Object? onCall(MethodCall call) {
    if (call.method != 'listenState') calls.add(call.method);
    switch (call.method) {
      case 'listenState':
        return state;
      case 'askMicrophone':
        asked++;
        state = grants ? 'granted' : 'denied';
        return grants;
      case 'startListening':
        started++;
        open = (call.arguments as Map)['session'] as int;
      case 'cancelListening':
        open = null;
    }
    return null;
  }

  Future<void> says(WidgetTester tester, String type,
      {String? text, String? code, int? session}) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'info.breisner.rensi.iptv/voice',
      const StandardMethodCodec().encodeMethodCall(MethodCall('listening', {
        'session': session ?? open,
        'type': type,
        'text': text,
        'code': code,
      })),
      (_) {},
    );
    await tester.pump();
  }
}

_Mic? _mic;

String? _heard(WidgetTester tester) => tester
    .widgetList<Text>(find.byKey(const ValueKey('search_heard')))
    .firstOrNull
    ?.data;

Future<void> _movies(List<String> names,
        {String pl = 'a', String genre = ''}) =>
    harnessDb.batch((b) => b.insertAll(harnessDb.vodStreams, [
          for (final n in names)
            VodStreamsCompanion.insert(
              streamId: 'v:$pl:$n',
              name: n,
              streamIcon: '',
              categoryId: 'c',
              rating: '7.4',
              rating5based: 3.7,
              containerExtension: 'mkv',
              playlistId: pl,
              genre: Value(genre),
            ),
        ]));

Future<void> _series(List<String> names) =>
    harnessDb.batch((b) => b.insertAll(harnessDb.seriesStreams, [
          for (final n in names)
            SeriesStreamsCompanion.insert(
                seriesId: 's:$n', name: n, playlistId: 'a'),
        ]));

Future<void> _channels(List<String> names) =>
    harnessDb.batch((b) => b.insertAll(harnessDb.liveStreams, [
          for (final n in names)
            LiveStreamsCompanion.insert(
              streamId: 'l:$n',
              name: n,
              streamIcon: '',
              categoryId: 'c',
              epgChannelId: '',
              playlistId: 'a',
            ),
        ]));

/// Lo abierto con OK. Cada apertura empuja una ruta, como la app de verdad.
final List<ContentItem> _opened = [];

Future<void> _start(
  WidgetTester tester, {
  bool tv = true,
  List<String> recent = const [],
  bool voice = false,
  Object? Function(MethodCall)? onVoice,
  Future<void> Function()? seed,
  Locale locale = const Locale('es'),
  double textScale = 1,
  String? initialQuery,
}) async {
  _opened.clear();
  await setUpHarness(tv: tv);
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    const MethodChannel('info.breisner.rensi.iptv/voice'),
    (call) async => switch (call.method) {
      'isVoiceAvailable' => voice,
      'listenState' ||
      'askMicrophone' ||
      'startListening' ||
      'stopListening' ||
      'cancelListening' =>
        _mic?.onCall(call) ?? (call.method == 'listenState' ? 'none' : null),
      _ => onVoice?.call(call),
    },
  );
  await tester.runAsync(() async {
    final sp = await SharedPreferences.getInstance();
    await sp.clear();
    await sp.setStringList('recent.searches', recent);
    await PlaylistService.savePlaylist(_list('a'));
    await seed?.call();
  });
  AppState.currentPlaylist = _list('a');
  tester.view
    ..devicePixelRatio = 2
    ..physicalSize = (tv ? _tv : _phone) * 2;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

  final navigator = GlobalKey<NavigatorState>();
  await pumpScreen(
    tester,
    Navigator(
      key: navigator,
      onGenerateRoute: (_) => MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('ORIGEN')),
      ),
    ),
    size: null,
    locale: locale,
  );
  navigator.currentState!.push(MaterialPageRoute<void>(
    builder: (_) => SearchRedesign(
      initialQuery: initialQuery,
      // Con flecha, como la app: el futuro termina al volver de la ficha.
      onOpen: (item) => _open(item),
    ),
  ));
  _navigator = navigator;
  await settle(tester);
}

late GlobalKey<NavigatorState> _navigator;

Future<void> _open(ContentItem item) {
  _opened.add(item);
  return _navigator.currentState!.push(MaterialPageRoute<void>(
    builder: (_) => Scaffold(
      body: Focus(autofocus: true, child: Text('FICHA ${item.name}')),
    ),
  ));
}

/// ATRÁS del mando: llega como «pop» de la ruta de arriba.
Future<void> _back(WidgetTester tester) async {
  await _navigator.currentState!.maybePop();
  await settle(tester);
}

FocusNode get _focus => FocusManager.instance.primaryFocus!;

bool _inside<T extends Widget>() =>
    _focus.context?.findAncestorWidgetOfExactType<T>() != null;

bool _onKeyed(Key key) {
  var found = false;
  _focus.context?.visitAncestorElements((e) {
    found = e.widget.key == key;
    return !found;
  });
  return found;
}

String? _card() =>
    _focus.context?.findAncestorWidgetOfExactType<SearchOwnedCard>()
        ?.match.content.name;

/// Escribe [word] moviéndose por el teclado en pantalla con la cruceta y
/// devuelve cuántas teclas costó.
Future<int> _spell(WidgetTester tester, String word) async {
  const keys = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  var presses = 0;
  Future<void> press(LogicalKeyboardKey key) async {
    presses++;
    await tester.sendKeyEvent(key);
    await tester.pump(const Duration(milliseconds: 120));
  }

  var at = keys.indexOf(focusedLabel()!);
  expect(at, isNonNegative, reason: 'el foco debe estar en una letra');
  for (final ch in word.toUpperCase().split('')) {
    final to = keys.indexOf(ch);
    while (at ~/ 6 != to ~/ 6) {
      final d = to ~/ 6 > at ~/ 6;
      await press(
          d ? LogicalKeyboardKey.arrowDown : LogicalKeyboardKey.arrowUp);
      at += d ? 6 : -6;
    }
    while (at != to) {
      final r = to > at;
      await press(
          r ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft);
      at += r ? 1 : -1;
    }
    expect(focusedLabel(), ch);
    await press(LogicalKeyboardKey.select);
  }
  await settle(tester);
  return presses;
}

String _query(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('search_query'))).data!;

void main() {
  setUpAll(loadFonts);
  tearDown(tearDownHarness);

  group('TV', () {
    testWidgets('el móvil escribe en Buscar solo mientras es la pantalla de '
        'arriba: con otra encima se retira, y vuelve al regresar',
        (tester) async {
      addTearDown(RemoteTextTargets.reset);
      await _start(tester);
      final target = RemoteTextTargets.current;
      expect(target, isNotNull);
      expect(target!.kind, RemoteTextKind.search);
      expect(target.echo, isTrue);
      target.write('dune', from: '');
      await settle(tester);
      expect(target.read(), 'dune');
      _navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('ENCIMA'))));
      await settle(tester);
      expect(find.text('ENCIMA'), findsOneWidget);
      expect(RemoteTextTargets.current, isNull,
          reason: 'lo del móvil no cae en una búsqueda que no se ve');
      _navigator.currentState!.pop();
      await settle(tester);
      expect(RemoteTextTargets.current?.kind, RemoteTextKind.search);
      expect(RemoteTextTargets.current!.read(), 'dune');
    });

    testWidgets('el móvil escribe con el foco en el teclado de letras: el '
        'texto llega por la orden de verdad, se ve, busca y el foco no se '
        'mueve; con el mando se sigue desde ahí', (tester) async {
      addTearDown(RemoteTextTargets.reset);
      await _start(tester, seed: () async {
        await _movies(['Dune (2021)', 'Dune (1984)', 'Dunkerque']);
      });
      expect(focusedLabel(), 'A');
      expect(_inside<TvKeyboard>(), isTrue,
          reason: 'el foco está en el teclado de letras, no en un campo');
      final registry = AppCommands()
        ..registerAll(textCommands(() => RemoteTextTargets.current));
      const phone = CommandContext(
          role: CommandRole.device, face: CommandFace.app, deviceName: 'Pixel');
      final before = await registry.dispatch(phone, TextCommands.state);
      expect(before.data['field'], isTrue,
          reason: 'el móvil ve que hay dónde escribir');
      final set = await registry
          .dispatch(phone, TextCommands.set, {'value': 'dune'});
      expect(set.ok, isTrue, reason: '${set.error}');
      expect(set.data['len'], 4);
      await settle(tester);
      expect(_query(tester), 'dune', reason: 'lo escrito no se pierde');
      expect(find.byType(SearchOwnedCard), findsNWidgets(2));
      expect(_inside<TvKeyboard>(), isTrue, reason: 'no roba el foco');
      expect(focusedLabel(), 'A');
      final after = await registry.dispatch(phone, TextCommands.state);
      expect(after.data['value'], 'dune');
      // Con el mando se sigue escribiendo detrás de lo del móvil.
      await ok(tester);
      await settle(tester);
      expect(_query(tester), 'dunea');
      expect(tester.takeException(), isNull);
    });

    testWidgets('J2: escribir con la cruceta, ir a resultados, abrir y volver',
        (tester) async {
      await _start(tester, seed: () async {
        await _movies(['4K - Dune (2021)', 'Dune (1984)', 'Dunkerque']);
        await _series(['Dune: La profecía']);
      });
      expect(focusedLabel(), 'A', reason: 'foco inicial');
      expect(tester.testTextInput.isVisible, isFalse,
          reason: 'el teclado del sistema no se abre solo');

      var presses = await _spell(tester, 'du');
      expect(_query(tester), 'du');
      expect(find.byType(SearchOwnedCard), findsNWidgets(4),
          reason: 'los resultados cambian con cada letra');
      expect(_inside<TvKeyboard>(), isTrue, reason: 'escribir no roba el foco');
      presses += await _spell(tester, 'n');

      // N está en la segunda columna: DERECHA mantenida no cruza, pulsada sí.
      while (_inside<TvKeyboard>()) {
        await right(tester);
        presses++;
      }
      expect(_card(), '4K - Dune (2021)');
      expect(find.text('Dune'), findsWidgets,
          reason: 'el rótulo no lleva las etiquetas de la lista');
      await ok(tester);
      presses++;
      expect(find.text('FICHA 4K - Dune (2021)'), findsOneWidget);
      expect(presses, lessThanOrEqualTo(8 + 5 * 3),
          reason: 'presupuesto J2: 8 + 5 por letra');

      await _back(tester);
      expect(_card(), '4K - Dune (2021)', reason: 'vuelve al mismo resultado');
      await _back(tester);
      expect(_inside<TvKeyboard>(), isTrue,
          reason: 'ATRÁS vuelve antes a lo escrito');
      expect(_query(tester), 'dun');
      await _back(tester);
      expect(find.text('ORIGEN'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('los filtros caben enteros, sin pestaña cortada',
        (tester) async {
      for (final code in ['es', 'en']) {
        await _start(tester, locale: Locale(code));
        final last = find.byKey(const ValueKey('f:buscar:filtro:wishlist'));
        expect(tester.getRect(last).right, lessThanOrEqualTo(960 - 27),
            reason: code);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tearDownHarness();
      }
      await setUpHarness();
    });

    testWidgets('con la búsqueda ya puesta, ATRÁS sale: no se escribió aquí',
        (tester) async {
      await _start(tester,
          initialQuery: 'dune', seed: () => _movies(['Dune']));
      for (var i = 0; i < 8 && _inside<TvKeyboard>(); i++) {
        await right(tester);
      }
      expect(_inside<TvKeyboard>(), isFalse);
      await _back(tester);
      expect(find.text('ORIGEN'), findsOneWidget);
    });

    testWidgets('cruzar de columna conserva el sitio en las dos',
        (tester) async {
      await _start(tester, seed: () => _movies(['Gala', 'Gala 2', 'Gala 3']));
      await _spell(tester, 'ga');
      await down(tester, times: 2); // M
      expect(focusedLabel(), 'M');
      await tester.tap(find.byKey(const ValueKey('f:buscar:resultados')));
      await settle(tester);
      expect(_card(), 'Gala');
      await right(tester);
      expect(_card(), 'Gala 2');
      await left(tester, times: 2);
      expect(focusedLabel(), 'M', reason: 'IZQUIERDA vuelve a la última tecla');
      await right(tester, times: 6);
      expect(_card(), 'Gala', reason: 'y DERECHA, al último resultado');
    });

    testWidgets('ABAJO no se salta una fila corta y ARRIBA llega a los filtros',
        (tester) async {
      await _start(tester, seed: () async {
        await _movies([for (var i = 1; i < 9; i++) 'Sol $i']);
        await _series(['Sol único']);
        await _channels(['ES| Sol TV HD', 'Sol Dos', 'Sol Tres']);
      });
      await _spell(tester, 'sol');
      await dpad(tester, LogicalKeyboardKey.mediaPlayPause);
      expect(_card(), 'Sol 1');
      await right(tester, times: 4);
      expect(_card(), 'Sol 5');
      await down(tester);
      expect(_card(), 'Sol único');
      await down(tester);
      expect(_card(), 'ES| Sol TV HD', reason: 'canales, más corto primero');
      await up(tester, times: 2);
      expect(_card(), 'Sol 5', reason: 'cada carril recuerda su elemento');
      await up(tester);
      expect(_inside<RensiPill>(), isTrue);
      await up(tester);
      expect(_inside<RensiPill>(), isTrue, reason: 'arriba no hay nada más');
      expect(tester.takeException(), isNull);
    });

    testWidgets('un tipo: rejilla paginada; el filtro no borra lo escrito',
        (tester) async {
      await _start(tester,
          seed: () => _movies([for (var i = 0; i < 150; i++) 'Lobo $i']));
      await _spell(tester, 'lobo');
      expect(find.text('150'), findsOneWidget, reason: 'total de la fila');
      await tester
          .tap(find.byKey(const ValueKey('f:buscar:filtro:movies')));
      await settle(tester);
      expect(_query(tester), 'lobo');
      await dpad(tester, LogicalKeyboardKey.mediaPlayPause);
      if (_card() == null) await down(tester);
      expect(_card(), isNotNull);
      final column = _focus.rect.left;
      await down(tester, times: 20);
      expect(_card(), isNotNull,
          reason: 'más allá de la primera página de 60 siguen llegando');
      expect(_focus.rect.left, closeTo(column, 1));
      expect(_focus.rect.bottom, lessThanOrEqualTo(540 - 24 + 1),
          reason: 'el póster enfocado queda dentro de la zona segura');
      expect(tester.takeException(), isNull);
    });

    testWidgets('sin coincidencias: parecidos y una salida', (tester) async {
      await _start(tester, seed: () => _movies(['Matrix Reloaded', 'Otra']));
      await _spell(tester, 'matriz');
      expect(find.text('Sin resultados para «matriz»'), findsOneWidget);
      expect(find.text('Quizá buscabas'), findsOneWidget);
      await dpad(tester, LogicalKeyboardKey.mediaPlayPause);
      expect(_card(), 'Matrix Reloaded');
      await up(tester);
      expect(_onKeyed(const ValueKey('f:buscar:borrar')), isTrue);
      await ok(tester);
      expect(find.byKey(const ValueKey('search_query')), findsNothing);
      expect(_inside<TvKeyboard>(), isTrue);
    });

    testWidgets('recientes: usar, quitar una y borrar todas', (tester) async {
      await _start(tester,
          recent: ['dune', 'gala'], seed: () => _movies(['Gala']));
      expect(find.text('Búsquedas recientes'), findsOneWidget);
      await right(tester, times: 6);
      expect(focusedLabel(), 'dune', reason: 'nunca cae en «Borrar historial»');
      await right(tester);
      await ok(tester);
      expect(find.text('dune'), findsNothing);
      expect(_focus.context, isNotNull);
      expect(find.text('gala'), findsOneWidget);
      await tester.tap(find.text('gala'));
      await settle(tester);
      expect(_query(tester), 'gala');
      expect(_card(), 'Gala', reason: 'y el foco va al primer resultado');
      await left(tester);
      for (var i = 0; i < 4; i++) {
        await dpad(tester, LogicalKeyboardKey.backspace);
      }
      await tester.tap(find.text('Borrar historial'));
      await settle(tester);
      expect(focusedLabel(), 'Cancelar',
          reason: 'vaciar el historial pregunta, con el foco en Cancelar');
      await right(tester);
      await ok(tester);
      expect(find.text('Búsquedas recientes'), findsNothing);
      expect(
          (await SharedPreferences.getInstance()).getStringList(
              'recent.searches'),
          isNull);
    });

    testWidgets('voz: sin reconocedor no hay tecla', (tester) async {
      await _start(tester);
      expect(find.byKey(const ValueKey('f:buscar:voz')), findsNothing);
    });

    testWidgets('voz: está encima de la A, y al dictar el foco va al resultado',
        (tester) async {
      MethodCall? call;
      await _start(tester, voice: true, onVoice: (c) {
        call = c;
        return 'busca Niño.';
      }, seed: () => _movies(['[ES] Niño', 'Niñera']));
      await up(tester);
      expect(_onKeyed(const ValueKey('f:buscar:voz')), isTrue);
      await ok(tester);
      expect(call!.method, 'startVoiceSearch');
      expect((call!.arguments as Map)['locale'], startsWith('es'));
      expect(_query(tester), 'Niño');
      expect(_card(), '[ES] Niño');
    });

    testWidgets('voz: si el sistema la rechaza se dice',
        (tester) async {
      await _start(tester,
          voice: true, onVoice: (_) => throw PlatformException(code: 'x'));
      await up(tester);
      await ok(tester);
      expect(find.text('No se pudo abrir el dictado. Usa el teclado.'),
          findsOneWidget);
      expect(_onKeyed(const ValueKey('f:buscar:voz')), isTrue);
      await tester.pump(const Duration(seconds: 7));
    });

    testWidgets('voz: diez dictados seguidos, cortos, largos, tardíos y fallidos',
        (tester) async {
      const long = 'el larguísimo viaje de vuelta a la isla del tesoro';
      final answers = <Object?>[
        'dune', long, null, 'dune', //
        PlatformException(code: 'no_match'), long, 'dune', 'dune',
        PlatformException(code: 'network'), long,
      ];
      var opened = 0;
      late Completer<Object?> answer;
      await _start(tester, voice: true, onVoice: (_) {
        opened++;
        return (answer = Completer<Object?>()).future;
      }, seed: () => _movies(['Dune', long]));
      var shown = '';
      for (final (i, a) in answers.indexed) {
        if (!_onKeyed(const ValueKey('f:buscar:voz'))) {
          await dpad(tester, LogicalKeyboardKey.arrowLeft);
          for (var n = 0;
              n < 9 && !_onKeyed(const ValueKey('f:buscar:voz'));
              n++) {
            await up(tester);
          }
        }
        await ok(tester);
        expect(opened, i + 1, reason: 'dictado ${i + 1}');
        // Tarda, y entretanto se insiste con OK.
        await tester.pump(const Duration(seconds: 9));
        await ok(tester);
        expect(opened, i + 1);
        a is PlatformException ? answer.completeError(a) : answer.complete(a);
        await tester.pump();
        await settle(tester);
        await tester.pump(const Duration(seconds: 7));
        if (a is String) shown = a;
        expect(_query(tester), shown, reason: 'dictado ${i + 1}');
        if (a is String) {
          expect(_card()?.toLowerCase(), a, reason: 'dictado ${i + 1}');
        } else {
          expect(_onKeyed(const ValueKey('f:buscar:voz')), isTrue);
        }
      }
      expect(_opened, isEmpty);
    });

    testWidgets('voz: el OK que se escapa al cerrarse no abre nada',
        (tester) async {
      for (final said in ['dune', null]) {
        var opened = 0;
        final answer = Completer<Object?>();
        await _start(tester, voice: true, onVoice: (_) {
          opened++;
          return answer.future;
        }, seed: () => _movies(['Dune']));
        await up(tester);
        await ok(tester);
        answer.complete(said);
        await tester.pump();
        for (var i = 0; i < 4; i++) {
          await tester.sendKeyEvent(LogicalKeyboardKey.select);
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(opened, 1, reason: '$said');
        expect(_opened, isEmpty, reason: '$said');
        await tester.pump(const Duration(milliseconds: 400));
        await settle(tester);
        if (said != null) {
          expect(_card(), 'Dune');
        } else {
          expect(find.textContaining('El dictado no ha devuelto texto'),
              findsOneWidget);
          await ok(tester);
          expect(opened, 2, reason: 'pasado el eco, Voz responde');
        }
        await tester.pump(const Duration(seconds: 7));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('voz: un reconocedor que no contesta se cierra y se puede repetir',
        (tester) async {
      final calls = <String>[];
      await _start(tester, voice: true, onVoice: (c) {
        calls.add(c.method);
        if (c.method == 'cancelVoiceSearch') return null;
        return calls.length == 1 ? Completer<Object?>().future : 'dune';
      }, seed: () => _movies(['Dune']));
      await up(tester);
      await ok(tester);
      await tester.pump(VoiceSearchService.limit);
      await tester.pump(const Duration(seconds: 1));
      expect(calls, ['startVoiceSearch', 'cancelVoiceSearch']);
      await ok(tester);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(calls.last, 'startVoiceSearch');
      expect(_card(), 'Dune');
    });

    testWidgets('voz: con el teclado del sistema abierto, primero se cierra',
        (tester) async {
      await _start(tester,
          voice: true,
          onVoice: (_) {
            expect(tester.testTextInput.isVisible, isFalse);
            return 'dune';
          },
          seed: () => _movies(['Dune']));
      await up(tester);
      await dpad(tester, LogicalKeyboardKey.arrowRight);
      await ok(tester);
      expect(find.byType(EditableText), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('f:buscar:voz')));
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 300));
      }
      await settle(tester);
      expect(find.byType(EditableText), findsNothing);
      expect(_card(), 'Dune');
    });

    group('escuchar aquí mismo:', () {
      setUp(() {
        _mic = _Mic();
        voiceReasonsForgotten();
      });
      tearDown(() => _mic = null);

      Future<void> toVoice(WidgetTester tester) async {
        if (_onKeyed(const ValueKey('f:buscar:voz'))) return;
        await dpad(tester, LogicalKeyboardKey.arrowLeft);
        for (var n = 0; n < 9 && !_onKeyed(const ValueKey('f:buscar:voz')); n++) {
          await up(tester);
        }
      }

      /// OK en Voz sin esperar a que todo se pare: hay algo animándose.
      Future<void> press(WidgetTester tester) async {
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
      }

      Future<void> land(WidgetTester tester) async {
        for (var i = 0; i < 4; i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        await settle(tester);
      }

      testWidgets('las palabras se ven mientras se dicen, y luego resultados',
          (tester) async {
        var overlay = 0;
        await _start(tester, voice: true, onVoice: (_) => overlay++,
            seed: () => _movies(['Dune']));
        await toVoice(tester);
        await press(tester);
        expect(_heard(tester), 'Abriendo el micrófono…');
        await _mic!.says(tester, 'ready');
        expect(_heard(tester), 'Te escucho…');
        await _mic!.says(tester, 'partial', text: 'du');
        expect(_heard(tester), 'du');
        expect(_query(tester), 'du');
        await _mic!.says(tester, 'partial', text: 'dune');
        expect(_heard(tester), 'dune');
        await _mic!.says(tester, 'final', text: 'dune');
        await land(tester);
        expect(_heard(tester), isNull);
        expect(_card(), 'Dune');
        expect(_mic!.open, isNull, reason: 'el micrófono queda suelto');
        expect(overlay, 0);
        expect(_mic!.asked, 0);
      });

      testWidgets('diez veces seguidas, con fallos entre medias',
          (tester) async {
        const long = 'el larguísimo viaje de vuelta a la isla del tesoro';
        await _start(tester,
            voice: true, seed: () => _movies(['Dune', long]));
        for (var i = 0; i < 10; i++) {
          await toVoice(tester);
          await press(tester);
          expect(_mic!.started, i + 1);
          final session = _mic!.open!;
          await _mic!.says(tester, 'ready');
          switch (i % 5) {
            case 0 || 3:
              await _mic!.says(tester, 'partial', text: 'dune');
              await _mic!.says(tester, 'final', text: 'dune');
              await land(tester);
              expect(_card(), 'Dune', reason: '$i');
            case 1:
              await _mic!.says(tester, 'partial', text: 'el larguísimo');
              await _mic!.says(tester, 'partial', text: long);
              await _mic!.says(tester, 'end');
              // El definitivo llega vacío: vale lo ya entendido.
              await _mic!.says(tester, 'error', code: 'no_match');
              await land(tester);
              expect(_card(), long, reason: '$i');
            case 2:
              await _mic!.says(tester, 'error', code: 'no_match');
              await land(tester);
              expect(_onKeyed(const ValueKey('f:buscar:voz')), isTrue);
              await tester.pump(const Duration(seconds: 7));
            case 4:
              await _back(tester);
              await land(tester);
              expect(_heard(tester), isNull);
              expect(find.byType(TvKeyboard), findsOneWidget);
              expect(_onKeyed(const ValueKey('f:buscar:voz')), isTrue);
          }
          expect(_mic!.open, isNull, reason: 'suelto tras $i');
          // Lo que llegue tarde de ese dictado ya no escribe.
          final shown = _query(tester);
          await _mic!.says(tester, 'final', text: 'tarde', session: session);
          await land(tester);
          expect(_query(tester), shown);
        }
      });

      testWidgets('callarse cierra la frase aunque el servicio no lo haga',
          (tester) async {
        await _start(tester, voice: true, seed: () => _movies(['Dune']));
        await toVoice(tester);
        await press(tester);
        await _mic!.says(tester, 'ready');
        await _mic!.says(tester, 'partial', text: 'dune');
        await tester.pump(VoiceSearchService.silenceLimit);
        expect(_mic!.calls, contains('stopListening'));
        await tester.pump(VoiceSearchService.finalLimit);
        await land(tester);
        expect(_card(), 'Dune');
        expect(_mic!.open, isNull);
      });

      testWidgets('micrófono abierto y nadie habla: lo dice y lo suelta',
          (tester) async {
        await _start(tester, voice: true);
        await toVoice(tester);
        await press(tester);
        await _mic!.says(tester, 'ready');
        await tester.pump(VoiceSearchService.speechLimit);
        await tester.pump(VoiceSearchService.finalLimit);
        await tester.pump(const Duration(milliseconds: 50));
        expect(find.text('No se ha entendido nada. Inténtalo otra vez.'),
            findsOneWidget);
        expect(_mic!.open, isNull);
        await tester.pump(const Duration(seconds: 7));
      });

      testWidgets('el servicio no arranca o falla: lo dice y abre la del sistema',
          (tester) async {
        for (final silent in [true, false]) {
          voiceReasonsForgotten();
          _mic = _Mic();
          final prompts = <Object?>[];
          await _start(tester, voice: true, onVoice: (c) {
            prompts.add((c.arguments as Map)['prompt']);
            return 'dune';
          }, seed: () => _movies(['Dune']));
          for (var i = 1; i <= 2; i++) {
            await toVoice(tester);
            await press(tester);
            if (silent) {
              await tester.pump(VoiceSearchService.openLimit);
            } else {
              await _mic!.says(tester, 'error', code: 'failed');
            }
            expect(_mic!.open, isNull);
            await tester.pump(const Duration(milliseconds: 400));
            // La explicación, solo la primera vez.
            expect(prompts.length, i - 1 + (i == 1 ? 0 : 1));
            if (i == 1) {
              expect(find.textContaining('El servicio de voz no responde'),
                  findsOneWidget);
              await ok(tester);
            }
            await tester.pump(const Duration(milliseconds: 700));
            await land(tester);
            expect(_card(), 'Dune', reason: 'silencioso: $silent');
          }
          expect(prompts, everyElement(contains('no responde')));
          await tester.pumpWidget(const SizedBox());
        }
      });

      testWidgets('el permiso se explica y se pide solo al pulsar Voz',
          (tester) async {
        _mic = _Mic(state: 'ask');
        await _start(tester, voice: true, seed: () => _movies(['Dune']));
        expect(_mic!.calls, isEmpty);
        await toVoice(tester);
        await ok(tester);
        expect(find.text('Buscar con la voz'), findsOneWidget);
        expect(_mic!.asked, 0);
        await press(tester); // Continuar
        await tester.pump(const Duration(milliseconds: 400));
        expect(_mic!.asked, 1);
        expect(_mic!.started, 1);
        await _mic!.says(tester, 'ready');
        await _mic!.says(tester, 'final', text: 'dune');
        await land(tester);
        expect(_card(), 'Dune');
      });

      testWidgets('permiso denegado una vez, se vuelve a pedir; dos, ya no',
          (tester) async {
        _mic = _Mic(state: 'ask', grants: false);
        var overlay = 0;
        await _start(tester, voice: true, onVoice: (_) {
          overlay++;
          return 'dune';
        }, seed: () => _movies(['Dune']));
        for (var i = 1; i <= 3; i++) {
          // Tras la primera negativa Android aún deja preguntar.
          if (i == 2) _mic!.state = 'ask';
          await toVoice(tester);
          await ok(tester);
          if (i < 3) {
            expect(find.text('Usar el dictado de Google'), findsOneWidget);
            await ok(tester); // Continuar
            expect(_mic!.asked, i);
          }
          if (i == 1) {
            expect(find.textContaining('Sin permiso de micrófono'),
                findsOneWidget);
            expect(overlay, 0);
            await ok(tester);
          }
          await tester.pump(const Duration(milliseconds: 700));
          await land(tester);
          expect(overlay, i);
          expect(_card(), 'Dune');
        }
        expect(_mic!.asked, 2);
        expect(_mic!.started, 0);
      });

      testWidgets('se puede elegir el dictado de Google sin dar el permiso',
          (tester) async {
        _mic = _Mic(state: 'ask');
        var overlay = 0;
        await _start(tester, voice: true, onVoice: (_) {
          overlay++;
          return 'dune';
        }, seed: () => _movies(['Dune']));
        await toVoice(tester);
        await ok(tester);
        await dpad(tester, LogicalKeyboardKey.arrowRight);
        await ok(tester);
        await tester.pump(const Duration(milliseconds: 700));
        await land(tester);
        expect(overlay, 1);
        expect(_mic!.asked, 0);
        expect(_card(), 'Dune');
      });

      testWidgets('permiso denegado y sin pantalla del sistema: lo explica',
          (tester) async {
        _mic = _Mic(state: 'denied');
        await _start(tester);
        await toVoice(tester);
        await ok(tester);
        expect(find.textContaining('Rensi no tiene permiso para el micrófono'),
            findsOneWidget);
        expect(_onKeyed(const ValueKey('f:buscar:voz')), isTrue);
        await tester.pump(const Duration(seconds: 7));
      });

      testWidgets('ATRÁS en la explicación no pide ni escucha nada',
          (tester) async {
        _mic = _Mic(state: 'ask');
        var overlay = 0;
        await _start(tester, voice: true, onVoice: (_) => overlay++);
        await toVoice(tester);
        await ok(tester);
        await Navigator.of(tester.element(find.text('Buscar con la voz')))
            .maybePop();
        await settle(tester);
        expect(_mic!.calls, isEmpty);
        expect(overlay, 0);
        expect(_onKeyed(const ValueKey('f:buscar:voz')), isTrue);
      });

      testWidgets('en el teléfono: se ve lo dicho y ATRÁS cancela sin salir',
          (tester) async {
        await _start(tester,
            tv: false, voice: true, seed: () => _movies(['Dune']));
        await tester.tap(find.byIcon(RensiIcons.mic));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 20));
        }
        await _mic!.says(tester, 'ready');
        await _mic!.says(tester, 'partial', text: 'dune');
        expect(_heard(tester), 'dune');
        await _back(tester);
        expect(_mic!.open, isNull);
        expect(_heard(tester), isNull);
        expect(find.byType(EditableText), findsOneWidget);
      });

      testWidgets('salir de Buscar o de la app suelta el micrófono',
          (tester) async {
        await _start(tester, voice: true);
        await toVoice(tester);
        await press(tester);
        await _mic!.says(tester, 'ready');
        for (final s in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        await tester.pump();
        expect(_mic!.open, isNull);
        for (final s in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(s);
        }
        await land(tester);
        await press(tester);
        await _mic!.says(tester, 'ready');
        expect(_mic!.open, isNotNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
        expect(_mic!.open, isNull);
      });
    });

    testWidgets('texto dictado por otra vía (prueba, Asistente)',
        (tester) async {
      await _start(tester, seed: () => _movies(['Dune']));
      voiceSearchService.inject('dune');
      await settle(tester);
      expect(_card(), 'Dune');
    });

    testWidgets('abrir con una consulta ya puesta', (tester) async {
      await _start(tester,
          initialQuery: 'dune', seed: () => _movies(['Dune']));
      expect(_query(tester), 'dune');
      expect(_card(), 'Dune');
    });

    testWidgets('teclado del sistema: ATRÁS sale del campo, no de la búsqueda',
        (tester) async {
      await _start(tester, seed: () => _movies(['Дюна', 'Dune']));
      await up(tester);
      expect(_onKeyed(const ValueKey('f:buscar:sistema')), isTrue);
      await ok(tester);
      expect(find.byType(EditableText), findsOneWidget);
      expect(tester.testTextInput.isVisible, isTrue);
      await _back(tester);
      expect(find.byType(EditableText), findsNothing);
      expect(find.byType(TvKeyboard), findsOneWidget);
      expect(_onKeyed(const ValueKey('f:buscar:sistema')), isTrue,
          reason: 'el foco vuelve a la tecla que lo abrió');

      await ok(tester);
      await tester.enterText(find.byType(EditableText), 'дюна');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await settle(tester);
      expect(find.byType(EditableText), findsNothing);
      expect(_card(), 'Дюна');
    });

    testWidgets('un teclado físico o la app del teléfono también escriben',
        (tester) async {
      await _start(tester, seed: () => _movies(['Ñu 2']));
      for (final (key, ch) in [
        (LogicalKeyboardKey.keyN, 'ñ'),
        (LogicalKeyboardKey.keyU, 'u'),
        (LogicalKeyboardKey.space, ' '),
        (LogicalKeyboardKey.digit2, '2'),
      ]) {
        await tester.sendKeyEvent(key, character: ch);
      }
      await settle(tester);
      expect(_query(tester), 'ñu 2');
      expect(find.byType(SearchOwnedCard), findsOneWidget);
      await dpad(tester, LogicalKeyboardKey.backspace);
      expect(_query(tester), 'ñu ');
    });

    testWidgets('género: entrar, ATRÁS al género y ATRÁS cierra',
        (tester) async {
      await _start(tester, seed: () async {
        await _movies(['Uno', 'Dos'], genre: 'Drama');
        await _movies(['Tres'], genre: 'Acción');
      });
      await tester.ensureVisible(
          find.byKey(const ValueKey('f:buscar:filtro:genre')));
      await tester.tap(find.byKey(const ValueKey('f:buscar:filtro:genre')));
      await settle(tester);
      await dpad(tester, LogicalKeyboardKey.mediaPlayPause);
      expect(focusedLabel(), 'Acción');
      await right(tester);
      expect(focusedLabel(), 'Drama');
      await ok(tester);
      expect(_card(), 'Dos', reason: 'al llegar, el foco va al primer título');
      await up(tester);
      expect(_onKeyed(const ValueKey('f:buscar:volver')), isTrue);
      await _back(tester);
      expect(focusedLabel(), 'Drama', reason: 'vuelve al género de origen');
      await _back(tester);
      expect(find.text('ORIGEN'), findsOneWidget);
    });

    testWidgets('abrir algo de otra lista no cambia la activa', (tester) async {
      await _start(tester, seed: () async {
        await PlaylistService.savePlaylist(_list('b'));
        await _movies(['Dune'], pl: 'b');
      });
      expect(find.byKey(const ValueKey('f:buscar:fuente')), findsOneWidget);
      await _spell(tester, 'dune');
      await dpad(tester, LogicalKeyboardKey.mediaPlayPause);
      await ok(tester);
      expect(AppState.currentPlaylist!.id, 'b',
          reason: 'la ficha se abre con las claves de su lista');
      expect(_opened.single.url, startsWith('https://b.example'));
      await _back(tester);
      expect(AppState.currentPlaylist!.id, 'a');
    });

    testWidgets('la misma copia en dos listas sale una vez; otra versión, no',
        (tester) async {
      await _start(tester, seed: () async {
        await PlaylistService.savePlaylist(_list('b'));
        await _movies(['El faro (2019)', 'El faro (2019) 4K']);
        await _movies(['El faro (2019)', 'El faro (1998)'], pl: 'b');
      });
      await _spell(tester, 'faro');
      expect(find.byType(SearchOwnedCard), findsNWidgets(3));
    });

    testWidgets('dictar algo que no existe no lo deja en Recientes',
        (tester) async {
      for (final (said, kept) in [('zzqq', false), ('dune', true)]) {
        await _start(tester,
            voice: true,
            onVoice: (_) => said,
            seed: () => _movies(['Dune']));
        voiceSearchService.inject(said);
        await settle(tester);
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(await RecentSearchesService.getAll(), kept ? [said] : isEmpty);
        });
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('filtrar por lista', (tester) async {
      await _start(tester, seed: () async {
        await PlaylistService.savePlaylist(_list('b'));
        await _movies(['Dune A']);
        await _movies(['Dune B'], pl: 'b');
      });
      await _spell(tester, 'dune');
      expect(find.byType(SearchOwnedCard), findsNWidgets(2));
      await tester.tap(find.byKey(const ValueKey('f:buscar:fuente')));
      await settle(tester);
      await down(tester, times: 2);
      await ok(tester);
      expect(find.text('Dune B'), findsWidgets);
      expect(find.text('Dune A'), findsNothing);
    });

    testWidgets('teclear deprisa: manda la última letra', (tester) async {
      await _start(tester, seed: () => _movies(['Abeja', 'Zorro']));
      for (final (k, c) in [
        (LogicalKeyboardKey.keyA, 'a'),
        (LogicalKeyboardKey.keyB, 'b'),
        (LogicalKeyboardKey.backspace, null),
        (LogicalKeyboardKey.backspace, null),
        (LogicalKeyboardKey.keyZ, 'z'),
      ]) {
        await tester.sendKeyEvent(k, character: c);
      }
      await settle(tester);
      expect(find.text('Abeja'), findsNothing);
      expect(find.text('Zorro'), findsWidgets);
    });

    testWidgets('dictado: no entender y no tener red se dicen distinto',
        (tester) async {
      var code = 'no_match';
      await _start(tester,
          voice: true, onVoice: (_) => throw PlatformException(code: code));
      await up(tester);
      await ok(tester);
      expect(find.text('No se ha entendido nada. Inténtalo otra vez.'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
      code = 'network';
      await ok(tester);
      expect(find.text('El dictado necesita conexión a internet.'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 7));
    });

    // El catálogo cambia con la rejilla avanzada: ni se recorta ni se pierde el
    // foco, aunque entren títulos delante o desaparezca el enfocado.
    testWidgets('cambio de catálogo con la rejilla avanzada', (tester) async {
      await _start(tester,
          seed: () => _movies([for (var i = 0; i < 400; i++) 'Sol ${1000 + i}']),
          initialQuery: 'sol');
      await tester.tap(find.byKey(const ValueKey('f:buscar:filtro:movies')));
      await settle(tester);
      await dpad(tester, LogicalKeyboardKey.mediaPlayPause);
      if (_card() == null) await down(tester);
      for (var i = 0; i < 25; i++) {
        await down(tester);
      }
      final before = _card()!;
      expect(int.parse(before.substring(4)), greaterThan(1100));

      Future<void> change(Future<void> Function() write) async {
        await tester.runAsync(() async {
          await write();
          await SearchRepository.instance.warmUp();
          await Future<void>.delayed(const Duration(milliseconds: 300));
        });
        await settle(tester);
      }

      await change(() => _movies(['Otra cosa']));
      expect(_card(), before, reason: 'un título ajeno no mueve nada');
      await change(() => _movies(['Sol 1', 'Sol 2', 'Sol 3']));
      expect(_card(), before, reason: 'tres delante: sigue en el mismo título');
      await change(() => harnessDb.customStatement(
          'DELETE FROM vod_streams WHERE name = ?', [before]));
      final near = int.parse(_card()!.substring(4));
      expect((near - int.parse(before.substring(4))).abs(), lessThan(30),
          reason: 'desaparece el enfocado: al más cercano');
      await down(tester);
      expect(int.parse(_card()!.substring(4)), greaterThan(near));
      expect(tester.takeException(), isNull);
    });

    testWidgets('editor: las flechas mueven el cursor y no saltan de columna',
        (tester) async {
      await _start(tester, seed: () => _movies(['Sol']));
      for (final c in 'sol'.split('')) {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyS, character: c);
      }
      await settle(tester);
      await tester.tap(find.byKey(const ValueKey('f:buscar:sistema')));
      await settle(tester);
      int caret() => tester
          .widget<TextField>(find.byType(TextField))
          .controller!
          .selection
          .baseOffset;
      expect(caret(), 3);
      await left(tester);
      expect(caret(), 2);
      await right(tester, times: 3);
      expect(caret(), 3);
      expect(find.byType(TextField), findsOneWidget);
      expect(_card(), isNull);
      await _back(tester);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(SearchRedesign), findsOneWidget);
    });

    testWidgets('dos versiones del mismo título se distinguen por el año',
        (tester) async {
      await _start(tester,
          initialQuery: 'rey leon',
          seed: () => _movies(
              ['El rey león (1994)', '4K - El rey león (2019)', '[REC] 2']));
      expect(find.text('1994'), findsOneWidget);
      expect(find.text('4K · 2019'), findsOneWidget);
      await _back(tester);
    });

    for (final lang in ['es', 'de', 'ar', 'ru']) {
      testWidgets('sin desbordes a 1,3 en $lang', (tester) async {
        RensiDisplay.instance.debugSet(tvTextScale: 1.3);
        addTearDown(() => RensiDisplay.instance.debugSet());
        await _start(tester,
            voice: true,
            locale: Locale(lang),
            recent: ['una búsqueda reciente bastante larga para una fila'],
            seed: () async {
          await PlaylistService.savePlaylist(_list('b'));
          await _movies([
            'Sol',
            'Sol y un título larguísimo que no cabe en ningún sitio (2020) 4K',
          ]);
          await _series(['Sol']);
          await _channels(['Sol']);
        });
        expect(tester.takeException(), isNull);
        await _spell2(tester, 'sol');
        expect(tester.takeException(), isNull);
        await dpad(tester, LogicalKeyboardKey.mediaPlayPause);
        await down(tester, times: 4);
        expect(tester.takeException(), isNull);
        await _back(tester);
      });
    }

    testWidgets('árabe: las columnas y sus cruces se reflejan', (tester) async {
      await _start(tester,
          locale: const Locale('ar'), seed: () => _movies(['Dune']));
      await _spell2(tester, 'd');
      await left(tester, times: 6);
      expect(_card(), 'Dune');
      await right(tester);
      expect(_inside<TvKeyboard>(), isTrue);
    });
  });

  group('teléfono 390×844', () {
    testWidgets('escribir, ver todo, abrir', (tester) async {
      await _start(tester, tv: false, seed: () async {
        await _movies([for (var i = 1; i < 20; i++) 'Luna $i']);
        await _series(['Luna nueva']);
      });
      expect(tester.testTextInput.isVisible, isTrue);
      expect(find.byType(TvKeyboard), findsNothing);
      await tester.enterText(find.byType(EditableText), 'luna');
      await settle(tester);
      expect(find.text('Películas'), findsNWidgets(2)); // filtro y sección
      final first = tester.getRect(find.byType(RensiPosterCard).at(0));
      final fourth = tester.getRect(find.byType(RensiPosterCard).at(3));
      expect(fourth.top, greaterThan(first.top), reason: 'tres por fila');
      expect(find.text('Luna 7'), findsNothing, reason: 'dos filas de muestra');

      await tester.tap(find.text('Ver todo'), warnIfMissed: false);
      await settle(tester);
      expect(find.text('Luna 7'), findsWidgets);
      await tester.tap(find.text('Luna 7').last,
          kind: PointerDeviceKind.touch, warnIfMissed: false);
      await settle(tester);
      expect(_opened.single.name, 'Luna 7');
      expect(tester.takeException(), isNull);
    });

    testWidgets('«Ver todo» y ATRÁS vuelve a todo, no cierra', (tester) async {
      await _start(tester, tv: false, seed: () async {
        await _movies([for (var i = 1; i < 20; i++) 'Luna $i']);
        await _series(['Luna nueva']);
      });
      await tester.enterText(find.byType(EditableText), 'luna');
      await settle(tester);
      await tester.tap(find.text('Ver todo'), warnIfMissed: false);
      await settle(tester);
      expect(find.text('Luna 7'), findsWidgets);
      await _back(tester);
      expect(find.byType(SearchRedesign), findsOneWidget);
      expect(find.text('Ver todo'), findsOneWidget);
      await _back(tester);
      expect(find.text('ORIGEN'), findsOneWidget);
    });

    testWidgets('recientes con su botón de quitar', (tester) async {
      await _start(tester, tv: false, recent: ['dune', 'gala']);
      final remove = find.bySemanticsLabel('Quitar «dune» del historial');
      expect(tester.getSize(remove.first).shortestSide,
          greaterThanOrEqualTo(48));
      await tester.tap(remove.first);
      await settle(tester);
      expect(find.text('dune'), findsNothing);
      expect(find.text('gala'), findsOneWidget);
    });

    for (final lang in ['es', 'de', 'ar', 'ru']) {
      testWidgets('sin desbordes a 1,3 en $lang', (tester) async {
        await _start(tester,
            tv: false,
            voice: true,
            textScale: 1.3,
            locale: Locale(lang),
            recent: ['algo'],
            seed: () => _movies([for (var i = 0; i < 9; i++) 'Sol $i']));
        expect(tester.takeException(), isNull);
        await tester.enterText(find.byType(EditableText), 'sol');
        await settle(tester);
        expect(tester.takeException(), isNull);
        await tester.enterText(find.byType(EditableText), 'solx');
        await settle(tester);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

/// En árabe la rejilla se refleja: se pulsa la tecla directamente.
Future<void> _spell2(WidgetTester tester, String word) async {
  for (final ch in word.toUpperCase().split('')) {
    await tester.tap(find.text(ch));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await settle(tester);
}
