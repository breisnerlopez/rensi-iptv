import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:rensi_iptv/services/backup/backup_kdf.dart';

/// Código de invitación: 12 caracteres (60 bits) de un alfabeto de 32 sin
/// letras que se confunden al leerlas en voz alta o escribirlas con el mando
/// (O, I, L, U). Se enseña en tres grupos de cuatro.
abstract final class GroupCode {
  static const alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  static const length = 12;

  /// Lo que lleva el QR delante del código.
  static const qrPrefix = 'rensi-grupo:';

  static String generate([Random? random]) {
    final r = random ?? Random.secure();
    return [for (var i = 0; i < length; i++) alphabet[r.nextInt(32)]].join();
  }

  /// `K7QM-2XRD-9ABC`. También sirve para lo que se lleva tecleado.
  static String format(String code) => [
        for (var i = 0; i < code.length; i += 4)
          code.substring(i, i + 4 > code.length ? code.length : i + 4),
      ].join('-');

  /// El enlace que se comparte: el código va tras la almohadilla, que el
  /// navegador no manda a ningún servidor. Null si la app se compiló sin
  /// página de invitación: entonces se comparte el código a secas.
  static String? link(String code, {String base = linkBase}) {
    final b = base.trim();
    return b.isEmpty ? null : '${b.split('#').first}#${format(code)}';
  }

  /// Dónde está publicada la página de invitación (`--dart-define`).
  static const linkBase = String.fromEnvironment('GRUPOS_LINK_BASE');

  /// Lo que se escribió, se pegó (el código o el enlace entero) o se leyó de
  /// un QR, a código; null si no lo es.
  static String? parse(String input) {
    var s = input.trim();
    if (s.toLowerCase().startsWith(qrPrefix)) s = s.substring(qrPrefix.length);
    // De un enlace, lo que va tras la almohadilla.
    if (s.contains('#')) s = s.substring(s.lastIndexOf('#') + 1);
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
/// aquí y no puede leerlo: la clave del grupo nunca pasa por él, y el código
/// de invitación tampoco: solo un identificador derivado con PBKDF2. Quien
/// tuviera la base de datos podría probar códigos contra ese identificador
/// (la sal es fija: no puede ser de cada invitación, porque con él se busca);
/// lo encarecen los 60 bits del código y las vueltas, y lo acota que la
/// invitación caduca. Ver docs/dev/grupos.md, «Cifrado».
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

  /// Envuelve lo que lleva la invitación: la clave del grupo y, en la de
  /// aparato, también la semilla de la persona.
  Future<Uint8List> wrapKey(Uint8List payload, GroupCodeKeys keys) =>
      _encrypt(payload, keys.wrapKey, 'wrap|${keys.inviteId}');

  /// Null si el código no es el de esa invitación.
  Future<Uint8List?> unwrapKey(Uint8List wrapped, GroupCodeKeys keys) =>
      _decrypt(wrapped, keys.wrapKey, 'wrap|${keys.inviteId}');

  /// Comprime y cifra. [context] ata el resultado a su sitio (grupo y miembro):
  /// un documento copiado a otro sitio no se abre.
  Future<Uint8List> seal(Object json, Uint8List groupKey, String context) =>
      sealBytes(utf8.encode(jsonEncode(json)), groupKey, context);

  /// Lo mismo, con el JSON ya escrito.
  Future<Uint8List> sealBytes(
          List<int> json, Uint8List groupKey, String context) =>
      _encrypt(Uint8List.fromList(gzip.encode(json)), groupKey, context);

  /// Null si no se puede abrir: otra clave, dañado o de otro sitio.
  Future<Object?> open(
      Uint8List sealed, Uint8List groupKey, String context) async {
    final plain = await _decrypt(sealed, groupKey, context);
    if (plain == null) return null;
    try {
      final raw = inflate(plain);
      return raw == null ? null : jsonDecode(utf8.decode(raw));
    } catch (_) {
      return null;
    }
  }

  /// Lo más que puede ocupar un documento ya descomprimido. Los de verdad no
  /// llegan ni a la décima parte.
  static const maxPlain = 4 * 1024 * 1024;

  /// Descomprime sin fiarse: unos pocos kB bien elegidos se inflan hasta
  /// cientos de MB, y cualquier miembro puede subirlos. Se corta en cuanto
  /// pasa de [max]; null si pasa o si no es gzip.
  static Uint8List? inflate(List<int> packed, {int max = maxPlain}) {
    final out = _Capped(max);
    try {
      final input = gzip.decoder.startChunkedConversion(out);
      // A trozos: así lo ya inflado se cuenta antes de seguir.
      const step = 4096;
      for (var i = 0; i < packed.length; i += step) {
        input.add(packed.sublist(
            i, i + step > packed.length ? packed.length : i + step));
      }
      input.close();
    } catch (_) {
      return null;
    }
    return out.bytes.takeBytes();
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

  // ── Clave nueva, repartida aparato a aparato ──────────────────────────────

  static final _x25519 = X25519();

  /// La clave pública con la que los demás me cifran la clave nueva del
  /// grupo. Sale de [secret], que no sale de este aparato.
  Future<Uint8List> boxPublic(Uint8List secret) async {
    final pair = await _x25519.newKeyPairFromSeed(secret);
    return Uint8List.fromList((await pair.extractPublicKey()).bytes);
  }

  Future<SecretKey> _boxKey(
      SecretKey shared, List<int> sender, List<int> receiver) =>
      Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
        secretKey: shared,
        nonce: [...sender, ...receiver],
        info: utf8.encode('rensi-grupo-caja-v1'),
      );

  /// Cifra [plain] para quien tiene la pública [to]. [context] lo ata a su
  /// sitio (grupo, aparato y número de clave).
  Future<Uint8List> box(Uint8List plain, Uint8List to, String context) async {
    final mine = await _x25519.newKeyPairFromSeed(randomBytes(32));
    final public = (await mine.extractPublicKey()).bytes;
    final shared = await _x25519.sharedSecretKey(
      keyPair: mine,
      remotePublicKey: SimplePublicKey(to, type: KeyPairType.x25519),
    );
    final key = await _boxKey(shared, public, to);
    final sealed = await _encrypt(
        plain, Uint8List.fromList(await key.extractBytes()), context);
    return Uint8List.fromList([...public, ...sealed]);
  }

  /// Null si no era para mí o no es de ese sitio.
  Future<Uint8List?> unbox(
      Uint8List boxed, Uint8List secret, String context) async {
    if (boxed.length <= 32) return null;
    try {
      final mine = await _x25519.newKeyPairFromSeed(secret);
      final public = (await mine.extractPublicKey()).bytes;
      final sender = boxed.sublist(0, 32);
      final shared = await _x25519.sharedSecretKey(
        keyPair: mine,
        remotePublicKey: SimplePublicKey(sender, type: KeyPairType.x25519),
      );
      final key = await _boxKey(shared, sender, public);
      return _decrypt(Uint8List.sublistView(boxed, 32),
          Uint8List.fromList(await key.extractBytes()), context);
    } catch (_) {
      return null;
    }
  }
}

/// Junta lo que se va inflando y se planta al pasar del tope.
class _Capped implements Sink<List<int>> {
  _Capped(this.max);
  final int max;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > max) {
      throw const FormatException('demasiado grande');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}
