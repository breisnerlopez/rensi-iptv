import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/security/pin_hash.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _hex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

Future<List<int>> _reference(
  String pin,
  List<int> salt,
  int iterations,
) async =>
    (await Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: iterations,
          bits: 256,
        ).deriveKey(secretKey: SecretKey(utf8.encode(pin)), nonce: salt))
        .extractBytes();

/// Como lo guardaba la 2.23: sin coste y con la otra implementación.
Future<String> _oldPin(String pin) async {
  final salt = List<int>.generate(16, (i) => i * 11);
  final hash = await _reference(pin, salt, 120000);
  return '${base64Encode(salt)}:${base64Encode(hash)}';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const storage = FlutterSecureStorage();
  Future<String?> stored() => storage.read(key: 'parental.pin');

  group('PBKDF2-HMAC-SHA256', () {
    // RFC 7914 §11 (primeros 32 octetos) y los vectores habituales.
    for (final (password, salt, n, expected) in [
      (
        'passwd',
        'salt',
        1,
        '55ac046e56e3089fec1691c22544b605f94185216dde0465e68b9d57c20dacbc',
      ),
      (
        'password',
        'salt',
        1,
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      ),
      (
        'password',
        'salt',
        4096,
        'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a',
      ),
    ]) {
      test('$password / $n', () {
        expect(
          _hex(pbkdf2Sha256(utf8.encode(password), utf8.encode(salt), n)),
          expected,
        );
      });
    }

    test(
      'igual que package:cryptography con claves y sales de todo tamaño',
      () async {
        for (final size in [0, 1, 51, 52, 55, 56, 63, 64, 65, 130]) {
          final text = 'k' * (size + 1);
          final salt = List<int>.generate(size + 1, (i) => i & 0xff);
          expect(
            pbkdf2Sha256(utf8.encode(text), salt, 3),
            await _reference(text, salt, 3),
            reason: 'tamaño $size',
          );
        }
      },
    );
  });

  test('el coste se ajusta al aparato, entre un mínimo y un máximo', () {
    // 12,5 µs por vuelta: 300 ms son 24.000.
    expect(PinCost.fit(2000, const Duration(milliseconds: 25)), 24000);
    expect(PinCost.fit(2000, const Duration(seconds: 1)), PinCost.min);
    expect(PinCost.fit(2000, Duration.zero), PinCost.max);
  });

  test('lee los dos formatos y rechaza lo demás', () {
    final now = PinHash.of('1234', iterations: 5);
    expect(PinHash.tryParse(now.encode())!.iterations, 5);
    expect(PinHash.tryParse(now.encode())!.matches('1234'), isTrue);
    expect(PinHash.tryParse(now.encode())!.matches('1235'), isFalse);
    final hash = base64Encode(List.filled(32, 1));
    expect(PinHash.tryParse('c2Fs:$hash')!.iterations, PinCost.legacy);
    for (final bad in [
      '', 'x', 'c2Fs:', 'c2Fs:%%', 'c2Fs:aGFzaA==', 'c2Fs:aGFzaA==:20000', 'c2Fs:$hash:', 'c2Fs:$hash:0', //
      'c2Fs:$hash:-3', 'c2Fs:$hash:999999999', 'c2Fs:$hash:5:5',
    ]) {
      expect(PinHash.tryParse(bad), isNull, reason: bad);
    }
  });

  group('en el servicio', () {
    final service = ParentalService.instance;
    setUp(() {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({});
      service.relock();
    });

    test('un PIN antiguo abre y se guarda con el coste nuevo', () async {
      final old = await _oldPin('1234');
      await storage.write(key: 'parental.pin', value: old);

      expect(await service.verifyPin('0000'), isFalse);
      expect(await stored(), old, reason: 'un fallo no lo toca');

      expect(await service.verifyPin('1234'), isTrue);
      final migrated = PinHash.tryParse((await stored())!)!;
      expect(migrated.legacy, isFalse);
      expect(migrated.iterations, inInclusiveRange(PinCost.min, PinCost.max));

      final raw = await stored();
      service.relock();
      expect(await service.verifyPin('0000'), isFalse);
      expect(await service.verifyPin('1234'), isTrue);
      expect(await stored(), raw, reason: 'solo se migra una vez');
    });

    test('un coste por debajo del mínimo se sube al primer acierto', () async {
      await storage.write(
          key: 'parental.pin', value: PinHash.of('1234', iterations: 1).encode());
      expect(await service.verifyPin('1234'), isTrue);
      expect(PinHash.tryParse((await stored())!)!.iterations,
          greaterThanOrEqualTo(PinCost.min));
      service.relock();
      expect(await service.verifyPin('1234'), isTrue);
    });

    test('una comprobación cancelada no abre; fallarla sí cuenta', () async {
      await service.setPin('1234');
      service.relock();
      expect(await service.verifyPin('1234', cancelled: () => true), isFalse);
      expect(service.isUnlocked, isFalse);
      for (var i = 0; i < ParentalService.maxAttempts; i++) {
        await service.verifyPin('0000', cancelled: () => true);
      }
      expect(await service.blockedFor(), greaterThan(Duration.zero));
    });

    test('la copia admite los dos formatos', () async {
      final pin = PrefsRegistry.secrets.singleWhere(
        (s) => s.name == 'parental.pin',
      );
      final old = await _oldPin('1234');
      await service.setPin('1234');
      final now = (await stored())!;
      expect(pin.normalize!(old), old);
      expect(pin.normalize!(now), now);
      expect(pin.normalize!('sin-formato'), isNull);
    });
  });

  test('presupuesto: el coste máximo cabe de sobra en el ejecutor', () {
    // La TV lenta tarda unas 15 veces más que un PC: 1,5 s allí son 100 ms aquí.
    // Se toma la mejor de varias para no medir la carga del ejecutor, y se deja
    // margen: con la implementación anterior (~4 µs por vuelta) no cabe.
    pbkdf2Sha256(const [1], const [2], 5000);
    var best = const Duration(days: 1);
    for (var i = 0; i < 7; i++) {
      final watch = Stopwatch()..start();
      pbkdf2Sha256(utf8.encode('1234'), List.filled(16, 7), PinCost.max);
      if (watch.elapsed < best) best = watch.elapsed;
    }
    printOnFailure('${PinCost.max} vueltas: ${best.inMilliseconds} ms');
    expect(best, lessThan(const Duration(milliseconds: 150)));
  });
}
