import 'dart:convert';

import 'package:rensi_iptv/input/remote_key.dart';

/// Una pulsación tal como llegó.
class RawKeyPress {
  const RawKeyPress({
    required this.key,
    required this.keyCode,
    required this.scanCode,
    required this.down,
    this.repeatCount = 0,
    this.longFlag = false,
    this.androidName = '',
    this.device = '',
    this.native = false,
  });

  final RemoteKey key;
  final int? keyCode;
  final int? scanCode;
  final bool down;
  final int repeatCount;

  /// Android marcó la repetición como pulsación larga.
  final bool longFlag;

  /// `KEYCODE_GUIDE`.
  final String androidName;

  /// Nombre del dispositivo de entrada (el mando).
  final String device;

  /// Viene del canal nativo (false = deducida del evento de Flutter).
  final bool native;
}

/// Lo que se sabe de una tecla en este aparato.
class KeySighting {
  const KeySighting({
    required this.id,
    this.keyCode,
    this.scanCode,
    this.name = '',
    this.device = '',
    this.short = false,
    this.long = false,
  });

  final String id;
  final int? keyCode;
  final int? scanCode;
  final String name;
  final String device;
  final bool short;
  final bool long;

  KeySighting merge(KeySighting o) => KeySighting(
        id: id,
        keyCode: o.keyCode ?? keyCode,
        // Una tecla inyectada por adb llega con exploración 0: no borra la real.
        scanCode: (o.scanCode ?? 0) != 0 ? o.scanCode : scanCode,
        name: o.name.isNotEmpty ? o.name : name,
        device: o.device.isNotEmpty ? o.device : device,
        short: short || o.short,
        long: long || o.long,
      );

  Map<String, Object> toJson() => {
        'id': id,
        if (keyCode != null) 'code': keyCode!,
        if (scanCode != null) 'scan': scanCode!,
        if (name.isNotEmpty) 'name': name,
        if (device.isNotEmpty) 'device': device,
        'short': short,
        'long': long,
      };

  static KeySighting? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    if (id is! String || RemoteKey.parse(id) == null) return null;
    final code = raw['code'], scan = raw['scan'];
    final name = raw['name'], device = raw['device'];
    return KeySighting(
      id: id,
      keyCode: code is int ? code : null,
      scanCode: scan is int ? scan : null,
      name: name is String ? name : '',
      device: device is String ? device : '',
      short: raw['short'] == true,
      long: raw['long'] == true,
    );
  }
}

/// Tabla «botón → código → llega» del aparato (F0.9). Local: describe este
/// televisor y este mando, así que no viaja en la copia.
class RemoteKeyTable {
  RemoteKeyTable([Iterable<KeySighting> rows = const []]) {
    for (final r in rows) {
      _rows[r.id] = r;
    }
  }

  final Map<String, KeySighting> _rows = {};

  Iterable<KeySighting> get rows => _rows.values;
  bool get isEmpty => _rows.isEmpty;
  int get length => _rows.length;
  KeySighting? operator [](RemoteKey key) => _rows[key.id];
  bool contains(RemoteKey key) => _rows.containsKey(key.id);

  void add(KeySighting s) =>
      _rows[s.id] = _rows[s.id]?.merge(s) ?? s;

  void clear() => _rows.clear();

  String encode() => jsonEncode([for (final r in rows) r.toJson()]);

  static RemoteKeyTable decode(String? raw) {
    if (raw == null || raw.isEmpty) return RemoteKeyTable();
    try {
      final list = jsonDecode(raw);
      if (list is! List) return RemoteKeyTable();
      return RemoteKeyTable([
        for (final item in list) ?KeySighting.fromJson(item),
      ]);
    } catch (_) {
      return RemoteKeyTable();
    }
  }
}
