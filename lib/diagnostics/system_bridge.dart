import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Un final del proceso de la app, visto por Android (11 o posterior).
@immutable
class ExitRecord {
  const ExitRecord({
    required this.reason,
    required this.time,
    this.status = 0,
    this.pss = 0,
    this.description,
    this.trace,
  });

  factory ExitRecord.fromMap(Map<Object?, Object?> m) => ExitRecord(
    reason: (m['reason'] as num?)?.toInt() ?? 0,
    time: DateTime.fromMillisecondsSinceEpoch(
      (m['time'] as num?)?.toInt() ?? 0,
    ),
    status: (m['status'] as num?)?.toInt() ?? 0,
    pss: (m['pss'] as num?)?.toInt() ?? 0,
    description: m['description'] as String?,
    trace: m['trace'] as String?,
  );

  /// Constantes `ApplicationExitInfo.REASON_*`.
  final int reason;
  final DateTime time;
  final int status, pss;
  final String? description, trace;

  static const _names = {
    0: 'UNKNOWN', 1: 'EXIT_SELF', 2: 'SIGNALED', 3: 'LOW_MEMORY',
    4: 'CRASH', 5: 'CRASH_NATIVE', 6: 'ANR', 7: 'INITIALIZATION_FAILURE',
    8: 'PERMISSION_CHANGE', 9: 'EXCESSIVE_RESOURCE_USAGE',
    10: 'USER_REQUESTED', 11: 'USER_STOPPED', 12: 'DEPENDENCY_DIED',
    13: 'OTHER', 14: 'FREEZER', 15: 'PACKAGE_STATE_CHANGE',
    16: 'PACKAGE_UPDATED', //
  };

  String get name => _names[reason] ?? 'REASON_$reason';

  /// La app falló: merece un aviso y un informe.
  bool get isCrash => const {4, 5, 6, 7}.contains(reason);

  /// La cerró alguien a propósito, o el sistema por algo ajeno a la app: no
  /// cuenta como arranque fallido.
  bool get isDeliberate =>
      const {1, 8, 10, 11, 12, 14, 15, 16}.contains(reason);
}

/// Puente con `RensiSystemPlugin.kt`. Fuera de Android todo responde vacío.
class SystemBridge {
  SystemBridge([this._channel = const MethodChannel(_name)]);

  static const _name = 'info.breisner.rensi.iptv/system';
  static final SystemBridge instance = SystemBridge();

  final MethodChannel _channel;
  final _installStatus =
      StreamController<({String status, String? message})>.broadcast();
  final _updateLinks = StreamController<void>.broadcast();
  bool _listening = false;

  /// Lo que dice el instalador del sistema: `confirming`, `success`, `aborted`,
  /// `blocked`, `conflict`, `incompatible`, `invalid`, `storage`, `failure`.
  Stream<({String status, String? message})> get installStatus {
    _listen();
    return _installStatus.stream;
  }

  /// Ha llegado un enlace `rensi://update`; se recoge con [takeUpdateLink].
  Stream<void> get updateLinks {
    _listen();
    return _updateLinks.stream;
  }

  void _listen() {
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onInstallStatus':
          final m = call.arguments as Map<Object?, Object?>;
          _installStatus.add((
            status: m['status'] as String? ?? 'failure',
            message: m['message'] as String?,
          ));
        case 'onUpdateLink':
          _updateLinks.add(null);
      }
    });
  }

  Future<T?> _call<T>(String method, [Object? arguments]) async {
    for (var attempt = 0; ; attempt++) {
      try {
        return await _channel.invokeMethod<T>(method, arguments);
      } on MissingPluginException {
        // Dart puede arrancar antes de que la actividad registre el canal.
        if (kIsWeb || !Platform.isAndroid || attempt >= 10) return null;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      } on PlatformException {
        return null;
      }
    }
  }

  Future<Map<String, Object?>> deviceReport() async {
    final raw = await _call<Map<Object?, Object?>>('deviceReport');
    return raw == null ? const {} : _typed(raw);
  }

  static Map<String, Object?> _typed(Map<Object?, Object?> m) => {
    for (final e in m.entries)
      '${e.key}': switch (e.value) {
        final Map<Object?, Object?> v => _typed(v),
        final List<Object?> v => [
          for (final x in v) x is Map<Object?, Object?> ? _typed(x) : x,
        ],
        final v => v,
      },
  };

  Future<List<ExitRecord>> exitReasons() async => [
    for (final m in await _call<List<Object?>>('exitReasons') ?? const [])
      if (m is Map<Object?, Object?>) ExitRecord.fromMap(m),
  ];

  /// Excepción de Java que cerró la app la última vez. Solo se entrega una vez.
  Future<String?> takeCrash() => _call<String>('takeCrash');

  Future<String> nativeLog() async => await _call<String>('nativeLog') ?? '';

  Future<List<({String id, bool usb, String? label})>> exportTargets() async =>
      [
        for (final m in await _call<List<Object?>>('exportTargets') ?? const [])
          if (m is Map<Object?, Object?>)
            (
              id: m['id'] as String,
              usb: m['kind'] == 'usb',
              label: m['label'] as String?,
            ),
      ];

  /// Ruta donde quedó, o null si no se pudo guardar.
  Future<String?> saveReport(String target, String name, Uint8List bytes) =>
      _call<String>('saveReport', {
        'target': target,
        'name': name,
        'bytes': bytes,
      });

  Future<int?> freeBytes(String path) => _call<int>('freeBytes', path);

  /// Volúmenes donde la app tiene carpeta propia (`StorageVolumes.kt`).
  Future<Map<Object?, Object?>?> storage() =>
      _call<Map<Object?, Object?>>('storage');

  Future<Map<Object?, Object?>?> verifyApk(String path) =>
      _call<Map<Object?, Object?>>('verifyApk', path);

  Future<bool> canInstall() async => await _call<bool>('canInstall') ?? false;

  Future<bool> openInstallPermission() async =>
      await _call<bool>('openInstallPermission') ?? false;

  /// Entrega el APK al instalador. Falso si ni siquiera se pudo abrir.
  Future<bool> installApk(String path) async {
    _listen();
    return await _call<String>('installApk', path) != null;
  }

  Future<String?> takeUpdateLink() => _call<String>('takeUpdateLink');
}
