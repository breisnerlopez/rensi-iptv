import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/cast_sender_controller.dart';

/// «Enviar a la TV» en la barra superior: conectar sin tener nada abierto.
///
/// ÚNICO punto en el que el armazón toca el casting. Quien sepa hacerlo pone
/// aquí su función al arrancar (`CastEntry.openRemote = startCastRemote`);
/// mientras no haya ninguna, el botón no se enseña.
abstract final class CastEntry {
  static Future<void> Function(BuildContext context)? openRemote;

  static bool get available => openRemote != null;

  /// ¿Hay ya algo sonando en la TV?
  static bool activeIn(BuildContext context) =>
      context.watch<CastSenderController?>()?.isCasting ?? false;
}
