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
  int _loads = 0;
  Future<void>? _writing;

  /// Lo último leído o escrito. Si en disco hay otra cosa, alguien (una copia
  /// restaurada) lo cambió sin avisar y manda lo suyo.
  String? _stored;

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
    _loads++;
    try {
      await _read();
    } finally {
      _loads--;
    }
  }

  Future<void> _read() async {
    _device = await RemoteKeyPlatform.instance.deviceInfo();
    _table = RemoteKeyTable.decode(await UserPreferences.getRemoteKeysSeen());
    _stored = await UserPreferences.getRemoteBindings();
    _bindings = KeyBindings.decode(
      _stored,
      deviceModel: _device.model,
      reachable: reachable,
    );
    notifyListeners();
  }

  /// Relee el mapa si se ha escrito por otra vía. Barato: compara con la caché
  /// de SharedPreferences. El interceptor lo llama con cada tecla.
  Future<void> refreshIfChanged() async {
    while (_writing != null) {
      await _writing;
    }
    await _refresh();
  }

  Future<void> _refresh() async {
    if (_loads > 0) await _loading;
    if (await UserPreferences.getRemoteBindings() != _stored) await reload();
  }

  /// Guarda un cambio ya aplicado a [_bindings]. Si el mapa se había quedado
  /// viejo, se relee y [redo] repite el cambio sobre el bueno.
  Future<void> _save(void Function() redo) async {
    notifyListeners();
    final edited = _bindings;
    // De uno en uno: entre leer y escribir no puede colarse otro guardado.
    while (_writing != null) {
      await _writing;
    }
    final done = Completer<void>();
    _writing = done.future;
    try {
      await _refresh();
      if (!identical(edited, _bindings)) {
        redo();
        notifyListeners();
      }
      final value = _stored = _bindings.encode();
      await UserPreferences.setRemoteBindings(value);
    } finally {
      _writing = null;
      done.complete();
    }
  }

  AssignResult assign(
    RemoteContext context,
    RemoteKey key,
    KeyPress press,
    RensiAction action,
  ) =>
      _saved(() => _bindings.assign(context, key, press, action,
          reachable: reachable));

  AssignResult swap(RemoteContext context, KeySlot a, KeySlot b) =>
      _saved(() => _bindings.swap(context, a, b, reachable: reachable));

  AssignResult resetKey(RemoteContext context, RemoteKey key,
          [KeyPress? press]) =>
      _saved(() => _bindings.reset(context, key,
          press: press, reachable: reachable));

  AssignResult _saved(AssignResult Function() edit) {
    final result = edit();
    if (result.isOk) unawaited(_save(edit));
    return result;
  }

  Future<void> resetContext(RemoteContext context) {
    return _edit(() => _bindings.resetContext(context, reachable: reachable));
  }

  Future<void> resetAll() {
    return _edit(() => _bindings.resetAll());
  }

  Future<void> learn(RemoteKey key, {String? alias, String remote = ''}) {
    return _edit(() => _bindings.learn(LearnedKey(
          id: key.id,
          alias: alias,
          model: _device.model,
          remote: remote,
        )));
  }

  Future<void> forget(RemoteKey key) {
    return _edit(() => _bindings.forget(key, reachable: reachable));
  }

  Future<void> _edit(void Function() edit) {
    edit();
    return _save(edit);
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
    if (confirmed) await _save(() => _bindings.confirm(press.key));
  }

  Future<void> clearTable() async {
    _table.clear();
    notifyListeners();
    await UserPreferences.setRemoteKeysSeen(_table.encode());
  }
}
