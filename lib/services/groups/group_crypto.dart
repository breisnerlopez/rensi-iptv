import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:rensi_iptv/services/backup/backup_kdf.dart';

/// Código de invitación: 8 caracteres de un alfabeto de 32 sin letras que se
/// confunden al leerlas en voz alta o escribirlas con el mando (O, I, L, U).
abstract final class GroupCode {
  static const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const length = 8;

  /// Lo que lleva el QR delante del código.
  static const qrPrefix = 'rensi-grupo:';

  static String generate([Random? random]) {
    final r = random ?? Random.secure();
    return [for (var i = 0; i < length; i++) alphabet[r.nextInt(32)]].join();
  }

  /// `K7QM-2XRD`.
  static String format(String code) => code.length <= 4
      ? code
      : '${code.substring(0, 4)}-${code.substring(4)}';

  /// Lo que se escribió o se leyó de un QR, a código; null si no lo es.
  static String? parse(String input) {
    var s = input.trim();
    if (s.toLowerCase().startsWith(qrPrefix)) s = s.substring(qrPrefix.length);
    final b = StringBuffer();
    for (final ch in s.toUpperCase().split('')) {
      if (ch == '-' || ch == ' ') continue;
      final fixed = switch (ch) { 'O' => '0', 'I' || 'L' => '1', _ => ch };
      if (!alphabet.contains(fixed)) return null;
      b.write(fixed);
    }
    final code = b.toString();
    return code.length == length ? code : null;
  }
}

/// Lo que sale de un código: dónde está la invitación y con qué se abre.
class GroupCodeKeys {
  const GroupCodeKeys(this.inviteId, this.wrapKey);
  final String inviteId;
  final Uint8List wrapKey;
}

/// Cifrado de extremo a extremo del grupo. El servicio guarda lo que sale de
/// aquí y no puede leerlo: la clave del grupo nunca pasa por él, y el código de
/// invitación tampoco (solo un identificador derivado con PBKDF2, que no se
/// puede invertir probando códigos a un coste asumible).
class GroupCrypto {
  GroupCrypto({
    this.iterations = 300000,
    Future<Uint8List> Function(String code, int iterations)? kdf,
    Random? random,
  })  : _kdf = kdf ?? _derive,
        _random = random ?? Random.secure();

  final int iterations;
  final Future<Uint8List> Function(String code, int iterations) _kdf;
  final Random _random;

  static const _salt = 'rensi-grupos-v1';
  static const _version = 1;
  static const _nonce = 12, _mac = 16;
  static final _aes = AesGcm.with256bits();

  /// Bloquea un hilo casi un segundo en una TV: va aparte.
  static Future<Uint8List> _derive(String code, int iterations) => Isolate.run(
      () => BackupKdf().derive(code, utf8.encode(_salt), iterations));

  Uint8List randomBytes(int n) =>
      Uint8List.fromList(List.generate(n, (_) => _random.nextInt(256)));

  String randomId([int bytes = 16]) => _hex(randomBytes(bytes));

  Uint8List newGroupKey() => randomBytes(32);

  static String _hex(List<int> bytes) =>
      [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

  Future<GroupCodeKeys> keysOf(String code) async {
    final master = SecretKey(await _kdf(code, iterations));
    Future<List<int>> part(String label) async =>
        (await Hmac.sha256().calculateMac(utf8.encode(label), secretKey: master))
            .bytes;
    return GroupCodeKeys(
      _hex((await part('invite-id')).sublist(0, 16)),
      Uint8List.fromList(await part('wrap-key')),
    );
  }

  Future<Uint8List> wrapKey(Uint8List groupKey, GroupCodeKeys keys) =>
      _encrypt(groupKey, keys.wrapKey, 'wrap|${keys.inviteId}');

  /// Null si el código no es el de esa invitación.
  Future<Uint8List?> unwrapKey(Uint8List wrapped, GroupCodeKeys keys) =>
      _decrypt(wrapped, keys.wrapKey, 'wrap|${keys.inviteId}');

  /// Comprime y cifra. [context] ata el resultado a su sitio (grupo y miembro):
  /// un documento copiado a otro sitio no se abre.
  Future<Uint8List> seal(Object json, Uint8List groupKey, String context) =>
      _encrypt(
        Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(json)))),
        groupKey,
        context,
      );

  /// Null si no se puede abrir: otra clave, dañado o de otro sitio.
  Future<Object?> open(
      Uint8List sealed, Uint8List groupKey, String context) async {
    final plain = await _decrypt(sealed, groupKey, context);
    if (plain == null) return null;
    try {
      return jsonDecode(utf8.decode(gzip.decode(plain)));
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> _encrypt(
      Uint8List plain, Uint8List key, String context) async {
    final box = await _aes.encrypt(
      plain,
      secretKey: SecretKey(key),
      nonce: randomBytes(_nonce),
      aad: utf8.encode(context),
    );
    return Uint8List.fromList([_version, ...box.concatenation()]);
  }

  Future<Uint8List?> _decrypt(
      Uint8List sealed, Uint8List key, String context) async {
    if (sealed.length < 1 + _nonce + _mac || sealed[0] != _version) return null;
    try {
      final box = SecretBox.fromConcatenation(
        sealed.sublist(1),
        nonceLength: _nonce,
        macLength: _mac,
      );
      return Uint8List.fromList(await _aes.decrypt(
        box,
        secretKey: SecretKey(key),
        aad: utf8.encode(context),
      ));
    } catch (_) {
      return null;
    }
  }
}
