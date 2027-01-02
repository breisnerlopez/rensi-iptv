// La compuerta de «Grabar». Apagada de fábrica: sin ella no hay ficha ni botón
// «Grabar», ni marca «REC», ni «Grabaciones», ni servicio de Android que
// arrancar, y el directo hace exactamente lo de siempre.
//
// Es un interruptor de EJECUCIÓN oculto, para validar en aparatos sin otra
// compilación: la preferencia de aparato `qa_grabar=1`, que solo sabe escribir
// la app de pruebas (`--es qa_pref qa_grabar=1`, docs/QA.md). La app real no
// tiene por dónde encenderla.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/qa/qa_mode.dart';
import 'package:rensi_iptv/repositories/prefs/qa_prefs.dart';

abstract final class RecordingGate {
  /// Solo para las pruebas: lo que se quiera que conteste [on].
  @visibleForTesting
  static bool? debugOverride;

  /// Lo leído de la preferencia; null si aún no se ha leído.
  static bool? _loaded;

  /// Lee el interruptor. Al arrancar, y cuando la app de pruebas lo cambia.
  /// [qa]: solo cuenta en la app de pruebas.
  static Future<void> load({bool qa = kRensiQa}) async {
    try {
      _loaded = qa && await qaGrabar.read() == 1;
    } catch (_) {
      _loaded = false;
    }
  }

  /// Olvida lo leído (pruebas).
  @visibleForTesting
  static void debugForget() => _loaded = null;

  /// ¿Existe «Grabar» ahora? (En las pruebas automáticas que no leen el
  /// interruptor, sí: las de grabar la necesitan; la que comprueba que
  /// apagada no deja rastro la apaga.)
  static bool get on =>
      debugOverride ??
      _loaded ??
      Platform.environment.containsKey('FLUTTER_TEST');
}
