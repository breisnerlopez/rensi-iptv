import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/services/groups/group_endpoints.dart';
import 'package:rensi_iptv/services/groups/group_scheduler.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

/// PUNTO DE INYECCIÓN de «Mi grupo» para las fichas y el Inicio.
///
/// La función nace apagada: en una compilación sin los valores del servicio
/// [ensure] no crea nada, [service] es null y ni la ficha ofrece «Recomendar al
/// grupo» ni el Inicio pinta «De tu grupo». Con ellos, la primera ficha o el
/// Inicio piden [ensure], que engancha `GroupService.instance()`.
///
/// Las pantallas propias (`lib/screens/groups_content/**`) NO leen de aquí:
/// reciben el servicio por parámetro. Esto es solo para los dos enganches que
/// viven en código ajeno y no tienen a quién pedírselo.
abstract final class GroupScope {
  static final ValueNotifier<GroupService?> _service = ValueNotifier(null);
  static Future<void>? _ensuring;

  /// El servicio tal cual se inyectó; null = la función no existe aquí.
  static ValueListenable<GroupService?> get listenable => _service;

  /// Engancha el servicio de la app si esta compilación lo tiene. No toca la
  /// red, y sin servicio configurado ni siquiera lo construye. Nunca falla.
  static Future<void> ensure() {
    if (_service.value != null) return Future.value();
    return _ensuring ??= () async {
      try {
        if (!(await GroupConfig.load()).isConfigured) return;
        final s = await GroupService.instance();
        if (s.isConfigured && _service.value == null) _service.value = s;
      } catch (e) {
        // Los grupos nunca estropean una ficha ni el Inicio.
        debugPrint('grupos: no disponibles (${e.runtimeType})');
      }
    }();
  }

  /// Inyección directa (pruebas, o un arranque que ya tiene el servicio).
  static void attach(GroupService service) => _service.value = service;

  /// Para pruebas y para apagar la función sin reiniciar.
  static void detach() {
    _service.value = null;
    _ensuring = null;
    _attention = 0;
  }

  /// El servicio, solo si la función está compilada con servicio.
  static GroupService? get service {
    final s = _service.value;
    return s != null && s.isConfigured ? s : null;
  }

  /// El servicio, solo si además este aparato está en un grupo: la condición
  /// de todo lo que se enseña fuera de «Mi grupo».
  static GroupService? get active {
    final s = service;
    return s != null && s.hasGroup ? s : null;
  }

  static int _attention = 0;

  /// Una pantalla del grupo (lista, actividad) está a la vista: el
  /// planificador consulta más a menudo. Cada [enter] lleva su [leave]; con
  /// varias abiertas a la vez, vale mientras quede una.
  static void enter() {
    if (++_attention == 1) GroupScheduler.app?.attentive = true;
  }

  static void leave() {
    if (_attention > 0 && --_attention == 0) {
      GroupScheduler.app?.attentive = false;
    }
  }
}
