import 'package:flutter/foundation.dart';

import '../../repositories/prefs/copia_prefs.dart';
import '../../utils/credential_scrubber.dart';

/// Lo que otra parte de la app tiene que hacer después de restaurar, deshacer o
/// recuperar una restauración a medias; por ejemplo, que la sincronización
/// olvide lo que recordaba del estado anterior. Si no, tomaría por borrado lo
/// que falta en la copia y lo borraría en los demás aparatos.
///
/// No basta con el evento `backup_restored`: se pierde si la app muere justo
/// después. Aquí queda anotado hasta que cada interesado lo atiende.
///
///     await RestoreHooks.register('drive_sync', (at) => sync.forgetLocal(at));
///
/// El valor que llega es la **época de restauración**. Lo restaurado conserva
/// sus fechas originales, así que quien compare fechas entre aparatos debe usar
/// la más reciente de las dos: una lápida anterior a la época no puede borrar lo
/// que el usuario acaba de recuperar.
abstract final class RestoreHooks {
  static final _handlers = <String, Future<void> Function(DateTime at)>{};

  /// Registra al interesado [id] y, si hubo una restauración que no llegó a
  /// atender (aunque fuera en otra ejecución de la app), lo llama ya. Hay que
  /// esperarlo antes de empezar a sincronizar. Si [handler] lanza, se le
  /// volverá a llamar en el próximo registro.
  static Future<void> register(
    String id,
    Future<void> Function(DateTime at) handler,
  ) {
    _handlers[id] = handler;
    return _call(id, handler);
  }

  /// Fecha de la última restauración, o null si nunca hubo.
  static Future<DateTime?> epoch() async {
    final ms = await backupRestoredAt.read();
    return ms == 0 ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  static Future<void> markRestored() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = await backupRestoredAt.read();
    // Siempre avanza, aunque el reloj del aparato haya retrocedido.
    await backupRestoredAt.write(now > last ? now : last + 1);
  }

  static Future<void> notify() async {
    for (final e in Map.of(_handlers).entries) {
      await _call(e.key, e.value);
    }
  }

  static Future<void> _call(
    String id,
    Future<void> Function(DateTime at) handler,
  ) async {
    final at = await backupRestoredAt.read();
    final done = backupRestoreHandled.of(id);
    if (at <= await done.read()) return;
    try {
      await handler(DateTime.fromMillisecondsSinceEpoch(at));
      await done.write(at);
    } catch (e) {
      debugPrint('RestoreHooks: $id pendiente: ${scrubCredentials(e)}');
    }
  }

  @visibleForTesting
  static void debugReset() => _handlers.clear();
}
