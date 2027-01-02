import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../user_preferences.dart';
import 'ajustes_prefs.dart';
import 'alma_prefs.dart';
import 'asistente_prefs.dart';
import 'bufer_prefs.dart';
import 'busqueda_prefs.dart';
import 'casting_prefs.dart';
import 'catalogo_prefs.dart';
import 'cine_prefs.dart';
import 'controles_prefs.dart';
import 'copia_prefs.dart';
import 'core_prefs.dart';
import 'decoder_prefs.dart';
import 'descargas_prefs.dart';
import 'descubrir_prefs.dart';
import 'diagnostico_prefs.dart';
import 'diseno_prefs.dart';
import 'drive_prefs.dart';
import 'fichas_prefs.dart';
import 'filas_prefs.dart';
import 'grupos_prefs.dart';
import 'foco_prefs.dart';
import 'guia_prefs.dart';
import 'movil_prefs.dart';
import 'nav_prefs.dart';
import 'pref_key.dart';
import 'qa_prefs.dart';
import 'remapeo_prefs.dart';
import 'respuesta_prefs.dart';
import 'retroceso_prefs.dart';
import 'seguridad_prefs.dart';
import 'trakt_prefs.dart';
import 'vivo_prefs.dart';
import 'setting_descriptor.dart';

/// Registro único de lo que guarda la app. Lo leen la copia de seguridad, la
/// guarda de cobertura (`test/repositories/backup_coverage_test.dart`) y la
/// pantalla de Ajustes.
///
/// Incluye también las claves declaradas con el método antiguo
/// (`UserPreferences._backupKeys` / `deviceLocalKeys`): si una clave está en
/// los dos sitios, manda la declaración del registro. Una clave de
/// `deviceLocalKeys` que no esté aquí no dice por qué no viaja, y la guarda de
/// cobertura falla hasta que alguien lo escriba.
abstract final class PrefsRegistry {
  /// Un fragmento por flujo de trabajo.
  static final List<PrefsFragment> _fragments = [
    corePrefs,
    ajustesPrefs,
    almaPrefs,
    asistentePrefs,
    buferPrefs,
    busquedaPrefs,
    castingPrefs,
    catalogoPrefs,
    cinePrefs,
    controlesPrefs,
    copiaPrefs,
    decoderPrefs,
    descargasPrefs,
    descubrirPrefs,
    diagnosticoPrefs,
    disenoPrefs,
    drivePrefs,
    fichasPrefs,
    filasPrefs,
    focoPrefs,
    gruposPrefs,
    guiaPrefs,
    movilPrefs,
    navPrefs,
    qaPrefs,
    remapeoPrefs,
    respuestaPrefs,
    retrocesoPrefs,
    seguridadPrefs,
    traktPrefs,
    vivoPrefs,
  ];

  static final List<PrefsFragment> _extra = [];

  static List<PrefsFragment> get fragments => [..._fragments, ..._extra];

  /// Añade un fragmento solo durante una prueba.
  @visibleForTesting
  static void debugAdd(PrefsFragment fragment) => _extra.add(fragment);

  @visibleForTesting
  static void debugReset() => _extra.clear();

  static Iterable<PrefKey<Object>> get keys =>
      fragments.expand((f) => f.keys).followedBy(_legacyKeys);

  static Iterable<SecretPref> get secrets => fragments.expand((f) => f.secrets);

  static Iterable<BackupTable> get tables => fragments.expand((f) => f.tables);

  /// Las claves que son un ajuste visible, ordenadas dentro de cada sección.
  static List<PrefKey<Object>> get settings {
    final out = fragments
        .expand((f) => f.keys)
        .where((k) => descriptorOf(k) != null)
        .toList();
    out.sort((a, b) {
      final x = descriptorOf(a)!, y = descriptorOf(b)!;
      final bySection = x.section.index.compareTo(y.section.index);
      return bySection != 0 ? bySection : x.order.compareTo(y.order);
    });
    return out;
  }

  static SettingDescriptor<Object>? descriptorOf(PrefKey<Object> key) =>
      key.setting;

  static Iterable<PrefKey<Object>> get _legacyKeys sync* {
    final declared = {
      for (final f in fragments)
        for (final k in f.keys) k.name,
    };
    for (final name in UserPreferences.backupKeys) {
      if (declared.contains(name)) continue;
      yield PrefKey<Object>(name, defaultValue: '');
    }
    for (final name in UserPreferences.deviceLocalKeys) {
      if (declared.contains(name)) continue;
      yield PrefKey<Object>(
        name,
        defaultValue: '',
        scope: PrefScope.device,
        reason: '', // sin explicar: lo exige la guarda de cobertura
      );
    }
  }

  static PrefKey<Object>? find(String name) => _find(keys, name);

  static PrefKey<Object>? _find(Iterable<PrefKey<Object>> all, String name) {
    PrefKey<Object>? best;
    for (final key in all) {
      if (!key.family && key.name == name) return key;
      if (key.family &&
          key.matches(name) &&
          (best == null || key.name.length > best.name.length)) {
        best = key;
      }
    }
    return best;
  }

  static SecretPref? findSecret(String name) {
    SecretPref? best;
    for (final secret in secrets) {
      if (!secret.family && secret.name == name) return secret;
      if (secret.family &&
          secret.matches(name) &&
          (best == null || secret.name.length > best.name.length)) {
        best = secret;
      }
    }
    return best;
  }

  /// [raw] listo para guardar en [name], o null si no sirve.
  static Object? normalize(PrefKey<Object> key, String name, Object? raw) {
    final value = key.coerce(raw);
    if (value == null) return null;
    final legacy = UserPreferences.importValidators[name];
    return legacy == null ? value : key.coerce(legacy(value));
  }

  /// Lo guardado en las claves de ámbito [scope], sin valores inservibles.
  static Map<String, Object> exportValues(
    SharedPreferences prefs, {
    PrefScope scope = PrefScope.backup,
  }) {
    final all = keys.toList();
    final out = <String, Object>{};
    for (final name in prefs.getKeys().toList()..sort()) {
      final key = _find(all, name);
      if (key == null || key.scope != scope) continue;
      final value = normalize(key, name, prefs.get(name));
      if (value != null) out[name] = value;
    }
    return out;
  }

  /// Separa [raw] en lo que se puede guardar y lo que no.
  static ImportedPrefs parse(
    Map<String, dynamic> raw, {
    PrefScope scope = PrefScope.backup,
  }) {
    final all = keys.toList();
    final values = <String, Object>{};
    final unknown = <String>[];
    final invalid = <String>[];
    raw.forEach((name, value) {
      final key = _find(all, name);
      if (key == null || key.scope != scope) {
        unknown.add(name);
        return;
      }
      final ok = normalize(key, name, value);
      if (ok == null) {
        invalid.add(name);
      } else {
        values[name] = ok;
      }
    });
    return ImportedPrefs(values: values, unknown: unknown, invalid: invalid);
  }

  /// Guarda de [raw] lo que se puede guardar; lo demás se salta.
  static Future<void> importValues(
    SharedPreferences prefs,
    Map<String, dynamic> raw,
  ) async {
    for (final e in parse(raw).values.entries) {
      await PrefKey.writeRaw(prefs, e.key, e.value);
    }
  }

  /// Huella de los ajustes que viajan en la copia: igual antes de exportar y
  /// después de restaurar en una instalación limpia.
  static Future<String> prefsHash() async {
    final values = exportValues(await SharedPreferences.getInstance());
    return sha256.convert(utf8.encode(jsonEncode(values))).toString();
  }
}

class ImportedPrefs {
  const ImportedPrefs({
    required this.values,
    required this.unknown,
    required this.invalid,
  });

  final Map<String, Object> values;

  /// Claves que esta versión no conoce o que no viajan en la copia.
  final List<String> unknown;

  /// Claves con un valor de otro tipo o fuera de lo admitido.
  final List<String> invalid;
}
