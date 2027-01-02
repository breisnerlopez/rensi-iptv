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
    'lib/repositories/prefs/prefs_registry.dart',
    'lib/services/backup/backup_restorer.dart',
    'lib/services/backup/upgrade_guard.dart',
    // Pantalla de Ajustes: normaliza cada clave con el registro.
    'lib/screens/settings/settings_store.dart',
    // Repone, sin mirarlas, las preferencias de antes de actualizar.
    'lib/database/pre_upgrade_snapshot.dart',
  };

  // Solo existe en la app de pruebas (`RENSI_QA`): siembra cualquier clave que
  // le mande el guion, y sus datos no son de nadie.
  bool isQa(String path) => path.startsWith('lib/qa/');

  final keyNames = _declaredKeys(sources.values);

  group('claves guardadas por la app', () {
    final writes = <_Write>[
      for (final MapEntry(key: path, value: source) in sources.entries)
        if (!plumbing.contains(path) && !isQa(path))
          ..._writesIn(path, source, keyNames),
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
          problems.add('${w.where}: no se sabe qué clave es «${w.argument}».\n'
              '  En ese archivo, escribe con un PrefKey (`await miClave.write(v)`) '
              'o pon la clave en `static const _k = \'mi_clave\';`.');
          continue;
        }
        for (final name in names) {
          final declared = w.secret
              ? PrefsRegistry.findSecret(name)
              : PrefsRegistry.find(name);
          if (declared == null) {
            // 'prefijo$algo': la clave tiene una parte variable.
            final family = sources[w.path]!.contains("'$name\$");
            problems.add(_howToDeclare(w, name, family: family));
          }
        }
      }
      expect(problems, isEmpty, reason: problems.join('\n'));
    });

    test('el detector no se deja burlar', () {
      Set<String>? only(String code) =>
          _writesIn('x.dart', code, {'miClave': 'mi_clave'}).single.names;

      expect(only("prefs.setString('a', v);"), {'a'});
      expect(only("prefs\n  .setBool(\n 'a',\n v);"), {'a'});
      expect(only("s.write(value: f('x, y'), key: 'a');"), {'a'},
          reason: 'argumentos en otro orden');
      expect(only("const _k = 'a';\nconst _j = 'b';\n"
          'prefs.setString(uno ? _k : _j, v);'), {'a', 'b'});
      expect(only('prefs.setString(miClave.name, v);'), {'mi_clave'});
      expect(only("PrefKey.writeRaw(prefs, 'a', v);"), {'a'});
      expect(only("ajustes.write('a', v);"), {'a'});
      // Lo que no se puede resolver se señala, nunca se da por bueno.
      expect(only('prefs.setString(modo.name, v);'), isNull,
          reason: '.name de algo que no es un PrefKey');
      expect(only('final f = prefs.setString; f(k, v);'), isNull,
          reason: 'el método guardado en una variable');
      expect(only('uno ? prefs.setString(k, v) : 0;'), isNull);
      expect(only("prefs.setString(uno ? 'a' : k, v);"), isNull);
    });

    test('el aviso dice qué archivo editar y qué línea añadir', () {
      String advice(String code) {
        final w = _writesIn('lib/x.dart', code, const {}).single;
        return _howToDeclare(w, w.names!.single, family: code.contains(r'$'));
      }

      expect(
          advice("prefs.setBool('nueva_\$id', true);"),
          allOf(
            startsWith('lib/x.dart:~1: «nueva_» no está declarada'),
            contains('lib/repositories/prefs/<tu-flujo>_prefs.dart, dentro de '
                '`keys: [`'),
            contains("PrefKey<bool>('nueva_', family: true, "
                'defaultValue: false),'),
            contains("scope: PrefScope.device, reason: '<por qué>'),"),
          ));
      expect(advice("prefs.setStringList('l', v);"),
          contains("PrefKey<List<String>>('l', defaultValue: []),"));
      expect(
          advice("s.write(key: 'token', value: v);"),
          allOf(contains('`secrets: [`'), contains("SecretPref('token'),"),
              isNot(contains('backupPerModel'))));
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
          reason: 'En lib/repositories/prefs/<tu-flujo>_prefs.dart, añade la '
              'variable a `keys: [` o `secrets: [` de su PrefsFragment. Si el '
              'archivo es nuevo, impórtalo en prefs_registry.dart y añade su '
              'fragmento a `_fragments`.');
    });

    test('cada <flujo>_prefs.dart está en la lista del registro', () {
      final registry =
          sources['lib/repositories/prefs/prefs_registry.dart']!;
      for (final path in sources.keys) {
        final file = path.split('/').last;
        if (path.startsWith('lib/repositories/prefs/') &&
            file.endsWith('_prefs.dart')) {
          expect(registry, contains("import '$file'"),
              reason: 'En lib/repositories/prefs/prefs_registry.dart, añade '
                  "`import '$file';` y su fragmento a `_fragments`.");
        }
      }
      final flows = PrefsRegistry.fragments.map((f) => f.flow).toList();
      expect(flows.toSet(), hasLength(flows.length));
    });
  });

  group('declaraciones', () {
    test('lo guardado fuera de las preferencias está apuntado', () {
      final writer = RegExp(r'\.(?:writeAs(?:String|Bytes)(?:Sync)?|openWrite)\('
          r'|FileMode\.(?:write|append)');
      final files = [
        for (final MapEntry(key: path, value: source) in sources.entries)
          if (!isQa(path) &&
              writer.hasMatch(_code(source)) &&
              !_files.containsKey(path))
            path,
      ];
      expect(files, isEmpty,
          reason: [
            for (final path in files)
              '$path escribe un archivo que la copia no lleva.\n'
                  '  Si guarda algo que el usuario eligió: usa un PrefKey o una '
                  'tabla.\n'
                  '  Si no, en $_thisFile, dentro de `const _files = {`, añade:\n'
                  "    '$path': '<qué es y por qué no viaja>',",
          ].join('\n'));

      final native = RegExp(r'getSharedPreferences\(\s*([^,]+),');
      final kotlin = <String>[];
      for (final f in Directory('android/app/src').listSync(recursive: true)) {
        if (f is! File || !RegExp(r'\.(?:kt|java)$').hasMatch(f.path)) continue;
        // La variante QA no se publica ni hace copias que importen.
        if (f.path.contains('/src/qa/')) continue;
        final code = f.readAsStringSync();
        for (final m in native.allMatches(code)) {
          final name = m[1]!.trim().replaceAll('"', '');
          if (name == 'FlutterSharedPreferences') {
            // Las de Dart, ya declaradas: leerlas no guarda nada nuevo.
            if (code.contains('.edit(')) {
              kotlin.add('${f.path} escribe en las preferencias de Dart, y esta '
                  'guarda no ve con qué clave.\n'
                  '  Escríbelas desde Dart, o usa un archivo propio con otro '
                  'nombre y apúntalo en `_nativePrefs`.');
            }
          } else if (!_nativePrefs.containsKey(name)) {
            kotlin.add('${f.path} guarda en «$name», que la copia no lleva.\n'
                '  Si es algo que el usuario eligió: guárdalo desde Dart con un '
                'PrefKey.\n'
                '  Si no, en $_thisFile, dentro de `const _nativePrefs = {`, '
                'añade:\n'
                "    '$name': '<qué es y por qué no viaja>',");
          }
        }
      }
      expect(kotlin, isEmpty, reason: kotlin.join('\n'));
    });

    test('lo que no viaja dice por qué', () {
      final silent = [
        for (final k in PrefsRegistry.keys)
          if (!k.scope.travels && (k.reason ?? '').isEmpty) k.name,
        for (final s in PrefsRegistry.secrets)
          if (!s.scope.travels && (s.reason ?? '').isEmpty) s.name,
        for (final t in PrefsRegistry.tables)
          if (!t.scope.travels && (t.reason ?? '').isEmpty) t.name,
      ];
      expect(silent, isEmpty,
          reason: 'No viajan y no dicen por qué: $silent.\n'
              '  En su declaración de lib/repositories/prefs/<tu-flujo>_prefs'
              ".dart añade `reason: '<por qué no es una elección del usuario>',`"
              ' (si está en `UserPreferences.deviceLocalKeys`, declárala ahí '
              'también).');
    });

    test('lo aprendido por un decodificador no cruza a otro aparato; la '
        'preferencia sí', () {
      for (final (name, scope) in [
        ('video_decoder_mode', PrefScope.backup),
        ('video_decoder_auto_memory', PrefScope.device),
        ('decoder_matrix_v1', PrefScope.cache),
      ]) {
        expect(PrefsRegistry.find(name)?.scope, scope, reason: name);
      }
    });

    test('pantalla y sonido son ajustes de la aplicación; las carpetas y el '
        'nombre en la red, de cada aparato', () {
      // docs/AJUSTES-ENTRE-APARATOS.md
      for (final name in [
        'video_surface',
        'afr_mode',
        'afr_scope',
        'audio_passthrough',
        'tv_overscan',
        'launch_on_boot',
      ]) {
        expect(PrefsRegistry.find(name)?.scope, PrefScope.backup,
            reason: name);
      }
      for (final name in [
        'dl_location',
        'rec_location',
        'cast_tv_name',
        'volume',
        'audio_delay_ms.',
      ]) {
        expect(PrefsRegistry.find(name)?.scope, PrefScope.backupPerModel,
            reason: name);
      }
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
        expect(k.coerce(k.defaultValue), isNotNull, reason: k.name);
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
        final key = PrefsRegistry.find(name);
        expect(key, isNotNull, reason: name);
        // El registro manda: puede dejarla en el aparato si dice por qué.
        expect(key!.scope.travels || (key.reason ?? '').isNotEmpty, isTrue,
            reason: name);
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
    final missing = tables.keys.toSet().difference(declared.keys.toSet());
    expect(missing, isEmpty,
        reason: [
          for (final name in missing)
            'Tabla «$name» sin declarar.\n'
                '  En lib/repositories/prefs/<tu-flujo>_prefs.dart, dentro de '
                '`tables: [`, añade una de estas:\n'
                "    BackupTable('$name'),  // la creó el usuario: viaja\n"
                "    BackupTable('$name', scope: PrefScope.cache, "
                "reason: '<de dónde se vuelve a obtener>'),\n"
                "    BackupTable('$name', scope: PrefScope.device, "
                "reason: '<por qué es de este aparato>'),",
        ].join('\n'));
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
      await UserPreferences.setVideoDecoderMemory('tv', {'hevc': 'hw_copy'});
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

const _thisFile = 'test/repositories/backup_coverage_test.dart';

/// Qué archivo editar y qué línea añadir para declarar [name].
String _howToDeclare(_Write w, String name, {required bool family}) {
  final variable = family ? 'family: true, ' : '';
  final (list, open) = w.secret
      ? ('secrets', "SecretPref('$name', $variable")
      : ('keys', "PrefKey<${w.type}>('$name', ${variable}defaultValue: "
          '${const {
          'String': "''",
          'bool': 'false',
          'int': '0',
          'double': '0',
          'List<String>': '[]',
        }[w.type]}, ');
  final travels = '${open.substring(0, open.length - 2)}),';
  return '${w.where}: «$name» no está declarada.\n'
      '  En lib/repositories/prefs/<tu-flujo>_prefs.dart, dentro de '
      '`$list: [`, añade UNA de estas (ajusta el valor por defecto):\n'
      '    $travels  // lo elige el usuario: viaja\n'
      '${w.secret ? '' : '    ${open}scope: PrefScope.backupPerModel),'
          '  // lo elige, pero depende de la pantalla, el sonido o el mando\n'}'
      "    ${open}scope: PrefScope.device, reason: '<por qué>'),"
      '  // lo aprendió o es de este aparato: no viaja\n'
      "    ${open}scope: PrefScope.cache, reason: '<por qué>'),"
      '  // se vuelve a obtener solo: no viaja\n'
      '  Regla completa: lib/repositories/prefs/README.md';
}

/// Archivos que escriben por su cuenta y por qué la copia no los lleva.
const _files = {
  'lib/playback/interlaced_copy.dart':
      'sombreador de la app de pruebas, en la carpeta temporal: se vuelve a '
      'escribir cada vez',
  'lib/playback/live_relay/live_relay.dart':
      'la grabación de un canal: un vídeo de este aparato, no un ajuste',
  'lib/playback/live_relay/ts_ring.dart':
      'lo ya visto de un canal: caché que se borra sola, no un ajuste',
  'lib/services/dvr/recording_card.dart':
      'la ficha de una grabación (programa, motivo de fin, por dónde se dejó): '
      'va junto al vídeo, que tampoco viaja',
  'lib/services/dvr/ts_head.dart':
      'ordena los extremos de una grabación recién cerrada (el propio vídeo)',
  'lib/services/dvr_service.dart':
      'prueba de que se puede escribir en la carpeta de grabaciones; se borra',
  'lib/services/backup_service.dart': 'instantáneas antes de restaurar',
  'lib/services/backup/backup_local_store.dart': 'las propias copias',
  'lib/services/backup/upgrade_guard.dart': 'estado anterior a actualizar',
  'lib/database/pre_upgrade_snapshot.dart': 'estado anterior a actualizar',
  'lib/database/connection/file_copy_native.dart':
      'copia de la base antes de actualizar',
  'lib/services/download_service.dart': 'vídeos descargados en este aparato',
  'lib/playback/timeshift/live_store.dart':
      'sondas del almacén (velocidad y escritura): se borran al momento',
  'lib/playback/timeshift/hole_punch.dart':
      'archivo vacío para preguntar el tamaño máximo: se borra al momento',
  'lib/playback/timeshift/live_shift_session.dart':
      'prueba de si el almacenamiento devuelve trozos de un archivo (se borra)',
  'lib/services/downloads/direct_download_engine.dart':
      'vídeos descargados en este aparato',
  'lib/services/downloads/download_storage.dart':
      'prueba de escritura en la unidad elegida',
  'lib/diagnostics/boot_guard.dart': 'cierres seguidos de este aparato',
  'lib/diagnostics/diagnostic_log.dart': 'registro de este aparato',
  'lib/diagnostics/playback_recorder.dart': 'registro de este aparato',
  'lib/diagnostics/live_events.dart':
      'registro de diagnóstico del directo: no es configuración del usuario',
  'lib/update/apk_downloader.dart': 'instalador descargado',
  'lib/update/release_feed.dart': 'última respuesta de GitHub',
  'lib/playback/open/quick_open_server.dart':
      'índices de lo último que se abrió, en la carpeta temporal',
  'lib/services/drive/drive_library.dart':
      'índice de vídeos de Drive: se vuelve a crear',
  'lib/services/drive/drive_sync.dart':
      'qué se sincronizó desde este aparato; se olvida al restaurar',
  'lib/services/groups/group_store.dart':
      'lo último que se supo del grupo en este aparato: se vuelve a leer del '
      'servicio',
  'lib/services/discovery/discovery_storage.dart':
      'respuestas de TMDb y qué episodios se conocían aquí: se rehace solo',
  'lib/services/trakt/trakt_store.dart':
      'cola y estado de Trakt de este aparato: se vuelve a sincronizar',
  'lib/services/subtitles/subtitle_store.dart':
      'subtítulos descargados: se vuelven a buscar',
  'lib/screens/remote/remote_test_screen.dart':
      'resultado de la prueba del mando, para enviarlo',
};

/// Archivos de SharedPreferences que escribe el código nativo.
const _nativePrefs = {
  'tvhome_posters': 'carteles ya preparados para el Inicio de Google TV',
  'FlutterSharedPreferences':
      'las de Dart: el buscador del sistema solo lee las categorías ocultas',
  'voice': 'si Android ya no pregunta por el micrófono: es de este aparato',
  'tvhome_retry': 'reintentos pendientes de publicar en el Inicio de este '
      'aparato; se ponen a cero al abrir la app',
};

/// Variable → clave de cada `x = PrefKey('…')` o `SecretPref('…')` del código.
Map<String, String> _declaredKeys(Iterable<String> sources) => {
      for (final source in sources)
        for (final m in RegExp(r"\b(\w+)\s*=\s*(?:const\s+)?"
                r"(?:PrefKey(?:<[^>(]+>+)?|SecretPref)\(\s*'([^'$]+)'")
            .allMatches(_code(source)))
          m[1]!: m[2]!,
    };

class _Write {
  _Write(this.path, this.line, this.argument, this.names,
      {required this.secret, this.type = 'String'});
  final String path;
  final int line;
  String get where => '$path:~$line';

  /// El de `PrefKey<…>`.
  final String type;
  final String argument;

  /// Claves posibles (el prefijo, si lleva una parte variable). Null si no se
  /// pudo resolver.
  final Set<String>? names;
  final bool secret;
}

/// El código sin comentarios de línea.
String _code(String source) =>
    source.replaceAll(RegExp(r'^\s*//.*$', multiLine: true), '');

const _setter = r'\.set(StringList|String|Bool|Int|Double)\b';

Iterable<_Write> _writesIn(
  String path,
  String source,
  Map<String, String> keys,
) sync* {
  final code = _code(source);
  _Write at(int start, String? argument,
      {required bool secret, String type = 'String'}) {
    final line = '\n'.allMatches(code.substring(0, start)).length + 1;
    return _Write(path, line, argument ?? '?',
        argument == null ? null : _resolve(argument, code, start, keys),
        secret: secret, type: type);
  }

  for (final m in RegExp('$_setter\\s*(\\()?').allMatches(code)) {
    // Sin paréntesis es el método guardado en una variable: a partir de ahí
    // puede escribir cualquier cosa.
    final argument =
        m[2] == null ? null : _arguments(code, m.end).firstOrNull?.trim();
    yield at(m.start, argument,
        secret: false,
        type: m[1] == 'StringList'
            ? 'List<String>'
            : m[1] == 'String'
                ? 'String'
                : m[1]!.toLowerCase());
  }
  for (final m in RegExp(r'\bPrefKey\.writeRaw\(').allMatches(code)) {
    yield at(m.start, _arguments(code, m.end).elementAtOrNull(1)?.trim(),
        secret: false);
  }
  for (final m in RegExp(r'\.write\(').allMatches(code)) {
    final arguments = _arguments(code, m.end);
    // Un almacén de ajustes propio: write('clave', valor).
    final first = arguments.firstOrNull?.trim() ?? '';
    if (arguments.length == 2 && RegExp(r"^'[^']*'$").hasMatch(first)) {
      yield at(m.start, first, secret: false);
    }
    for (final argument in arguments) {
      final named = RegExp(r'^\s*key:\s*([\s\S]+)$').firstMatch(argument);
      if (named != null) yield at(m.start, named[1]!.trim(), secret: true);
    }
  }
}

/// Las claves que puede valer [expression] en [code] (en la posición [at]).
Set<String>? _resolve(
  String expression,
  String code,
  int at,
  Map<String, String> keys, [
  int depth = 0,
]) {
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
    return name == null ? null : _resolve(name, code, at, keys, depth + 1);
  }

  // clave.name, solo si es un PrefKey: cualquier otra cosa también tiene .name.
  final name = RegExp(r'^(\w+)(?:\.of\([^)]*\))?\.name$').firstMatch(e)?[1];
  if (name != null) return keys.containsKey(name) ? {keys[name]!} : null;

  // condición ? una : otra
  final choice = RegExp(r'^[^?]+\?([^?:]+):([^?:]+)$').firstMatch(e);
  if (choice != null) {
    final a = _resolve(choice[1]!, code, at, keys, depth + 1);
    final b = _resolve(choice[2]!, code, at, keys, depth + 1);
    return a == null || b == null ? null : {...a, ...b};
  }

  final call = RegExp(r'^(\w+)\(').firstMatch(e);
  if (call != null) {
    final body = RegExp('String ${call[1]}\\([^{]*?\\)\\s*(?:=>|\\{)'
            '([\\s\\S]*?)(?:;\\n|\\n  \\})')
        .firstMatch(code)?[1];
    final first = body == null ? null : RegExp(r"'[^']*'").firstMatch(body)?[0];
    return first == null ? null : _resolve(first, code, at, keys, depth + 1);
  }

  if (!RegExp(r'^\w+$').hasMatch(e)) return null;
  final constant =
      RegExp("const (?:String )?$e =\\s*('[^']*')").firstMatch(code)?[1];
  if (constant != null) return _resolve(constant, code, at, keys, depth + 1);

  // Variable local: la asignación más cercana por encima.
  final local = RegExp('final $e = ([^;]+);')
      .allMatches(code.substring(0, at))
      .lastOrNull?[1];
  if (local != null) return _resolve(local, code, at, keys, depth + 1);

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
    final argument = _arguments(code, m.end).elementAtOrNull(index);
    final names = argument == null
        ? null
        : _resolve(argument, code, m.start, keys, depth + 1);
    if (names == null) return null;
    out.addAll(names);
  }
  return out.isEmpty ? null : out;
}

/// Los argumentos de la llamada cuyo paréntesis se abre justo antes de [start].
List<String> _arguments(String code, int start) {
  final out = <String>[];
  var level = 0, from = start;
  String? quote;
  for (var i = start; i < code.length; i++) {
    final c = code[i];
    if (quote != null) {
      if (c == r'\') {
        i++;
      } else if (c == quote) {
        quote = null;
      }
      continue;
    }
    if (c == "'" || c == '"') {
      quote = c;
      continue;
    }
    final end = c == ')' && level == 0;
    if (end || (c == ',' && level == 0)) {
      final text = code.substring(from, i);
      if (text.trim().isNotEmpty) out.add(text);
      if (end) return out;
      from = i + 1;
    }
    if (c == '(' || c == '[' || c == '{') level++;
    if (c == ')' || c == ']' || c == '}') level--;
  }
  return out;
}
