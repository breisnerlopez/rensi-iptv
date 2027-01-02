import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/live_stream.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/series.dart';
import 'package:rensi_iptv/models/vod_streams.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/playback/open/index_ahead.dart';
import 'package:rensi_iptv/playback/open/quick_open.dart';
import 'package:rensi_iptv/services/cast/cast_events.dart';
import 'package:rensi_iptv/services/downloads/download_playback.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/utils/connectivity_helper.dart';
import 'package:rensi_iptv/widgets/player/player_app_links.dart';
import 'package:rensi_iptv/widgets/player/player_category_gate.dart';
import 'package:rensi_iptv/widgets/player/private_content.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../helpers/download_harness.dart';

const url = 'http://panel/movie/u/p/1.mp4';
const on = <String, Object>{'index_ahead': true};

void main() {
  late DownloadHarness downloads;
  late List<String> log;
  late Completer<void> finished;

  setUp(() async {
    downloads = DownloadHarness()..install(prefs: on);
    await downloads.account('p', 2);
    log = [];
    finished = Completer<void>();
    IndexAhead.isTv = () => true;
    IndexAhead.fetch = (url) {
      log.add('baja $url');
      return finished.future;
    };
    IndexAhead.cut = () async => log.add('corta');
    ConnectivityHelper.debugIsCellularOnly = () async => false;
  });
  tearDown(() async {
    PlayerState.isPlayerActive = false;
    CastEvents.sessionActive = false;
    sideConnections.clear();
    ConnectivityHelper.debugIsCellularOnly = null;
    await downloads.close();
  });

  test('ni en incógnito ni con un título oculto, con PIN o para adultos: el '
      'índice se queda en el disco', () async {
    ContentItem film(String name) => ContentItem('1', name, '', ContentType.vod)
      ..url = url;
    expect(await IndexAhead.allowed(url, item: film('Una película')), isTrue);
    expect(await IndexAhead.allowed(url, item: film('Película XXX')), isFalse);

    final hidden = ContentItem('2', 'Otra', '', ContentType.vod,
        m3uItem: M3uItem(
            id: '2',
            playlistId: 'p',
            url: url,
            contentType: ContentType.vod,
            categoryId: 'oculta'))
      ..url = url;
    expect(await IndexAhead.allowed(url, item: hidden), isTrue);
    PlayerCategoryGate.protectedOf = (id) => id == 'oculta';
    addTearDown(() => PlayerCategoryGate.protectedOf = null);
    expect(await IndexAhead.allowed(url, item: hidden), isFalse);

    PlayerState.incognito.value = true;
    addTearDown(() => PlayerState.incognito.value = false);
    expect(await IndexAhead.allowed(url, item: film('Una película')), isFalse);
    expect(await IndexAhead.allowed(url), isFalse);
  });

  test('película y episodio de Xtream de una categoría oculta o con PIN: no se '
      'adelantan; de una normal, sí', () async {
    // Como en la app: las mismas dos listas que usan el catálogo y las fichas.
    SharedPreferences.setMockInitialValues({
      ...on,
      'hidden_categories': ['7'],
      'locked_categories': ['9'],
    });
    await PlayerAppLinks.install();
    addTearDown(() {
      PlayerCategoryGate.protectedOf = null;
      PlayerCategoryGate.accessOf = null;
      PlayerCategoryGate.unlock = null;
      AppState.currentPlaylist = null;
    });
    AppState.currentPlaylist = Playlist(
        id: 'p', name: 'x', type: PlaylistType.xtream, createdAt: DateTime(2026));
    await downloads.db.insertSeriesStreams([
      for (final (id, category) in [('s7', '7'), ('s9', '9'), ('s5', '5')])
        SeriesStream(playlistId: 'p', seriesId: id, name: 'Serie', categoryId: category),
    ]);

    ContentItem film(String category) => ContentItem(
        '1', 'Una película', '', ContentType.vod,
        vodStream: VodStream(
            streamId: '1',
            name: 'Una película',
            streamIcon: '',
            categoryId: category,
            rating: '',
            rating5based: 0,
            containerExtension: 'mp4',
            createdAt: DateTime(2026)))
      ..url = url;
    ContentItem episode(String series) =>
        ContentItem('e1', 'Episodio 1', '', ContentType.series,
            season: 1, seriesId: series)
          ..url = url;
    ContentItem channel(String category) => ContentItem(
        'c', 'Canal', '', ContentType.liveStream,
        liveStream: LiveStream(
            streamId: 'c',
            name: 'Canal',
            streamIcon: '',
            categoryId: category,
            epgChannelId: ''));

    expect(await isPrivateContent(film('7')), isTrue, reason: 'oculta');
    expect(await isPrivateContent(film('9')), isTrue, reason: 'con PIN');
    expect(await isPrivateContent(film('5')), isFalse);
    expect(await isPrivateContent(episode('s7')), isTrue, reason: 'oculta');
    expect(await isPrivateContent(episode('s9')), isTrue, reason: 'con PIN');
    expect(await isPrivateContent(episode('s5')), isFalse);
    expect(await isPrivateContent(episode('no-está')), isFalse);
    // El directo, como antes.
    expect(await isPrivateContent(channel('7')), isTrue);
    expect(await isPrivateContent(channel('9')), isTrue);
    expect(await isPrivateContent(channel('5')), isFalse);

    expect(await IndexAhead.allowed(url, item: film('5')), isTrue);
    expect(await IndexAhead.allowed(url, item: episode('s5')), isTrue);
    for (final item in [film('7'), film('9'), episode('s7'), episode('s9')]) {
      expect(await IndexAhead.allowed(url, item: item), isFalse);
    }
  });

  testWidgets('solo con el foco quieto en «Reproducir»; al irse, se corta',
      (t) async {
    final play = FocusNode(), other = FocusNode();
    final ahead = IndexAhead(play, () => url);
    await t.pumpWidget(Column(children: [
      Focus(focusNode: play, child: const SizedBox(width: 9, height: 9)),
      Focus(focusNode: other, child: const SizedBox(width: 9, height: 9)),
    ]));
    Future<void> wait(int ms) async {
      await t.pump(Duration(milliseconds: ms));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump();
    }

    // De paso: nada.
    play.requestFocus();
    await wait(2000);
    other.requestFocus();
    await wait(2000);
    expect(log, isEmpty);

    play.requestFocus();
    await wait(3020);
    expect(log, ['baja $url']);
    expect(sideConnections.values, [url], reason: 'las descargas esperan');
    other.requestFocus();
    await wait(10);
    expect(log, ['baja $url', 'corta']);
    expect(sideConnections, isEmpty);

    // Terminada, deja de contar como conexión.
    play.requestFocus();
    await wait(3020);
    finished.complete();
    await wait(10);
    expect(sideConnections, isEmpty);

    // Al dejar la app también se corta.
    ahead.didChangeAppLifecycleState(AppLifecycleState.inactive);
    expect(log.last, 'corta');
    ahead.dispose();
    play.dispose();
    other.dispose();
  });

  test('cuándo no se pide nada', () async {
    expect(await IndexAhead.allowed(url), isTrue);

    IndexAhead.isTv = () => false;
    expect(await IndexAhead.allowed(url), isFalse, reason: 'fuera de la TV');
    IndexAhead.isTv = () => true;

    PlayerState.isPlayerActive = true;
    expect(await IndexAhead.allowed(url), isFalse, reason: 'algo sonando o en ventana');
    PlayerState.isPlayerActive = false;

    CastEvents.sessionActive = true;
    expect(await IndexAhead.allowed(url), isFalse, reason: 'recibiendo un envío');
    CastEvents.sessionActive = false;

    sideConnections['guía'] = 'x';
    expect(await IndexAhead.allowed(url), isFalse, reason: 'vista previa de la guía');
    sideConnections.clear();

    ConnectivityHelper.debugIsCellularOnly = () async => true;
    expect(await IndexAhead.allowed(url), isFalse, reason: 'datos móviles');
    ConnectivityHelper.debugIsCellularOnly = () async => false;

    QuickOpen.refused();
    expect(await IndexAhead.allowed(url), isFalse, reason: 'rechazo reciente');
    await QuickOpen.stop();
    expect(await IndexAhead.allowed(url), isTrue);

    for (final (key, value) in [
      ('index_ahead', false),
      ('external_player_default', true),
    ]) {
      downloads.install(prefs: {...on, key: value});
      expect(await IndexAhead.allowed(url), isFalse, reason: key);
    }
    downloads.install(prefs: on);
    expect(await IndexAhead.allowed(url), isTrue);
  });

  test('con una descarga en marcha, tampoco', () async {
    await downloads.db.into(downloads.db.downloads).insert(DownloadsCompanion.insert(
        contentId: '1', contentType: 'vod', title: 't', addedAt: 0, playlistId: 'p',
        status: const Value('downloading')));
    expect(await IndexAhead.allowed(url), isFalse);
  });

  testWidgets('de fábrica viene apagado: en la ficha no se pide nada', (t) async {
    downloads.install();
    final play = FocusNode();
    final ahead = IndexAhead(play, () => url);
    await t.pumpWidget(Focus(focusNode: play, child: const SizedBox()));
    play.requestFocus();
    await t.pump();
    await t.pump(const Duration(seconds: 10));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    expect(log, isEmpty);
    expect(sideConnections, isEmpty);
    ahead.dispose();
    play.dispose();
  });

  test('solo si el panel declara dos conexiones o más', () async {
    await downloads.account('una', 1, host: 'una');
    await downloads.account('cero', 0, host: 'cero');
    await downloads.account('tres', 3, host: 'tres');
    Future<bool> at(String host) => IndexAhead.allowed('http://$host/movie/u/p/1.mp4');
    expect(await at('tres'), isTrue);
    expect(await at('una'), isFalse);
    expect(await at('cero'), isFalse, reason: 'no lo dice');
    expect(await at('m3u'), isFalse, reason: 'no se sabe');
    expect(await IndexAhead.allowed('http://panel/movie/otro/p/1.mp4'), isFalse,
        reason: 'otra cuenta del mismo panel');
  });
}
