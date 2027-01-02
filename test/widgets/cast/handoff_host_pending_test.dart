// El cableado de los traspasos que aún no reproducen en el anfitrión de
// verdad: la pregunta del PIN y la pantalla abierta sin sonar se quitan solas
// al caducar, al retirarlas por su id y con «suéltalo»; después no arranca
// nada.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/utils/app_themes.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/widgets/cast/handoff_host.dart';

import '../../integration/harness.dart';

class _Catalog extends HandoffCatalog {
  _Catalog(this.list, this.items);
  final Playlist list;
  final List<M3uItem> items;
  @override
  Playlist? get active => list;
  @override
  Future<List<Playlist>> playlists() async => [list];
  @override
  List<M3uItem> get m3uItems => items;
}

String _key(String url) => url.hashCode.abs().toString().padLeft(43, '0');

void main() {
  late GlobalKey<NavigatorState> nav;
  late AppHandoffHost host;
  final list = Playlist(
      id: 'm',
      name: 'Lista',
      type: PlaylistType.m3u,
      createdAt: DateTime(2026),
      url: 'http://lista.example/l.m3u');
  final parental = ParentalService.instance;
  final box = AppHandoffHost.box;

  M3uItem movie(String category) => M3uItem(
      id: 'p1',
      playlistId: 'm',
      url: 'http://lista.example/peli.mkv',
      contentType: ContentType.vod,
      name: 'Peli',
      categoryId: category);

  HandoffRef ref() => HandoffRef(
          contentType: 'vod', title: 'Peli', source: handoffSourceOf(list))
      .withUrlKey(_key('http://lista.example/peli.mkv'));

  setUp(() async {
    await setUpHarness();
    nav = GlobalKey();
    PlayerState.isPlayerActive = false;
    box.life = const Duration(milliseconds: 700);
  });
  tearDown(() async {
    box
      ..cancelAny()
      ..life = const Duration(seconds: 75);
    PlayerState.isPlayerActive = false;
    await tearDownHarness();
  });

  Future<void> boot(WidgetTester t, String category) async {
    host = AppHandoffHost(
        navigator: () => nav.currentState,
        catalog: _Catalog(list, [movie(category)]),
        screenBuilder: (_, __) => const Scaffold(body: Text('REPRODUCTOR')));
    await t.pumpWidget(MaterialApp(
        navigatorKey: nav,
        theme: AppThemes.darkTheme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(body: Text('INICIO'))));
  }

  Future<void> idle(WidgetTester t, [int rounds = 20]) async {
    for (var i = 0; i < rounds; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      await t.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> until(WidgetTester t, bool Function() ok, String why) async {
    for (var i = 0; i < 200 && !ok(); i++) {
      await idle(t, 1);
    }
    expect(ok(), isTrue, reason: why);
  }

  Future<String> open(WidgetTester t) async => (await t.runAsync(
      () => host.open(ref(), posMs: 0, urlKey: _key, from: '')))!;

  Future<void> lockCategory(WidgetTester t) async {
    await t.runAsync(() async {
      await UserPreferences.setLockedCategories(['adultos']);
      await parental.setPin('4321');
    });
    parental.relock();
  }

  testWidgets('la pregunta del PIN caduca sola: se quita de la pantalla y ya '
      'no arranca nada', (t) async {
    await lockCategory(t);
    await boot(t, 'adultos');
    expect(await open(t), HandoffCode.parental);
    await until(t, () => nav.currentState!.canPop(), 'pregunta en pantalla');
    final pending = AppHandoffHost.pending.value!;
    expect(pending.asksPin, isTrue);
    expect(pending.title, 'Peli');
    expect(pending.deadline.isAfter(DateTime.now()), isTrue);

    await until(t, () => box.current == null, 'caduca');
    await idle(t);
    expect(nav.currentState!.canPop(), isFalse);
    expect(AppHandoffHost.pending.value, isNull);
    expect(find.text('REPRODUCTOR'), findsNothing);
    expect(find.text('INICIO'), findsOneWidget);
    await t.runAsync(parental.clearPin);
  });

  testWidgets('retirarla por su id quita ESA pregunta; con otro id no pasa '
      'nada', (t) async {
    await lockCategory(t);
    box.life = const Duration(seconds: 75);
    await boot(t, 'adultos');
    expect(await open(t), HandoffCode.parental);
    await until(t, () => nav.currentState!.canPop(), 'pregunta en pantalla');
    expect(await host.cancelPending('otro'), isFalse);
    await idle(t, 5);
    expect(nav.currentState!.canPop(), isTrue);
    expect(await host.cancelPending(host.pendingHandoff!.id), isTrue);
    await idle(t);
    expect(nav.currentState!.canPop(), isFalse);
    expect(find.text('REPRODUCTOR'), findsNothing);
    await t.runAsync(parental.clearPin);
  });

  testWidgets('abierto sin llegar a sonar (app en segundo plano): su pantalla '
      'se retira al caducar', (t) async {
    await boot(t, 'normal');
    expect(await open(t), HandoffCode.opened);
    await until(t, () => find.text('REPRODUCTOR').evaluate().isNotEmpty,
        'pantalla abierta');
    expect(AppHandoffHost.pending.value!.asksPin, isFalse);
    await until(t, () => box.current == null, 'caduca');
    await idle(t);
    expect(find.text('REPRODUCTOR'), findsNothing);
    expect(find.text('INICIO'), findsOneWidget);
  });

  testWidgets('abierto sin sonar: «suéltalo» (player.release) lo retira',
      (t) async {
    box.life = const Duration(seconds: 75);
    await boot(t, 'normal');
    expect(await open(t), HandoffCode.opened);
    await until(t, () => find.text('REPRODUCTOR').evaluate().isNotEmpty,
        'pantalla abierta');
    await t.runAsync(() => host.release());
    await idle(t);
    expect(find.text('REPRODUCTOR'), findsNothing);
    expect(box.current, isNull);
  });

  testWidgets('si llega a sonar, deja de esperar y su pantalla se queda',
      (t) async {
    await boot(t, 'normal');
    expect(await open(t), HandoffCode.opened);
    await until(t, () => find.text('REPRODUCTOR').evaluate().isNotEmpty,
        'pantalla abierta');
    PlayerState.isPlayerActive = true;
    await until(t, () => box.current == null, 'resuelto');
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 900)));
    await idle(t);
    expect(find.text('REPRODUCTOR'), findsOneWidget);
  });
}
