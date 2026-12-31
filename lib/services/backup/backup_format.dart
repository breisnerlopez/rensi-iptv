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
    this.settingsOnly = false,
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

  /// Solo lleva ajustes: ni listas, ni secretos, ni historial.
  final bool settingsOnly;

  Map<String, dynamic> toJson() => {
        'formatVersion': formatVersion,
        'appVersion': appVersion,
        'appId': appId,
        'schemaVersion': schemaVersion,
        'deviceModel': deviceModel,
        'createdAt': createdAt?.toUtc().toIso8601String(),
        'includesSecrets': includesSecrets,
        'automatic': automatic,
        if (settingsOnly) 'settingsOnly': true,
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
      settingsOnly: get<bool>('settingsOnly') ?? false,
    );
  }
}

/// Un trozo de tabla: así ninguna lista grande está entera en memoria.
typedef RowPage = ({String table, List<Map<String, Object?>> rows});

/// Contenido de una copia ya leída y comprobada.
class DecodedBackup {
  const DecodedBackup(this.header, this.payload, [this._packed]);
  final BackupHeader header;

  /// Todo menos las tablas (que en el formato 1 sí van aquí).
  final Map<String, dynamic> payload;
  final Uint8List? _packed;

  /// Las filas de las tablas, por trozos y en orden. Se puede recorrer más de
  /// una vez: cada pasada vuelve a descomprimir. Lanza `backup_corrupt`.
  Iterable<({String table, Object? rows})> pages() sync* {
    final packed = _packed;
    if (packed == null) return;
    for (final line in BackupCodec._lines(packed).skip(1)) {
      final page = BackupCodec._json(line, 'backup_corrupt');
      final table = page['t'];
      if (table is! String) throw BackupFormatException('backup_corrupt', 't');
      yield (table: table, rows: page['r']);
    }
  }
}

/// Lectura y escritura del archivo.
///
/// Formato 2, un JSON con la cabecera legible y el contenido comprimido:
///
///     {"formatVersion":2,"appVersion":…,"deviceModel":…,
///      "sha256":"…","payload":"<base64 de gzip>"}
///
/// Dentro del gzip hay un JSON por línea: la primera, ajustes, listas y
/// secretos; las demás, trozos de tabla `{"t":"watch_histories","r":[…]}`. Se
/// escribe y se lee línea a línea: el catálogo de una lista cargada desde un
/// archivo puede tener decenas de miles de filas y una TV, poca memoria.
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

  static bool looksEncrypted(Uint8List bytes) {
    if (bytes.length < _encMagic.length) return false;
    for (var i = 0; i < _encMagic.length; i++) {
      if (bytes[i] != _encMagic[i]) return false;
    }
    return true;
  }

  /// [payload] es todo menos las tablas, que llegan en [pages].
  static Future<Uint8List> encode(
    BackupHeader header,
    Map<String, dynamic> payload, {
    Stream<RowPage> pages = const Stream.empty(),
    String? passphrase,
  }) async {
    final packed = BytesBuilder(copy: false);
    final sink =
        gzip.encoder.startChunkedConversion(_CappedSink(maxPlainBytes, packed));
    var plain = 0;
    void line(Object? value) {
      final bytes = utf8.encode('${jsonEncode(value)}\n');
      plain += bytes.length;
      // Lo que no se podría volver a leer no se da por guardado.
      if (plain > maxPlainBytes) {
        throw BackupFormatException('backup_too_large');
      }
      sink.add(bytes);
    }

    line(payload);
    await for (final page in pages) {
      line({'t': page.table, 'r': page.rows});
    }
    sink.close();
    final file = _wrap(header.toJson(), packed.takeBytes());
    if (passphrase == null || passphrase.isEmpty) return file;
    return _encryptApart(file, passphrase);
  }

  // Función aparte: un isolate copia todo lo que captura su clausura.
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
      plain = await _decryptApart(bytes, passphrase);
    }
    return _unpack(plain);
  }

  static Future<Uint8List> _decryptApart(Uint8List bytes, String passphrase) =>
      Isolate.run(() => _decrypt(bytes, passphrase));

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

  static Uint8List _wrap(Map<String, dynamic> header, List<int> packed) =>
      utf8.encode(jsonEncode({
        ...header,
        'sha256': _sum(header, packed),
        'payload': base64Encode(packed),
      }));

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
    final first = _lines(packed).firstOrNull;
    if (first == null) throw BackupFormatException('backup_corrupt', 'vacío');
    return DecodedBackup(
      BackupHeader.fromJson(outer),
      _json(first, 'backup_corrupt'),
      packed,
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

  /// Las líneas de [packed], descomprimiendo solo lo necesario para cada una.
  static Iterable<Uint8List> _lines(Uint8List packed) sync* {
    final pending = BytesBuilder(copy: false);
    final out = _CappedSink(maxPlainBytes, pending);
    final input = gzip.decoder.startChunkedConversion(out);
    const step = 16 * 1024;
    for (var i = 0; i <= packed.length; i += step) {
      try {
        if (i + step < packed.length) {
          input.add(Uint8List.sublistView(packed, i, i + step));
        } else {
          input
            ..add(Uint8List.sublistView(packed, i))
            ..close();
        }
      } on BackupFormatException {
        rethrow;
      } catch (_) {
        throw BackupFormatException('backup_corrupt', 'gzip');
      }
      if (!out.sawNewline && i + step < packed.length) continue;
      out.sawNewline = false;
      final bytes = pending.takeBytes();
      var from = 0;
      for (var at = bytes.indexOf(_newline);
          at >= 0;
          at = bytes.indexOf(_newline, from)) {
        if (at > from) yield Uint8List.sublistView(bytes, from, at);
        from = at + 1;
      }
      if (from < bytes.length) {
        final rest = Uint8List.sublistView(bytes, from);
        if (i + step >= packed.length) {
          yield rest;
        } else {
          pending.add(Uint8List.fromList(rest));
        }
      }
      if (i + step >= packed.length) return;
    }
  }

  static const _newline = 0x0A;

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
  _CappedSink(this.limit, this.bytes);
  final int limit;
  final BytesBuilder bytes;
  int _total = 0;
  bool sawNewline = false;

  @override
  void add(List<int> data) {
    _total += data.length;
    if (_total > limit) {
      throw BackupFormatException('backup_corrupt', 'too_large');
    }
    sawNewline = sawNewline || data.contains(BackupCodec._newline);
    bytes.add(data);
  }

  @override
  void close() {}
}
