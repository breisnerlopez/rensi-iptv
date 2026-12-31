import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';
import 'package:rensi_iptv/services/discovery/discovery_storage.dart';
import 'package:rensi_iptv/services/discovery/discovery_tmdb.dart';
import 'package:rensi_iptv/widgets/discovery/discovery_rails.dart';

import '../design/design_harness.dart';
import '../helpers/test_database.dart';
import '../services/discovery/discovery_harness.dart' show FakeNotifier, xtream;

/// Servicio con las listas puestas a mano: aquí se prueba la interfaz.
class _Stub extends DiscoveryService {
  _Stub(AppDatabase db, {bool tv = false})
      : super(
          database: db,
          storage: MemoryDiscoveryStorage(),
          notifier: FakeNotifier(),
          tmdb: DiscoveryTmdb(
              storage: MemoryDiscoveryStorage(), credential: () async => null),
          playlists: () async => [],
          isTelevision: () => tv,
        );
  List<UpNextItem> next = [];
  List<NewEpisodesItem> fresh = [];
  List<BecauseRow> why = [];
  RelatedTitles related = RelatedTitles.none;
  bool offer = false;
  final List<String> calls = [];

  @override
  List<UpNextItem> get upNext => next;
  @override
  List<NewEpisodesItem> get newEpisodes => fresh;
  @override
  List<BecauseRow> get because => why;
  @override
  bool get canOfferNotifications => offer;
  @override
  Future<void> loadBecause(Locale locale) async => calls.add('because');
  @override
  Future<void> dismiss(UpNextItem item) async {
    calls.add('dismiss ${item.title}');
    next = [for (final i in next) if (i != item) i];
    notifyListeners();
  }

  @override
  Future<void> undoDismiss(UpNextItem item) async =>
      calls.add('undo ${item.title}');
  @override
  Future<bool> setNotifications(bool on) async {
    offer = false;
    calls.add('notify');
    notifyListeners();
    return true;
  }

  @override
  Future<RelatedTitles> relatedTo({
    required String playlistId,
    required String id,
    required bool series,
    required Locale locale,
    int? tmdbId,
    int max = 20,
  }) async {
    calls.add('related $playlistId $id');
    return related;
  }
}

void main() {
  late AppDatabase db;
  late _Stub s;
  final p1 = xtream('p1');
  final at = DateTime(2026, 6);

  setUpAll(loadDesignFonts);
  setUp(() {
    db = createTestDatabase();
    s = _Stub(db);
    AppState.currentPlaylist = p1;
  });
  tearDown(() async {
    RensiToast.hide();
    AppState.currentPlaylist = null;
    s.dispose();
    await db.close();
  });

  SeriesVersion version(String id, String title, {Playlist? p}) =>
      SeriesVersion(
          playlist: p ?? p1, id: id, name: title, title: title, sortName: id);

  SeriesWork work(SeriesVersion v) => SeriesWork(versions: [v], episodes: const {}, states: const {});

  UpNextItem next(String title,
      {UpNextAction kind = UpNextAction.next, int season = 1, int number = 4}) {
    final v = version(title, title);
    return UpNextItem(
      kind: kind,
      work: work(v),
      version: v,
      episode: kind == UpNextAction.open
          ? null
          : SourceEpisode(
              version: v,
              streamId: '$title-$number',
              season: season,
              number: number,
              title: 'Episodio'),
      last: (1, 3),
      lastActivity: at,
      remaining: 2,
      state: kind == UpNextAction.resume
          ? EpisodeEvidence.local(
              position: const Duration(minutes: 20),
              total: const Duration(minutes: 50),
              at: at)
          : null,
    );
  }

  NewEpisodesItem fresh(String title, List<EpisodeKey> eps) {
    final v = version(title, title);
    return NewEpisodesItem(
        work: work(v), version: v, episodes: eps, detectedAt: at);
  }

  CatalogEntry entry(String title) => CatalogEntry(
      playlist: p1, id: title, rawName: title, title: title, image: '');

  String? focused() {
    String? t;
    FocusManager.instance.primaryFocus?.context
        ?.visitAncestorElements((e) {
      final w = e.widget;
      if (w is RensiLandscapeCard) t = w.title;
      if (w is RensiPosterCard) t = w.title;
      return t == null;
    });
    return t;
  }

  Widget home() => ListView(children: [
        Align(
            alignment: Alignment.centerLeft,
            child: RensiButton(
                label: 'Arriba', autofocus: true, onPressed: () {})),
        UpNextRail(service: s),
        NewEpisodesRail(service: s),
        BecauseRails(service: s),
      ]);

  for (final (name, surface) in [
    ('TV', tvSurface),
    ('teléfono', phoneSurface),
    ('tableta', tabletSurface),
  ]) {
    testWidgets('$name: filas con contenido, sin desbordes', (t) async {
      s
        ..next = [
          next('Dark'),
          next('Una serie con un nombre larguísimo que no cabe en la tarjeta',
              season: 2, number: 1),
          next('A medias', kind: UpNextAction.resume, number: 3),
          next('Sin episodios', kind: UpNextAction.open),
        ]
        ..fresh = [
          fresh('Nueva', [(1, 5)]),
          fresh('Varias', [(1, 5), (1, 6)]),
          fresh('Avisada', []),
        ]
        ..why = [
          BecauseRow(seed: 'El último faro', id: 'm:1', items: [
            for (var i = 0; i < 6; i++) entry('Película $i'),
          ]),
        ];
      await pumpDesign(t, home(), surface: surface);
      expect(find.text('Siguiente por ver'), findsOneWidget);
      expect(find.text('Siguiente · T1 E4'), findsOneWidget);
      expect(find.text('Nuevos episodios'), findsOneWidget);
      expect(find.text('Nuevo · T1 E5'), findsOneWidget);
      if (surface == tabletSurface) {
        expect(find.text('Nueva temporada · T2 E1'), findsOneWidget);
        expect(find.text('Porque viste El último faro'), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('la que está en «Seguir viendo» no se repite', (t) async {
    s.next = [next('Dark'), next('A medias', kind: UpNextAction.resume)];
    await pumpDesign(t, home(), surface: tabletSurface);
    expect(find.byType(UpNextCard), findsOneWidget);
    expect(find.text('Dark'), findsWidgets);
    expect(find.text('A medias'), findsNothing);
  });

  testWidgets('sin nada no ocupan, y aparecen solas al haber', (t) async {
    await pumpDesign(t, home());
    expect(find.byType(RensiCarousel), findsNothing);
    expect(t.getSize(find.byType(UpNextRail)).height, 0);
    s.next = [next('Dark')];
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    s.notifyListeners();
    await t.pump();
    expect(find.byType(UpNextCard), findsOneWidget);
    expect(find.text('Arriba'), findsOneWidget);
    expect(focused(), isNull, reason: 'no roba el foco');
  });

  testWidgets('TV: cruceta, menú con OK largo, ATRÁS y quitar', (t) async {
    s
      ..next = [next('Uno'), next('Dos')]
      ..fresh = [fresh('Nueva', [(1, 5)])];
    await pumpDesign(t, home());
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'Uno');
    await press(t, LogicalKeyboardKey.arrowRight);
    expect(focused(), 'Dos');
    await press(t, LogicalKeyboardKey.arrowDown);
    expect(focused(), 'Nueva');
    await press(t, LogicalKeyboardKey.arrowUp);
    expect(focused(), 'Dos', reason: 'recuerda dónde estaba');

    Future<void> longOk() async {
      await t.sendKeyDownEvent(LogicalKeyboardKey.select);
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.sendKeyRepeatEvent(LogicalKeyboardKey.select);
      }
      await t.sendKeyUpEvent(LogicalKeyboardKey.select);
      await t.pump(const Duration(milliseconds: 400));
    }

    await longOk();
    expect(find.text('Quitar de esta fila'), findsOneWidget);
    await press(t, LogicalKeyboardKey.escape);
    if (find.text('Quitar de esta fila').evaluate().isNotEmpty) {
      await t.binding.handlePopRoute();
      await t.pump(const Duration(milliseconds: 400));
    }
    expect(find.text('Quitar de esta fila'), findsNothing);
    expect(focused(), 'Dos');

    await longOk();
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.arrowDown);
    await press(t, LogicalKeyboardKey.select);
    expect(s.calls, contains('dismiss Dos'));
    expect(find.text('Dos: quitada de la fila'), findsOneWidget);
    expect(find.text('Deshacer'), findsNothing);
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('móvil: quitar con Deshacer, y «Avisarme» una vez', (t) async {
    s
      ..next = [next('Uno')]
      ..fresh = [fresh('Nueva', [(1, 5)])]
      ..offer = true;
    await pumpDesign(t, home(), surface: phoneSurface);
    await t.tap(find.text('Avisarme'));
    await t.pump(const Duration(milliseconds: 300));
    expect(s.calls, contains('notify'));
    expect(find.text('Avisarme'), findsNothing);
    expect(find.text('Nuevos episodios'), findsOneWidget);
    RensiToast.hide();

    await t.longPress(find.byType(UpNextCard));
    await t.pumpAndSettle();
    await t.tap(find.text('Quitar de esta fila'));
    await t.pumpAndSettle();
    await t.tap(find.text('Deshacer'));
    expect(s.calls, contains('undo Uno'));
    await t.pump(const Duration(seconds: 10));
  });

  testWidgets('ficha: saga y similares; el respaldo solo si no hay', (t) async {
    s.related = RelatedTitles(
      saga: [entry('Segunda parte')],
      sagaName: 'Colección Faro',
      sagaTotal: 4,
      similar: [entry('Parecida')],
    );
    Widget page() => ListView(children: [
          RelatedRails(
              key: UniqueKey(),
              id: 'm1',
              series: false,
              service: s,
              fallback: const Text('De la misma categoría')),
        ]);
    await pumpDesign(t, page());
    await t.pump();
    expect(find.text('Colección Faro'), findsOneWidget);
    expect(find.text('2 de 4 en tu biblioteca'), findsOneWidget);
    expect(find.text('Similares en tu biblioteca'), findsOneWidget);
    expect(find.text('De la misma categoría'), findsNothing);
    expect(s.calls, ['related p1 m1']);

    s.related = RelatedTitles.none;
    await pumpDesign(t, page());
    await t.pump();
    expect(find.text('De la misma categoría'), findsOneWidget);
    expect(find.byType(RensiCarousel), findsNothing);
  });
}
