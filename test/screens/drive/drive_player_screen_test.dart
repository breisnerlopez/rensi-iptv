import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart'
    show SubtitleTrack, Tracks, VideoTrack;
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/drive/drive_player_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/drive/drive_auth.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/drive/drive_stream_proxy.dart';
import 'package:rensi_iptv/services/drive/drive_sync.dart';
import 'package:rensi_iptv/services/drive/drive_tokens.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/services/player_state.dart';

import '../../design/design_harness.dart';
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

/// Hace lo que el reproductor real: apunta la lista activa al cerrarse, que es
/// donde guarda la última posición.
class _Player extends StatefulWidget {
  const _Player({required this.onDispose});
  final void Function(String? playlistId) onDispose;
  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  @override
  void dispose() {
    widget.onDispose(AppState.currentPlaylist?.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => const Focus(
        autofocus: true,
        child: SizedBox.expand(),
      );
}

const _video = DriveVideo(
  id: 'v1',
  fileName: 'Faro (2020).mkv',
  size: 10,
  title: 'Faro',
  subtitles: [
    DriveSubtitle('s-en', 'Faro (2020).en.srt'),
    DriveSubtitle('s-es', 'Faro (2020).es.srt'),
  ],
);

void main() {
  late FakeGoogleDrive drive;
  late DriveAuth auth;
  late DriveService service;
  late _FakeProxy proxy;
  late List<String?> savedIn;
  late List<(ContentItem, List<ContentItem>?, int?)> opened;
  final home = Playlist(
    id: 'casa',
    name: 'Casa',
    type: PlaylistType.m3u,
    createdAt: DateTime(2026),
  );

  setUpAll(loadDesignFonts);

  setUp(() async {
    resetDriveStorage();
    drive = FakeGoogleDrive();
    auth = fakeAuth(drive);
    service = DriveService(
      auth: auth,
      library: DriveLibrary(auth: auth, store: MemoryIndexStore()),
      sync: DriveSync(auth: auth, store: MemorySyncStore()),
    );
    await connect(drive, auth, DriveGrant.library);
    await service.refresh();
    proxy = _FakeProxy();
    savedIn = [];
    opened = [];
    AppState.currentPlaylist = home;
    PlayerState.subtitles = [];
  });

  tearDown(() {
    service.scheduler.stop();
    AppState.currentPlaylist = null;
  });

  Future<void> open(
    WidgetTester tester, {
    Future<DriveVideo> Function()? load,
    bool startOver = false,
    Size surface = tvSurface,
  }) async {
    await pumpDesign(
      tester,
      Builder(
        builder: (context) => TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).push<void>(MaterialPageRoute(
            builder: (_) => DrivePlayerScreen(
              service: service,
              load: load ?? () async => _video,
              startOver: startOver,
              startProxy: () async => proxy,
              playerBuilder: (item, queue, start) {
                opened.add((item, queue, start));
                return _Player(onDispose: savedIn.add);
              },
            ),
          )),
          child: const Text('abrir'),
        ),
      ),
      surface: surface,
      raw: true,
    );
    await tester.tap(find.text('abrir'));
    await tester.pumpAndSettle();
  }

  testWidgets('el progreso se guarda en Drive y la lista activa vuelve',
      (tester) async {
    await open(tester);
    final (item, queue, start) = opened.last;
    expect(item.id, 'http://127.0.0.1:1/x/v1/Faro (2020).mkv');
    expect(item.m3uItem!.id, 'drive:v1');
    expect(queue, isNull);
    expect(start, isNull);
    expect(AppState.currentPlaylist?.id, '__drive__');

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(savedIn, ['__drive__'],
        reason: 'el reproductor cierra con la lista de Drive aún activa');
    expect(AppState.currentPlaylist, same(home));
  });

  testWidgets('«empezar de cero» no reanuda', (tester) async {
    await open(tester, startOver: true);
    expect(opened.last.$3, 0);
  });

  for (final surface in [tvSurface, phoneSurface]) {
    testWidgets('error al abrir: explica, reintenta y deja salir ($surface)',
        (tester) async {
      var tries = 0;
      await open(tester, surface: surface, load: () async {
        if (tries++ == 0) throw const DriveException(DriveError.notFound);
        return _video;
      });
      expect(find.textContaining('se movió o se borró'), findsOneWidget);
      expect(AppState.currentPlaylist, same(home));
      expect(tester.takeException(), isNull);
      await press(tester, LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(opened, isNotEmpty);
    });
  }

  testWidgets('permiso caducado: lo dice en vez de fallar el reproductor',
      (tester) async {
    await service.disconnect();
    await open(tester);
    expect(find.textContaining('Vuelve a conectar'), findsOneWidget);
    expect(opened, isEmpty);
  });

  testWidgets('la cuota de Google llega como aviso con su nombre',
      (tester) async {
    await open(tester);
    proxy.failures.add(const DriveStreamError('v1', DriveError.downloadQuota));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('exceso de visitas'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  group('subtítulos junto al archivo', () {
    late List<String> loaded;
    late List<SubtitleTrack> chosen;
    late List<StreamSubscription<void>> subs;
    final tracks = Tracks(video: [
      VideoTrack.auto(),
      const VideoTrack('1', null, null),
    ]);

    setUp(() {
      loaded = [];
      chosen = [];
      subs = [
        EventBus().on<String>('load_external_subtitle_uri').listen((u) {
          loaded.add(u);
          PlayerState.subtitles = [
            ...PlayerState.subtitles,
            SubtitleTrack('${10 + loaded.length}', null, null),
          ];
        }),
        EventBus().on<SubtitleTrack>('subtitle_track_changed').listen((t) {
          chosen.add(t);
          // Como el reproductor: elegir una pista cambia la preferencia.
          unawaited(UserPreferences.setSubtitleTrack(t.language ?? 'null'));
        }),
      ];
    });
    tearDown(() {
      for (final s in subs) {
        s.cancel();
      }
    });

    testWidgets('se cargan una vez, el del idioma preferido se activa y la '
        'preferencia no cambia', (tester) async {
      await UserPreferences.setSubtitleTrack('es');
      await open(tester);
      EventBus().emit('player_tracks', const Tracks());
      await tester.pump(const Duration(seconds: 3));
      expect(loaded, isEmpty, reason: 'aún no hay archivo abierto');
      EventBus().emit('player_tracks', tracks);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(loaded.map((u) => u.split('/')[4]), ['s-en', 's-es']);
      expect(chosen.single.id, '12');
      expect(await UserPreferences.getSubtitleTrack(), 'es');
      EventBus().emit('player_tracks', tracks);
      await tester.pump(const Duration(seconds: 3));
      expect(loaded, hasLength(2));
    });

    testWidgets('si la persona los apagó, se ofrecen sin activarse',
        (tester) async {
      await UserPreferences.setSubtitleTrack('off');
      await open(tester);
      EventBus().emit('player_tracks', tracks);
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(loaded, hasLength(2));
      expect(chosen, isEmpty);
    });
  });
}
