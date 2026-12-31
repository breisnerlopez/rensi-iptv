// Entrypoint del RECEPTOR Android TV (arquitectura D, feat/cast-second-screen).
//
// La misma app Flutter, arrancada con `-t lib/main_tv.dart`, se comporta como
// el televisor: anuncia el servicio por mDNS, muestra nombre + PIN, y cuando el
// móvil envía un LOAD reproduce el canal con el PlayerWidget/media_kit real.
// No usa Cast Connect → funciona por sideload (sin Google Play).
//
// Empaquetado real de TV: añadir un flavor `tv` con manifest leanback
// (LEANBACK_LAUNCHER, uses-feature leanback, banner). Para el PoC/captura basta
// `flutter run -t lib/main_tv.dart`.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' hide PlayerState, Playlist;

import 'design/design.dart';
import 'l10n/app_localizations.dart';
import 'models/content_type.dart';
import 'models/live_stream.dart';
import 'models/playlist_content_model.dart';
import 'models/playlist_model.dart';
import 'qa/qa_mode.dart';
import 'qa/qa_runtime.dart';
import 'services/account_services.dart';
import 'services/app_navigator.dart';
import 'services/app_state.dart';
import 'services/backup/auto_backup.dart';
import 'services/cast/tv_receiver_service.dart';
import 'services/service_locator.dart';
import 'utils/app_themes.dart';
import 'utils/responsive_helper.dart';
import 'widgets/player_widget.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // TODO(cast): el receptor real debe instalar los mismos error-guards de
  // main.dart (scrubbing de credenciales en logs/ErrorWidget) — R3. Requiere
  // exponer installErrorGuards() como API pública (hoy es @visibleForTesting).
  await ResponsiveHelper.initTelevisionFlag();
  await setupServiceLocator();
  // Abre la misma base de datos que main.dart: también aquí, antes de nada.
  await AutoBackup.onAppStart();
  await RensiDisplay.instance.load();
  MediaKit.ensureInitialized();
  startAccountServices();
  if (kRensiQa) unawaited(QaRuntime.instance.start());
  runApp(const RensiTvReceiverApp());
}

class RensiTvReceiverApp extends StatelessWidget {
  const RensiTvReceiverApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Rensi TV',
        navigatorKey: appNavigatorKey,
        theme: AppThemes.darkTheme,
        debugShowCheckedModeBanner: false,
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const TvReceiverScreen(),
      );
}

class TvReceiverScreen extends StatefulWidget {
  const TvReceiverScreen({super.key});
  @override
  State<TvReceiverScreen> createState() => _TvReceiverScreenState();
}

class _TvReceiverScreenState extends State<TvReceiverScreen> {
  final _receiver = TvReceiverService(deviceName: 'Rensi TV');
  ContentItem? _playing;
  int _port = 0;
  StreamSubscription<CastLoadRequest>? _loadSub;

  // Para captura de PoC: reproducir de inmediato una URL pasada por dart-define.
  static const _autoplayUrl = String.fromEnvironment('AUTOPLAY_URL');
  static const _autoplayId =
      String.fromEnvironment('AUTOPLAY_ID', defaultValue: 'poc');

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    try {
      _port = await _receiver.start(); // servidor + anuncio mDNS
    } catch (_) {
      _port = await _receiver.start(advertise: false);
    }
    _loadSub = _receiver.onLoad.listen((req) => _play(req.mediaUrl, req.channelId, req.title));
    if (_autoplayUrl.isNotEmpty) {
      _play(_autoplayUrl, _autoplayId, 'Canal $_autoplayId');
    }
    if (mounted) setState(() {});
  }

  void _play(String url, String id, String title) {
    AppState.currentPlaylist ??= Playlist(
        id: 'tv', name: 'TV', type: PlaylistType.m3u, createdAt: DateTime(2026, 1, 1));
    final item = ContentItem(url, title, '', ContentType.liveStream,
        liveStream: LiveStream(
            streamId: id,
            name: title,
            streamIcon: '',
            categoryId: 'c',
            epgChannelId: 'e',
            playlistId: 'tv'));
    setState(() => _playing = item);
  }

  @override
  void dispose() {
    _loadSub?.cancel();
    _receiver.stop();
    _receiver.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_playing != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: PlayerWidget(contentItem: _playing!, queue: [_playing!]),
      );
    }
    return RensiScreen(
      child: Builder(builder: (context) {
        final c = RensiColors.of(context);
        final t = RensiType.of(context);
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Rensi TV', style: t.display),
              const SizedBox(height: RensiSpace.s3),
              Text('Listo para recibir contenido desde tu móvil',
                  style: t.bodyLarge.copyWith(color: c.text2)),
              const SizedBox(height: RensiSpace.s6),
              Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: RensiSpace.s6, vertical: RensiSpace.s5),
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: RensiRadius.containerAll,
                  border: Border.all(color: c.hairline2),
                ),
                child: Column(
                  children: [
                    Text('Código de emparejamiento',
                        style: t.label.copyWith(color: c.text2)),
                    const SizedBox(height: RensiSpace.s2),
                    // Cifras: siempre la fuente de interfaz.
                    Text(_receiver.pin,
                        style: t.heading.weight(700).copyWith(
                            // Se lee desde el otro lado de la sala.
                            fontSize: 48, height: 1.1, letterSpacing: 10)),
                  ],
                ),
              ),
              const SizedBox(height: RensiSpace.s5),
              Text(
                  _port == 0
                      ? 'Iniciando…'
                      : 'Descubrible en la red · puerto $_port',
                  style: t.label.copyWith(color: c.text3)),
            ],
          ),
        );
      }),
    );
  }
}
