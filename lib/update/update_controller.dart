import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/diagnostics/diagnostic_log.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/update/apk_downloader.dart';
import 'package:rensi_iptv/update/app_version.dart';
import 'package:rensi_iptv/update/release_feed.dart';

enum UpdateStage {
  idle,
  checking,
  upToDate,
  available,
  downloading,
  verifying,
  ready,

  /// Falta dar permiso a Rensi para instalar aplicaciones.
  needsPermission,
  installing,
  failed,
}

enum UpdateProblem {
  offline,
  rateLimited,
  server,
  noApk,
  noSpace,
  download,
  corrupt,
  wrongApp,
  wrongSignature,

  /// El instalador del sistema la rechazó: queda la vía de ADB.
  rejected,
  noInstaller,

  /// Variante de pruebas sin fuente simulada, u otro sistema que no es Android.
  unavailable,
}

/// Busca, descarga, comprueba e instala versiones nuevas de la app.
///
/// Nunca descarga ni instala por su cuenta: la comprobación periódica solo deja
/// el aviso en [available]; lo demás lo pide la persona, y al final siempre
/// pregunta el instalador del sistema.
class UpdateController extends ChangeNotifier {
  UpdateController({
    SystemBridge? bridge,
    http.Client Function()? client,
    Future<Directory> Function()? directory,
    Future<InstalledApp?> Function()? installed,
    this.now = DateTime.now,
    String feed = const String.fromEnvironment('RENSI_UPDATE_FEED'),
    bool? supported,
  })  : _bridge = bridge ?? SystemBridge.instance,
        _client = client ?? http.Client.new,
        _directory = directory ?? _defaultDirectory,
        _readInstalled = installed ?? _defaultInstalled,
        _feedOverride = feed,
        _supported = supported ?? (!kIsWeb && Platform.isAndroid);

  static final UpdateController instance = UpdateController();

  final SystemBridge _bridge;
  final http.Client Function() _client;
  final Future<Directory> Function() _directory;
  final Future<InstalledApp?> Function() _readInstalled;
  final DateTime Function() now;
  final bool _supported;

  /// Dirección de una fuente simulada con el formato de la API de GitHub
  /// (`--dart-define=RENSI_UPDATE_FEED=…`). Solo la usa la variante QA.
  final String _feedOverride;

  UpdateStage _stage = UpdateStage.idle;
  UpdateStage get stage => _stage;
  UpdateProblem? problem;

  /// Lo que dijo el instalador o el servidor, para el que quiera más detalle.
  String? problemDetail;
  InstalledApp? installed;

  /// La versión que se ofrece o se está instalando.
  AppRelease? release;
  ReleaseAsset? _asset;
  ReleaseAsset? get asset => _asset;
  File? _apk;
  String? get apkPath => _apk?.path;
  int received = 0, total = 0;
  double? get progress => total <= 0 ? null : (received / total).clamp(0, 1);
  DateTime? lastCheck;

  ApkDownloader? _downloader;
  StreamSubscription<dynamic>? _installSub;

  bool get busy => switch (_stage) {
        UpdateStage.checking ||
        UpdateStage.downloading ||
        UpdateStage.verifying ||
        UpdateStage.installing =>
          true,
        _ => false,
      };

  /// Hay versión nueva que ofrecer (también si ya se está bajando).
  bool get hasUpdate => release != null && _stage != UpdateStage.upToDate;

  static Future<Directory> _defaultDirectory() async =>
      Directory('${(await getApplicationSupportDirectory()).path}/updates');

  static Future<InstalledApp?> _defaultInstalled() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final version = AppVersion.tryParse(info.version);
      if (version == null) return null;
      return InstalledApp(
        packageName: info.packageName,
        version: version,
        versionCode: int.tryParse(info.buildNumber) ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  void _to(UpdateStage stage, {UpdateProblem? problem, String? detail}) {
    _stage = stage;
    this.problem = problem;
    problemDetail = detail;
    if (problem != null) {
      DiagnosticLog.instance
          .warning('update', '${problem.name} ${detail ?? ''}');
    }
    notifyListeners();
  }

  Future<InstalledApp?> loadInstalled() async =>
      installed ??= await _readInstalled();

  /// Null si aquí no se puede actualizar desde la app.
  ReleaseFeed? _feed(InstalledApp app, http.Client client) {
    if (!_supported) return null;
    if (!app.isQa) return ReleaseFeed(client: client);
    final simulated = Uri.tryParse(_feedOverride);
    // Sin fuente simulada, la variante QA ofrecería el APK de la app real,
    // que es otro paquete y no la puede actualizar.
    if (simulated == null || !simulated.hasScheme) return null;
    return ReleaseFeed(client: client, base: simulated);
  }

  /// Busca una versión nueva. [silent]: comprobación periódica; respeta
  /// «omitir esta versión» y un fallo no se enseña.
  Future<void> check({bool silent = false}) async {
    if (busy) return;
    final before = _stage;
    if (!silent) _to(UpdateStage.checking);
    await _lookUp(
      silent: silent,
      restore: before,
      find: (feed, app) async {
        final beta =
            await UserPreferences.getUpdateChannel(isQa: app.isQa) == 'beta';
        final r = await feed.latest(beta: beta);
        lastCheck = now();
        await UserPreferences.setUpdateLastCheck(lastCheck!);
        if (r == null || !r.isNewerThan(app)) return null;
        if (silent &&
            r.tag == await UserPreferences.getUpdateSkippedTag()) {
          return null;
        }
        return r;
      },
    );
  }

  /// Ofrece una versión concreta (`rensi://update?tag=…`), aunque sea la misma.
  Future<void> offer(String tag) async {
    if (busy || AppVersion.tryParse(tag) == null) return;
    _to(UpdateStage.checking);
    await _lookUp(find: (feed, app) => feed.byTag(tag));
  }

  Future<void> _lookUp({
    required Future<AppRelease?> Function(ReleaseFeed, InstalledApp) find,
    bool silent = false,
    UpdateStage restore = UpdateStage.idle,
  }) async {
    void fail(UpdateProblem p, [String? detail]) {
      if (silent) {
        DiagnosticLog.instance.info('update', 'comprobación: ${p.name}');
      } else {
        _to(UpdateStage.failed, problem: p, detail: detail);
      }
    }

    final client = _client();
    try {
      final app = await loadInstalled();
      final feed = app == null ? null : _feed(app, client);
      if (feed == null) return fail(UpdateProblem.unavailable);
      final found = await find(feed, app!);
      if (silent && busy) return; // Empezó otra cosa mientras tanto.
      if (found == null) {
        if (silent && restore != UpdateStage.idle) return;
        release = null;
        return _to(UpdateStage.upToDate);
      }
      final abis = (await _bridge.deviceReport())['abis'];
      final asset = found.apkFor(
          abis is List ? abis.whereType<String>().toList() : const []);
      if (asset == null) return fail(UpdateProblem.noApk, found.tag);
      release = found;
      _asset = asset;
      _apk = await ApkDownloader(dir: await _directory()).ready(asset);
      _to(_apk == null ? UpdateStage.available : UpdateStage.ready);
    } on FeedException catch (e) {
      fail(
        switch (e.error) {
          FeedError.offline => UpdateProblem.offline,
          FeedError.rateLimited => UpdateProblem.rateLimited,
          _ => UpdateProblem.server,
        },
        e.detail,
      );
    } catch (e) {
      fail(UpdateProblem.server, '${e.runtimeType}');
    } finally {
      client.close();
    }
  }

  /// Comprobación periódica: como mucho una vez al día o a la semana, según el
  /// ajuste. Verdadero si encontró algo que ofrecer.
  Future<bool> checkIfDue() async {
    final every = switch (await UserPreferences.getUpdateCheck()) {
      'never' => null,
      'weekly' => const Duration(days: 7),
      _ => const Duration(hours: 24),
    };
    if (every == null || busy) return false;
    final last = lastCheck = await UserPreferences.getUpdateLastCheck();
    // Un reloj atrasado dejaría la fecha en el futuro y no se miraría nunca.
    if (last != null) {
      final since = now().difference(last);
      if (!since.isNegative && since < every) return false;
    }
    await check(silent: true);
    return _stage == UpdateStage.available || _stage == UpdateStage.ready;
  }

  /// No volver a avisar de esta versión. La siguiente sí se avisa.
  Future<void> skip() async {
    final r = release;
    if (r == null || busy) return;
    await UserPreferences.setUpdateSkippedTag(r.tag);
    release = null;
    _to(UpdateStage.idle);
  }

  Future<void> download() async {
    final asset = _asset, app = installed;
    if (asset == null || app == null || busy) return;
    received = 0;
    total = asset.size;
    _to(UpdateStage.downloading);
    final client = _client();
    var lastPercent = -1;
    try {
      final downloader = _downloader = ApkDownloader(
        dir: await _directory(),
        client: client,
        freeBytes: _bridge.freeBytes,
      );
      final file = await downloader.download(
        asset,
        onProgress: (r, t) {
          received = r;
          total = t;
          final percent = t <= 0 ? r ~/ 1000000 : r * 100 ~/ t;
          if (percent != lastPercent) {
            lastPercent = percent;
            notifyListeners();
          }
        },
        onVerifying: () => _to(UpdateStage.verifying),
      );
      final check = await _bridge.verifyApk(file.path);
      if (check != null) {
        final wrong = check['readable'] != true
            ? UpdateProblem.corrupt
            : check['samePackage'] != true
                ? UpdateProblem.wrongApp
                : check['sameSignature'] == false
                    ? UpdateProblem.wrongSignature
                    : null;
        if (wrong != null) {
          file.deleteSync();
          return _to(UpdateStage.failed, problem: wrong);
        }
      }
      _apk = file;
      _to(UpdateStage.ready);
    } on DownloadCancelled {
      _to(UpdateStage.available);
    } on DownloadException catch (e) {
      _to(
        UpdateStage.failed,
        problem: switch (e.failure) {
          DownloadFailure.noSpace || DownloadFailure.disk =>
            UpdateProblem.noSpace,
          DownloadFailure.corrupt => UpdateProblem.corrupt,
          DownloadFailure.network => UpdateProblem.download,
        },
        detail: e.detail,
      );
    } catch (e) {
      _to(UpdateStage.failed,
          problem: UpdateProblem.download, detail: '${e.runtimeType}');
    } finally {
      _downloader = null;
      client.close();
    }
  }

  /// Lo descargado se conserva y la próxima vez se sigue desde ahí.
  void cancelDownload() => _downloader?.cancel();

  Future<void> install() async {
    final apk = _apk;
    if (apk == null || busy) return;
    if (!apk.existsSync()) {
      _apk = null;
      return _to(UpdateStage.available);
    }
    if (!await _bridge.canInstall()) return _to(UpdateStage.needsPermission);
    _to(UpdateStage.installing);
    _installSub ??= _bridge.installStatus.listen((e) {
      switch (e.status) {
        case 'confirming':
          return;
        case 'success':
          _to(UpdateStage.upToDate);
        case 'aborted':
          _to(UpdateStage.ready);
        case 'storage':
          _to(UpdateStage.failed,
              problem: UpdateProblem.noSpace, detail: e.message);
        default:
          _to(UpdateStage.failed,
              problem: UpdateProblem.rejected,
              detail: e.message ?? e.status);
      }
    });
    if (!await _bridge.installApk(apk.path) &&
        _stage == UpdateStage.installing) {
      _to(UpdateStage.failed, problem: UpdateProblem.noInstaller);
    }
  }

  /// Abre el ajuste del sistema. Falso si esta TV no lo tiene.
  Future<bool> openPermission() => _bridge.openInstallPermission();

  /// La app vuelve a estar delante: tras dar el permiso se sigue solo, y si el
  /// instalador se cerró sin decir nada (vía clásica) no se queda esperando.
  Future<void> onResumed() async {
    if (_stage == UpdateStage.needsPermission && await _bridge.canInstall()) {
      await install();
    } else if (_stage == UpdateStage.installing) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (_stage == UpdateStage.installing) _to(UpdateStage.ready);
    }
  }

  /// Volver a empezar tras un fallo.
  Future<void> retry() => switch (problem) {
        UpdateProblem.download ||
        UpdateProblem.corrupt ||
        UpdateProblem.noSpace when release != null =>
          _retryFrom(download),
        UpdateProblem.rejected ||
        UpdateProblem.noInstaller when _apk != null =>
          _retryFrom(install),
        _ => check(),
      };

  Future<void> _retryFrom(Future<void> Function() step) {
    _stage = UpdateStage.available;
    return step();
  }

  /// «Novedades»: verdadero la primera vez que se abre una versión distinta de
  /// la última vista. En una instalación nueva no hay nada que contar.
  Future<bool> consumeJustUpdated() async {
    final app = await loadInstalled();
    if (app == null) return false;
    final current = '${app.version}+${app.build}';
    final seen = await UserPreferences.getUpdateSeenVersion();
    if (seen == current) return false;
    await UserPreferences.setUpdateSeenVersion(current);
    if (seen == null) return false;
    justUpdated = true;
    // El APK ya instalado sobra: 40 MB.
    try {
      final dir = await _directory();
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    } catch (_) {}
    notifyListeners();
    return true;
  }

  /// Hay «Novedades» por ver en esta sesión.
  bool justUpdated = false;

  void dismissWhatsNew() {
    justUpdated = false;
    notifyListeners();
  }

  /// Notas de la versión instalada, para «Novedades». Null sin conexión.
  Future<AppRelease?> installedNotes() async {
    final client = _client();
    try {
      final app = await loadInstalled();
      final feed = app == null ? null : _feed(app, client);
      return feed == null ? null : await feed.byTag('v${app!.version}');
    } catch (_) {
      return null;
    } finally {
      client.close();
    }
  }

  @override
  void dispose() {
    _installSub?.cancel();
    super.dispose();
  }
}
