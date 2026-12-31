import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/input/key_bindings.dart';
import 'package:rensi_iptv/input/remote_key.dart';
import 'package:rensi_iptv/input/remote_key_capture.dart';
import 'package:rensi_iptv/input/remote_key_table.dart';
import 'package:rensi_iptv/input/rensi_action.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';

/// Mapa de teclas en memoria + su persistencia. Único punto que escribe
/// `remote_bindings_v1` (viaja en la copia) y `remote_keys_seen_v1` (local).
class RemoteBindingsStore extends ChangeNotifier {
  RemoteBindingsStore._() {
    UserPreferences.remoteBindingsRevision.addListener(_reload);
  }
  static final RemoteBindingsStore instance = RemoteBindingsStore._();

  KeyBindings _bindings = KeyBindings();
  RemoteKeyTable _table = RemoteKeyTable();
  RemoteDeviceInfo _device = const RemoteDeviceInfo();
  Future<void>? _loading;

  KeyBindings get bindings => _bindings;
  RemoteKeyTable get table => _table;
  RemoteDeviceInfo get device => _device;

  /// Teclas que se han visto llegar en este aparato.
  Set<RemoteKey> get reachable => {
        for (final r in _table.rows)
          if (RemoteKey.parse(r.id) case final key?) key,
      };

  Future<void> ensureLoaded() => _loading ??= _load();

  void _reload() => unawaited(_loading = _load());

  /// Vuelve a leer las preferencias (copia restaurada, tests).
  Future<void> reload() => _loading = _load();

  Future<void> _load() async {
    _device = await RemoteKeyPlatform.instance.deviceInfo();
    _table = RemoteKeyTable.decode(await UserPreferences.getRemoteKeysSeen());
    _bindings = KeyBindings.decode(
      await UserPreferences.getRemoteBindings(),
      deviceModel: _device.model,
      reachable: reachable,
    );
    notifyListeners();
  }

  Future<void> _save() async {
    notifyListeners();
    await UserPreferences.setRemoteBindings(_bindings.encode());
  }

  AssignResult assign(
    RemoteContext context,
    RemoteKey key,
    KeyPress press,
    RensiAction action,
  ) =>
      _saved(_bindings.assign(context, key, press, action,
          reachable: reachable));

  AssignResult swap(RemoteContext context, KeySlot a, KeySlot b) =>
      _saved(_bindings.swap(context, a, b, reachable: reachable));

  AssignResult resetKey(RemoteContext context, RemoteKey key,
          [KeyPress? press]) =>
      _saved(_bindings.reset(context, key,
          press: press, reachable: reachable));

  AssignResult _saved(AssignResult result) {
    if (result.isOk) unawaited(_save());
    return result;
  }

  Future<void> resetContext(RemoteContext context) {
    _bindings.resetContext(context, reachable: reachable);
    return _save();
  }

  Future<void> resetAll() {
    _bindings.resetAll();
    return _save();
  }

  Future<void> learn(RemoteKey key, {String? alias, String remote = ''}) {
    _bindings.learn(LearnedKey(
      id: key.id,
      alias: alias,
      model: _device.model,
      remote: remote,
    ));
    return _save();
  }

  Future<void> forget(RemoteKey key) {
    _bindings.forget(key, reachable: reachable);
    return _save();
  }

  /// Anota una pulsación en la tabla del aparato. Si la tecla venía de la copia
  /// de otro televisor, verla aquí la da por confirmada.
  Future<void> recordPress(RawKeyPress press, {required bool long}) async {
    _table.add(KeySighting(
      id: press.key.id,
      keyCode: press.keyCode,
      scanCode: press.scanCode,
      name: press.androidName,
      device: press.device,
      short: !long,
      long: long,
    ));
    final confirmed = _bindings.confirm(press.key);
    notifyListeners();
    await UserPreferences.setRemoteKeysSeen(_table.encode());
    if (confirmed) await _save();
  }

  Future<void> clearTable() async {
    _table.clear();
    notifyListeners();
    await UserPreferences.setRemoteKeysSeen(_table.encode());
  }
}
