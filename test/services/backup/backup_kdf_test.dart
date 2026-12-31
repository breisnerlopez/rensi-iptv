import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart';
import 'package:rensi_iptv/services/backup/backup_kdf.dart';

String hex(List<int> bytes) =>
    [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

void main() {
  final portable = BackupKdf(library: 'no-existe.so');
  late BackupKdf native;
  late Directory build;

  // El mismo C que lleva el APK, compilado para este equipo.
  setUpAll(() {
    build = Directory.systemTemp.createTempSync('rensi_kdf');
    final out = '${build.path}/librensi_kdf.so';
    final result = Process.runSync('cc', [
      '-shared', '-fPIC', '-O2', '-Wall', '-Wextra', '-Werror', //
      'android/app/src/main/cpp/rensi_kdf.c', '-o', out,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    native = BackupKdf(library: out);
  });
  tearDownAll(() => build.deleteSync(recursive: true));

  Uint8List bytes(String s) => utf8.encode(s);

  test('vectores publicados de PBKDF2-HMAC-SHA256', () {
    expect((native.isNative, portable.isNative), (true, false));
    for (final kdf in [native, portable]) {
      expect(hex(kdf.derive('password', bytes('salt'), 1)),
          '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b');
      expect(hex(kdf.derive('password', bytes('salt'), 4096)),
          'c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa98134a');
    }
  });

  test('nativo, Dart y package:cryptography dan la misma clave', () async {
    final salt = Uint8List.fromList(List.generate(16, (i) => i * 17));
    for (final password in [
      '', 'a', 'Contraseña con ñ y 🔒', 'x' * 55, 'x' * 63, 'x' * 64, //
      'x' * 65, 'é' * 100,
    ]) {
      final reference = await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: 300,
        bits: 256,
      ).deriveKey(secretKey: SecretKey(bytes(password)), nonce: salt);
      final expected = hex(await reference.extractBytes());
      expect(hex(native.derive(password, salt, 300)), expected);
      expect(hex(portable.derive(password, salt, 300)), expected);
    }
  });

  test('el coste se ajusta al aparato sin bajar del mínimo ni pasar del techo',
      () {
    int fit(int ms) => BackupKdf.fit(10000, Duration(milliseconds: ms));
    expect(fit(1000), BackupKdf.minIterations);
    expect(fit(20), 400000);
    expect(fit(1), BackupKdf.maxIterations);
    expect(BackupKdf.fit(10000, Duration.zero), BackupKdf.maxIterations);
    expect(BackupKdf.minIterations, greaterThanOrEqualTo(200000));
    expect(BackupKdf.maxIterations,
        lessThanOrEqualTo(BackupKdf.readableIterations.max));
    expect(native.cost(),
        inInclusiveRange(BackupKdf.minIterations, BackupKdf.maxIterations));
  });

  const header = BackupHeader(formatVersion: 2, includesSecrets: false);

  test('el coste usado va en la cabecera del archivo', () async {
    final file = await BackupCodec.encode(header, const {'a': 1},
        passphrase: 'clave');
    expect(ByteData.sublistView(file, 9, 13).getUint32(0),
        inInclusiveRange(BackupKdf.minIterations, BackupKdf.maxIterations));
    final back = await BackupCodec.decode(file, passphrase: 'clave');
    expect(back.header.formatVersion, 2);
    await expectLater(
      BackupCodec.decode(file, passphrase: 'otra'),
      throwsA(isA<BackupFormatException>()
          .having((e) => e.code, 'code', 'backup_passphrase_invalid')),
    );
  });

  test('abre las copias cifradas por las versiones anteriores', () async {
    // Como las escribían: `package:cryptography`, 200.000 vueltas fijas.
    final plain = await BackupCodec.encode(header, const {'a': 1});
    final salt = Uint8List.fromList(List.generate(16, (i) => i));
    final nonce = Uint8List.fromList(List.generate(12, (i) => 99 - i));
    final key = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 200000,
      bits: 256,
    ).deriveKey(secretKey: SecretKey(bytes('contraseña')), nonce: salt);
    final box = await AesGcm.with256bits()
        .encrypt(plain, secretKey: key, nonce: nonce);
    final old = Uint8List.fromList([
      ...'AIPBAKv1'.codeUnits, 1, 0, 3, 13, 64, ...salt, ...nonce, //
      ...box.cipherText, ...box.mac.bytes,
    ]);
    final back = await BackupCodec.decode(old, passphrase: 'contraseña');
    expect(back.header.includesSecrets, isFalse);
  });
}
