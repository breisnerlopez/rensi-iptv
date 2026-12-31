import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// «Pedir el PIN al abrir Rensi»: si la app está cerrada con él ahora mismo.
///
/// Lo escribe `SettingsAppFrame`, que pinta el bloqueo. Todo lo que abra una
/// pantalla o ponga un vídeo sin que el usuario lo haya pulsado DENTRO de la
/// app (un enlace `rensi://`, un envío desde el teléfono, una notificación)
/// espera antes a [opened]: bajo el bloqueo no se ve, pero se oiría.
abstract final class AppLock {
  static final ValueNotifier<bool> _locked = ValueNotifier(false);
  static ValueListenable<bool> get locked => _locked;

  static Future<void> Function()? _check;
  static Completer<bool>? _waiting;

  /// Lo registra quien pinta el bloqueo; [check] decide de nuevo si toca
  /// pedirlo.
  static void attach(Future<void> Function() check) => _check = check;

  static void detach() {
    _check = null;
    set(false);
  }

  static void set(bool locked) {
    _locked.value = locked;
    if (!locked) _finish(true);
  }

  /// Se fue sin dar el PIN: lo que esperaba ya no se abre.
  static void abandon() => _finish(false);

  static void _finish(bool open) {
    final waiting = _waiting;
    _waiting = null;
    waiting?.complete(open);
  }

  static Future<void>? _checking;

  /// Vuelve a mirar si toca pedir el PIN.
  static Future<void> check() {
    final mine = _check?.call() ?? Future<void>.value();
    _checking = mine;
    return mine.whenComplete(() {
      if (identical(_checking, mine)) _checking = null;
    });
  }

  /// Con la app delante manda lo que se ve: que venza el plazo a mitad de una
  /// serie no debe pedir el PIN en el siguiente episodio. Detrás, el plazo pudo
  /// vencer sin que nadie lo mirara.
  static Future<void> _refresh() async {
    if (_checking case final running?) return running;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      await check();
    }
  }

  /// Si ahora mismo no puede sonar nada. Para las órdenes de reproducir que
  /// llegan de fuera: notificación, tecla multimedia, el teléfono que envía.
  static Future<bool> blocksPlayback() async {
    await _refresh();
    return _locked.value;
  }

  /// Se completa cuando se puede abrir algo: ya, si no hay bloqueo. Falso si
  /// el usuario se marchó sin dar el PIN.
  static Future<bool> opened() async {
    // El enlace llega antes que el aviso de que la app vuelve a primer plano:
    // no vale fiarse de lo último que se supo.
    await _refresh();
    if (!_locked.value) return true;
    return (_waiting ??= Completer<bool>()).future;
  }
}
