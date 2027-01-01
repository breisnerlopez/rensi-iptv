import 'dart:io' show gzip;
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/security/pin_hash.dart' show pbkdf2Sha256;
import 'package:rensi_iptv/services/groups/group_crypto.dart';

/// El mismo cálculo que en la app, con pocas vueltas y sin hilo aparte.
GroupCrypto fastCrypto([int seed = 1]) => GroupCrypto(
      iterations: 50,
      kdf: (code, n) async =>
          pbkdf2Sha256(utf8.encode(code), utf8.encode('rensi-grupos-v1'), n),
      random: Random(seed),
    );

void main() {
  test('no se infla más de lo razonable: lo que pasa del tope se descarta '
      'sin llegar a ocupar la memoria', () async {
    final c = fastCrypto();
    final key = c.newGroupKey();
    final small = await c.seal({'t': 'a' * 100000}, key, 'g|m');
    expect((await c.open(small, key, 'g|m') as Map)['t'], hasLength(100000));
    // 200 MB de ceros caben en 200 kB comprimidos.
    final bomb = gzip.encode(Uint8List(200 * 1024 * 1024));
    expect(bomb.length, lessThan(250000));
    final watch = Stopwatch()..start();
    expect(GroupCrypto.inflate(bomb), isNull);
    expect(watch.elapsedMilliseconds, lessThan(2000));
    expect(GroupCrypto.inflate(gzip.encode([1, 2, 3])), [1, 2, 3]);
    expect(GroupCrypto.inflate([1, 2, 3]), isNull);
    final big = await c.seal({'t': '0' * (5 * 1024 * 1024)}, key, 'g|m');
    expect(await c.open(big, key, 'g|m'), isNull);
  });

  test('el enlace de invitación lleva el código tras la almohadilla y se '
      'vuelve a leer al pegarlo', () {
    expect(GroupCode.link('K7QM2XRD9ABC'), isNull,
        reason: 'sin página publicada se comparte el código');
    final link =
        GroupCode.link('K7QM2XRD9ABC', base: 'https://ejemplo.github.io/grupo/');
    expect(link, 'https://ejemplo.github.io/grupo/#K7QM-2XRD-9ABC');
    expect(GroupCode.parse(link!), 'K7QM2XRD9ABC');
    expect(GroupCode.parse('  $link \n'), 'K7QM2XRD9ABC');
    expect(GroupCode.parse('https://ejemplo.github.io/grupo/'), isNull);
    expect(GroupCode.parse('https://ejemplo.github.io/#no'), isNull);
  });

  group('código de invitación', () {
    test('doce caracteres de un alfabeto sin letras que se confunden', () {
      expect(GroupCode.alphabet.length, 32);
      expect(GroupCode.alphabet.split('').toSet().length, 32);
      for (final bad in ['O', 'I', 'L', 'U']) {
        expect(GroupCode.alphabet.contains(bad), isFalse);
      }
      final r = Random(3);
      for (var i = 0; i < 200; i++) {
        final code = GroupCode.generate(r);
        expect(code.length, 12);
        expect(GroupCode.parse(code), code);
        expect(GroupCode.parse(GroupCode.format(code)), code);
      }
    });

    test('se entiende como se escriba: guion, minúsculas, QR, O por 0', () {
      expect(GroupCode.format('K7QM2XRD9ABC'), 'K7QM-2XRD-9ABC');
      expect(GroupCode.parse(' k7qm-2xrd-9abc '), 'K7QM2XRD9ABC');
      expect(GroupCode.parse('rensi-grupo:K7QM2XRD9ABC'), 'K7QM2XRD9ABC');
      expect(GroupCode.parse('OIL123456789'), '011123456789');
      expect(GroupCode.format('K7QM2X'), 'K7QM-2X');
    });

    test('lo que no es un código no lo es', () {
      for (final bad in [
        '',
        'K7QM',
        // El corto de antes ya no vale.
        'K7QM2XRD',
        'K7QM2XRD9ABCD',
        'K7QM2XRD9AB!',
        'K7QMUXRD9ABC',
      ]) {
        expect(GroupCode.parse(bad), isNull, reason: bad);
      }
    });
  });

  group('claves del código', () {
    test('el mismo código da lo mismo en cualquier aparato', () async {
      final a = await fastCrypto(1).keysOf('K7QM2XRD9ABC');
      final b = await fastCrypto(9).keysOf('K7QM2XRD9ABC');
      expect(a.inviteId, b.inviteId);
      expect(a.wrapKey, b.wrapKey);
      expect(a.inviteId, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(a.wrapKey.length, 32);
    });

    test('otro código, otra invitación y otra clave', () async {
      final c = fastCrypto();
      final a = await c.keysOf('K7QM2XRD9ABC'), b = await c.keysOf('K7QM2XRD9ABC9ABE');
      expect(a.inviteId, isNot(b.inviteId));
      expect(a.wrapKey, isNot(b.wrapKey));
    });

    test('el identificador no deja ver el código ni la clave', () async {
      final k = await fastCrypto().keysOf('K7QM2XRD9ABC');
      expect(k.inviteId.toUpperCase().contains('K7QM'), isFalse);
      final hex = [
        for (final b in k.wrapKey) b.toRadixString(16).padLeft(2, '0'),
      ].join();
      expect(hex.contains(k.inviteId), isFalse);
      expect(k.inviteId.contains(hex.substring(0, 16)), isFalse);
    });

    test('las vueltas cuentan: con otras, otra clave', () async {
      final a = await fastCrypto().keysOf('K7QM2XRD9ABC');
      final b = await GroupCrypto(
        iterations: 51,
        kdf: (code, n) async => pbkdf2Sha256(
            utf8.encode(code), utf8.encode('rensi-grupos-v1'), n),
      ).keysOf('K7QM2XRD9ABC');
      expect(a.inviteId, isNot(b.inviteId));
    });

    test('la app no baja de 300 000 vueltas', () {
      expect(GroupCrypto().iterations, greaterThanOrEqualTo(300000));
    });
  });

  group('clave del grupo', () {
    test('se envuelve con el código y solo ese código la abre', () async {
      final c = fastCrypto();
      final key = c.newGroupKey();
      final good = await c.keysOf('K7QM2XRD9ABC');
      final wrapped = await c.wrapKey(key, good);
      expect(await c.unwrapKey(wrapped, good), key);
      expect(await c.unwrapKey(wrapped, await c.keysOf('K7QM2XRD9ABC9ABE')), isNull);
      // La envoltura no contiene la clave.
      expect(base64Encode(wrapped).contains(base64Encode(key)), isFalse);
    });

    test('cada clave y cada identificador son distintos', () {
      final c = GroupCrypto();
      expect(c.newGroupKey(), isNot(c.newGroupKey()));
      expect(c.newGroupKey().length, 32);
      expect(c.randomId(), isNot(c.randomId()));
      expect(c.randomId().length, 32);
    });
  });

  group('documentos', () {
    final doc = {
      'v': 1,
      'records': {
        'progress': {
          'm:603': {
            'a': 5,
            'd': {'n': 'Matrix', 'p': 1}
          }
        }
      }
    };

    test('ida y vuelta', () async {
      final c = fastCrypto();
      final key = c.newGroupKey();
      final sealed = await c.seal(doc, key, 'g|u1');
      expect(await c.open(sealed, key, 'g|u1'), doc);
    });

    test('lo cifrado no deja leer nada', () async {
      final c = fastCrypto();
      final sealed = await c.seal(doc, c.newGroupKey(), 'g|u1');
      final text = latin1.decode(sealed);
      expect(text.contains('Matrix'), isFalse);
      expect(text.contains('m:603'), isFalse);
      expect(text.contains('records'), isFalse);
    });

    test('dos veces lo mismo no da lo mismo', () async {
      final c = fastCrypto();
      final key = c.newGroupKey();
      expect(await c.seal(doc, key, 'g|u1'),
          isNot(await c.seal(doc, key, 'g|u1')));
    });

    test('no se abre con otra clave, en otro sitio ni si lo tocan', () async {
      final c = fastCrypto();
      final key = c.newGroupKey();
      final sealed = await c.seal(doc, key, 'g|u1');
      expect(await c.open(sealed, c.newGroupKey(), 'g|u1'), isNull);
      // El documento de un miembro puesto en el sitio de otro.
      expect(await c.open(sealed, key, 'g|u2'), isNull);
      expect(await c.open(sealed, key, 'otro|u1'), isNull);
      for (final i in [0, 1, 13, sealed.length ~/ 2, sealed.length - 1]) {
        final bad = Uint8List.fromList(sealed)..[i] ^= 1;
        expect(await c.open(bad, key, 'g|u1'), isNull, reason: 'byte $i');
      }
      expect(await c.open(Uint8List(0), key, 'g|u1'), isNull);
      expect(await c.open(Uint8List(20), key, 'g|u1'), isNull);
    });

    test('un historial de 500 títulos cabe de sobra en un documento',
        () async {
      final c = fastCrypto();
      final big = {
        'v': 1,
        'records': {
          'progress': {
            for (var i = 0; i < 500; i++)
              'e:${1000 + i}:${i % 9}:${i % 24}': {
                'a': 1767200000000 + i * 977,
                'd': {
                  'n': 'Una serie con un título más bien largo $i',
                  'y': 1990 + i % 35,
                  'p': 1234567 + i * 31,
                  'd': 3000000 + i * 17,
                }
              },
          },
        },
      };
      final sealed = await c.seal(big, c.newGroupKey(), 'g|u1');
      expect(sealed.length, lessThan(40000));
    });
  });
}
