import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/mobile/share_title.dart';
import 'package:rensi_iptv/screens/m3u/m3u_data_loader_screen.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/open_with_service.dart';

import 'package:rensi_iptv/utils/app_themes.dart';

import '../navigation/nav_harness.dart';

const _list = '#EXTM3U\n#EXTINF:-1 group-title="A",Uno\nhttp://x.test/1.ts\n';
const _hls = '#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n';

OpenWithRequest _request(String uri, {String? mime, String? name}) =>
    OpenWithRequest.tryParse({'uri': uri, 'mime': mime, 'name': name})!;

void main() {
  group('qué es', () {
    test('listas por tipo, extensión o nombre; lo demás, vídeo', () {
      for (final r in [
        _request('https://x.test/tv.m3u'),
        _request('https://x.test/tv.M3U8?token=1'),
        _request('content://media/77', mime: 'audio/x-mpegurl'),
        _request('content://media/77', name: 'Casa.m3u'),
      ]) {
        expect(r.maybePlaylist, isTrue, reason: '${r.uri}');
      }
      expect(_request('content://media/8', mime: 'video/mp4').maybePlaylist,
          isFalse);
      expect(_request('https://x.test/peli.mkv').maybePlaylist, isFalse);
    });

    test('se rechaza lo que no es una dirección admitida', () {
      for (final raw in <Object?>[
        null,
        'texto',
        {'uri': 7},
        {'uri': 'rensi://open?x=1'},
        {'uri': 'javascript:alert(1)'},
        {'uri': 'http://x/${'a' * 9000}'},
        {'uri': 'http:///sin-anfitrion.m3u'},
        // El almacén privado de la app, por el camino que sea.
        {'uri': 'file:///data/data/info.breisner.rensi.iptv/shared_prefs/x.xml'},
        {'uri': 'file:///data/user/0/info.breisner.rensi.iptv/databases/x.db'},
        {'uri': 'file:///storage/../data/data/x.m3u'},
        {'uri': 'file:///storage/%2e%2e/data/data/x.m3u'},
        {'uri': 'file:///storage/..%2fdata/data/x.m3u'},
        {'uri': 'file://equipo/storage/x.m3u'},
        {'uri': 'file:///proc/self/environ'},
        {'uri': 'file:///mnt/expand/uuid/user/0/info.breisner.rensi.iptv/x.m3u'},
        {'uri': 'file:///mnt//expand/uuid/user/0/info.breisner.rensi.iptv/x.m3u'},
      ]) {
        expect(OpenWithRequest.tryParse(raw), isNull);
      }
    });

    test('un archivo del almacenamiento compartido sí vale', () {
      expect(_request('file:///storage/emulated/0/Download/a.m3u').maybePlaylist,
          isTrue);
    });

    test('el anfitrión, sin credenciales; el nombre, sin trucos', () {
      expect(_request('http://ana:clave@x.test:8080/a.m3u').host, 'x.test:8080');
      expect(_request('https://banco.test@malo.test/a.mp4').host, 'malo.test');
      expect(
          _request('content://a/1', name: 'uno\n\u202Edos${'x' * 90}.mp4')
              .safeTitle,
          'uno dos${'x' * 53}…');
    });

    test('título sin extensión', () {
      expect(_request('https://x.test/a/Mi%20peli.mp4').title, 'Mi peli');
      expect(_request('content://media/8', name: 'Boda.2024.mkv').title,
          'Boda.2024');
      expect(_request('https://x.test').title, 'x.test');
    });

    test('un m3u8 de vídeo no es una lista de canales', () {
      expect(OpenWithRequest.isHls(utf8.encode(_hls)), isTrue);
      expect(OpenWithRequest.isHls(utf8.encode(_list)), isFalse);
    });
  });

  group('compartir', () {
    test('con TMDb, a la ficha; sin él, a la búsqueda', () {
      expect(shareText(title: 'Dune', year: 2021, series: false, tmdbId: 438631),
          'Dune (2021)\nhttps://www.themoviedb.org/movie/438631');
      expect(shareText(title: 'Los Años', series: true),
          'Los Años\nhttps://www.themoviedb.org/search/tv?query=Los+A%C3%B1os');
    });
  });

  group('abrir', () {
    setUp(() async {
      resetNavigation();
      await setUpHarness(tv: false);
    });
    tearDown(tearDownHarness);

    Future<void> pump(WidgetTester tester) => tester.pumpWidget(
          ChangeNotifierProvider(
            create: (_) => PlaylistController(),
            child: MaterialApp(
              navigatorKey: appNavigatorKey,
              locale: const Locale('es'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              theme: AppThemes.darkTheme,
              home: const Scaffold(body: Text('raíz')),
            ),
          ),
        );

    void file(WidgetTester tester, String? content) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          OpenWithService.channel,
          (call) async => call.method == 'read' && content != null
              ? Uint8List.fromList(utf8.encode(content))
              : null);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(OpenWithService.channel, null));
    }

    Future<void> ask(WidgetTester tester, OpenWithRequest request) async {
      OpenWithService.instance.open(request).ignore();
      // Sin ninguna lista no hay Inicio: se abre igual al vencer la espera.
      await tester.pump(OpenWithService.homeWait);
      await tester.pumpAndSettle();
    }

    Future<void> open(WidgetTester tester, OpenWithRequest request) async {
      await ask(tester, request);
      await tester.tap(find.text('Abrir'), warnIfMissed: false);
      await tester.pumpAndSettle();
    }

    /// El reproductor de pega; devuelve lo que se ha reproducido.
    List<ContentItem> player() {
      final original = OpenWithService.playerBuilder;
      addTearDown(() => OpenWithService.playerBuilder = original);
      final played = <ContentItem>[];
      OpenWithService.playerBuilder = (item) {
        played.add(item);
        return const Scaffold(body: Text('vídeo'));
      };
      return played;
    }

    /// [body] con la red simulada; devuelve las peticiones que se hicieron.
    Future<List<Uri>> net(Future<void> Function() body,
        {String answer = _list}) async {
      final hits = <Uri>[];
      await http.runWithClient(
          body,
          () => MockClient((request) async {
                hits.add(request.url);
                return http.Response(answer, 200);
              }));
      return hits;
    }

    for (final tv in [false, true]) {
      final where = tv ? 'TV' : 'teléfono';
      for (final (what, uri, mime) in [
        ('lista', 'http://ana:clave@192.0.2.1/borrar.m3u?x=1', 'audio/x-mpegurl'),
        ('m3u8', 'http://ana:clave@192.0.2.1/borrar.m3u8', 'audio/x-mpegurl'),
        ('vídeo', 'http://ana:clave@192.0.2.1/x.mp4', 'video/mp4'),
      ]) {
        testWidgets('$where, enlace a $what: pregunta antes; Cancelar no toca nada',
            (tester) async {
          await tearDownHarness();
          resetNavigation();
          await setUpHarness(tv: tv);
          final played = player();
          await pump(tester);
          final hits = await net(() async {
            await ask(tester, _request(uri, mime: mime));
            expect(find.textContaining('192.0.2.1'), findsOne);
            expect(find.textContaining('ana:'), findsNothing);
            expect(find.textContaining('clave'), findsNothing);
            // El foco empieza en Cancelar: OK a ciegas no abre nada.
            await tester.sendKeyEvent(LogicalKeyboardKey.enter);
            await tester.pumpAndSettle();
          });
          expect(find.text('raíz'), findsOne);
          expect(hits, isEmpty);
          expect(played, isEmpty);
          expect(find.byType(NewM3uPlaylistScreen), findsNothing);
        });
      }
    }

    testWidgets('enlace .m3u aceptado: al alta, sin pedirlo antes',
        (tester) async {
      await pump(tester);
      final hits = await net(
          () => open(tester, _request('http://x.test/tv.m3u')));
      expect(find.byType(NewM3uPlaylistScreen), findsOne);
      expect(hits, isEmpty);
    });

    testWidgets('enlace .m3u8 aceptado: lo mira y decide', (tester) async {
      final played = player();
      await pump(tester);
      final hits = await net(
          () => open(tester, _request('http://x.test/directo.m3u8')),
          answer: _hls);
      expect(hits, hasLength(1));
      expect(played.single.url, 'http://x.test/directo.m3u8');
    });

    group('app bloqueada: falla cerrado', () {
      setUp(() => AppLock.attach(() async {}));
      tearDown(AppLock.detach);

      final question = find.text('¿Abrir con Rensi?');

      for (final (what, request) in [
        ('vídeo', _request('http://x.test/a.mp4')),
        ('lista', _request('http://x.test/a.m3u8')),
        ('archivo', _request('content://files/3', name: 'Casa.m3u')),
      ]) {
        testWidgets('$what: ni pregunta, ni lee, ni pide nada', (tester) async {
          final played = player();
          var reads = 0;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
              OpenWithService.channel, (_) async {
            reads++;
            return null;
          });
          addTearDown(() => tester.binding.defaultBinaryMessenger
              .setMockMethodCallHandler(OpenWithService.channel, null));
          await pump(tester);
          AppLock.set(true);
          final hits = await net(() async {
            await ask(tester, request);
            await tester.pump(const Duration(minutes: 5));
            expect(question, findsNothing);
            // Se va sin dar el PIN: la petición se pierde.
            AppLock.abandon();
            await tester.pumpAndSettle();
          });
          expect(question, findsNothing);
          expect(find.text('raíz'), findsOne);
          expect(hits, isEmpty);
          expect(played, isEmpty);
          expect(reads, 0);
        });
      }

      testWidgets('con el PIN dado, pregunta', (tester) async {
        await pump(tester);
        AppLock.set(true);
        await ask(tester, _request('http://x.test/a.mp4'));
        expect(question, findsNothing);
        AppLock.set(false);
        await tester.pumpAndSettle();
        expect(question, findsOne);
      });

      testWidgets('si no se puede saber, no abre', (tester) async {
        AppLock.attach(() async => throw StateError('sin almacén'));
        await pump(tester);
        await ask(tester, _request('http://x.test/a.mp4'));
        expect(question, findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('se bloquea después del «sí»: no se reproduce',
          (tester) async {
        final played = player();
        await pump(tester);
        final answer = Completer<http.Response>();
        await http.runWithClient(() async {
          await open(tester, _request('http://x.test/directo.m3u8'));
          AppLock.set(true);
          answer.complete(http.Response(_hls, 200));
          await tester.pumpAndSettle();
          expect(played, isEmpty);
          AppLock.abandon();
          await tester.pumpAndSettle();
        }, () => MockClient((_) => answer.future));
        expect(played, isEmpty);
      });
    });

    testWidgets('dos seguidas: solo queda la pregunta de la última',
        (tester) async {
      await pump(tester);
      await ask(tester, _request('http://uno.test/a.mp4'));
      await ask(tester, _request('http://dos.test/b.mp4'));
      expect(find.textContaining('uno.test'), findsNothing);
      expect(find.textContaining('dos.test'), findsOne);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.text('raíz'), findsOne);
    });

    testWidgets('espera a que acabe la carga inicial', (tester) async {
      await pump(tester);
      appNavigatorKey.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => _FakeLoader(playlist: fakePlaylist, m3uItems: const [])))
          .ignore();
      await tester.pumpAndSettle();
      await ask(tester, _request('http://x.test/a.mp4'));
      await tester.pump(const Duration(seconds: 20));
      expect(find.text('¿Abrir con Rensi?'), findsNothing);
      appNavigatorKey.currentState!.pushAndRemoveUntil(
          MaterialPageRoute<void>(builder: (_) => const Text('inicio')),
          (_) => false).ignore();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(OpenWithService.homeWait);
      await tester.pumpAndSettle();
      expect(find.text('¿Abrir con Rensi?'), findsOne);
    });

    testWidgets('archivo .m3u: alta de fuente con el archivo puesto',
        (tester) async {
      await pump(tester);
      file(tester, _list);
      await open(tester,
          _request('content://files/3', mime: 'audio/x-mpegurl', name: 'Casa.m3u'));
      expect(find.byType(NewM3uPlaylistScreen), findsOne);
      expect(find.text('Casa.m3u'), findsOne);
      expect(tester.takeException(), isNull);
    });

    testWidgets('archivo ilegible: lo dice', (tester) async {
      await pump(tester);
      file(tester, null);
      await open(tester, _request('content://files/3', name: 'Casa.m3u'));
      expect(find.text('No se pudo abrir este archivo'), findsOne);
      await tester.tap(find.text('Cerrar'));
      await tester.pumpAndSettle();
      expect(find.text('raíz'), findsOne);
    });

    for (final (what, request) in [
      ('vídeo', _request('content://media/8', mime: 'video/mp4', name: 'Boda.mp4')),
      ('HLS', _request('content://media/9', name: 'Boda.m3u8')),
    ]) {
      testWidgets('$what: se reproduce y repone la lista activa',
          (tester) async {
        final original = OpenWithService.playerBuilder;
        addTearDown(() => OpenWithService.playerBuilder = original);
        ContentItem? played;
        OpenWithService.playerBuilder = (item) {
          played = item;
          return const Scaffold(body: Text('vídeo'));
        };
        AppState.currentPlaylist = fakePlaylist;
        await pump(tester);
        file(tester, _hls);
        await open(tester, request);
        expect(find.text('vídeo'), findsOne);
        expect(played!.url, request.uri.toString());
        expect(played!.name, 'Boda');
        expect(played!.isCatchup, isTrue, reason: 'no va a «Seguir viendo»');
        await androidBack(tester);
        await tester.pumpAndSettle();
        expect(AppState.currentPlaylist, same(fakePlaylist));
      });
    }
  });
}

// ignore: must_be_immutable
class _FakeLoader extends M3uDataLoaderScreen {
  _FakeLoader({required super.playlist, required super.m3uItems});

  @override
  M3uDataLoaderScreenState createState() => _FakeLoaderState();
}

class _FakeLoaderState extends State<M3uDataLoaderScreen>
    implements M3uDataLoaderScreenState {
  @override
  Widget build(BuildContext context) => const Text('cargando');
}
