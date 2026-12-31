import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/mobile/share_title.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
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
      ]) {
        expect(OpenWithRequest.tryParse(raw), isNull);
      }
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

    Future<void> open(WidgetTester tester, OpenWithRequest request) async {
      OpenWithService.instance.open(request).ignore();
      // Sin ninguna lista no hay Inicio: se abre igual al vencer la espera.
      await tester.pump(OpenWithService.homeWait);
      await tester.pumpAndSettle();
    }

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
