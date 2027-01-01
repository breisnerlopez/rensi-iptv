import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart'
    show RensiListRow, RensiSwitchMark;
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/settings/trakt_settings_card.dart';
import 'package:rensi_iptv/screens/trakt/trakt_connect_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_review_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_unmatched_screen.dart';
import 'package:rensi_iptv/screens/trakt/trakt_widgets.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/trakt/trakt_endpoints.dart';
import 'package:rensi_iptv/services/trakt/trakt_relay.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_store.dart';
import 'package:rensi_iptv/services/watch_history_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../fakes/trakt_harness.dart';
import '../../helpers/test_database.dart';

const tvSize = Size(960, 540);
const phoneSize = Size(390, 844);

void main() {
  late AppDatabase db;
  late TraktHarness h;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TraktConfig.debugClientId = 'app';
    db = createTestDatabase();
    getIt.registerSingleton<AppDatabase>(db);
    h = TraktHarness(db: db);
    // Aquí corre el reloj del test y no el del simulado.
    h.server.enforceRates = false;
  });

  tearDown(() async {
    TraktConfig.debugClientId = null;
    await getIt.reset();
    await db.close();
  });

  /// `load()` se completó fuera del reloj falso: sus continuaciones solo corren
  /// si se deja respirar al bucle de verdad.
  Future<void> real(WidgetTester tester) async {
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    await tester.pump();
  }

  Future<void> show(
    WidgetTester tester,
    Widget child, {
    required bool tv,
    Locale locale = const Locale('es'),
    double textScale = 1,
  }) async {
    tester.view.physicalSize = tv ? tvSize * 2 : phoneSize * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(h.service.load);
    await tester.pumpWidget(MaterialApp(
      theme: AppThemes.darkTheme,
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, page) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          navigationMode:
              tv ? NavigationMode.directional : NavigationMode.traditional,
          textScaler: TextScaler.linear(textScale),
        ),
        child: page!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => child)),
              child: const Text('entrar'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('entrar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await real(tester);
  }

  /// Deja correr de verdad la red simulada y la base de datos.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> key(WidgetTester tester, LogicalKeyboardKey k) async {
    await tester.sendKeyEvent(k);
    await tester.pump(const Duration(milliseconds: 200));
    await real(tester);
  }

  /// Clave `f:…` del control que tiene el foco.
  String? focused() {
    String? out;
    FocusManager.instance.primaryFocus?.context?.visitAncestorElements((e) {
      final k = e.widget.key;
      if (k is ValueKey<String> && k.value.startsWith('f:')) {
        out = k.value;
        return false;
      }
      return true;
    });
    return out;
  }

  /// ¿Está abierto el teclado del sistema?
  bool keyboard(WidgetTester tester) =>
      tester.testTextInput.isVisible && tester.testTextInput.hasAnyClients;

  /// Escribe con el teclado del sistema, no metiendo el texto a la fuerza.
  Future<void> type(WidgetTester tester, String text) async {
    tester.testTextInput.enterText(text);
    await tester.pump(const Duration(milliseconds: 200));
  }

  const down = LogicalKeyboardKey.arrowDown;
  const up = LogicalKeyboardKey.arrowUp;
  const ok = LogicalKeyboardKey.select;

  Widget connect({TraktRelayStarter? relay, Future<bool> Function(Uri)? open}) =>
      TraktConnectScreen(
        service: h.service,
        openUrl: open,
        now: TestWidgetsFlutterBinding.instance.clock.now,
        startRelay: relay ??
            ({required authorizeUrl, required texts, required onCode}) async =>
                null,
      );

  group('conexión en TV', () {
    testWidgets('muestra código y QR, recorre los botones y conecta sola',
        (tester) async {
      await show(tester, connect(), tv: true);
      expect(find.text('ABCD1234'), findsOneWidget);
      expect(find.textContaining('auth.trakt.tv/activate'), findsOneWidget);
      expect(tester.widget<TraktQr>(find.byType(TraktQr)).data,
          'https://auth.trakt.tv/activate/ABCD1234');
      expect(focused(), 'f:trakt:otro_codigo');
      await key(tester, down);
      expect(focused(), 'f:trakt:otro_metodo');
      await key(tester, down);
      expect(focused(), 'f:trakt:cancelar');
      expect(tester.takeException(), isNull);

      await tester.pump(const Duration(seconds: 6));
      expect(find.text('ABCD1234'), findsOneWidget);
      h.server.deviceState = 'approved';
      await tester.pump(const Duration(seconds: 6));
      await settle(tester);
      await settle(tester);
      expect(h.service.isConnected, isTrue);
      expect(find.text('entrar'), findsOneWidget, reason: 'se cierra sola');
    });

    testWidgets('caduca → otro código con OK', (tester) async {
      h.server.deviceExpires = 3;
      await show(tester, connect(), tv: true);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('El código ha caducado'), findsOneWidget);
      expect(focused(), 'f:trakt:reintentar');
      h.server.userCode = 'NUEVO999';
      await key(tester, ok);
      await tester.pump();
      expect(find.text('NUEVO999'), findsOneWidget);
      expect(focused(), 'f:trakt:otro_codigo');
    });

    testWidgets('rechazado y sin red tienen salida', (tester) async {
      h.http.offline = true;
      await show(tester, connect(), tv: true);
      expect(find.text('Sin conexión con Trakt'), findsOneWidget);
      h.http.offline = false;
      await key(tester, ok);
      await tester.pump();
      expect(find.text('ABCD1234'), findsOneWidget);

      // Se va la red un momento: el código sigue y se sigue preguntando.
      h.http.offline = true;
      await tester.pump(const Duration(seconds: 1));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('ABCD1234'), findsOneWidget);
      expect(find.text('Sin conexión con Trakt'), findsOneWidget);
      h.http.offline = false;
      h.server.deviceState = 'denied';
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(
          find.text('La conexión se rechazó en Trakt'), findsOneWidget);
    });

    testWidgets('ATRÁS sale y deja de preguntar', (tester) async {
      await show(tester, connect(), tv: true);
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('entrar'), findsOneWidget);
      final n = h.server.log.length;
      await tester.pump(const Duration(seconds: 30));
      expect(h.server.log.length, n);
    });

    testWidgets('canje negado → segundo flujo; se escribe el código aquí',
        (tester) async {
      h.server.rejectDeviceExchange = true;
      await show(tester, connect(), tv: true);
      h.server.deviceState = 'approved';
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump();
      expect(focused(), 'f:trakt:escribir');
      final url = Uri.parse(tester.widget<TraktQr>(find.byType(TraktQr)).data);
      expect(url.queryParameters['code_challenge_method'], 'S256');
      expect(tester.takeException(), isNull);

      await key(tester, ok);
      await tester.pump(const Duration(milliseconds: 400));
      expect(focused(), 'f:trakt:campo');
      expect(keyboard(tester), isFalse, reason: 'enfocar no abre el teclado');
      await key(tester, ok);
      expect(keyboard(tester), isTrue);
      await type(tester, 'mal');

      // ATRÁS cierra solo el teclado; ABAJO y ARRIBA salen y vuelven.
      await tester.binding.handlePopRoute();
      await tester.pump(const Duration(milliseconds: 600));
      expect(keyboard(tester), isFalse);
      expect(focused(), 'f:trakt:campo');
      expect(find.text('mal'), findsOneWidget);
      await key(tester, down);
      expect(focused(), 'f:trakt:guardar');
      await key(tester, up);
      expect(focused(), 'f:trakt:campo');
      await key(tester, down);
      await key(tester, ok);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      expect(find.text('Trakt no aceptó ese código'), findsOneWidget);
      expect(focused(), 'f:trakt:escribir', reason: 'listo para reintentar');

      // Y con «Listo» del teclado se envía sin pasar por Guardar.
      await key(tester, ok);
      await tester.pump(const Duration(milliseconds: 400));
      await key(tester, ok);
      await type(tester, 'PIN12345');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump(const Duration(seconds: 1));
      await settle(tester);
      await settle(tester);
      expect(h.service.isConnected, isTrue);
    });

    testWidgets('app Production: el segundo método ni se ofrece',
        (tester) async {
      h.server
        ..production = true
        ..rejectDeviceExchange = true;
      await show(tester, connect(), tv: true);
      h.server.deviceState = 'approved';
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await real(tester);
      expect(find.text('Trakt no acepta el identificador de esta app'),
          findsOneWidget);
      expect(find.byType(TraktQr), findsNothing);
      expect(find.byKey(const ValueKey('f:trakt:otro_metodo')), findsNothing);
      expect(focused(), 'f:trakt:reintentar');
    });

    testWidgets('aprobado justo al salir: se termina de conectar',
        (tester) async {
      await show(tester, connect(), tv: true);
      h.server.deviceState = 'approved';
      h.http.latency = const Duration(milliseconds: 300);
      await tester.pump(const Duration(seconds: 5)); // sondeo en vuelo
      await tester.binding.handlePopRoute();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      h.http.latency = Duration.zero;
      await settle(tester);
      expect(find.text('entrar'), findsOneWidget);
      expect(h.service.isConnected, isTrue);
    });

    testWidgets('la cuenta atrás sigue al reloj, no a los tics',
        (tester) async {
      var skip = Duration.zero;
      await show(
        tester,
        TraktConnectScreen(
          service: h.service,
          now: () => tester.binding.clock.now().add(skip),
        ),
        tv: true,
      );
      skip = const Duration(minutes: 11); // en segundo plano, sin tics
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.text('El código ha caducado'), findsOneWidget);
    });

    for (final locale in ['de', 'ru', 'ar', 'hi']) {
      testWidgets('sin desbordes a 1,3 en $locale', (tester) async {
        await show(tester, connect(),
            tv: true, locale: Locale(locale), textScale: 1.3);
        expect(find.text('ABCD1234'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('f:trakt:otro_metodo')),
            warnIfMissed: false);
        await tester.pump();
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('teléfono: «Abrir Trakt» copia el código y abre el navegador',
      (tester) async {
    final opened = <Uri>[];
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    await show(
      tester,
      connect(open: (u) async {
        opened.add(u);
        return true;
      }),
      tv: false,
    );
    expect(find.byType(TraktQr), findsNothing);
    await tester.tap(find.text('Abrir Trakt'));
    await tester.pump();
    expect(copied, 'ABCD1234');
    expect(opened.single.toString(), 'https://auth.trakt.tv/activate/ABCD1234');
    expect(tester.takeException(), isNull);
  });

  /// Cuenta conectada con dos vistos locales por confirmar.
  Future<void> connectedWithPlan(WidgetTester tester, {bool named = true}) =>
      tester.runAsync(() async {
        final at = h.clock.value.subtract(const Duration(days: 9));
        await seedMovie(db, '1', 'Uno', tmdb: named ? 5001 : null);
        await seedMovie(db, '2', 'Matrix (1999)', tmdb: named ? 5002 : null);
        final w = WatchHistoryService();
        await w.saveWatchHistory(historyRow('1', 1, at));
        await w.saveWatchHistory(historyRow('2', 1, at));
        await h.connect();
      });

  for (final tv in [true, false]) {
    testWidgets('vista previa (${tv ? 'TV' : 'teléfono'}): desmarcar y enviar',
        (tester) async {
      await connectedWithPlan(tester);
      await show(tester, TraktReviewScreen(service: h.service), tv: tv);
      expect(find.text('Vistos: 2'), findsOneWidget);
      if (tv) {
        expect(focused(), 'f:trakt:revisar');
        await key(tester, ok);
        await tester.pump();
        expect(focused(), startsWith('f:trakt:op:'));
        await key(tester, ok);
      } else {
        await tester.tap(find.text('Revisar'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(TraktRow).first);
        await tester.pump();
      }
      expect(find.byIcon(Icons.check_box_outline_blank), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('f:trakt:enviar')));
      await settle(tester);
      expect(h.server.plays.length, 1);
    });
  }

  testWidgets('vista previa: DERECHA llega a Enviar y ATRÁS sube un nivel',
      (tester) async {
    await connectedWithPlan(tester);
    await show(tester, TraktReviewScreen(service: h.service), tv: true);
    await key(tester, ok);
    await key(tester, down);
    expect(focused(), startsWith('f:trakt:op:'));
    await key(tester, LogicalKeyboardKey.arrowRight);
    expect(focused(), anyOf('f:trakt:enviar', 'f:trakt:solo_nuevo', 'f:trakt:solo_recibir'));
    await tester.binding.handlePopRoute();
    await real(tester);
    expect(focused(), 'f:trakt:revisar');
    expect(tester.takeException(), isNull);
  });

  for (final locale in ['de', 'ru', 'ar']) {
    testWidgets('vista previa sin desbordes a 1,3 en $locale', (tester) async {
      await connectedWithPlan(tester);
      await show(tester, TraktReviewScreen(service: h.service),
          tv: true, locale: Locale(locale), textScale: 1.3);
      expect(tester.takeException(), isNull);
      await key(tester, ok);
      expect(focused(), startsWith('f:trakt:op:'));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('vista previa: ATRÁS no decide nada', (tester) async {
    await connectedWithPlan(tester);
    await show(tester, TraktReviewScreen(service: h.service), tv: true);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(h.server.plays, isEmpty);
    expect(h.service.plan.watched, 2);
  });

  for (final tv in [true, false]) {
    testWidgets('vista previa (${tv ? 'TV' : 'teléfono'}): cada opción dice lo '
        'que supone y «Solo recibir» apaga el envío', (tester) async {
      await connectedWithPlan(tester);
      await show(tester, TraktReviewScreen(service: h.service), tv: tv);
      expect(find.text('Esto y lo que veas a partir de ahora'), findsOneWidget);
      expect(find.text('Esto no; lo que veas a partir de ahora, sí'),
          findsOneWidget);
      expect(find.text('Nada: Rensi no envía ni esto ni lo que veas'),
          findsOneWidget);
      if (tv) {
        for (var i = 0; i < 6 && focused() != 'f:trakt:solo_recibir'; i++) {
          await key(tester, down);
        }
        expect(focused(), 'f:trakt:solo_recibir');
        await key(tester, ok);
      } else {
        await tester.tap(find.byKey(const ValueKey('f:trakt:solo_recibir')));
      }
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(h.service.settings.send, isFalse);
      expect(h.server.plays, isEmpty);
    });
  }

  testWidgets('sin emparejar: elegir con el mando', (tester) async {
    await connectedWithPlan(tester, named: false);
    await show(tester, TraktUnmatchedScreen(service: h.service), tv: true);
    expect(find.text('Matrix (1999)'), findsOneWidget);
    expect(focused(), startsWith('f:trakt:sin:'));
    while (focused() != 'f:trakt:sin:m|p1|2') {
      await key(tester, down);
    }
    await key(tester, ok);
    await settle(tester);
    expect(focused(), 'f:trakt:cand:603');
    await key(tester, ok);
    await settle(tester);
    expect(h.service.store.links['m|p1|2']!.tmdb, 603);
    expect(find.text('Matrix (1999)'), findsNothing);
    expect(tester.takeException(), isNull);
    h.service.dispose(); // la sincronización diferida
  });

  group('tarjeta de Ajustes', () {
    Widget card() => Scaffold(
          body: ListView(children: [TraktSettingsCard(service: h.service)]),
        );

    testWidgets('app rechazada: se ve en la tarjeta y OK reintenta',
        (tester) async {
      await tester.runAsync(() async {
        await h.connect();
        h.server.unapproved = true;
        await h.service.syncNow();
      });
      await show(tester, card(), tv: true);
      final row = find.byKey(const ValueKey('f:trakt:sincronizar'));
      expect(find.textContaining('Trakt no acepta'), findsOneWidget);
      h.server.unapproved = false;
      await tester.tap(row);
      await settle(tester);
      expect(find.textContaining('Trakt no acepta'), findsNothing);
    });

    testWidgets('la hora de la última sincronización cambia sin salir de Ajustes',
        (tester) async {
      await tester.runAsync(h.connect);
      await show(tester, card(), tv: true);
      expect(find.textContaining('20:00'), findsOneWidget);
      await tester.runAsync(() async {
        h.clock.advance(const Duration(minutes: 25));
        await h.service.syncNow();
      });
      await settle(tester);
      expect(find.textContaining('20:00'), findsNothing);
      expect(find.textContaining('20:25'), findsOneWidget);
    });

    testWidgets('de la 2.24.0 con el registro apagado: el envío sale apagado',
        (tester) async {
      await tester.runAsync(() async {
        await h.connect();
        final old = (await h.disk.read('state'))!..remove('sending');
        await h.disk.write('state', old);
        SharedPreferences.setMockInitialValues({'trakt_sync_scrobble': false});
        h.service.dispose();
        h.service = h.create();
      });
      await show(tester, card(), tv: true);
      expect(h.service.settings.send, isFalse);
      expect(await UserPreferences.getTraktSend(), isFalse);
      final row = find.byKey(const ValueKey('f:trakt:enviar_lo_visto'));
      final mark = find.descendant(
          of: row, matching: find.byType(RensiSwitchMark));
      expect(tester.widget<RensiSwitchMark>(mark).on, isFalse);
      expect(tester.widget<RensiListRow>(row).onPressed, isNotNull);
    });

    for (final on in [true, false]) {
      testWidgets('envío apagado por la 2.24.1: ${on ? 'Encender' : 'Dejarlo'}',
          (tester) async {
        await tester.runAsync(() async {
          await h.connect();
          await UserPreferences.setTraktSend(false);
          await h.service.updateSettings(() async {});
          h.service.store.askSendOff = true;
        });
        await show(tester, card(), tv: true);
        for (var i = 0; i < 4 && focused() != 'f:trakt:envio_apagado'; i++) {
          await key(tester, down);
        }
        expect(focused(), 'f:trakt:envio_apagado');
        await key(tester, ok);
        await settle(tester);
        expect(focused(), 'f:trakt:envio_sigue_apagado');
        if (on) await key(tester, LogicalKeyboardKey.arrowRight);
        await key(tester, ok);
        await settle(tester);
        expect(h.service.settings.send, on);
        expect(find.byKey(const ValueKey('f:trakt:envio_apagado')),
            findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('interruptor de envío y línea de última sincronización',
        (tester) async {
      await tester.runAsync(() async {
        h.server
          ..addPlay(603)
          ..addPlay(13);
        await seedMovie(db, '1', 'Matrix', tmdb: 603);
        await h.connect();
      });
      await show(tester, card(), tv: true);
      expect(find.textContaining('Última sincronización: '), findsOneWidget);
      expect(find.textContaining('· 2 recibidos · 1 en tus listas'),
          findsOneWidget);
      for (var i = 0; i < 12 && focused() != 'f:trakt:enviar_lo_visto'; i++) {
        await key(tester, down);
      }
      expect(focused(), 'f:trakt:enviar_lo_visto');
      await key(tester, ok);
      await settle(tester);
      expect(h.service.settings.send, isFalse);
      RensiListRow row(String id) =>
          tester.widget(find.byKey(ValueKey('f:trakt:$id')));
      expect((row('enviar_lo_visto').trailing! as RensiSwitchMark).on, isFalse);
      expect(row('registrar').onPressed, isNull,
          reason: 'sin envío no hay nada que avisar');
      expect(row('vistos').onPressed, isNotNull);
      expect(tester.takeException(), isNull);
    });

    for (final (answer, sent) in [
      ('descartar_pendientes', 0),
      ('enviar_pendientes', 1),
    ]) {
      testWidgets('cola de una versión anterior: $answer', (tester) async {
        await tester.runAsync(() async {
          await h.connect();
          h.service.store.held.add(TraktOp(
            type: TraktOpType.history,
            target: 'm:603',
            at: h.clock.value,
          ));
        });
        await show(tester, card(), tv: true);
        final row = find.text('Hay 1 elemento visto sin enviar');
        expect(row, findsOneWidget);
        for (var i = 0; i < 4 && focused() != 'f:trakt:pendientes'; i++) {
          await key(tester, down);
        }
        await key(tester, ok);
        await tester.pump(const Duration(milliseconds: 400));
        expect(focused(), 'f:trakt:descartar_pendientes',
            reason: 'Descartar es lo primero');
        await tester.tap(find.byKey(ValueKey('f:trakt:$answer')));
        await tester.pump(const Duration(milliseconds: 400));
        await settle(tester);
        expect(row, findsNothing);
        expect(h.server.plays.length, sent);
        expect(tester.takeException(), isNull);
        await key(tester, down);
        expect(focused(), startsWith('f:trakt:'),
            reason: 'el mando no se queda sin foco');
      });
    }

    testWidgets('sin configurar ofrece poner un identificador propio',
        (tester) async {
      TraktConfig.debugClientId = '';
      await show(tester, card(), tv: true);
      expect(find.text('No configurado'), findsOneWidget);
      for (var i = 0; i < 6 && focused() != 'f:trakt:id_propio'; i++) {
        await key(tester, down);
      }
      expect(focused(), 'f:trakt:id_propio');
      await key(tester, ok);
      await tester.pump(const Duration(milliseconds: 400));
      expect(keyboard(tester), isFalse);
      await key(tester, ok);
      await type(tester, 'mio');
      expect(keyboard(tester), isTrue);
      await key(tester, down);
      expect(focused(), 'f:trakt:guardar');
      await key(tester, ok);
      await tester.pump(const Duration(seconds: 1));
      await real(tester);
      expect(h.service.status, TraktStatus.disconnected);
      expect(find.text('Conectar con Trakt'), findsOneWidget);
    });

    for (final tv in [true, false]) {
      testWidgets('conectado (${tv ? 'TV' : 'teléfono'})', (tester) async {
        await connectedWithPlan(tester);
        await show(tester, card(), tv: tv);
        expect(find.text('Conectado como cuenta-demo'), findsOneWidget);
        expect(find.text('Revisar lo que se enviará a Trakt'), findsOneWidget);
        expect(tester.takeException(), isNull);

        final off = find.byKey(const ValueKey('f:trakt:registrar'));
        await tester.scrollUntilVisible(off, 100);
        if (tv) {
          for (var i = 0; i < 12 && focused() != 'f:trakt:registrar'; i++) {
            await key(tester, down);
          }
          expect(focused(), 'f:trakt:registrar');
          await key(tester, ok);
        } else {
          await tester.tap(off);
        }
        await tester.pump();
        expect(h.service.settings.scrobble, isFalse);

        final out = find.byKey(const ValueKey('f:trakt:desconectar'));
        await tester.scrollUntilVisible(out, 100);
        await tester.tap(out);
        await tester.pump(const Duration(seconds: 1));
        if (tv) expect(focused(), 'f:trakt:no_desconectar');
        await tester
            .tap(find.byKey(const ValueKey('f:trakt:si_desconectar')));
        await settle(tester);
        expect(h.service.status, TraktStatus.disconnected);
      });
    }
  });

  test('página de relevo: solo con su ruta, escapa y entrega el código',
      () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final got = <String>[];
      final relay = (await TraktRelay.start(
        authorizeUrl: 'https://auth.trakt.tv/oauth/authorize?a=1&b="x"',
        address: InternetAddress.loopbackIPv4,
        texts: const TraktRelayTexts(
          approve: 'Aprueba <b>',
          open: 'Abrir',
          enter: 'Código',
          send: 'Enviar',
          done: 'Listo',
          rejected: 'No vale',
        ),
        onCode: (c) async {
          got.add(c);
          return c == 'PIN';
        },
      ))!;
      final client = HttpClient();
      Future<(int, String)> call(String method, Uri u, [String? body]) async {
        final req = await client.openUrl(method, u);
        if (body != null) req.write(body);
        final res = await req.close();
        return (
          res.statusCode,
          await res.transform(const SystemEncoding().decoder).join(),
        );
      }

      final url = Uri.parse(relay.url);
      expect((await call('GET', url.replace(path: '/'))).$1, 404);
      final page = (await call('GET', url)).$2;
      expect(page, contains('Aprueba &lt;b&gt;'));
      expect(page, isNot(contains('b="x"')));
      expect((await call('POST', url, 'code=no')).$2, contains('No vale'));
      expect((await call('POST', url, 'code=PIN')).$2, contains('Listo'));
      expect(got, ['no', 'PIN']);
      expect((await call('POST', url, 'code=${'x' * 5000}')).$1, 413);
      client.close(force: true);
      await relay.stop();
    }, _RealHttp());
  });
}

class _RealHttp extends HttpOverrides {}
