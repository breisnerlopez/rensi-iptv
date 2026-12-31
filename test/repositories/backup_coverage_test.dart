import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/recent_searches_service.dart';
import 'package:rensi_iptv/services/tmdb_wishlist_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database.dart';

/// Guarda de la regla «todo lo que el usuario elige viaja en la copia».
///
/// Recorre el código de `lib/` y resuelve la clave de cada escritura en
/// SharedPreferences y en el almacenamiento seguro. Falla si alguna no está
/// declarada, por cualquiera de los dos métodos: un `PrefKey`/`SecretPref` en
/// `lib/repositories/prefs/<flujo>_prefs.dart`, o la constante en
/// `UserPreferences` más `_backupKeys` (o `deviceLocalKeys`). Lo que no viaja
/// tiene que decir por qué. Lo mismo para las tablas de la base de datos.
void main() {
  final sources = {
    for (final f in Directory('lib').listSync(recursive: true))
      if (f is File && f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'))
        f.path: f.readAsStringSync(),
  };

  // Escriben con una clave que reciben; quien declara es el registro.
  const plumbing = {
    'lib/repositories/prefs/pref_key.dart',
    'lib/services/backup/backup_restorer.dart',
  };

  group('claves guardadas por la app', () {
    final writes = <_Write>[
      for (final MapEntry(key: path, value: source) in sources.entries)
        if (!plumbing.contains(path)) ..._writesIn(path, source),
    ];

    test('el recorrido encuentra las escrituras conocidas', () {
      final names = {for (final w in writes) ...?w.names};
      expect(writes.length, greaterThan(60));
      expect(
        names,
        containsAll([
          'volume', // constante
          'lastSync_', // interpolada
          'tmdb.search.', // a través de un método
          'recent.searches', // otro servicio
          'parental.pin', // almacenamiento seguro
          'cast.tls.cert', // literal en la llamada
        ]),
      );
    });

    test('todas están declaradas en el registro', () {
      final problems = <String>[];
      for (final w in writes) {
        final names = w.names;
        if (names == null) {
          problems.add('${w.where}: no se sabe qué clave es «${w.argument}». '
              'Usa un PrefKey o una constante.');
          continue;
        }
        for (final name in names) {
          final declared = w.secret
              ? PrefsRegistry.findSecret(name)
              : PrefsRegistry.find(name);
          if (declared == null) {
            problems.add('${w.where}: «$name» no está declarada. Añádela a '
                'lib/repositories/prefs/<flujo>_prefs.dart');
          }
        }
      }
      expect(problems, isEmpty, reason: problems.join('\n'));
    });

    test('todo PrefKey y SecretPref del código está en un fragmento', () {
      final declaration = RegExp(
          r"(PrefKey(?:<[^>(]+>+)?|SecretPref)\(\s*'([^'$]+)'");
      final problems = <String>[];
      sources.forEach((path, source) {
        for (final m in declaration.allMatches(_code(source))) {
          final name = m[2]!;
          final known = m[1] == 'SecretPref'
              ? PrefsRegistry.secrets.any((s) => s.name == name)
              : PrefsRegistry.keys.any((k) => k.name == name);
          if (!known) problems.add('$path: $name');
        }
      });
      expect(problems, isEmpty,
          reason: 'añade el archivo a la lista de prefs_registry.dart');
    });

    test('cada <flujo>_prefs.dart está en la lista del registro', () {
      final registry =
          sources['lib/repositories/prefs/prefs_registry.dart']!;
      for (final path in sources.keys) {
        final file = path.split('/').last;
        if (path.startsWith('lib/repositories/prefs/') &&
            file.endsWith('_prefs.dart')) {
          expect(registry, contains("import '$file'"), reason: file);
        }
      }
      final flows = PrefsRegistry.fragments.map((f) => f.flow).toList();
      expect(flows.toSet(), hasLength(flows.length));
    });
  });

  group('declaraciones', () {
    test('lo que no viaja dice por qué', () {
      final silent = [
        for (final k in PrefsRegistry.keys)
          if (!k.scope.travels && (k.reason ?? '').isEmpty) k.name,
        for (final s in PrefsRegistry.secrets)
          if (!s.scope.travels && (s.reason ?? '').isEmpty) s.name,
        for (final t in PrefsRegistry.tables)
          if (!t.scope.travels && (t.reason ?? '').isEmpty) t.name,
      ];
      expect(silent, isEmpty);
    });

    test('ninguna clave se declara dos veces', () {
      for (final names in [
        [
          for (final f in PrefsRegistry.fragments)
            for (final k in f.keys) k.name,
        ],
        [for (final s in PrefsRegistry.secrets) s.name],
        [for (final t in PrefsRegistry.tables) t.name],
      ]) {
        final seen = <String>{};
        expect(names.where((n) => !seen.add(n)), isEmpty);
      }
    });

    test('el valor por defecto de cada clave pasa su propio validador', () {
      for (final k in PrefsRegistry.fragments.expand((f) => f.keys)) {
        if (k.name == 'locale') continue; // '' = el idioma del aparato
        expect(PrefsRegistry.normalize(k, k.name, k.defaultValue), isNotNull,
            reason: k.name);
      }
    });

    test('un valor de otro tipo se rechaza en todas las claves con tipo', () {
      for (final k in PrefsRegistry.fragments.expand((f) => f.keys)) {
        expect(k.coerce({'no': 'vale'}), isNull, reason: k.name);
        expect(k.coerce([1, null]), isNull, reason: k.name);
      }
    });

    test('las claves del método antiguo entran en el registro', () {
      for (final name in UserPreferences.backupKeys) {
        expect(PrefsRegistry.find(name)?.scope.travels, isTrue, reason: name);
      }
      for (final name in UserPreferences.deviceLocalKeys) {
        expect(PrefsRegistry.find(name)?.scope, isNot(PrefScope.backup),
            reason: name);
      }
    });
  });

  test('toda tabla de la base de datos está clasificada', () async {
    final db = createTestDatabase();
    addTearDown(db.close);
    final tables = {for (final t in db.allTables) t.actualTableName: t};
    final declared = {for (final t in PrefsRegistry.tables) t.name: t};
    expect(
      tables.keys.toSet().difference(declared.keys.toSet()),
      isEmpty,
      reason: 'declara la tabla con BackupTable en '
          'lib/repositories/prefs/<flujo>_prefs.dart',
    );
    expect(declared.keys.toSet().difference(tables.keys.toSet()), isEmpty,
        reason: 'declaradas pero no existen');
    for (final t in declared.values.where((t) => t.keepForFilePlaylists)) {
      expect(tables[t.name]!.columnsByName, contains('playlist_id'));
    }
  });

  group('round trip of the settings that used to be left out', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('export → wipe → import restores them', () async {
      await UserPreferences.setPlaybackSpeed(1.5);
      await UserPreferences.setDvrExperimental(true);
      await UserPreferences.setVideoFit('cover');
      await UserPreferences.setXmltvUrl('https://example.org/guide.xml');
      await UserPreferences.setAmoled(true);
      await UserPreferences.setAccentId('ocean');
      await UserPreferences.setLockedCategories(['12', '34']);
      await RecentSearchesService.record('dune');
      await UserPreferences.setTvHomePublishMovies(false);
      await UserPreferences.setTvHomePublishSeries(true);
      await UserPreferences.setTvHomePublishLive(false);
      await UserPreferences.setTvHomeWatchNext(false);

      final exported = await UserPreferences.exportSettings();

      SharedPreferences.setMockInitialValues({});
      expect(await UserPreferences.getPlaybackSpeed(), 1.0);
      expect(await UserPreferences.getTvHomePublishMovies(), isTrue);

      await UserPreferences.importSettings(
        Map<String, dynamic>.from(exported),
      );

      expect(await UserPreferences.getPlaybackSpeed(), 1.5);
      expect(await UserPreferences.getDvrExperimental(), isTrue);
      expect(await UserPreferences.getVideoFit(), 'cover');
      expect(
        await UserPreferences.getXmltvUrl(),
        'https://example.org/guide.xml',
      );
      expect(await UserPreferences.getAmoled(), isTrue);
      expect(await UserPreferences.getAccentId(), 'ocean');
      expect(await UserPreferences.getLockedCategories(), ['12', '34']);
      expect(await RecentSearchesService.getAll(), ['dune']);
      expect(await UserPreferences.getTvHomePublishMovies(), isFalse);
      expect(await UserPreferences.getTvHomePublishSeries(), isTrue);
      expect(await UserPreferences.getTvHomePublishLive(), isFalse);
      expect(await UserPreferences.getTvHomeWatchNext(), isFalse);
    });

    test('device-local keys never leave the device', () async {
      await UserPreferences.getCastDeviceId(); // generates and stores one
      await UserPreferences.setVideoDecoder('hw_direct');
      final exported = await UserPreferences.exportSettings();
      for (final key in UserPreferences.deviceLocalKeys) {
        expect(exported.containsKey(key), isFalse, reason: key);
      }
    });

    test('import rejects unsafe or out-of-range values', () async {
      await UserPreferences.importSettings({
        'playback_speed': 99,
        'video_fit': 'stretch-everything',
        'xmltv_url': 'file:///data/data/secret',
      });
      expect(await UserPreferences.getPlaybackSpeed(), 4.0);
      expect(await UserPreferences.getVideoFit(), 'contain');
      expect(await UserPreferences.getXmltvUrl(), '');
    });

    test('import skips values of the wrong type instead of storing them',
        () async {
      await UserPreferences.setLockedCategories(['12']);
      await UserPreferences.setHiddenCategories(['7']);
      await RecentSearchesService.record('dune');
      // A hand-edited backup: lists where a string belongs and the reverse.
      // Stored as they come, each of these getters would throw from then on.
      await UserPreferences.importSettings({
        'locked_categories': '12,34',
        'hidden_categories': {'7': true},
        'recent.searches': 'dune',
        'tmdb.wishlist': [
          {'id': 1},
        ],
      });
      expect(await UserPreferences.getLockedCategories(), ['12']);
      expect(await UserPreferences.getHiddenCategories(), ['7']);
      expect(await RecentSearchesService.getAll(), ['dune']);
      expect(await TmdbWishlistService.getItems(), isEmpty);

      await UserPreferences.importSettings({
        'locked_categories': ['12', 34],
        'recent.searches': [null],
        'tmdb.wishlist': 'not json',
      });
      expect(await UserPreferences.getLockedCategories(), ['12']);
      expect(await RecentSearchesService.getAll(), ['dune']);
      expect(await TmdbWishlistService.getItems(), isEmpty);

      // Well-typed values still go through.
      await UserPreferences.importSettings({
        'locked_categories': ['56'],
        'recent.searches': ['alien'],
        'tmdb.wishlist': '[]',
      });
      expect(await UserPreferences.getLockedCategories(), ['56']);
      expect(await RecentSearchesService.getAll(), ['alien']);
      expect(await TmdbWishlistService.getItems(), isEmpty);
    });
  });
}

class _Write {
  _Write(this.where, this.argument, this.names, {required this.secret});
  final String where;
  final String argument;

  /// Claves posibles (el prefijo, si lleva una parte variable). Null si no se
  /// pudo resolver.
  final Set<String>? names;
  final bool secret;
}

/// El código sin comentarios de línea.
String _code(String source) =>
    source.replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '');

Iterable<_Write> _writesIn(String path, String source) sync* {
  final code = _code(source);
  final prefs = RegExp(
      r'\.set(?:String|Bool|Int|Double|StringList)\(\s*([^,]+?)\s*,');
  final secure = RegExp(r'\.write\(\s*key:\s*([^,]+?)\s*,');
  for (final (pattern, secret) in [(prefs, false), (secure, true)]) {
    for (final m in pattern.allMatches(code)) {
      final line = '\n'.allMatches(code.substring(0, m.start)).length + 1;
      yield _Write('$path:~$line', m[1]!, _resolve(m[1]!, code, m.start),
          secret: secret);
    }
  }
}

/// Las claves que puede valer [expression] en [code] (en la posición [at]).
Set<String>? _resolve(String expression, String code, int at, [int depth = 0]) {
  final e = expression.trim();
  if (depth > 5) return null;

  final literal = RegExp(r"^'([^']*)'$").firstMatch(e);
  if (literal != null) {
    final text = literal[1]!;
    final cut = text.indexOf(r'$');
    if (cut < 0) return {text};
    if (cut > 0) return {text.substring(0, cut)};
    // '$_prefijo…'
    final name = RegExp(r'^\$\{?(\w+)').firstMatch(text)?[1];
    return name == null ? null : _resolve(name, code, at, depth + 1);
  }

  // clave.name de un PrefKey: la cubre la prueba de los fragmentos.
  if (RegExp(r'^\w+\.name$').hasMatch(e)) return const {};

  final call = RegExp(r'^(\w+)\(').firstMatch(e);
  if (call != null) {
    final body = RegExp('String ${call[1]}\\([^{]*?\\)\\s*(?:=>|\\{)'
            '([\\s\\S]*?)(?:;\\n|\\n  \\})')
        .firstMatch(code)?[1];
    final first = body == null ? null : RegExp(r"'[^']*'").firstMatch(body)?[0];
    return first == null ? null : _resolve(first, code, at, depth + 1);
  }

  if (!RegExp(r'^\w+$').hasMatch(e)) return null;
  final constant =
      RegExp("const (?:String )?$e =\\s*('[^']*')").firstMatch(code)?[1];
  if (constant != null) return _resolve(constant, code, at, depth + 1);

  // Variable local: la asignación más cercana por encima.
  final local = RegExp('final $e = ([^;]+);')
      .allMatches(code.substring(0, at))
      .lastOrNull?[1];
  if (local != null) return _resolve(local, code, at, depth + 1);

  // Parámetro del método que escribe: lo que le pasan todos los que lo llaman.
  final method = RegExp(r'\n  \w[^\n=;]*? (\w+)\(([^{;]*?)\)\s*async')
      .allMatches(code.substring(0, at))
      .lastOrNull;
  if (method == null) return null;
  final index = method[2]!
      .split(',')
      .indexWhere((p) => RegExp('\\b$e\\s*\$').hasMatch(p.trim()));
  if (index < 0) return null;
  final out = <String>{};
  for (final m in RegExp('(?:await |\\(|\\s)${method[1]}\\(').allMatches(code)) {
    if (m.start >= method.start && m.start <= method.end) continue;
    final argument = _argument(code, m.end, index);
    final names = argument == null
        ? null
        : _resolve(argument, code, m.start, depth + 1);
    if (names == null) return null;
    out.addAll(names);
  }
  return out.isEmpty ? null : out;
}

/// El argumento posicional [index] de la llamada cuyo paréntesis se abre justo
/// antes de [start].
String? _argument(String code, int start, int index) {
  var level = 0, current = 0, from = start;
  for (var i = start; i < code.length; i++) {
    final c = code[i];
    if (c == '(' || c == '[' || c == '{') level++;
    final end = c == ')' && level == 0;
    if (end || (c == ',' && level == 0)) {
      if (current == index) return code.substring(from, i);
      if (end) return null;
      current++;
      from = i + 1;
    }
    if (c == ')' || c == ']' || c == '}') level--;
  }
  return null;
}
