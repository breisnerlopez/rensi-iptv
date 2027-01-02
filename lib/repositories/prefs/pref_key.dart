import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'setting_descriptor.dart';

/// Qué hace la copia de seguridad con un dato guardado.
enum PrefScope {
  /// Viaja y se aplica en cualquier aparato. Es lo normal: todo lo que el
  /// usuario puede elegir viaja.
  backup,

  /// Es FÍSICAMENTE de un aparato (una ruta de su almacenamiento, su nombre en
  /// la red): viaja etiquetado con su modelo, vuelve solo a él y en otro queda
  /// guardado pero inactivo, con su valor de fábrica. Es la excepción: los
  /// ajustes de la aplicación —también los de vídeo, sonido y pantalla— son
  /// [backup] y valen en cualquier aparato. La lista y el porqué de cada uno,
  /// en `docs/AJUSTES-ENTRE-APARATOS.md`.
  backupPerModel,

  /// Estado de esta instalación, no una elección del usuario. No viaja.
  device,

  /// Se reconstruye solo. No viaja.
  cache;

  bool get travels => this == backup || this == backupPerModel;
}

/// Adónde va la copia que se está creando.
enum BackupDestination { file, drive }

/// Una clave de SharedPreferences: nombre, tipo, valor por defecto, qué hace
/// con ella la copia de seguridad, validador y, si es un ajuste visible, cómo
/// se muestra.
///
/// Con [family] a true, [name] es un prefijo (`user_agent_`) y la declaración
/// vale para todas las claves que empiezan por él; se leen y escriben a través
/// de [of].
class PrefKey<T extends Object> {
  const PrefKey(
    this.name, {
    required this.defaultValue,
    this.scope = PrefScope.backup,
    this.reason,
    this.normalize,
    this.setting,
    this.family = false,
    this.isAccount = false,
  }) : assert(
          scope == PrefScope.backup ||
              scope == PrefScope.backupPerModel ||
              reason != null,
          'una clave que no viaja en la copia necesita un motivo',
        );

  final String name;
  final T defaultValue;
  final PrefScope scope;

  /// Por qué no viaja (obligatorio en ese caso).
  final String? reason;

  /// Recibe un valor ya del tipo correcto y devuelve el que se puede usar, o
  /// null si no sirve. Se aplica al leer, al escribir y al importar una copia.
  final T? Function(T value)? normalize;

  final SettingDescriptor<T>? setting;
  final bool family;

  /// Dice de quién es una cuenta (su correo, su usuario, su app propia). Como
  /// las sesiones ([SecretPref.isAccount]): solo sale en una copia cifrada, y
  /// nunca en la sincronización.
  final bool isAccount;

  /// La clave concreta de una familia.
  PrefKey<T> of(String suffix) {
    assert(family, '$name no es una familia de claves');
    return PrefKey<T>(
      '$name$suffix',
      defaultValue: defaultValue,
      scope: scope,
      reason: reason,
      normalize: normalize,
      isAccount: isAccount,
    );
  }

  bool matches(String key) => family ? key.startsWith(name) : key == name;

  /// El valor listo para usar, o null si [raw] no es del tipo de esta clave o
  /// el validador lo rechaza. Nunca lanza.
  T? coerce(Object? raw) {
    Object? value;
    if (_isType<bool>()) {
      value = raw is bool ? raw : null;
    } else if (_isType<int>()) {
      value = raw is int
          ? raw
          : (raw is double && raw.isFinite && raw == raw.roundToDouble()
              ? raw.toInt()
              : null);
    } else if (_isType<double>()) {
      value = raw is num && raw.isFinite ? raw.toDouble() : null;
    } else if (_isType<String>()) {
      value = raw is String ? raw : null;
    } else if (_isType<List<String>>()) {
      value = _stringList(raw);
    } else {
      // Clave sin tipo declarado (método antiguo): cualquier tipo que
      // SharedPreferences sepa guardar.
      value = raw is bool || raw is int || raw is String
          ? raw
          : raw is double && raw.isFinite
              ? raw
              : _stringList(raw);
    }
    if (value == null) return null;
    final check = normalize;
    try {
      return check == null ? value as T : check(value as T);
    } catch (_) {
      return null;
    }
  }

  bool _isType<X>() => T == X;

  static List<String>? _stringList(Object? raw) =>
      raw is List && raw.every((e) => e is String)
          ? List<String>.from(raw)
          : null;

  Future<T> read() async => await readOrNull() ?? defaultValue;

  /// Null si nunca se guardó (o si lo guardado no sirve).
  Future<T?> readOrNull() async {
    assert(!family, 'usa of(sufijo)');
    return coerce((await SharedPreferences.getInstance()).get(name));
  }

  Future<void> write(T value) async {
    assert(!family, 'usa of(sufijo)');
    final ok = coerce(value);
    if (ok == null) {
      throw ArgumentError.value(value, name, 'valor no admitido');
    }
    await writeRaw(await SharedPreferences.getInstance(), name, ok);
  }

  Future<void> remove() async =>
      (await SharedPreferences.getInstance()).remove(name);

  /// Guarda [value] con el método de SharedPreferences que le toca a su tipo.
  static Future<void> writeRaw(
    SharedPreferences prefs,
    String name,
    Object value,
  ) async {
    final ok = switch (value) {
      final bool v => await prefs.setBool(name, v),
      final int v => await prefs.setInt(name, v),
      final double v => await prefs.setDouble(name, v),
      final String v => await prefs.setString(name, v),
      final List<String> v => await prefs.setStringList(name, v),
      _ => throw ArgumentError.value(value, name, 'tipo no admitido'),
    };
    if (!ok) throw StateError('no se pudo guardar $name');
  }
}

/// Un secreto del almacenamiento seguro (token, clave, PIN).
class SecretPref {
  const SecretPref(
    this.name, {
    this.scope = PrefScope.backup,
    this.reason,
    this.normalize,
    this.excludedFrom = const {},
    this.isAccount = false,
    this.family = false,
  }) : assert(
          scope == PrefScope.backup || reason != null,
          'un secreto que no viaja en la copia necesita un motivo',
        );

  final String name;
  final PrefScope scope;
  final String? reason;
  final String? Function(String value)? normalize;

  /// Destinos a los que este secreto no va (el token de Drive no se guarda en
  /// la copia que se sube a ese mismo Drive).
  final Set<BackupDestination> excludedFrom;

  /// Es la sesión de una cuenta (Trakt, Drive…): si la copia lleva alguna, el
  /// asistente propone cifrarla.
  final bool isAccount;
  final bool family;

  /// El secreto concreto de una familia.
  SecretPref of(String suffix) {
    assert(family, '$name no es una familia de secretos');
    return SecretPref(
      '$name$suffix',
      scope: scope,
      reason: reason,
      normalize: normalize,
      excludedFrom: excludedFrom,
      isAccount: isAccount,
    );
  }

  bool matches(String key) => family ? key.startsWith(name) : key == name;

  String? coerce(Object? raw) {
    if (raw is! String || raw.isEmpty) return null;
    final check = normalize;
    try {
      return check == null ? raw : check(raw);
    } catch (_) {
      return null;
    }
  }

  static const storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock),
  );

  Future<String?> read() => storage.read(key: name);
  Future<void> write(String value) => storage.write(key: name, value: value);
  Future<void> delete() => storage.delete(key: name);
}

/// Qué hace la copia con una tabla de la base de datos.
class BackupTable {
  const BackupTable(
    this.name, {
    this.scope = PrefScope.backup,
    this.reason,
    this.keepForFilePlaylists = false,
  })  : assert(
          scope == PrefScope.backup || reason != null,
          'una tabla que no viaja en la copia necesita un motivo',
        ),
        assert(scope != PrefScope.backupPerModel);

  /// Nombre SQL de la tabla.
  final String name;
  final PrefScope scope;
  final String? reason;

  /// Viajan solo las filas de las listas cargadas desde un archivo: su
  /// contenido no se puede volver a descargar. Exige columna `playlist_id`.
  final bool keepForFilePlaylists;
}

/// Todo lo que declara un flujo de trabajo, en su propio archivo
/// `lib/repositories/prefs/<flujo>_prefs.dart`.
class PrefsFragment {
  const PrefsFragment(
    this.flow, {
    this.keys = const [],
    this.secrets = const [],
    this.tables = const [],
  });

  final String flow;
  final List<PrefKey<Object>> keys;
  final List<SecretPref> secrets;
  final List<BackupTable> tables;
}
