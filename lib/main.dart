import 'dart:async';
import 'package:rensi_iptv/services/assistant/assistant_presets.dart';
import 'dart:ui' show PlatformDispatcher;
import 'package:rensi_iptv/playback/live_relay/hls_switch.dart';
import 'package:rensi_iptv/playback/timeshift/live_shift_session.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/diagnostics/glyph_guard.dart';
import 'package:rensi_iptv/services/backup/auto_backup.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/input/key_bindings.dart';
import 'package:rensi_iptv/input/remote_key_interceptor.dart';
import 'package:rensi_iptv/screens/assistant/assistant_runtime.dart';
import 'package:rensi_iptv/screens/assistant/assistant_screen.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/settings/settings_app_frame.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/services/dvr/recording_gate.dart';
import 'package:rensi_iptv/widgets/recording/recording_bridge.dart';
import 'package:rensi_iptv/controllers/companion_tv_host.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/services/download_service.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'controllers/locale_provider.dart';
import 'diagnostics/diagnostics_boot.dart';
import 'design/design.dart';
import 'controllers/theme_provider.dart';
import 'controllers/active_playlist_controller.dart';
import 'controllers/cast_sender_controller.dart';
import 'services/account_services.dart';
import 'navigation/mobile/cast_entry.dart';
import 'navigation/mobile/touch_chrome.dart';
import 'services/app_navigator.dart';
import 'services/open_with_service.dart';
import 'services/epg/epg_startup.dart';
import 'services/tv_home_service.dart';
import 'package:rensi_iptv/repositories/search_repository.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/assistant_search_service.dart';
import 'package:rensi_iptv/widgets/tv_only_checks.dart';
import 'widgets/cast/cast_flow.dart';
import 'widgets/cast/cast_mini_controller.dart';
import 'widgets/cast/handoff_notice.dart';
import 'widgets/cast/tv_receiver_host.dart';
import 'widgets/player/player_app_links.dart';
import 'l10n/app_localizations.dart';
import 'l10n/supported_languages.dart';
import 'qa/qa_mode.dart';
import 'qa/qa_nav_probe.dart';
import 'qa/qa_runtime.dart';
import 'utils/app_themes.dart';
import 'utils/credential_scrubber.dart';
import 'utils/responsive_helper.dart';
import 'services/cast/cast_foreground_service.dart';
import 'widgets/cast/cast_foreground_bridge.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _installErrorGuards();
  // Registro de errores; tras varios cierres seguidos abre el modo seguro.
  if (await DiagnosticsBoot.start(onContinue: main)) return;
  // Prepara el foreground service del casting (canal de comunicación + config).
  // No arranca nada; el CastForegroundBridge lo activa solo mientras se castea.
  CastForegroundService.init();
  // Resolve the TV/leanback flag once so ResponsiveHelper.isDesktopOrTV has a
  // real platform signal instead of relying on screen width alone.
  await ResponsiveHelper.initTelevisionFlag();
  await TouchChrome.install();
  await setupServiceLocator();
  // Copia automática y recuperación de una restauración interrumpida.
  await AutoBackup.onAppStart();
  // Tamaño de texto en TV y reducción de animaciones, antes del primer frame.
  await RensiDisplay.instance.load();
  // Rastrear descargas de background desde el arranque (capta las que
  // terminaron/avanzaron con la app cerrada). Lazy en el resto de superficies
  // para no tocar el plugin al solo renderizar un botón (ver DownloadService).
  DownloadService.instance.ensureListening();
  // Android TV home screen (rows + "Seguir viendo"): wire the native channel
  // and pick up a card that launched the app. No-op off Android TV.
  // Un episodio que tardó en cargar no suena bajo el PIN de la app.
  TvHomeService.instance.appUnlocked = AppLock.opened;
  unawaited(TvHomeService.instance.start());
  // Trakt y la copia en Google Drive.
  startAccountServices();
  // Control parental dentro del reproductor y su «Ir a…».
  await PlayerAppLinks.install();
  RemoteKeyInterceptor.instance.install(); // botones del mando (lib/input)
  // El PIN y las confirmaciones que solo se contestan delante de la TV.
  installTvOnlyChecks();
  // Búsquedas del Asistente y Google TV, e índice de búsqueda en reposo.
  unawaited(AssistantSearchService.instance.start());
  // El asistente propio: apagado de fábrica. Solo con su interruptor
  // encendido mira si hay clave (almacén seguro) antes de pintar el menú.
  unawaited(AssistantSettings.instance.start());
  // Probar una clave o preguntar por los modelos también cuenta para el tope.
  AssistantSettings.instance.onServiceCall =
      () => unawaited(AssistantRuntime.instance.countCall());
  // Apagado, su acción tampoco se ofrece al asignar teclas del mando.
  KeyBindings.unavailable = assistantUnavailableActions;
  // Botón «Enviar a la TV» de la barra superior y del raíl de tableta.
  if (!ResponsiveHelper.isTelevisionDevice) CastEntry.openRemote = startCastRemote;
  // Avisos de «Enviar a…» / «Traer aquí» que no toman el foco.
  AppHandoffNotices.install();
  // «Conectar el móvil»: la TV atiende las órdenes de «Manejar la TV».
  registerCompanionArea();
  // «Abrir con Rensi»: listas .m3u y vídeos de otras apps.
  unawaited(OpenWithService.instance.start());
  SearchRepository.warmUpWhenIdle();
  // Guía: refresco programado y avisos de recordatorios.
  startEpgBackground();
  // Variante QA (docs/QA.md): constante falsa en la app real, se elimina.
  if (kRensiQa) unawaited(QaRuntime.instance.start());
  // Relevo HLS: apagado; solo la app de pruebas lo enciende (`qa_relevo_hls`).
  if (kRensiQa) await HlsRelaySwitch.load();
  // Una grabación que quedó a medias por un cierre a la fuerza: se cierra bien.
  await RecordingGate.load();
  if (RecordingGate.on) unawaited(DvrService.instance.recover());
  // Lo ya visto («grabar desde hace N min»), si se encendió en Ajustes.
  await DvrService.instance.applyKeepBack();
  // Restos del retroceso tras un cierre brusco, y si cabe en este aparato.
  unawaited(liveShiftMinutes()
      .then((minutes) => LiveShiftSession.startUp(minutes: minutes)));
  unawaited(GlyphGuard.install()); // letras que el motor deja en blanco
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => LocaleProvider()),
        ChangeNotifierProvider(create: (_) => ActivePlaylistController()),
        ChangeNotifierProvider(create: (_) => PlaylistController()),
        ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ChangeNotifierProvider(create: (_) => CastSenderController()),
      ],
      child: const MyApp(),
    ),
  );
}

/// Keeps raw exception text off the screen and out of the logs.
///
/// In debug builds an uncaught exception paints Flutter's red `ErrorWidget`
/// with the full message and stack trace. IPTV error strings routinely embed
/// the stream URL, which for Xtream carries the subscription user and password
/// — so the default behaviour turns any playback hiccup into a full-screen
/// credential disclosure (and, on a shared or cast screen, a permanent one).
@visibleForTesting
void installErrorGuards() => _installErrorGuards();

/// The widget the app paints when a build throws. Exposed so a test can
/// exercise the real one: the guard used to be verified against a copy declared
/// inside the test, so removing the scrubbing from THIS function left the suite
/// green — a credential-disclosure fix with no net under it.
@visibleForTesting
Widget buildScrubbedErrorWidget(FlutterErrorDetails details) => Directionality(
      textDirection: TextDirection.ltr,
      child: Material(
        color: RensiColors.dark().bg,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              scrubCredentials(details.exception),
              textAlign: TextAlign.center,
              style: RensiType.phone.label
                  .copyWith(color: RensiColors.dark().text2),
            ),
          ),
        ),
      ),
    );

void _installErrorGuards() {
  final defaultOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    final scrubbed = scrubCredentials(details.exception);
    // Only wrap when scrubbing actually removed something: replacing the
    // exception object unconditionally would break `is FlutterError` checks
    // downstream and lose the framework's richer formatting.
    if (scrubbed == details.exception.toString()) {
      defaultOnError?.call(details);
      return;
    }
    defaultOnError?.call(
      FlutterErrorDetails(
        exception: _ScrubbedException(scrubbed),
        stack: details.stack,
        library: details.library,
        // `context` and `informationCollector` are rendered by the framework
        // too, and carry things like `ImageProvider: NetworkImage("http://…")`.
        // Once we know this error contained credentials, drop them rather than
        // forward text we have not scrubbed.
        context: null,
        stackFilter: details.stackFilter,
        silent: details.silent,
      ),
    );
  };

  // FlutterError.onError only sees what the framework catches. Async errors
  // raised outside the widget layer (bare futures, http callbacks, work
  // returned from compute()) reach the engine directly and would print raw.
  PlatformDispatcher.instance.onError = (error, stack) {
    // Report it ourselves, scrubbed and with the stack — losing the trace was
    // the reason not to claim the error. Then return true ("handled"): the SDK
    // contract is that returning false falls back to printing to stderr, which
    // would re-emit the same exception *unscrubbed* right next to our clean
    // line. Handling it is what keeps credentials out of logcat.
    debugPrint('Uncaught: ${scrubCredentials(error)}\n${scrubCredentials(stack)}');
    return true;
  };

  // Directionality is mandatory here. Flutter's stock ErrorWidget is a bare
  // RenderErrorBox precisely because it cannot rely on inherited widgets: an
  // error thrown above (or outside) the Directionality — during startup, or in
  // MaterialApp.builder — makes Text throw "No Directionality widget found",
  // which re-enters this builder and recurses without bottom. Observed before
  // this wrapper: the app hangs and dumps megabytes to the log.
  ErrorWidget.builder = buildScrubbedErrorWidget;
}

class _ScrubbedException implements Exception {
  final String _message;
  _ScrubbedException(this._message);

  @override
  String toString() => _message;
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    final localeProvider = Provider.of<LocaleProvider>(context);
    final themeProvider = Provider.of<ThemeProvider>(context);

    return MaterialApp(
      locale: localeProvider.locale,
      supportedLocales: supportedLanguages
          .map((lang) => Locale(lang['code']))
          .toList(),
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      title: kRensiQa ? 'Rensi QA' : 'Rensi IPTV',
      // F4 — reconstruye los temas con el acento elegido (reactivo, como amoled).
      theme: AppThemes.themeFor(Brightness.light, accent: themeProvider.accent),
      darkTheme: AppThemes.themeFor(Brightness.dark,
          amoled: themeProvider.amoled, accent: themeProvider.accent),
      // En TV no hay tema claro: una copia restaurada con «claro» se ve oscura
      // aquí, sin tocar lo guardado.
      themeMode: ResponsiveHelper.isTelevisionDevice
          ? ThemeMode.dark
          : themeProvider.themeMode,
      // TV-grade focus visuals (fat coloured borders + tinted overlays)
      // only land on large screens / Android TV. Phones keep the stock
      // Material 3 look so the heavier strokes never bleed into a touch
      // UI that doesn't need them.
      navigatorKey: appNavigatorKey,
      navigatorObservers: [
        GlyphGuard.observer,
        if (kRensiQa) QaNavObserver(),
      ],
      // Márgenes de pantalla y PIN de la app: alrededor de todo.
      builder: (context, child) => SettingsAppFrame(child: Builder(builder: (context) {
        if (child == null) return const SizedBox.shrink();
        final app = TouchChrome.wrap(context, child);
        // Mini-control global de casting: persiste sobre cualquier pantalla
        // mientras se transmite, para seguir navegando. Se auto-oculta si no
        // hay casting (y en TV, donde la app es receptora).
        Widget withCast(Widget c) => Stack(children: [
              c,
              const CastMiniController(),
              // Invisible: activa/retira el foreground service del casting según
              // el estado del CastSenderController (mantiene viva la conexión en
              // segundo plano + notificación con controles).
              const CastForegroundBridge(),
              // «REC» sobre cualquier pantalla mientras se graba por detrás.
              const RecordingLayers(),
            ]);
        if (!ResponsiveHelper.isDesktopOrTV(context)) return withCast(app);
        // Las pantallas antiguas pasan por un puente que lleva sus tamaños a la
        // escala de TV; las nuevas (RensiScreen) lo sustituyen por el suyo.
        return withCast(Theme(
          data: AppThemes.applyTvOverrides(Theme.of(context)),
          child: RensiLegacyTextBridge(child: app),
        ));
      })),
      // App completa también en Android TV (catálogo, búsqueda, live). El
      // receptor de casting no se pierde: TvReceiverHost sigue escuchando en
      // la LAN y superpone el PIN sobre cualquier pantalla. TvReceiverHome
      // (modo solo-receptor) queda disponible pero ya no es la portada.
      home: TvReceiverHost(
        // Nombre propio en la red: la app QA convive con la real en la TV.
        deviceName: kRensiQa ? 'Rensi QA' : 'Rensi TV',
        child: AppInitializerScreen(),
      ),
      debugShowCheckedModeBanner: false,
    );
  }
}
