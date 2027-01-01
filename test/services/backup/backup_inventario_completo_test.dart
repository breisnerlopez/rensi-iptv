// La copia de seguridad, ajuste por ajuste.
//
// Recorre TODO lo que la app guarda (el registro que alimenta
// `docs/SETTINGS-INVENTORY.md`: `SettingsRegistry` + `PrefsRegistry`), pone
// cada cosa en un valor que no es el de fábrica, exporta, borra, importa y
// comprueba que vuelve clave a clave.
//
// Un ajuste nuevo que no viaje ROMPE este archivo hasta que alguien lo apunte
// en la lista de excepciones de abajo con su motivo.
import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/copia_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/services/backup/backup_collector.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_env.dart';

// ── Excepciones: lo que NO viaja, y por qué ─────────────────────────────────
//
// Copia a mano de lo que declara el registro. Está repetida a propósito:
// cambiar una clave a «no viaja» exige tocar también esta lista, y eso lo ve
// quien revisa.

/// Claves de preferencias que se quedan en el aparato.
const _clavesQueNoViajan = <String, String>{
  // Avisos y ayudas ya vistos en esta instalación.
  'ok_hint_shown_count': 'ayuda ya enseñada aquí',
  'tmdb_onboarding_seen': 'aviso de una sola vez',
  'touch_hint_seen': 'aviso de una sola vez',
  'welcome_done': 'bienvenida de una sola vez',
  'update_seen_version': 'novedades ya enseñadas aquí',
  'crash_notice_seen': 'cierre inesperado ya avisado aquí',
  'drive_preview': 'el aviso de «a prueba» se acepta en cada aparato',
  // Dónde se quedó este aparato: posición, no elección.
  'settings_last_section': 'foco en Ajustes',
  'catalog_focus_memory': 'foco en el catálogo',
  'focus_memory': 'foco',
  'last_section': 'sección abierta al cerrar',
  'live_last_channel': 'último canal de este aparato',
  'cast_last_tv': 'última TV a la que envió este teléfono',
  'cast_active_session': 'envío en curso',
  // Identidad y emparejamientos.
  'cast_device_id': 'identidad del aparato: clonarla suplantaría a otro',
  'standalone.consent.': 'permisos entre este teléfono y una TV emparejada',
  'device_is_television': 'qué clase de aparato es',
  // PIN: los intentos son de este aparato (el PIN sí viaja).
  'parental_failures': 'intentos fallidos aquí',
  'parental_blocked_until': 'espera tras fallar aquí',
  'parental_blocks': 'bloqueos seguidos aquí',
  // Copias y actualizaciones: fechas y resultados de este aparato.
  'backup_last_at': 'fecha de la última copia de aquí',
  'backup_last_failed': 'resultado de la última copia de aquí',
  'backup_exposed_kept': 'respuestas sobre archivos de aquí',
  'backup_other_models': 'viaja aparte, en la sección «por modelo»',
  'backup_restored_at': 'fecha de la última restauración de aquí',
  'backup_restore_handled_': 'restauraciones ya atendidas aquí',
  'upgrade_last_build': 'versión usada aquí por última vez',
  'upgrade_rolled_back_by': 'retroceso de versión ya hecho aquí',
  'update_last_check': 'cuándo buscó este aparato una versión',
  'update_retry_after': 'espera tras una búsqueda fallida',
  'update_found': 'versión encontrada para este procesador',
  'update_pending_install': 'instalación a medias aquí',
  'playlist.secrets.migrated.v1': 'migración interna ya hecha aquí',
  'first_sync_pending': 'catálogo a medio bajar aquí',
  // Lo que aprendió ESTE decodificador y ESTE mando.
  'video_decoder_auto_memory': 'fallos de este decodificador',
  'video_decoder_auto_restarts': 'reinicios de este aparato',
  'video_decoder_software_ok': 'confirmación hecha ante esta pantalla',
  'decoder_matrix_v1': 'medida de este decodificador; se repite sola',
  'interlaced_channels': 'canales vistos entrelazados aquí; se reaprende',
  'audio_surround_failed': 'equipos de sonido que fallaron aquí',
  'remote_keys_seen_v1': 'botones que este mando manda aquí',
  // Descargas: archivos de este aparato.
  'dl_pending_delete': 'borrados pendientes de archivos de aquí',
  'dl_any_network': 'permisos puntuales sobre descargas de aquí',
  'dl_leftovers': 'rutas de archivos de aquí',
  'dl_cooldowns': 'freno temporal, caduca en una hora',
  // Drive: el estado de la subida y la sincronización son de cada aparato.
  'drive_backup_state': 'última subida de este aparato',
  'drive_sync_enabled': 'una copia no enciende la sincronización en otro',
  'drive_sync_journal': 'bajas aún sin sincronizar de aquí',
  // Se reconstruye solo.
  'lastSync_': 'fecha del catálogo de aquí',
  'empty_answer:': 'respuesta vacía del servidor, se aclara sola',
  'tmdb.search.': 'respuestas de TMDb; se vuelven a pedir',
  'tmdb.details.': 'respuestas de TMDb; se vuelven a pedir',
  'tmdb.discover.': 'respuestas de TMDb; se vuelven a pedir',
  'tmdb.genres.': 'respuestas de TMDb; se vuelven a pedir',
  'fichas.series_fetched': 'fechas de descarga de fichas de aquí',
  // Solo la app de pruebas.
  'qa_lavf': 'app de pruebas',
  'qa_entrelazado_filtro': 'app de pruebas',
  'qa_free_mb': 'app de pruebas',
  'qa_seed_file_done': 'app de pruebas',
  'qa_base_trakt': 'app de pruebas',
};

/// Secretos que se quedan en el aparato.
const _secretosQueNoViajan = <String, String>{
  'playlist.': 'viajan dentro de la sección de listas de la copia',
  'cast.': 'certificado e identidad de este aparato',
  'tv.standalone.creds.': 'credenciales prestadas por un teléfono a esta TV',
  'drive.tokens.': 'el permiso de Drive se da en cada aparato',
  'drive.own_client': 'solo sirve con el permiso de ese aparato',
  'drive.backup.passphrase': 'abriría las demás copias',
};

/// Tablas que no viajan (o solo para las listas cargadas de un archivo).
const _tablasQueNoViajan = <String, String>{
  'downloads': 'archivos de vídeo que están en este aparato',
  'categories': 'catálogo: se vuelve a bajar',
  'm3u_items': 'catálogo: se vuelve a bajar',
  'm3u_series': 'catálogo: se vuelve a bajar',
  'm3u_episodes': 'catálogo: se vuelve a bajar',
  'user_infos': 'lo devuelve el proveedor',
  'server_infos': 'lo devuelve el proveedor',
  'live_streams': 'catálogo: se vuelve a bajar',
  'vod_streams': 'catálogo: se vuelve a bajar',
  'series_streams': 'catálogo: se vuelve a bajar',
  'series_infos': 'ficha: se vuelve a pedir',
  'seasons': 'ficha: se vuelve a pedir',
  'episodes': 'ficha: se vuelve a pedir',
  'epg_programs': 'guía: se vuelve a bajar',
};

/// Ajustes que viajan etiquetados con el modelo del aparato: en el mismo
/// modelo se aplican; en otro quedan guardados e inactivos.
const _porModelo = <String, String>{
  'volume': 'volumen propio de la app sobre ese altavoz',
  'video_decoder_mode': 'depende del decodificador del aparato',
  'video_surface': 'depende de cómo pinta el vídeo ese aparato',
  'interlaced_copy': 'arreglo de parpadeos ligado al panel y al decodificador',
  'afr_mode': 'cambio de frecuencia: depende de la pantalla',
  'afr_scope': 'cambio de frecuencia: depende de la pantalla',
  'tv_overscan': 'márgenes de esa pantalla',
  'audio_passthrough': 'depende del equipo de sonido conectado',
  'audio_night_mode': 'depende del equipo de sonido conectado',
  'audio_dialogue_boost': 'depende del equipo de sonido conectado',
  'audio_delay_ms.': 'retraso medido con ese equipo de sonido',
  'live_shift_level': 'depende de la memoria y el disco del aparato',
  'rec_location': 'carpeta o unidad de ese aparato',
  'dl_location': 'carpeta o unidad de ese aparato',
  'launch_on_boot': 'arranque con ese aparato',
  'cast_receive': 'si ese aparato recibe envíos',
  'cast_tv_name': 'nombre de ese aparato en la red',
};

// ── Filas de Ajustes sin clave propia ───────────────────────────────────────

/// Una fila de Ajustes cuyo identificador no es una clave: qué guarda.
/// Los nombres son claves (`k`), secretos (`s`) o tablas (`t`) del registro.
class _Fila {
  const _Fila({this.k = const [], this.s = const [], this.t = const []})
    : nada = null;

  /// Acción, enlace o información: no guarda ninguna elección.
  const _Fila.nada(String this.nada) : k = const [], s = const [], t = const [];

  final List<String> k;
  final List<String> s;
  final List<String> t;
  final String? nada;
}

const _filasSinClave = <String, _Fila>{
  'sources_manage': _Fila(t: ['playlists']),
  'sources_summary': _Fila(t: ['playlists']),
  'source_access': _Fila(t: ['playlists']),
  'sources_refresh': _Fila.nada('acción: vuelve a bajar el catálogo'),
  'sources_categories': _Fila(k: ['hidden_categories']),
  'user_agent_by_source': _Fila(k: ['user_agent_global', 'user_agent_source_']),
  'source_status': _Fila.nada('información que devuelve el proveedor'),
  'trakt': _Fila(
    k: [
      'trakt_enabled',
      'trakt_send',
      'trakt_sync_scrobble',
      'trakt_sync_history',
      'trakt_sync_progress',
      'trakt_sync_watchlist',
      'trakt_client_id_custom',
    ],
    s: ['trakt.tokens'],
  ),
  'google_drive': _Fila(
    k: ['drive_backup_auto', 'drive_account_label', 'drive_folders'],
  ),
  'tmdb_key': _Fila(s: ['tmdb.credential']),
  'tmdb_key_remove': _Fila.nada('acción: borra la clave'),
  'opensubtitles_key': _Fila(s: ['opensubtitles.api_key']),
  'recordings': _Fila.nada('abre la lista de archivos grabados en el aparato'),
  'audio_delay_ms': _Fila(k: ['audio_delay_ms.']),
  'subtitle_preview': _Fila.nada('muestra de cómo quedan'),
  'subtitle_preset': _Fila(
    k: [
      'subtitle_font_size',
      'subtitle_text_color',
      'subtitle_background_color',
      'subtitle_outline',
      'subtitle_font_weight',
    ],
  ),
  'subtitle_reset': _Fila.nada('acción: vuelve al aspecto original'),
  'epg_refresh': _Fila.nada('acción: vuelve a bajar la guía'),
  'home_customize': _Fila(k: ['home_rows']),
  'tv_home': _Fila(
    k: [
      'tv_home_publish_movies',
      'tv_home_publish_series',
      'tv_home_publish_live',
      'tv_home_watch_next',
    ],
  ),
  'parental_pin': _Fila(s: ['parental.pin']),
  'parental_remove': _Fila.nada('acción: quita el PIN'),
  'parental_categories': _Fila(k: ['locked_categories']),
  'parental_lock_now': _Fila.nada('acción: bloquea la sesión'),
  'parental_scope_app': _Fila(k: ['parental_scope']),
  'parental_scope_settings': _Fila(k: ['parental_scope']),
  'parental_scope_sources': _Fila(k: ['parental_scope']),
  'remote': _Fila(k: ['remote_bindings_v1']),
  'casting': _Fila(
    k: ['cast_receive', 'cast_tv_name', 'cast_volume_keys', 'cast_auto_next'],
  ),
  'tv_standalone_grants': _Fila.nada(
    'permisos entre este teléfono y sus TV: se vuelven a dar en cada aparato',
  ),
  'downloads_open': _Fila.nada('abre los archivos descargados en el aparato'),
  'backup_open': _Fila.nada('acción: crea una copia'),
  'backup_restore': _Fila.nada('acción: restaura una copia'),
  'backup_from_url': _Fila.nada('acción: importa de una dirección'),
  'help': _Fila.nada('ayuda'),
  'clear_history': _Fila.nada('acción: borra el historial'),
  'developer': _Fila.nada('abre las opciones de desarrollo'),
  'updates': _Fila(k: ['update_check', 'update_channel']),
  'diagnostics': _Fila.nada('registro de diagnóstico de este aparato'),
  'app_version': _Fila.nada('información'),
  'licences': _Fila.nada('información'),
  'github': _Fila.nada('enlace'),
};

// ── Un valor que no es el de fábrica para cada clave ────────────────────────

/// Claves con formato propio: el valor genérico no pasa su validador.
final _muestras = <String, Object>{
  'remote_bindings_v1': jsonEncode({
    'v': 1,
    'bindings': {
      'vodPlayer': {
        'star': {'short': 'sleepTimer', 'long': 'streamInfo'},
      },
      'livePlayer': {
        'netflix': {'short': 'lastChannel'},
      },
    },
  }),
};

Object? _muestra(PrefKey<Object> key) {
  final fixed = _muestras[key.name];
  if (fixed != null) return fixed;
  final base = key.defaultValue;
  final candidates = <Object>[
    ...switch (base) {
      final bool v => [!v],
      final int v => [v + 1, v - 1, 2, 1, 0, 120, 30, 5],
      final double v => [v + 1.5, v + 0.1, v - 0.1],
      List _ => [
        ['uno', 'dos'],
        ['app'],
        ['settings', 'sources'],
      ],
      _ => const <Object>[],
    },
    if (base is String) ...[
      'valor-${key.name}',
      'fr',
      'light',
      'cover',
      'hw_direct',
      'texture',
      'usb',
      'weekly',
      'beta',
      'movies',
      'auto',
      'always',
      'seamless',
      'vod',
      'long',
      'passthrough',
      'https://example.org/guide.xml',
      '[{"id":7}]',
      '{"a":1}',
      '{"a":["b"]}',
    ],
    // Las claves del método antiguo no dicen su tipo: se prueba con todos.
    true,
    1,
    1.1,
    ['uno', 'dos'],
  ];
  for (final value in candidates) {
    if (value == base) continue;
    final ok = PrefsRegistry.normalize(key, key.name, value);
    if (equals(value).matches(ok, {})) return value;
  }
  return null;
}

/// Nombre real con el que se guarda: las familias llevan un sufijo.
String _nombre(PrefKey<Object> key) =>
    key.family ? '${key.name}prueba' : key.name;

Playlist _lista(String id) => Playlist(
  id: id,
  name: 'Lista $id',
  type: PlaylistType.xtream,
  url: 'http://$id.example:8080',
  username: 'user-$id',
  password: 'pass-$id',
  createdAt: DateTime(2026, 1, 2, 3, 4, 5),
);

void main() {
  final env = BackupEnv();
  setUp(env.setUp);
  tearDown(env.tearDown);

  List<PrefKey<Object>> viajeras() => [
    for (final k in PrefsRegistry.keys)
      if (k.scope.travels) k,
  ];

  /// Da a cada clave que viaja un valor que no es el de fábrica.
  Future<Map<String, Object>> rellenar({
    bool Function(PrefKey<Object>)? solo,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final written = <String, Object>{};
    final sinMuestra = <String>[];
    for (final key in viajeras()) {
      if (solo != null && !solo(key)) continue;
      final value = _muestra(key);
      if (value == null) {
        sinMuestra.add(key.name);
        continue;
      }
      await PrefKey.writeRaw(prefs, _nombre(key), value);
      written[_nombre(key)] = value;
    }
    expect(
      sinMuestra,
      isEmpty,
      reason:
          'claves sin un valor de muestra distinto del de fábrica: '
          'añádelas a _muestras',
    );
    return written;
  }

  Future<void> comprobar(Map<String, Object> esperado, {String? donde}) async {
    final prefs = await SharedPreferences.getInstance();
    final perdidas = <String>[
      for (final e in esperado.entries)
        if (!equals(e.value).matches(prefs.get(e.key), {}))
          '${e.key}: esperaba ${e.value}, hay ${prefs.get(e.key)}',
    ];
    expect(
      perdidas,
      isEmpty,
      reason:
          'ajustes que no han vuelto de la copia'
          '${donde == null ? '' : ' ($donde)'}',
    );
  }

  Future<Uint8List> v2(
    Map<String, dynamic> payload, {
    String? model = 'Hisense 65',
    String? appVersion,
    int schemaVersion = 18,
  }) => BackupCodec.encode(
    BackupHeader(
      formatVersion: 2,
      appVersion: appVersion,
      schemaVersion: schemaVersion,
      deviceModel: model,
      createdAt: DateTime(2026),
    ),
    payload,
  );

  group('inventario', () {
    test('toda fila de Ajustes viaja, o dice qué guarda y por qué no', () {
      final vistas = <String>{};
      for (final entry in SettingsRegistry.entries) {
        vistas.add(entry.id);
        final key = PrefsRegistry.find(entry.id);
        if (key != null) {
          expect(
            key.scope.travels,
            isTrue,
            reason: 'el ajuste «${entry.id}» se ve en Ajustes y no viaja',
          );
          continue;
        }
        final fila = _filasSinClave[entry.id];
        expect(
          fila,
          isNotNull,
          reason:
              'fila nueva «${entry.id}» sin clave propia: apunta en '
              '_filasSinClave qué guarda, o que no guarda nada',
        );
        if (fila == null || fila.nada != null) continue;
        for (final name in fila.k) {
          final k = PrefsRegistry.find(name);
          expect(k, isNotNull, reason: '${entry.id}: no existe «$name»');
          expect(
            k!.scope.travels,
            isTrue,
            reason: '${entry.id}: «$name» no viaja',
          );
        }
        for (final name in fila.s) {
          final s = PrefsRegistry.findSecret(name);
          expect(s, isNotNull, reason: '${entry.id}: no existe «$name»');
          expect(
            s!.scope.travels,
            isTrue,
            reason: '${entry.id}: «$name» no viaja',
          );
        }
        for (final name in fila.t) {
          final t = PrefsRegistry.tables.where((t) => t.name == name);
          expect(t, hasLength(1), reason: '${entry.id}: no existe «$name»');
          expect(
            t.single.scope.travels,
            isTrue,
            reason: '${entry.id}: «$name» no viaja',
          );
        }
      }
      expect(
        _filasSinClave.keys.toSet().difference(vistas),
        isEmpty,
        reason: 'filas que ya no existen: quítalas de _filasSinClave',
      );
    });

    test('lo que no viaja es exactamente la lista de excepciones', () {
      Set<String> fuera<T>(
        Iterable<T> all,
        PrefScope Function(T) scope,
        String Function(T) name,
      ) => {
        for (final x in all)
          if (!scope(x).travels) name(x),
      };

      expect(
        fuera(PrefsRegistry.keys, (k) => k.scope, (k) => k.name),
        _clavesQueNoViajan.keys.toSet(),
        reason:
            'una clave ha dejado de viajar (o ha empezado) sin pasar '
            'por _clavesQueNoViajan',
      );
      expect(
        fuera(PrefsRegistry.secrets, (s) => s.scope, (s) => s.name),
        _secretosQueNoViajan.keys.toSet(),
      );
      expect(
        fuera(PrefsRegistry.tables, (t) => t.scope, (t) => t.name),
        _tablasQueNoViajan.keys.toSet(),
      );
      expect(
        {
          for (final k in PrefsRegistry.keys)
            if (k.scope == PrefScope.backupPerModel) k.name,
        },
        _porModelo.keys.toSet(),
        reason:
            'un ajuste ha pasado a ser «por modelo» (o ha dejado de '
            'serlo) sin pasar por _porModelo',
      );
      for (final all in [
        _clavesQueNoViajan,
        _secretosQueNoViajan,
        _tablasQueNoViajan,
        _porModelo,
      ]) {
        expect(all.values.where((why) => why.trim().isEmpty), isEmpty);
      }
      // Y en el código cada una lleva su motivo escrito.
      for (final k in PrefsRegistry.keys) {
        if (!k.scope.travels) {
          expect(k.reason?.trim(), isNotEmpty, reason: k.name);
        }
      }
    });

    test('los ajustes nuevos están en el registro y viajan', () {
      expect(
        PrefsRegistry.find('live_shift_level')!.scope,
        PrefScope.backupPerModel,
      );
      expect(
        PrefsRegistry.find('interlaced_copy')!.scope,
        PrefScope.backupPerModel,
      );
      expect(
        PrefsRegistry.find('live_buffer_seconds')!.scope,
        PrefScope.backup,
      );
      expect(
        PrefsRegistry.find('provider_response_text')!.scope,
        PrefScope.backup,
      );
      // El relevo del directo es un ajuste oculto en esta rama: la app no lo
      // escribe (solo la orden de pruebas), así que no hay nada que copiar.
      // Cuando pase a ser interruptor de Ajustes tiene que declararse: lo
      // exige `test/repositories/backup_coverage_test.dart`.
      expect(
        PrefsRegistry.find('live_relay'),
        isNull,
        reason: 'ya está declarado: comprueba que viaja y quita esta nota',
      );
    });
  });

  group('ida y vuelta, clave a clave', () {
    for (final (name, password) in [('en claro', null), ('cifrada', 'clave')]) {
      test('$name: cada ajuste que viaja vuelve con su valor', () async {
        final escrito = await rellenar();
        // Ninguno se ha quedado en el valor de fábrica.
        for (final key in viajeras()) {
          expect(
            escrito[_nombre(key)],
            isNot(key.defaultValue),
            reason: key.name,
          );
        }
        final bytes = await BackupService.exportBackupBytes(
          passphrase: password,
        );

        await env.wipe();
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getKeys(), isEmpty);
        final report = await BackupService.importBackupBytes(
          bytes,
          passphrase: password,
          strategy: BackupMergeStrategy.replace,
        );

        await comprobar(escrito, donde: name);
        expect(report.ignoredKeys, isEmpty);
        expect(report.invalidItems, 0);
        expect(report.settings, escrito.length);
      });
    }

    test('ningún ajuste se queda fuera por la estrategia elegida', () async {
      final escrito = await rellenar();
      final bytes = await BackupService.exportBackupBytes();
      for (final strategy in BackupMergeStrategy.values) {
        await env.wipe();
        await BackupService.importBackupBytes(bytes, strategy: strategy);
        await comprobar(escrito, donde: strategy.name);
      }
    });

    test(
      'la copia «solo ajustes» lleva todos menos direcciones y cuentas',
      () async {
        final escrito = await rellenar();
        final bytes = await BackupService.exportBackupBytes(settingsOnly: true);
        await env.wipe();
        await BackupService.importBackupBytes(bytes);
        final prefs = await SharedPreferences.getInstance();
        final faltan = {
          for (final name in escrito.keys)
            if (!prefs.containsKey(name)) name,
        };
        // Lo único que se queda: direcciones de guías, identificación ante el
        // proveedor y lo que dice de quién es una cuenta.
        for (final name in faltan) {
          final key = PrefsRegistry.find(name)!;
          expect(
            key.isAccount ||
                name == 'xmltv_url' ||
                name == 'epg_sources' ||
                name.startsWith('user_agent_'),
            isTrue,
            reason: '«$name» no va en la copia de solo ajustes',
          );
        }
        await comprobar(
          {...escrito}..removeWhere((name, _) => faltan.contains(name)),
          donde: 'solo ajustes',
        );
      },
    );
  });

  group('por modelo', () {
    bool porModelo(PrefKey<Object> k) => k.scope == PrefScope.backupPerModel;

    test('en otro modelo quedan guardados e inactivos, todos; de vuelta al '
        'primero, se aplican', () async {
      final escrito = await rellenar(solo: porModelo);
      expect(escrito, hasLength(_porModelo.length));
      final deLa65 = await BackupService.exportBackupBytes();

      await env.wipe();
      DeviceModel.override = 'Pixel 9';
      final report = await BackupService.importBackupBytes(deLa65);
      expect(report.waitingForModels, ['Hisense 65']);
      final prefs = await SharedPreferences.getInstance();
      for (final name in escrito.keys) {
        expect(
          prefs.containsKey(name),
          isFalse,
          reason: '«$name» de otro modelo no debe aplicarse aquí',
        );
      }
      expect(
        (jsonDecode(prefs.getString(backupOtherModels.name)!)
            as Map<String, dynamic>)['Hisense 65'],
        escrito,
        reason: 'se guardan enteros para cuando vuelvan a su modelo',
      );
      // El otro aparato hace su copia, con lo de la TV dentro.
      final delTelefono = await BackupService.exportBackupBytes();

      await env.wipe();
      DeviceModel.override = 'Hisense 65';
      await BackupService.importBackupBytes(delTelefono);
      await comprobar(escrito, donde: 'de vuelta en su modelo');
    });

    test('dos aparatos que dicen el mismo modelo los comparten', () async {
      // Dos TV iguales (mismo fabricante y mismo `ro.product.model`) son el
      // mismo modelo para la app: una copia de una se aplica entera en la otra.
      final escrito = await rellenar(solo: porModelo);
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      final report = await BackupService.importBackupBytes(bytes);
      expect(report.waitingForModels, isEmpty);
      await comprobar(escrito);
    });

    test('hoy «modelo» es el texto exacto: otro tamaño de la misma serie ya '
        'es otro modelo', () async {
      // Retrato de lo que hay, para que cambiarlo sea una decisión: si la de
      // 55 y la de 65 se anuncian con el tamaño en el nombre, no comparten.
      DeviceModel.override = DeviceModel.join('Hisense', '65U7');
      final escrito = await rellenar(solo: porModelo);
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      DeviceModel.override = DeviceModel.join('Hisense', '55U7');
      final report = await BackupService.importBackupBytes(bytes);
      expect(report.waitingForModels, ['Hisense 65U7']);
      final prefs = await SharedPreferences.getInstance();
      expect(escrito.keys.where(prefs.containsKey), isEmpty);
    });

    test(
      'reemplazar con la copia de otro modelo no borra los de este',
      () async {
        DeviceModel.override = 'Pixel 9';
        await rellenar();
        final delTelefono = await BackupService.exportBackupBytes();

        await env.wipe();
        DeviceModel.override = 'Hisense 65';
        final propios = await rellenar(solo: porModelo);
        await BackupService.importBackupBytes(
          delTelefono,
          strategy: BackupMergeStrategy.replace,
        );
        await comprobar(propios, donde: 'los de esta TV');
      },
    );
  });

  group('lo que no son ajustes', () {
    test('listas, favoritos, historial, recordatorios y claves', () async {
      await PlaylistService.savePlaylist(_lista('a'));
      await PlaylistService.savePlaylist(_lista('b'));
      await env.db
          .into(env.db.watchHistories)
          .insertOnConflictUpdate(
            WatchHistoriesCompanion.insert(
              playlistId: 'a',
              contentType: ContentType.vod,
              streamId: '10',
              watchDuration: const Value(63000),
              totalDuration: const Value(180000),
              lastWatched: DateTime(2026, 3, 4),
              title: 'Película',
            ),
          );
      await env.db
          .into(env.db.favorites)
          .insert(
            FavoritesCompanion.insert(
              id: 'f1',
              playlistId: 'b',
              contentType: ContentType.liveStream.index,
              streamId: '20',
              name: 'Canal',
              sortOrder: const Value(3),
            ),
          );
      await env.db.upsertReminder(
        RemindersCompanion.insert(
          id: 'a:canal:1',
          channelId: 'canal',
          playlistId: 'a',
          title: 'Programa',
          start: DateTime(2030),
          notificationId: 99,
        ),
      );
      for (final secret in PrefsRegistry.secrets) {
        if (!secret.scope.travels || secret.name == 'parental.pin') continue;
        await secret.write(
          secret.name == 'trakt.tokens'
              ? jsonEncode({'access_token': 'a', 'refresh_token': 'r'})
              : 'secreto-${secret.name}',
        );
      }
      final antes = await env.dump();
      final bytes = await BackupService.exportBackupBytes();

      await env.wipe();
      final report = await BackupService.importBackupBytes(
        bytes,
        strategy: BackupMergeStrategy.replace,
      );
      expect(await env.dump(), antes);
      expect(report.created, 2);
      expect(report.history, 1);
      expect(report.favorites, 1);
      expect(report.reminders, 1);
      expect(report.invalidItems, 0);
      // Cada lista vuelve con su dirección y su cuenta.
      PlaylistService.invalidateCache();
      final b = (await PlaylistService.getPlaylists()).singleWhere(
        (p) => p.id == 'b',
      );
      expect(b.url, 'http://b.example:8080');
      expect(b.username, 'user-b');
      expect(b.password, 'pass-b');
    });

    test('todo secreto que viaja tiene muestra en la prueba de arriba', () {
      // Si aparece uno nuevo con formato propio, la prueba anterior lo dirá al
      // comparar; aquí solo se fija cuáles son hoy.
      expect(
        {
          for (final s in PrefsRegistry.secrets)
            if (s.scope.travels) s.name,
        },
        {
          'tmdb.credential',
          'parental.pin',
          'opensubtitles.api_key',
          'trakt.tokens',
        },
      );
    });

    test('control parental: PIN, lo que protege y el plazo', () async {
      final parental = ParentalService.instance;
      await parental.setPin('4821');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList('locked_categories', ['adultos', 'deportes']);
      await prefs.setStringList('parental_scope', ['settings', 'sources']);
      await prefs.setInt('parental_grace_min', 5);
      // Los intentos fallidos son de este aparato.
      await prefs.setInt('parental_failures', 2);
      final bytes = await BackupService.exportBackupBytes();
      expect(
        utf8.decode(bytes),
        isNot(contains('4821')),
        reason: 'el PIN nunca va en claro',
      );

      await env.wipe();
      await BackupService.importBackupBytes(bytes);
      expect(await parental.hasPin(), isTrue);
      expect(
        parental.isUnlocked,
        isFalse,
        reason: 'un PIN restaurado vuelve a pedirse',
      );
      expect(await parental.verifyPin('0000'), isFalse);
      expect(await parental.verifyPin('4821'), isTrue);
      final after = await SharedPreferences.getInstance();
      expect(after.getStringList('locked_categories'), ['adultos', 'deportes']);
      expect(after.getStringList('parental_scope'), ['settings', 'sources']);
      expect(after.getInt('parental_grace_min'), 5);
    });

    test('con PIN puesto, una copia no entra sin darlo', () async {
      final parental = ParentalService.instance;
      final sinPin = await BackupService.exportBackupBytes();
      await parental.setPin('4821');
      (await SharedPreferences.getInstance()).setStringList(
        'locked_categories',
        ['adultos'],
      );
      parental.relock();
      // Una copia sin PIN lo quitaría: hace falta el actual.
      await expectLater(
        BackupService.importBackupBytes(
          sinPin,
          strategy: BackupMergeStrategy.replace,
        ),
        throwsA(isA<ParentalPinRequired>()),
      );
      expect(await parental.verifyPin('4821'), isTrue);
      expect(
        (await SharedPreferences.getInstance()).getStringList(
          'locked_categories',
        ),
        ['adultos'],
      );
    });

    test(
      'una copia sin cifrar para fuera no lleva el PIN ni cuentas',
      () async {
        await ParentalService.instance.setPin('4821');
        await PlaylistService.savePlaylist(_lista('a'));
        final text = utf8.decode(await BackupService.exportOutside());
        expect(text, isNot(contains('parental.pin')));
        expect(text, isNot(contains('pass-a')));
        expect(text, isNot(contains('user-a')));
        expect(text, isNot(contains('a.example')));
      },
    );
  });

  group('copia de una versión anterior', () {
    /// Los ajustes que aquella versión aún no tenía.
    const nuevos = [
      'live_shift_level',
      'live_buffer_seconds',
      'interlaced_copy',
      'provider_response_text',
      'rec_location',
    ];

    test(
      'los ajustes que no conocía quedan en su valor de fábrica de hoy',
      () async {
        final bytes = await v2({
          'settings': {'locale': 'fr', 'autoplay_next': false},
          'deviceSettings': {
            'Hisense 65': {'video_decoder_mode': 'hw_direct'},
          },
        }, appVersion: '2.24.0+1079');
        await BackupService.importBackupBytes(
          bytes,
          strategy: BackupMergeStrategy.replace,
        );
        expect(await UserPreferences.getLocale(), 'fr');
        expect(await UserPreferences.getVideoDecoder(), 'hw_direct');
        final prefs = await SharedPreferences.getInstance();
        for (final name in nuevos) {
          final key = PrefsRegistry.find(name)!;
          expect(prefs.containsKey(name), isFalse, reason: name);
          expect(await key.read(), key.defaultValue, reason: name);
        }
        expect(await liveBufferSeconds.read(), liveBufferSeconds.defaultValue);
      },
    );

    test('al reemplazar, lo que aquí se había cambiado vuelve a fábrica; al '
        'combinar, se queda', () async {
      final bytes = await v2({
        'settings': {'locale': 'fr'},
        'deviceSettings': {
          'Hisense 65': {'video_decoder_mode': 'hw_direct'},
        },
        'credentials': <String, String>{},
        'playlists': <Object>[],
      });
      Future<Map<String, Object>> cambiar() =>
          rellenar(solo: (k) => nuevos.contains(k.name));

      await cambiar();
      await BackupService.importBackupBytes(
        bytes,
        strategy: BackupMergeStrategy.replace,
      );
      final prefs = await SharedPreferences.getInstance();
      for (final name in nuevos) {
        expect(
          prefs.containsKey(name),
          isFalse,
          reason: '«$name»: reemplazar deja el aparato como la copia',
        );
      }

      final cambiados = await cambiar();
      await BackupService.importBackupBytes(bytes);
      await comprobar(cambiados, donde: 'combinar');
    });

    test('formato 1 (2.23.0): entra y lo nuevo queda de fábrica', () async {
      await BackupService.importBackupBytes(
        Uint8List.fromList(
          utf8.encode(
            jsonEncode({
              'schemaVersion': 1,
              'settings': {'locale': 'fr', 'volume': 40, 'theme_mode': 'light'},
            }),
          ),
        ),
      );
      expect(await UserPreferences.getLocale(), 'fr');
      expect(await UserPreferences.getVolume(), 40);
      for (final name in nuevos) {
        final key = PrefsRegistry.find(name)!;
        expect(await key.read(), key.defaultValue, reason: name);
      }
    });
  });

  group('copia de una versión futura', () {
    test('ajustes, secretos, tablas y secciones que esta versión no conoce: '
        'entra lo conocido y nada se rompe', () async {
      await UserPreferences.setLocale('es');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('live_shift_level', 2);
      final bytes = await v2(
        {
          'settings': {
            'locale': 'fr',
            'ajuste_del_futuro': {'anidado': true},
            'otro_del_futuro': [1, 2],
            // Un valor que esta versión todavía no admite.
            'live_buffer_seconds': 999999,
            'theme_mode': 'sepia',
            'remote_bindings_v1': jsonEncode({'v': 99, 'bindings': {}}),
          },
          'deviceSettings': {
            'Hisense 65': {
              'live_shift_level': 99,
              'por_modelo_del_futuro': 'x',
              'video_decoder_mode': 'hw_direct',
            },
            'Hisense 55': {'por_modelo_del_futuro': 'y'},
          },
          'credentials': {'cuenta.del.futuro': 'token'},
          'playlists': [
            {..._lista('a').toJson(), 'campo_del_futuro': 1},
          ],
          'tables': {
            'tabla_del_futuro': [
              {'a': 1},
            ],
            'favorites': [
              {
                'id': 'f1',
                'playlist_id': 'a',
                'content_type': ContentType.vod.index,
                'stream_id': '20',
                'name': 'Título',
                'columna_del_futuro': 'x',
              },
            ],
          },
          'seccion_del_futuro': {'a': 1},
        },
        appVersion: '9.9.9+9999',
        schemaVersion: 999,
      );

      final report = await BackupService.importBackupBytes(bytes);
      expect(
        report.ignoredKeys,
        containsAll([
          'ajuste_del_futuro',
          'otro_del_futuro',
          'por_modelo_del_futuro',
          'cuenta.del.futuro',
          'tabla_del_futuro',
        ]),
      );
      expect(report.created, 1);
      expect(report.favorites, 1);
      expect(await UserPreferences.getLocale(), 'fr');
      expect(await UserPreferences.getVideoDecoder(), 'hw_direct');
      // Un valor que esta versión no admite no entra tal cual: o se ajusta a
      // lo que sí admite o se queda lo que había.
      final after = await SharedPreferences.getInstance();
      for (final name in [
        'live_buffer_seconds',
        'theme_mode',
        'live_shift_level',
        'remote_bindings_v1',
      ]) {
        final key = PrefsRegistry.find(name)!;
        final stored = after.get(name);
        if (stored != null) {
          expect(
            PrefsRegistry.normalize(key, name, stored),
            stored,
            reason: '«$name» guardó un valor que esta versión no admite',
          );
        }
        await key.read(); // no lanza
      }
      expect(after.get('live_buffer_seconds'), isNot(999999));
      expect(after.get('theme_mode'), isNot('sepia'));
      expect(
        after.getInt('live_shift_level'),
        2,
        reason: 'lo que había aquí se queda',
      );
      // Lo de un modelo que no es este se guarda aunque no se entienda.
      expect(BackupCollector.otherModels(after), contains('Hisense 55'));
    });

    test('reemplazar con ella no deja la app en un estado ilegible', () async {
      final escrito = await rellenar();
      final bytes = await v2(
        {
          'settings': {
            'locale': 'fr',
            'ajuste_del_futuro': 1,
            'theme_mode': 'sepia',
          },
          'deviceSettings': {
            'Hisense 65': {'live_shift_level': 99},
          },
          'credentials': <String, String>{},
          'playlists': <Object>[],
        },
        appVersion: '9.9.9+9999',
        schemaVersion: 999,
      );
      await BackupService.importBackupBytes(
        bytes,
        strategy: BackupMergeStrategy.replace,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('locale'), 'fr');
      for (final name in escrito.keys) {
        final key = PrefsRegistry.find(name)!;
        final stored = prefs.get(name);
        if (stored == null) continue;
        expect(
          PrefsRegistry.normalize(key, name, stored),
          isNotNull,
          reason: name,
        );
      }
      expect(prefs.containsKey('ajuste_del_futuro'), isFalse);
      // Y la app puede volver a hacer su copia.
      await BackupService.exportBackupBytes();
    });

    test(
      'un formato de archivo más nuevo se rechaza entero y no toca nada',
      () async {
        final escrito = await rellenar();
        final json =
            jsonDecode(utf8.decode(await BackupService.exportBackupBytes()))
                as Map<String, dynamic>;
        await expectLater(
          BackupService.importBackupBytes(
            Uint8List.fromList(
              utf8.encode(jsonEncode({...json, 'formatVersion': 3})),
            ),
          ),
          throwsA(
            isA<BackupFormatException>().having(
              (e) => e.code,
              'code',
              'backup_schema_unsupported',
            ),
          ),
        );
        await comprobar(escrito);
      },
    );
  });
}
