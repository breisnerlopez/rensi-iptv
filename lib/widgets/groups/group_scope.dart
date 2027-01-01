import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

/// PUNTO DE INYECCIÓN de «Mi grupo» para las fichas y el Inicio.
///
/// La función nace apagada: mientras nadie llame a [attach], [service] es null
/// y ni la ficha ofrece «Recomendar al grupo» ni el Inicio pinta «De tu grupo».
/// Cuando exista `GroupService.instance()`, el arranque de la app hace:
///
/// ```dart
/// GroupScope.attach(GroupService.instance());
/// ```
///
/// Las pantallas propias (`lib/screens/groups_content/**`) NO leen de aquí:
/// reciben el servicio por parámetro. Esto es solo para los dos enganches que
/// viven en código ajeno y no tienen a quién pedírselo.
abstract final class GroupScope {
  static final ValueNotifier<GroupService?> _service = ValueNotifier(null);

  /// El servicio tal cual se inyectó; null = la función no existe aquí.
  static ValueListenable<GroupService?> get listenable => _service;

  static void attach(GroupService service) => _service.value = service;

  /// Para pruebas y para apagar la función sin reiniciar.
  static void detach() => _service.value = null;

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
}
