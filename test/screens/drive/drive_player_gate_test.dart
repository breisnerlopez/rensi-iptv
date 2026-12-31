import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:media_kit/media_kit.dart'
    show SubtitleTrack, Tracks, VideoTrack;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/drive/drive_library_connect_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_library_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_player_host.dart';
import 'package:rensi_iptv/screens/playlist_access_gate.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_endpoints.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_source.dart';
import 'package:rensi_iptv/services/drive/drive_stream_proxy.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';
import 'package:rensi_iptv/services/playlist_service.dart';

import '../../design/design_harness.dart';
import '../../helpers/test_database.dart';
import '../../services/drive/drive_test_support.dart';
import 'memory_stores.dart';

class _FakeProxy implements DriveStreamProxy {
  final failures = StreamController<DriveStreamError>.broadcast();
  @override
  Stream<DriveStreamError> get errors => failures.stream;
  @override
  String urlFor(String id, String name, {bool byLink = false}) =>
      'http://127.0.0.1:1/x/$id/$name';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ContentItem _episode(int n) => ContentItem(
      '${DriveLink('e$n', 'Faro S01E0$n.mkv')}',
      'Faro S01E0$n',
      '',
      ContentType.series,
      season: 1,
      seriesId: 'drive:serie:faro',
    );

void main() {
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late DriveService service;
  late _FakeProxy proxy;
  late MemoryIndexStore index;
  late AppDatabase db;
  late List<(ContentItem, List<ContentItem>?)> opened;

  setUpAll(loadDesignFonts);

  setUp(() async {
    resetDriveStorage();
    PlaylistService.invalidateCache();
    await GetIt.instance.reset();
    db = createTestDatabase();
    GetIt.instance.registerSingleton<AppDatabase>(db);
    drive = FakeGoogleDrive();
    auth = fakeAuth(drive);
    index = MemoryIndexStore();
    service = DriveService(
      auth: auth,
      library: DriveLibrary(
          auth: auth, store: index, retryDelay: Duration.zero,
          tmdbDelay: Duration.zero,
          tmdb: (t, {year, required mediaType}) async => const []),
      sync: DriveSync(auth: auth, store: MemorySyncStore()),
    );
    DriveService.debugInstance = service;
    proxy = _FakeProxy();
    DrivePlayerGate.proxy = (_) async => proxy;
    opened = [];
    PlayerState.subtitles = [];
  });

  tearDown(() async {
    service.scheduler.stop();
    DriveService.debugInstance = null;
    AppState.currentPlaylist = null;
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  Future<void> show(WidgetTester tester, Widget screen,
      {Size surface = tvSurface}) async {
    await pumpDesign(tester, screen, surface: surface, raw: true);
    await settle(tester);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 10));
    expect(tester.takeException(), isNull);
  }

  Widget gate(ContentItem item, List<ContentItem>? queue) => DrivePlayerGate(
        item: item,
        queue: queue,
        builder: (item, queue) {
          opened.add((item, queue));
          return const Focus(autofocus: true, child: SizedBox.expand());
        },
      );

  testWidgets('lo que no es de Drive pasa tal cual y a la primera',
      (tester) async {
    final item = ContentItem('http://x/1.mkv', 'A', '', ContentType.vod);
    await pumpDesign(tester, gate(item, [item]), raw: true);
    expect(identical(opened.first.$1, item), isTrue);
    expect(opened.first.$2, [item]);
  });

  testWidgets('la cola llega con dirección local y el id del historial',
      (tester) async {
    await connect(drive, auth, DriveGrant.library);
    await service.refresh();
    final queue = [_episode(1), _episode(2)];
    await show(tester, gate(queue[1], queue));
    final (item, items) = opened.last;
    expect(item.url, 'http://127.0.0.1:1/x/e2/Faro S01E02.mkv');
    expect(item.id, queue[1].id, reason: 'la ficha sigue reconociéndolo');
    expect(item.m3uItem!.id, 'drive:e2');
    expect((item.season, item.seriesId), (1, 'drive:serie:faro'));
    expect(items!.map((i) => i.m3uItem!.id), ['drive:e1', 'drive:e2']);
    expect(queue[1].url, startsWith('gdrive://'),
        reason: 'el original no se toca');
    await finish(tester);
  });

  testWidgets('sin permiso lo dice y deja reconectar ahí mismo',
      (tester) async {
    await connect(drive, auth, DriveGrant.library);
    await service.refresh();
    drive
      ..expireAccess()
      ..revokeAll();
    await auth.save(
        DriveGrant.library,
        (await auth.tokens(DriveGrant.library))!
            .copyWith(expiresAt: DateTime(2000)));
    await show(tester, gate(_episode(1), null));
    expect(opened, isEmpty);
    expect(find.textContaining('El permiso caducó'), findsOneWidget);
    await press(tester, LogicalKeyboardKey.select);
    await settle(tester);
    expect(find.byType(DriveLibraryConnectScreen), findsOneWidget);
    await finish(tester);
  });

  testWidgets('cuota y archivo borrado se explican sobre el vídeo',
      (tester) async {
    await connect(drive, auth, DriveGrant.library);
    await service.refresh();
    await show(tester, gate(_episode(1), null));
    proxy.failures.add(
        const DriveStreamError('e1', DriveError.downloadQuota));
    await settle(tester);
    expect(find.textContaining('exceso de visitas'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
    proxy.failures.add(const DriveStreamError('e1', DriveError.notFound));
    await settle(tester);
    expect(find.textContaining('se movió o se borró'), findsOneWidget);
    await finish(tester);
  });

  testWidgets('los subtítulos que acompañan al vídeo se cargan solos',
      (tester) async {
    await connect(drive, auth, DriveGrant.library);
    await service.refresh();
    index.data = (
      drive.now(),
      const [
        DriveVideo(
          id: 'e1',
          fileName: 'Faro S01E01.mkv',
          title: 'Faro',
          season: 1,
          episode: 1,
          subtitles: [DriveSubtitle('s1', 'Faro S01E01.es.srt')],
        ),
      ]
    );
    final loaded = <String>[];
    final sub = EventBus()
        .on<String>('load_external_subtitle_uri')
        .listen(loaded.add);
    addTearDown(sub.cancel);
    await show(tester, gate(_episode(1), null));
    EventBus().emit('player_tracks', const Tracks(
        video: [VideoTrack('1', null, null)],
        subtitle: [SubtitleTrack('no', null, null)]));
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 3));
    expect(loaded, ['http://127.0.0.1:1/x/s1/Faro S01E01.es.srt']);
    await finish(tester);
  });

  testWidgets('abrir la lista sin catálogo lleva a conectar; con él, al Inicio',
      (tester) async {
    service.library.onIndexed = DriveSource.publish;
    final list = await DriveSource.ensure();
    await show(
      tester,
      PlaylistAccessGate(
          playlist: list, builder: (_) => const Text('INICIO')),
    );
    expect(find.byType(DriveLibraryScreen), findsOneWidget);
    expect(find.text('INICIO'), findsNothing);

    await connect(drive, auth, DriveGrant.library);
    await service.refresh();
    drive
      ..addFolder('cine', 'Cine')
      ..add(FakeFile(
          id: 'm', name: 'Faro (2020).mkv', parents: const ['cine']));
    // Sin esperarla: las pausas entre títulos necesitan que avance el reloj.
    unawaited(service.library
        .setFolders(const [DriveFolderRef('cine', 'Cine')]));
    await settle(tester);
    expect(find.text('INICIO'), findsOneWidget);
    await finish(tester);
  });

  for (final (name, surface) in [
    ('TV', tvSurface),
    ('teléfono', phoneSurface),
  ]) {
    testWidgets('$name · añadir lista: Google Drive es una opción más',
        (tester) async {
      await show(tester, const PlaylistTypeScreen(), surface: surface);
      final card = find.byKey(const ValueKey('f:tipo:drive'));
      expect(card, findsOneWidget);
      expect(tester.takeException(), isNull);
      if (surface == tvSurface) {
        await press(tester, LogicalKeyboardKey.arrowRight);
        await press(tester, LogicalKeyboardKey.arrowRight);
        await press(tester, LogicalKeyboardKey.select);
      } else {
        await tester.ensureVisible(card);
        await tester.tap(card);
      }
      await settle(tester);
      expect(find.byType(DriveLibraryScreen), findsOneWidget);
      await finish(tester);
    });
  }

  testWidgets('sin identificadores de Google la opción no aparece',
      (tester) async {
    DriveService.debugInstance = DriveService(
        auth: fakeAuth(drive, config: const DriveConfig()),
        sync: DriveSync(auth: auth, store: MemorySyncStore()));
    await show(tester, const PlaylistTypeScreen());
    expect(find.byKey(const ValueKey('f:tipo:drive')), findsNothing);
    expect(find.byKey(const ValueKey('f:tipo:m3u')), findsOneWidget);
    await finish(tester);
  });

  test('la lista de reproducción de Drive no se confunde con otra', () {
    final p = Playlist(
        id: 'otra',
        name: 'Google Drive',
        type: PlaylistType.m3u,
        createdAt: DateTime(2026));
    expect(DriveLink.isSource(p), isFalse);
  });
}
