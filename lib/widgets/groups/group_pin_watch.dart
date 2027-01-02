import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/services/parental_service.dart';

/// Avisa cuando el PIN parental pasa de dado a cerrado (vence el periodo de
/// gracia, o alguien bloquea) o al revés, con una pantalla del grupo abierta:
/// lo que se decidió enseñar con el PIN dado hay que volver a decidirlo.
///
/// El servicio del PIN no avisa de que la gracia vence; se mira cada poco,
/// que es leer un booleano.
class GroupPinWatch {
  GroupPinWatch(this.onChanged, {Duration every = const Duration(seconds: 5)})
      : _was = ParentalService.instance.isUnlocked {
    _timer = Timer.periodic(every, (_) => _check());
  }

  final VoidCallback onChanged;
  bool _was;
  Timer? _timer;

  void _check() {
    final now = ParentalService.instance.isUnlocked;
    if (now == _was) return;
    _was = now;
    onChanged();
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
