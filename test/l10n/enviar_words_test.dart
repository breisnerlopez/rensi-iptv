import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// El vocabulario de «Enviar a…», «Traer aquí» y «Conectar el móvil»: se dice
/// «aparato» y «conectado», y nada de jerga de redes.
void main() {
  final dir = Directory('lib/l10n/src/enviar');
  Map<String, String> read(String lang) => {
        for (final e in (jsonDecode(
                    File('${dir.path}/$lang.arb').readAsStringSync())
                as Map<String, dynamic>)
            .entries)
          if (!e.key.startsWith('@')) e.key: '${e.value}',
      };

  test('ni «sincron», «emparej», «relevo», «dispositivo» ni «instantáne» en '
      'ningún idioma', () {
    final banned = RegExp('sincron|emparej|relevo|dispositivo|instantáne',
        caseSensitive: false);
    for (final f in dir.listSync().whereType<File>()) {
      final lang = f.uri.pathSegments.last.replaceAll('.arb', '');
      for (final e in read(lang).entries) {
        expect(banned.hasMatch(e.value), isFalse,
            reason: '$lang · ${e.key}: ${e.value}');
      }
    }
  });

  test('en español, ni servidor, puerto, IP, token, sesión, certificado ni '
      'emparejar; la red de casa es «wifi»', () {
    final jargon = RegExp(
        r'servidor|puerto|\bIP\b|token|sesi[oó]n|certificado|\bred\b',
        caseSensitive: false);
    for (final e in read('es').entries) {
      expect(jargon.hasMatch(e.value), isFalse, reason: '${e.key}: ${e.value}');
    }
  });

  test('en inglés, ni server, port, IP, token, session, certificate ni pair',
      () {
    final jargon = RegExp(
        r'\bserver|\bport\b|\bIP\b|token|session|certificate|\bpair',
        caseSensitive: false);
    for (final e in read('en').entries) {
      expect(jargon.hasMatch(e.value), isFalse, reason: '${e.key}: ${e.value}');
    }
  });

  test('ningún texto pasa de lo que cabe en 2–3 líneas de la TV', () {
    for (final f in dir.listSync().whereType<File>()) {
      final lang = f.uri.pathSegments.last.replaceAll('.arb', '');
      for (final e in read(lang).entries) {
        expect(e.value.runes.length, lessThanOrEqualTo(210),
            reason: '$lang · ${e.key}');
      }
    }
  });
}
