import 'dart:async';
import 'dart:convert';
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
import 'package:rensi_iptv/update/update_hosts.dart';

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

  /// Anterior a la instalada: Android no deja volver atrás.
  older,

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
  }) : _bridge = bridge ?? SystemBridge.instance,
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
    UpdateStage.installing => true,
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
      DiagnosticLog.instance.warning(
        'update',
        '${problem.name} ${detail ?? ''}',
      );
    }
    notifyListeners();
  }

  Future<InstalledApp?> loadInstalled() async =>
      installed ??= await _readInstalled();

  /// Null si aquí no se puede actualizar desde la app.
  ReleaseFeed? _feed(InstalledApp app, http.Client client, {File? cache}) {
    if (!_supported) return null;
    if (!app.isQa) return ReleaseFeed(client: client, cache: cache);
    final simulated = Uri.tryParse(_feedOverride);
    // Sin fuente simulada, la variante QA ofrecería el APK de la app real,
    // que es otro paquete y no la puede actualizar.
    if (simulated == null || !simulated.hasScheme) return null;
    return ReleaseFeed(
      client: client,
      base: simulated,
      cache: cache,
      hosts: UpdateHosts.simulated(simulated),
    );
  }

  UpdateHosts get _hosts {
    final simulated = Uri.tryParse(_feedOverride);
    return installed?.isQa == true && simulated != null && simulated.hasScheme
        ? UpdateHosts.simulated(simulated)
        : const UpdateHosts.github();
  }

  Future<List<String>> _abis() async {
    final abis = (await _bridge.deviceReport())['abis'];
    return abis is List ? abis.whereType<String>().toList() : const [];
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
        final found = await feed.latest(beta: beta, abis: await _abis());
        lastCheck = now();
        // Publicada pero aún sin compilar: se vuelve a mirar en una hora, no
        // mañana.
        final waiting = found.waiting?.isNewerThan(app) == true;
        if (waiting) {
          await _retryLater();
        } else {
          await UserPreferences.setUpdateLastCheck(lastCheck!);
        }
        final r = found.release;
        if (r == null || !r.isNewerThan(app)) {
          return waiting ? found.waiting : null;
        }
        if (silent && r.tag == await UserPreferences.getUpdateSkippedTag()) {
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
    await _lookUp(find: (feed, app) => feed.byTag(tag), exact: true);
  }

  static const _retryAfter = Duration(hours: 1);

  Future<void> _retryLater() =>
      UserPreferences.setUpdateRetryAfter(now().add(_retryAfter));

  /// Recupera lo que encontró una comprobación anterior, sin usar la red: el
  /// aviso no se pierde al cerrar la app.
  Future<bool> _recall({bool evenSkipped = false}) async {
    try {
      final app = await loadInstalled();
      final raw = await UserPreferences.getUpdateFound();
      if (app == null || raw.isEmpty || !_supported) return false;
      final r = AppRelease.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      )?.from(_hosts);
      final beta =
          await UserPreferences.getUpdateChannel(isQa: app.isQa) == 'beta';
      final asset = r?.apkFor(await _abis());
      if (r == null ||
          asset == null ||
          !r.isNewerThan(app) ||
          (r.prerelease && !beta && !evenSkipped) ||
          (!evenSkipped &&
              r.tag == await UserPreferences.getUpdateSkippedTag())) {
        return false;
      }
      if (busy) return false;
      release = r;
      _asset = asset;
      _apk = await ApkDownloader(dir: await _directory()).ready(asset);
      _to(_apk == null ? UpdateStage.available : UpdateStage.ready);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Android puede matar la app al conceder el permiso de instalar. Al volver
  /// a abrirse se sigue donde estaba. Verdadero si hay instalación que retomar
  /// (entonces hay que llamar a [install]).
  Future<bool> recallInstall() async {
    final pending = (await UserPreferences.getUpdatePendingInstall()).split(
      '|',
    );
    if (pending.length != 2) return false;
    await UserPreferences.setUpdatePendingInstall('');
    final at = DateTime.fromMillisecondsSinceEpoch(
      int.tryParse(pending.last) ?? 0,
    );
    if (now().difference(at).abs() > const Duration(minutes: 10)) return false;
    return await _bridge.canInstall() &&
        await _recall(evenSkipped: true) &&
        release!.tag == pending.first &&
        _stage == UpdateStage.ready;
  }

  Future<void> _lookUp({
    required Future<AppRelease?> Function(ReleaseFeed, InstalledApp) find,
    bool silent = false,
    UpdateStage restore = UpdateStage.idle,
    bool exact = false,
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
      final cache = File(
        '${(await _directory()).parent.path}/update_releases.json',
      );
      final feed = app == null ? null : _feed(app, client, cache: cache);
      if (feed == null) return fail(UpdateProblem.unavailable);
      final found = await find(feed, app!);
      if (silent && busy) return; // Empezó otra cosa mientras tanto.
      if (found == null) {
        if (silent && restore != UpdateStage.idle) return;
        release = null;
        if (!silent) await UserPreferences.setUpdateFound('');
        return _to(UpdateStage.upToDate);
      }
      if (exact && app.version > found.version) {
        return fail(UpdateProblem.older, found.tag);
      }
      final asset = found.apkFor(await _abis());
      if (asset == null) return fail(UpdateProblem.noApk, found.tag);
      release = found;
      _asset = asset;
      _apk = await ApkDownloader(dir: await _directory()).ready(asset);
      await UserPreferences.setUpdateFound(jsonEncode(found.toJson()));
      _to(_apk == null ? UpdateStage.available : UpdateStage.ready);
    } on FeedException catch (e) {
      await _retryLater();
      fail(switch (e.error) {
        FeedError.offline => UpdateProblem.offline,
        FeedError.rateLimited => UpdateProblem.rateLimited,
        _ => UpdateProblem.server,
      }, e.detail);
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
      if (!since.isNegative && since < every) return _recallOnce();
    }
    final retry = await UserPreferences.getUpdateRetryAfter();
    if (retry != null &&
        retry.isAfter(now()) &&
        retry.difference(now()) <= _retryAfter) {
      return _recallOnce();
    }
    await check(silent: true);
    if (_stage == UpdateStage.idle) return _recallOnce();
    return _stage == UpdateStage.available || _stage == UpdateStage.ready;
  }

  /// Solo la primera vez en cada arranque: al volver a la app no se repite.
  Future<bool> _recallOnce() async =>
      _stage == UpdateStage.idle && await _recall();

  /// No volver a avisar de esta versión. La siguiente sí se avisa.
  Future<void> skip() async {
    final r = release;
    if (r == null || busy) return;
    await UserPreferences.setUpdateSkippedTag(r.tag);
    await UserPreferences.setUpdateFound('');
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
        hosts: _hosts,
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
      final wrong = await _verifyPackage(file);
      if (wrong != null) return _refuse(file, wrong);
      _apk = file;
      _to(UpdateStage.ready);
    } on DownloadCancelled {
      _to(UpdateStage.available);
    } on DownloadException catch (e) {
      _to(
        UpdateStage.failed,
        problem: switch (e.failure) {
          DownloadFailure.noSpace ||
          DownloadFailure.disk => UpdateProblem.noSpace,
          DownloadFailure.corrupt => UpdateProblem.corrupt,
          DownloadFailure.network => UpdateProblem.download,
        },
        detail: e.detail,
      );
    } catch (e) {
      _to(
        UpdateStage.failed,
        problem: UpdateProblem.download,
        detail: '${e.runtimeType}',
      );
    } finally {
      _downloader = null;
      client.close();
    }
  }

  /// Lo descargado se conserva y la próxima vez se sigue desde ahí.
  void cancelDownload() => _downloader?.cancel();

  /// Lo que dice Android del archivo: la misma app, firmada con la misma clave
  /// y no más antigua. Sin respuesta clara no se da por bueno.
  Future<UpdateProblem?> _verifyPackage(File apk) async {
    final check = await _bridge.verifyApk(apk.path);
    if (check == null || check['readable'] != true) {
      return UpdateProblem.corrupt;
    }
    if (check['samePackage'] != true) return UpdateProblem.wrongApp;
    if (check['sameSignature'] != true) return UpdateProblem.wrongSignature;
    final code = check['versionCode'], mine = check['installedVersionCode'];
    if (code is int && mine is int && code < mine) return UpdateProblem.older;
    return null;
  }

  void _refuse(File apk, UpdateProblem problem) {
    try {
      if (apk.existsSync()) apk.deleteSync();
    } catch (_) {}
    _apk = null;
    _to(UpdateStage.failed, problem: problem);
  }

  bool _handingOver = false;

  Future<void> install() async {
    if (_handingOver) return;
    _handingOver = true;
    try {
      await _install();
    } finally {
      _handingOver = false;
    }
  }

  Future<void> _install() async {
    final apk = _apk, asset = _asset;
    if (apk == null || asset == null || busy) return;
    if (!apk.existsSync()) {
      _apk = null;
      return _to(UpdateStage.available);
    }
    if (!await _bridge.canInstall()) {
      await UserPreferences.setUpdatePendingInstall(
        '${release?.tag}|${now().millisecondsSinceEpoch}',
      );
      return _to(UpdateStage.needsPermission);
    }
    await UserPreferences.setUpdatePendingInstall('');
    // Siempre justo antes de entregarlo: el archivo pudo quedar en disco de una
    // sesión que murió sin terminar de comprobarlo.
    _to(UpdateStage.verifying);
    final intact = await ApkDownloader(dir: apk.parent).ready(asset) != null;
    final wrong = intact ? await _verifyPackage(apk) : UpdateProblem.corrupt;
    if (wrong != null) return _refuse(apk, wrong);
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
          _to(
            UpdateStage.failed,
            problem: UpdateProblem.noSpace,
            detail: e.message,
          );
        default:
          _to(
            UpdateStage.failed,
            problem: UpdateProblem.rejected,
            detail: e.message ?? e.status,
          );
      }
    });
    if (!await _bridge.installApk(apk.path) &&
        _stage == UpdateStage.installing) {
      // El lado nativo repite la comprobación y borra lo que no la pasa.
      if (!apk.existsSync()) return _refuse(apk, UpdateProblem.wrongSignature);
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
    UpdateProblem.noSpace when release != null => _retryFrom(download),
    UpdateProblem.rejected ||
    UpdateProblem.noInstaller when _apk != null => _retryFrom(install),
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
