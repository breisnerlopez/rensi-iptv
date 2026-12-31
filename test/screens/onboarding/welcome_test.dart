import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/backup/restore_screen.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/backup/restore_preview_screen.dart';
import 'package:rensi_iptv/screens/m3u/m3u_home_screen.dart';
import 'package:rensi_iptv/screens/onboarding/local_setup_server.dart';
import 'package:rensi_iptv/screens/onboarding/phone_setup_screen.dart';
import 'package:rensi_iptv/screens/onboarding/welcome_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';

import '../../integration/harness.dart';
import 'support.dart';

/// Una lista cuyo servidor no responde.
Playlist m3u() => Playlist(
  id: 'p1',
  name: 'Restaurada',
  type: PlaylistType.m3u,
  url: 'http://127.0.0.1:9/lista.m3u',
  createdAt: DateTime(2026),
);

/// Servidor sin red: el test hace de teléfono.
class _FakeServer implements LocalSetupServer {
  _FakeServer(this.onPlaylist, this.onBackup, this.visit, this.changed);
  @override
  final Future<String?> Function(SetupRequest) onPlaylist;
  @override
  final Future<String?> Function(Uint8List, String) onBackup;
  final void Function()? visit;
  final void Function(String)? changed;
  bool closed = false;
  @override
  String code = '4821';
  @override
  int get port => 8765;
  @override
  Uri get uri => Uri.parse('http://192.168.1.20:8765/');
  @override
  Uri get qrUri => uri.replace(fragment: code);
  @override
  Future<void> close() async => closed = true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUpAll(loadFonts);
  tearDown(() {
    RensiDisplay.instance.debugSet();
    return tearDownHarness();
  });

  _FakeServer? server;
  Widget phone({String? accountError, bool offline = false}) =>
      PhoneSetupScreen(
        checkAccount: (_) async => accountError,
        startServer:
            ({
              required texts,
              required onPlaylist,
              required onBackup,
              onVisit,
              onCodeChanged,
            }) async {
              if (offline) throw StateError('sin red');
              return server = _FakeServer(
                onPlaylist,
                onBackup,
                onVisit,
                onCodeChanged,
              );
            },
      );

  const account = SetupRequest(
    isXtream: true,
    name: 'Casa',
    url: 'http://h.example',
    username: 'u',
    password: 'p',
  );

  group('TV', () {
    setUp(() => setUpHarness());

    testWidgets('tres OK llevan a elegir lista, con el teléfono enfocado', (
      tester,
    ) async {
      await pumpOn(tester, const WelcomeScreen(), tv: true);
      expect(focusKey(), 'idioma:es');
      await ok(tester);
      expect(focusKey(), 'texto:0');
      await ok(tester);
      expect(focusKey(), 'mando:seguir');
      expect(tester.takeException(), isNull);
      await ok(tester);
      expect(focusKey(), 'bienvenida:telefono');
      expect(find.textContaining('no incluye contenido'), findsOneWidget);
      expect(await UserPreferences.getWelcomeDone(), isTrue);

      await down(tester);
      expect(focusKey(), 'bienvenida:restaurar');
      await down(tester);
      expect(focusKey(), 'bienvenida:escribir');
      await ok(tester);
      expect(find.byType(PlaylistTypeScreen), findsOneWidget);
      await systemBack(tester);
      expect(focusKey(), 'bienvenida:escribir');
    });

    testWidgets('las descripciones se leen a tres metros', (tester) async {
      await pumpOn(tester, const WelcomeScreen(), tv: true);
      await ok(tester);
      await ok(tester);
      await ok(tester);
      expect(focusKey(), 'bienvenida:telefono');
      final rows = find.byType(RensiListRow);
      expect(rows, findsAtLeastNWidgets(3));
      for (final text in tester.widgetList<Text>(
        find.descendant(of: rows, matching: find.byType(Text)),
      )) {
        expect(text.style!.fontSize, greaterThanOrEqualTo(13),
            reason: text.data);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('ATRÁS retrocede de paso en paso y al final pregunta', (
      tester,
    ) async {
      await pumpOn(tester, const WelcomeScreen(), tv: true);
      await ok(tester);
      await ok(tester);
      expect(focusKey(), 'mando:seguir');
      await systemBack(tester);
      expect(focusKey(), 'texto:0');
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsNothing);
      await systemBack(tester);
      expect(focusKey(), 'idioma:es');
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsNothing);
      await systemBack(tester);
      expect(find.byKey(const ValueKey('f:dialogo:0')), findsOneWidget);
    });

    testWidgets('el idioma cambia al elegirlo', (tester) async {
      await pumpOn(tester, const WelcomeScreen(), tv: true);
      await down(tester);
      expectFocusVisible(tester);
      await ok(tester);
      expect(await UserPreferences.getLocale(), isNotNull);
      expect(await UserPreferences.getLocale(), isNot('es'));
    });

    testWidgets('el tamaño del texto se ve al pasar por encima', (
      tester,
    ) async {
      await pumpOn(tester, const WelcomeScreen(), tv: true);
      await ok(tester);
      await down(tester, times: 2);
      expect(focusKey(), 'texto:2');
      expect(RensiDisplay.instance.tvTextScale, 1.3);
      expect(tester.takeException(), isNull);
      await ok(tester);
      expect(await UserPreferences.getTvTextScale(), 1.3);
      expect(tester.takeException(), isNull);
      await ok(tester);
      expectFocusVisible(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('restaurar va directo a su pantalla; ATRÁS vuelve', (
      tester,
    ) async {
      await pumpOn(tester, const WelcomeScreen(onlySource: true), tv: true);
      await down(tester);
      await ok(tester);
      await real(tester);
      expect(find.byType(RestoreScreen), findsOneWidget);
      await systemBack(tester);
      expect(focusKey(), 'bienvenida:restaurar');
    });

    testWidgets('desde el teléfono: la lista queda guardada y se devuelve', (
      tester,
    ) async {
      Playlist? result;
      await pumpOn(
        tester,
        Builder(
          builder: (context) => TextButton(
            autofocus: true,
            onPressed: () async => result = await Navigator.of(
              context,
            ).push(MaterialPageRoute<Playlist>(builder: (_) => phone())),
            child: const Text('abrir'),
          ),
        ),
        tv: true,
      );
      await ok(tester);
      expect(focusKey(), 'telefono:otras');
      expect(find.text('http://192.168.1.20:8765/'), findsOneWidget);
      for (final digit in ['4', '8', '2', '1']) {
        expect(find.text(digit), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      server!.visit!();
      await tester.pump();
      expect(find.textContaining('Teléfono conectado'), findsOneWidget);

      String? error = 'sin respuesta';
      await tester.runAsync(
        () async => error = await server!.onPlaylist(account),
      );
      expect(error, isNull);
      // El cierre espera con un reloj real, el de [runAsync].
      await real(tester, times: 30);
      await settle(tester);
      expect(result?.name, 'Casa');
      expect(server!.closed, isTrue);
      late List<Playlist> saved;
      await tester.runAsync(
        () async => saved = await PlaylistService.getPlaylists(),
      );
      expect(saved.single.url, 'http://h.example');
    });

    testWidgets('una cuenta mala se dice y no guarda nada', (tester) async {
      await pumpOn(tester, phone(accountError: 'credentials'), tv: true);
      expect(await server!.onPlaylist(account), 'credentials');
      expect(find.byType(PhoneSetupScreen), findsOneWidget);
      expect(await server!.onBackup(Uint8List.fromList([1, 2]), ''), 'file');
    });

    testWidgets('si nadie se conecta en un minuto, sugiere otra forma', (
      tester,
    ) async {
      await pumpOn(tester, phone(), tv: true);
      await tester.pump(const Duration(seconds: 61));
      expect(
        find.textContaining('Aún no se ha conectado nadie'),
        findsOneWidget,
      );
      server!.code = '1111';
      server!.changed!('1111');
      await tester.pump();
      expect(find.text('1'), findsNWidgets(4));
    });

    testWidgets('sin red local lo explica y deja reintentar o salir', (
      tester,
    ) async {
      await pumpOn(tester, phone(offline: true), tv: true);
      expect(find.text('No hay red local'), findsOneWidget);
      expect(focusedLabel(), 'Reintentar');
      await right(tester);
      expect(focusedLabel(), 'Otras formas');
      expect(tester.takeException(), isNull);
    });

    testWidgets('sin listas, bienvenida; con alguna, la pantalla de listas', (
      tester,
    ) async {
      await pumpOn(tester, const WelcomeGate(), tv: true);
      await real(tester);
      expect(find.byType(WelcomeScreen), findsOneWidget);
      await tester.runAsync(() => PlaylistService.savePlaylist(m3u()));
      await pumpOn(tester, WelcomeGate(key: UniqueKey()), tv: true);
      await real(tester);
      expect(find.byType(WelcomeScreen), findsNothing);
      expect(find.byType(PlaylistScreen), findsOneWidget);
    });

    testWidgets('sin red se descarta solo la lista recién escrita', (
      tester,
    ) async {
      Future<int> open({required bool justCreated}) async {
        await tester.runAsync(() => PlaylistService.savePlaylist(m3u()));
        // Otra app desde cero: la anterior ya navegó.
        await tester.pumpWidget(const SizedBox());
        late BuildContext context;
        await pumpOn(
          tester,
          Builder(
            key: UniqueKey(),
            builder: (c) {
              context = c;
              return const Scaffold();
            },
          ),
          tv: true,
        );
        unawaited(openNewPlaylist(context, m3u(), justCreated: justCreated));
        await real(tester, times: 60);
        return (await tester.runAsync(PlaylistService.getPlaylists))!.length;
      }

      expect(await open(justCreated: false), 1);
      expect(find.byType(M3UHomeScreen), findsOneWidget);
      await tester.runAsync(() => PlaylistService.deletePlaylist('p1'));
      expect(await open(justCreated: true), 0);
      await tester.pump(const Duration(seconds: 10)); // El aviso se va.
    });

    testWidgets('copia desde el teléfono: se revisa en la TV, se restaura sin '
        'red y no se pierde nada', (tester) async {
      late Uint8List copy;
      await tester.runAsync(() async {
        await PlaylistService.savePlaylist(m3u());
        await UserPreferences.setLastPlaylist('p1');
        copy = await BackupService.exportBackupBytes(passphrase: 'clave1');
        await PlaylistService.deletePlaylist('p1');
        await UserPreferences.removeLastPlaylist();
      });
      await pumpOn(tester, phone(), tv: true);
      await tester.runAsync(() async {
        expect(await server!.onBackup(copy, 'mala'), 'backup_password');
        expect(await server!.onBackup(copy, ''), 'backup_password');
        expect(await server!.onBackup(copy, 'clave1'), isNull);
      });
      await real(tester, times: 30);
      expect(find.byType(RestorePreviewScreen), findsOneWidget);
      expect(server!.closed, isTrue);
      expect(await tester.runAsync(PlaylistService.getPlaylists), isEmpty);

      await ok(tester); // «Restaurar», ya enfocado.
      await real(tester, times: 60);
      await ok(tester); // «Abrir Rensi».
      await real(tester, times: 90);
      expect(find.byType(M3UHomeScreen), findsOneWidget);
      final lists = await tester.runAsync(PlaylistService.getPlaylists);
      expect(lists!.single.name, 'Restaurada');
    });
  });

  group('móvil', () {
    setUp(() => setUpHarness(tv: false));

    testWidgets('idioma y a elegir; «Añadir lista» es lo primero', (
      tester,
    ) async {
      await pumpOn(tester, const WelcomeScreen(), tv: false);
      await tester.tap(find.text('Español'));
      await settle(tester);
      expect(find.text('Escribir con el mando'), findsNothing);
      final add = tester.getTopLeft(find.text('Añadir una lista')).dy;
      final other = tester
          .getTopLeft(find.text('Traer desde otro dispositivo'))
          .dy;
      expect(add, lessThan(other));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Añadir una lista'));
      await settle(tester);
      expect(find.byType(PlaylistTypeScreen), findsOneWidget);
    });

    testWidgets('código para otro dispositivo, sin desbordes', (tester) async {
      await pumpOn(tester, phone(), tv: false);
      expect(find.text('http://192.168.1.20:8765/'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // El texto más largo no siempre está en español.
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets('sin desbordes en ${locale.languageCode}', (tester) async {
      await setUpHarness();
      RensiDisplay.instance.debugSet(tvTextScale: 1.3);
      await pumpOn(tester, const WelcomeScreen(), tv: true, locale: locale);
      expect(tester.takeException(), isNull);
      await ok(tester);
      expect(tester.takeException(), isNull);
      await ok(tester);
      expect(tester.takeException(), isNull);
      await ok(tester);
      expect(focusKey(), 'bienvenida:telefono');
      expect(tester.takeException(), isNull);
      await pumpOn(tester, phone(), tv: true, locale: locale);
      expect(tester.takeException(), isNull);
      unawaited(server!.close());
    });
  }
}
