import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/diagnostics/boot_guard.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/playback_recorder.dart';
import 'package:rensi_iptv/diagnostics/sensitive_mask.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/qa/qa_bridge.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/diagnostics/safe_mode_screen.dart';
import 'package:rensi_iptv/screens/groups/group_invite_opener.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/update/update_prompts.dart';
import 'package:rensi_iptv/utils/credential_scrubber.dart';

/// Puesta en marcha del diagnóstico. Es lo primero que hace `main()`:
///
/// `if (await DiagnosticsBoot.start(onContinue: main)) return;`
///
/// Devuelve verdadero cuando ha abierto el modo seguro en lugar de la app: la
/// base de datos y los servicios, que pueden ser la causa, no se tocan.
abstract final class DiagnosticsBoot {
  static BootGuard? _guard;
  static bool _skipSafeMode = false;
  static bool _capturing = false;
  static Timer? _healthyTimer;
  static AppLifecycleListener? _lifecycle;

  /// Tiempo con la app ya en pantalla tras el que un arranque se da por bueno.
  @visibleForTesting
  static Duration healthyAfter = const Duration(seconds: 20);

  /// El tachado ya conoce los datos literales de las listas guardadas.
  static bool get knowsPlaylists => _knowsPlaylists;
  static bool _knowsPlaylists = false;

  /// Último cierre inesperado del que aún no se ha avisado, o null.
  static final ValueNotifier<ExitRecord?> crash = ValueNotifier(null);

  static Future<bool> start({
    required FutureOr<void> Function() onContinue,
  }) async {
    WidgetsFlutterBinding.ensureInitialized();
    captureErrors(DiagnosticLog.instance);
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/diagnostics');
      final guard = _guard = BootGuard(File('${dir.path}/arranque.json'))
        ..load();
      DiagnosticLog.instance
        ..mask = SensitiveMask(salt: guard.salt)
        ..attach(dir);
      if (!_skipSafeMode) {
        // Preguntar a Android solo si hay sospecha: así un arranque normal no
        // espera al canal nativo.
        final deliberate =
            guard.previousUnfinished &&
            ((await SystemBridge.instance.exitReasons())
                    .firstOrNull
                    ?.isDeliberate ??
                false);
        guard.begin(version: await _version(), deliberate: deliberate);
      }
      DiagnosticLog.instance.info(
        'app',
        'arranque ${await _version()} fallidos=${guard.failures}',
      );
      PlaybackRecorder.instance.start(File('${dir.path}/ultima.json'));
      LiveEvents.instance.attach(dir);
      _watchLifecycle();

      if (guard.shouldEnterSafeMode && !_skipSafeMode) {
        DiagnosticLog.instance.warning('app', 'modo seguro');
        guard.markShown();
        if (kRensiQa) unawaited(_qaSafeMode());
        runApp(
          SafeModeApp(
            onContinue: () {
              _skipSafeMode = true;
              guard.markReopening();
              onContinue();
            },
          ),
        );
        return true;
      }
    } catch (e, st) {
      // El diagnóstico nunca impide arrancar.
      DiagnosticLog.instance.error('app', e, st);
    }
    unawaited(_afterStart());
    return false;
  }

  static Future<String> _version() async {
    try {
      final i = await PackageInfo.fromPlatform();
      return '${i.version}+${i.buildNumber}';
    } catch (_) {
      return '?';
    }
  }

  /// La app ya enseña una pantalla que se puede usar. Desde aquí cuenta
  /// [healthyAfter]; un arranque que se cuelga antes nunca se da por bueno.
  static void firstScreen() {
    final guard = _guard;
    if (guard == null || _healthyTimer != null) return;
    guard.markShown();
    _healthyTimer = Timer(healthyAfter, guard.markHealthy);
    unawaited(learnPlaylists());
  }

  /// El guion de pruebas no espera a una app que no va a arrancar.
  static Future<void> _qaSafeMode() async {
    if (await QaBridge.instance.connect() != null) {
      QaBridge.instance.beacon('SAFE_MODE');
    }
  }

  static void _watchLifecycle() {
    _lifecycle ??= AppLifecycleListener(
      onStateChange: (state) {
        if (state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached) {
          _guard?.markLeft(); // Salió la persona: no es un arranque fallido.
          DiagnosticLog.instance.flush();
        }
      },
    );
  }

  /// Lo que puede esperar a que se vea la primera pantalla.
  static Future<void> _afterStart() async {
    try {
      final java = await SystemBridge.instance.takeCrash();
      if (java != null) DiagnosticLog.instance.error('android', java);
      crash.value = await findNewCrash();
      await UpdatePrompts.start();
      // Sin esperarlo: con la app bloqueada aguarda a que se dé el PIN.
      unawaited(GroupInviteOpener.start().catchError(
          (Object e, StackTrace st) =>
              DiagnosticLog.instance.error('app', e, st)));
    } catch (e, st) {
      DiagnosticLog.instance.error('app', e, st);
    }
  }

  /// El último cierre del proceso si fue un fallo y no se ha avisado ya.
  @visibleForTesting
  static Future<ExitRecord?> findNewCrash([SystemBridge? bridge]) async {
    final last =
        (await (bridge ?? SystemBridge.instance).exitReasons()).firstOrNull;
    if (last == null || !last.isCrash) return null;
    final seen = await UserPreferences.getCrashNoticeSeen();
    return last.time.millisecondsSinceEpoch > seen ? last : null;
  }

  /// La persona ya vio el aviso del cierre.
  static Future<void> dismissCrash() async {
    final c = crash.value;
    if (c == null) return;
    crash.value = null;
    await UserPreferences.setCrashNoticeSeen(c.time.millisecondsSinceEpoch);
  }

  /// Enseña al tachado los datos de las listas guardadas.
  static Future<void> learnPlaylists() async {
    try {
      for (final p in await PlaylistService.getPlaylists()) {
        DiagnosticLog.instance.mask.learn(
          url: p.url,
          username: p.username,
          password: p.password,
          name: p.name,
        );
      }
      _knowsPlaylists = true;
    } catch (_) {
      // Sin base de datos queda el tachado por estructura.
    }
  }

  /// Copia al registro los errores que Flutter y Dart no manejan, y lo que la
  /// app escribe con `debugPrint`. Llama después a lo que hubiera instalado.
  ///
  /// No hace falta una zona propia: `PlatformDispatcher.onError` recibe todo lo
  /// que se escapa de la zona raíz, que es donde corre la app.
  static void captureErrors(DiagnosticLog log) {
    final flutter = FlutterError.onError;
    FlutterError.onError = (details) {
      _once(
        () => log.error(
          'flutter',
          '${details.exceptionAsString()}'
              '${details.library == null ? '' : ' [${details.library}]'}',
          details.stack,
        ),
      );
      _quiet(() => flutter?.call(details));
    };
    final platform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      _once(() => log.error('dart', error, stack));
      var handled = false;
      _quiet(() => handled = platform?.call(error, stack) ?? false);
      return handled;
    };
    if (_capturing) return;
    _capturing = true;
    final print = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (!_inside && message != null) {
        log.debug('app', message);
        LiveEvents.instance.mirror(message);
      }
      // Lo que un sitio olvidara tachar tampoco llega a logcat. En QA se deja
      // tal cual: sus guiones leen estas líneas.
      print(
        kRensiQa || message == null ? message : scrubCredentials(message),
        wrapWidth: wrapWidth,
      );
    };
  }

  /// Verdadero mientras se reparte un error ya apuntado: los manejadores
  /// anteriores lo imprimen, y no debe entrar dos veces.
  static bool _inside = false;

  /// Suelta temporizadores y archivos (tests).
  @visibleForTesting
  static void debugReset() {
    _healthyTimer?.cancel();
    _healthyTimer = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    _guard = null;
    _skipSafeMode = false;
    _capturing = false;
    _knowsPlaylists = false;
    healthyAfter = const Duration(seconds: 20);
    PlaybackRecorder.instance.stop();
    DiagnosticLog.instance.detach();
  }

  static void _once(void Function() record) {
    if (!_inside) record();
  }

  static void _quiet(void Function() body) {
    final before = _inside;
    _inside = true;
    try {
      body();
    } finally {
      _inside = before;
    }
  }
}
