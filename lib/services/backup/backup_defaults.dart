import 'package:flutter/foundation.dart';

import '../../utils/responsive_helper.dart';
import 'backup_local_store.dart';

/// Dónde se propone guardar una copia local. Solo es lo que sale marcado de
/// entrada: todos los sitios se pueden elegir.
abstract final class BackupDefaults {
  /// PENDIENTE DE DECISIÓN DEL DUEÑO. En la TV, la copia sin contraseña lleva
  /// las claves a la vista y otras apps pueden leer Descargas. A `true`, ahí se
  /// propone la carpeta de la app, que otras apps no leen pero que Android borra
  /// al desinstalar. También mueve la copia automática (va siempre sin
  /// contraseña) de quien no haya elegido sitio.
  static const tvPlainInApp = false;

  @visibleForTesting
  static bool? debugTvPlainInApp;

  /// ¿Depende el sitio de si lleva contraseña? Entonces se pregunta antes.
  static bool get byProtection =>
      (debugTvPlainInApp ?? tvPlainInApp) && ResponsiveHelper.isTelevisionDevice;

  /// [plain]: lleva claves y va sin contraseña.
  static BackupPlace place({required bool plain}) =>
      plain && byProtection ? BackupPlace.app : BackupPlace.downloads;
}
