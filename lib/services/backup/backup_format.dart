import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

class BackupFormatException implements Exception {
  final String code;
  final String? detail;
  BackupFormatException(this.code, [this.detail]);

  @override
  String toString() => detail == null
      ? 'BackupFormatException($code)'
      : 'BackupFormatException($code): $detail';
}

/// Quién hizo la copia, cuándo y con qué.
class BackupHeader {
  const BackupHeader({
    required this.formatVersion,
    this.appVersion,
    this.appId,
    this.schemaVersion,
    this.deviceModel,
    this.createdAt,
    this.includesSecrets = true,
    this.automatic = false,
  });

  final int formatVersion;
  final String? appVersion;
  final String? appId;

  /// Versión del esquema de la base de datos de origen.
  final int? schemaVersion;
  final String? deviceModel;
  final DateTime? createdAt;
  final bool includesSecrets;
  final bool automatic;

  Map<String, dynamic> toJson() => {
        'formatVersion': formatVersion,
        'appVersion': appVersion,
        'appId': appId,
        'schemaVersion': schemaVersion,
        'deviceModel': deviceModel,
        'createdAt': createdAt?.toUtc().toIso8601String(),
        'includesSecrets': includesSecrets,
        'automatic': automatic,
      };

  factory BackupHeader.fromJson(Map<String, dynamic> json) {
    T? get<T>(String key) => json[key] is T ? json[key] as T : null;
    return BackupHeader(
      formatVersion: get<int>('formatVersion') ?? 1,
      appVersion: get<String>('appVersion'),
      appId: get<String>('appId'),
      schemaVersion: get<int>('schemaVersion'),
      deviceModel: get<String>('deviceModel'),
      createdAt: DateTime.tryParse(get<String>('createdAt') ?? ''),
      includesSecrets: get<bool>('includesSecrets') ?? true,
      automatic: get<bool>('automatic') ?? false,
    );
  }
}

/// Contenido de una copia ya leída y comprobada.
class DecodedBackup {
  const DecodedBackup(this.header, this.payload);
  final BackupHeader header;
  final Map<String, dynamic> payload;
}

/// Lectura y escritura del archivo.
///
/// Formato 2, un JSON con la cabecera legible y el contenido comprimido:
///
///     {"formatVersion":2,"appVersion":…,"deviceModel":…,
///      "sha256":"…","payload":"<base64 de gzip de JSON>"}
///
/// La suma cubre la cabecera y el contenido comprimido. `schemaVersion` es el
/// de la base de datos (≥18), así que una app antigua, que solo admite 1,
/// rechaza el archivo con su aviso de versión en vez de importarlo a medias.
///
/// Con contraseña, ese mismo JSON va dentro del sobre cifrado de siempre
/// (big-endian): magic(8) | version(1) | iterations(uint32) | salt(16) |
/// nonce(12) | ciphertext | mac(16), AES-256-GCM con clave PBKDF2.
///
/// El formato 1 (JSON plano con `schemaVersion: 1`) se sigue leyendo.
abstract final class BackupCodec {
  static const int formatVersion = 2;
  static const int _v1Schema = 1;

  static const _encMagic = [
    0x41, 0x49, 0x50, 0x42, 0x41, 0x4b, 0x76, 0x31, // "AIPBAKv1"
  ];
  static const _encVersion = 1;
  static const _pbkdf2Iterations = 200000;
  static const _saltLen = 16;
  static const _nonceLen = 12;
  static const _macLen = 16;

  /// Tope del contenido descomprimido: un archivo manipulado no debe agotar la
  /// memoria de una TV.
  static const int maxPlainBytes = 200 * 1024 * 1024;

  /// A partir de este tamaño se trabaja fuera del hilo de la interfaz.
  static const int _isolateThreshold = 256 * 1024;

  static bool looksEncrypted(Uint8List bytes) {
    if (bytes.length < _encMagic.length) return false;
    for (var i = 0; i < _encMagic.length; i++) {
      if (bytes[i] != _encMagic[i]) return false;
    }
    return true;
  }

  static Future<Uint8List> encode(
    BackupHeader header,
    Map<String, dynamic> payload, {
    String? passphrase,
  }) async {
    final head = header.toJson();
    var rows = 0;
    for (final table in (payload['tables'] as Map? ?? const {}).values) {
      if (table is List) rows += table.length;
    }
    // ~200 bytes por fila: por debajo no compensa arrancar un isolate.
    final plain = rows * 200 < _isolateThreshold
        ? _pack(head, payload)
        : await _packApart(head, payload);
    if (passphrase == null || passphrase.isEmpty) return plain;
    return _encryptApart(plain, passphrase);
  }

  // Funciones aparte: un isolate copia todo lo que captura su clausura.
  static Future<Uint8List> _packApart(
    Map<String, dynamic> header,
    Map<String, dynamic> payload,
  ) =>
      Isolate.run(() => _pack(header, payload));

  // PBKDF2 en Dart puro son segundos en una TV: siempre fuera del hilo.
  static Future<Uint8List> _encryptApart(Uint8List plain, String passphrase) =>
      Isolate.run(() => _encrypt(plain, passphrase));

  /// Lee y comprueba [bytes]. Lanza [BackupFormatException] con uno de estos
  /// códigos: `backup_passphrase_required`, `backup_passphrase_invalid`,
  /// `backup_invalid_format`, `backup_corrupt`, `backup_schema_unsupported`.
  static Future<DecodedBackup> decode(
    Uint8List bytes, {
    String? passphrase,
  }) async {
    var plain = bytes;
    if (looksEncrypted(bytes)) {
      if (passphrase == null || passphrase.isEmpty) {
        throw BackupFormatException('backup_passphrase_required');
      }
      plain = await Isolate.run(() => _decrypt(bytes, passphrase));
    }
    return plain.length < _isolateThreshold
        ? _unpack(plain)
        : Isolate.run(() => _unpack(plain));
  }

  /// Cabecera a partir del principio del archivo ([prefix] puede estar
  /// cortado). Null si está cifrado o no es una copia de Rensi.
  static BackupHeader? peekHeader(Uint8List prefix) {
    if (looksEncrypted(prefix)) return null;
    final text = utf8.decode(prefix, allowMalformed: true);
    final cut = text.indexOf(',"sha256":"');
    if (cut > 0 && text.startsWith('{"formatVersion":')) {
      try {
        return BackupHeader.fromJson(
            jsonDecode('${text.substring(0, cut)}}') as Map<String, dynamic>);
      } catch (_) {
        return null;
      }
    }
    if (RegExp(r'^\s*\{\s*"schemaVersion"\s*:\s*1\b').hasMatch(text)) {
      final date =
          RegExp(r'"exportedAt"\s*:\s*"([^"]+)"').firstMatch(text)?.group(1);
      return BackupHeader(
        formatVersion: 1,
        createdAt: DateTime.tryParse(date ?? ''),
      );
    }
    return null;
  }

  // ── Empaquetado ──────────────────────────────────────────────────────────

  static Uint8List _pack(
    Map<String, dynamic> header,
    Map<String, dynamic> payload,
  ) {
    final packed = gzip.encode(utf8.encode(jsonEncode(payload)));
    return Uint8List.fromList(utf8.encode(jsonEncode({
      ...header,
      'sha256': _sum(header, packed),
      'payload': base64Encode(packed),
    })));
  }

  static String _sum(Map<String, dynamic> header, List<int> packed) {
    final bytes = BytesBuilder(copy: false)
      ..add(utf8.encode(jsonEncode(header)))
      ..add(packed);
    return crypto.sha256.convert(bytes.takeBytes()).toString();
  }

  static DecodedBackup _unpack(Uint8List plain) {
    final outer = _json(plain, 'backup_invalid_format');
    final format = outer['formatVersion'];
    if (format == null) return _unpackV1(outer);
    if (format is! int || format < 2) {
      throw BackupFormatException('backup_invalid_format', 'formatVersion');
    }
    if (format > formatVersion) {
      throw BackupFormatException('backup_schema_unsupported', '$format');
    }
    final sum = outer.remove('sha256');
    final data = outer.remove('payload');
    if (sum is! String || data is! String) {
      throw BackupFormatException('backup_corrupt', 'payload');
    }
    final Uint8List packed;
    try {
      packed = base64Decode(data);
    } on FormatException {
      throw BackupFormatException('backup_corrupt', 'base64');
    }
    if (_sum(outer, packed) != sum) {
      throw BackupFormatException('backup_corrupt', 'sha256');
    }
    return DecodedBackup(
      BackupHeader.fromJson(outer),
      _json(_inflate(packed), 'backup_corrupt'),
    );
  }

  static DecodedBackup _unpackV1(Map<String, dynamic> json) {
    final schema = json['schemaVersion'];
    if (schema is! int) {
      throw BackupFormatException('backup_invalid_format', 'schemaVersion');
    }
    if (schema > _v1Schema) {
      throw BackupFormatException('backup_schema_unsupported', '$schema');
    }
    final date = json['exportedAt'];
    return DecodedBackup(
      BackupHeader(
        formatVersion: 1,
        createdAt: date is String ? DateTime.tryParse(date) : null,
        includesSecrets: json['includesSecrets'] != false,
      ),
      json,
    );
  }

  static Map<String, dynamic> _json(List<int> bytes, String code) {
    try {
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is Map<String, dynamic>) return raw;
    } on FormatException catch (e) {
      // Solo el motivo: el mensaje completo arrastra trozos del archivo.
      throw BackupFormatException(code, e.message);
    }
    throw BackupFormatException(code);
  }

  static Uint8List _inflate(Uint8List packed) {
    final out = _CappedSink(maxPlainBytes);
    try {
      final input = gzip.decoder.startChunkedConversion(out);
      const step = 64 * 1024;
      for (var i = 0; i < packed.length; i += step) {
        input.add(Uint8List.sublistView(
            packed, i, min(i + step, packed.length)));
      }
      input.close();
    } on BackupFormatException {
      rethrow;
    } catch (_) {
      throw BackupFormatException('backup_corrupt', 'gzip');
    }
    return out.bytes.takeBytes();
  }

  // ── Cifrado ──────────────────────────────────────────────────────────────

  static final _algo = AesGcm.with256bits();

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(
        List.generate(length, (_) => rng.nextInt(256)));
  }

  static Future<SecretKey> _deriveKey(
    String passphrase,
    Uint8List salt,
    int iterations,
  ) =>
      Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: iterations,
        bits: 256,
      ).deriveKey(
        secretKey: SecretKey(utf8.encode(passphrase)),
        nonce: salt,
      );

  static Future<Uint8List> _encrypt(Uint8List plain, String passphrase) async {
    final salt = _randomBytes(_saltLen);
    final nonce = _randomBytes(_nonceLen);
    final key = await _deriveKey(passphrase, salt, _pbkdf2Iterations);
    final box = await _algo.encrypt(plain, secretKey: key, nonce: nonce);
    final iterations = ByteData(4)..setUint32(0, _pbkdf2Iterations);
    return (BytesBuilder(copy: false)
          ..add(_encMagic)
          ..addByte(_encVersion)
          ..add(iterations.buffer.asUint8List())
          ..add(salt)
          ..add(nonce)
          ..add(box.cipherText)
          ..add(box.mac.bytes))
        .toBytes();
  }

  static Future<Uint8List> _decrypt(Uint8List bytes, String passphrase) async {
    var offset = _encMagic.length;
    if (bytes.length < offset + 1 + 4 + _saltLen + _nonceLen + _macLen) {
      throw BackupFormatException('backup_invalid_format', 'truncated');
    }
    final version = bytes[offset++];
    if (version != _encVersion) {
      throw BackupFormatException('backup_schema_unsupported', 'encv$version');
    }
    final iterations =
        ByteData.sublistView(bytes, offset, offset + 4).getUint32(0);
    offset += 4;
    // The iteration count comes from the (untrusted) file header. Bound it so
    // a crafted backup can't pin the CPU with a huge PBKDF2 work factor (DoS).
    if (iterations < 1000 || iterations > 1000000) {
      throw BackupFormatException('backup_invalid_format', 'iterations');
    }
    final salt = Uint8List.sublistView(bytes, offset, offset += _saltLen);
    final nonce = Uint8List.sublistView(bytes, offset, offset += _nonceLen);
    final cipherEnd = bytes.length - _macLen;
    final key = await _deriveKey(passphrase, salt, iterations);
    try {
      final clear = await _algo.decrypt(
        SecretBox(
          Uint8List.sublistView(bytes, offset, cipherEnd),
          nonce: nonce,
          mac: Mac(Uint8List.sublistView(bytes, cipherEnd)),
        ),
        secretKey: key,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError {
      throw BackupFormatException('backup_passphrase_invalid');
    }
  }
}

class _CappedSink implements Sink<List<int>> {
  _CappedSink(this.limit);
  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> data) {
    bytes.add(data);
    if (bytes.length > limit) {
      throw BackupFormatException('backup_corrupt', 'too_large');
    }
  }

  @override
  void close() {}
}
