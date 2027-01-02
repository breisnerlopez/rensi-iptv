import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/screens/groups/group_home_screen.dart';
import 'package:rensi_iptv/services/app_lock.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// «Abrir en Rensi» de la página de invitación: `rensi://grupo?c=CÓDIGO`.
///
/// Abre «Mi grupo» con «Unirme con un código» ya relleno; nunca une sola. Lo
/// mismo que entrar desde Ajustes: pide el PIN parental si lo hay, y con la
/// función apagada (compilada sin el servicio) no hace nada. Si este aparato
/// ya está en un grupo, enseña ese grupo y el código se descarta.
///
/// El código solo vive en memoria: ni registro ni almacenamiento.
class GroupInviteOpener {
  GroupInviteOpener._();

  static const channel = MethodChannel('info.breisner.rensi.iptv/groupinvite');

  static bool _started = false;
  static bool _opening = false;

  /// El último código recibido mientras se abre. Solo en memoria.
  static String? _code;

  @visibleForTesting
  static Future<GroupService> Function() service = GroupService.instance;
  @visibleForTesting
  static NavigatorState? Function() navigator = _appNavigator;
  static NavigatorState? _appNavigator() => appNavigatorKey.currentState;
  @visibleForTesting
  static Future<bool> Function(BuildContext context) guard =
      showParentalPinDialog;

  /// Se completa cuando el bloqueo de la app («Pedir el PIN al abrir») está
  /// quitado; falso si la persona se fue sin darlo.
  @visibleForTesting
  static Future<bool> Function() unlocked = AppLock.opened;

  /// Una vez, al arrancar: recoge el enlace que abrió la app y escucha los
  /// que lleguen con ella abierta.
  static Future<void> start() async {
    if (_started) return;
    _started = true;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'onLink') unawaited(_open());
      return null;
    });
    await _open();
  }

  @visibleForTesting
  static void stop() {
    _started = false;
    _opening = false;
    _code = null;
    channel.setMethodCallHandler(null);
    service = GroupService.instance;
    navigator = _appNavigator;
    guard = showParentalPinDialog;
    unlocked = AppLock.opened;
  }

  static Future<void> _open() async {
    String? raw;
    try {
      raw = await channel.invokeMethod<String>('take');
    } catch (_) {
      // Fuera de Android no hay quien conteste.
      return;
    }
    final code = raw == null ? null : GroupCode.parse(raw);
    if (code == null) return;
    // Si llega otro mientras el primero espera (al bloqueo de la app, al
    // PIN), no se pierde: se abre el último.
    _code = code;
    if (_opening) return;
    _opening = true;
    try {
      final GroupService s;
      try {
        s = await service();
        await s.load();
      } catch (_) {
        return;
      }
      if (!s.isConfigured) return;
      // La app puede estar aún pintando su primera pantalla.
      for (var i = 0; i < 40 && navigator() == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      // Como los demás `rensi://`: con la app bloqueada no se pinta nada
      // debajo del bloqueo (le robaría el foco). Ante la duda, no abre.
      try {
        if (!await unlocked()) return;
      } catch (_) {
        return;
      }
      final context = navigator()?.overlay?.context;
      if (context == null || !context.mounted) return;
      if (!await guard(context)) return;
      final state = navigator();
      if (state == null || !state.mounted) return;
      // Sin esperar a que se cierre: quien arranca la app no se queda aquí.
      final latest = _code ?? code;
      unawaited(state.push<void>(MaterialPageRoute(
        builder: (_) => GroupHomeScreen(service: s, initialCode: latest),
      )));
    } finally {
      _opening = false;
      _code = null;
    }
  }
}
