// La compuerta de «Grabar». Apagada de fábrica: sin ella no hay ficha ni botón
// «Grabar», ni marca «REC», ni «Grabaciones», ni servicio de Android que
// arrancar, y el directo hace exactamente lo de siempre. Se enciende al
// compilar (`--dart-define=RENSI_GRABAR=true`) y viene encendida en la
// compilación de pruebas (QA), para validarla en aparatos.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';

abstract final class RecordingGate {
  static const _build = bool.fromEnvironment('RENSI_GRABAR');

  /// Solo para las pruebas: lo que se quiera que conteste [on].
  @visibleForTesting
  static bool? debugOverride;

  /// ¿Existe «Grabar» en esta compilación? (En las pruebas automáticas sí,
  /// salvo la que comprueba que apagada no deja rastro.)
  static bool get on =>
      debugOverride ??
      (_build || kRensiQa || Platform.environment.containsKey('FLUTTER_TEST'));
}
