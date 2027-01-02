// La copia de seguridad, ajuste por ajuste.
//
// Recorre TODO lo que la app guarda (el registro que alimenta
// `docs/SETTINGS-INVENTORY.md`: `SettingsRegistry` + `PrefsRegistry`), pone
// cada cosa en un valor que no es el de fábrica, exporta, borra, importa y
// comprueba que vuelve clave a clave.
//
// Un ajuste nuevo que no viaje ROMPE este archivo hasta que alguien lo apunte
// en la lista de excepciones de abajo con su motivo.
import 'dart:async';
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
import 'package:rensi_iptv/services/backup/backup_restorer.dart';
import 'package:rensi_iptv/services/backup/device_fit.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';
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
  // «Detalles con alma»: la mejor marca del juego escondido.
  'alma_laberinto_record': 'se gana jugando en cada aparato; no es un ajuste',
  // Dónde se quedó este aparato: posición, no elección.
  'settings_last_section': 'foco en Ajustes',
  'catalog_focus_memory': 'foco en el catálogo',
  'focus_memory': 'foco',
  'last_section': 'sección abierta al cerrar',
  'live_last_channel': 'último canal de este aparato',
  // Inicio de la TV (docs/FILA-INICIO-TV.md): ninguna es un ajuste.
  'tv_home_app_locked': 'reflejo para el lado nativo del PIN de este aparato',
  'tv_home_private_titles': 'rastro de un incógnito: no debe salir del aparato',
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
  'drive_device_name': 'cómo se llama ESTE aparato: dos iguales no se distinguen',
  'drive_sync_enabled': 'una copia no enciende la sincronización en otro',
  'drive_sync_journal': 'bajas aún sin sincronizar de aquí',
  'drive_sync_origins': 'qué recibió ESTE aparato de los demás',
  'drive_sync_state': 'cómo le fue a ESTE aparato la última vez',
  'drive_sync_settings_ask': 'una pregunta pendiente en ESTE aparato',
  'drive_sync_settings_basic': 'qué comparte ESTE aparato se decide en él',
  'drive_sync_settings_seen': 'lo que ESTE aparato ya vio de sus ajustes',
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
  'qa_store': 'app de pruebas',
  'qa_store_cap_mb': 'app de pruebas',
  'qa_vod_cache_secs': 'app de pruebas',
  'qa_vod_hold': 'app de pruebas',
  'qa_vod_donate': 'app de pruebas',
  'qa_vod_resume_key': 'app de pruebas',
  'qa_cadence_remedy': 'app de pruebas',
  'qa_grabar': 'app de pruebas: enciende una función aún oculta',
  'qa_relevo_hls': 'app de pruebas: enciende una función aún oculta',
  'qa_seed_file_done': 'app de pruebas',
  'qa_base_trakt': 'app de pruebas',
  'grupos_por_subir': 'hay un cambio de ESTE aparato esperando a subir al grupo',
  'qa_base_asistente': 'app de pruebas',
  // El asistente: lo dicho y lo gastado hoy son de este aparato.
  'assistant_recent': 'frases dichas en voz alta en esta casa',
  'assistant_day': 'contador de peticiones del día de este aparato',
};

/// Secretos que se quedan en el aparato.
const _secretosQueNoViajan = <String, String>{
  'playlist.': 'viajan dentro de la sección de listas de la copia',
  'cast.': 'certificado e identidad de este aparato',
  'tv.standalone.creds.': 'credenciales prestadas por un teléfono a esta TV',
  'drive.tokens.': 'el permiso de Drive se da en cada aparato',
  'drive.own_client': 'solo sirve con el permiso de ese aparato',
  'drive.backup.passphrase': 'abriría las demás copias',
  'groups.membership': 'la clave del grupo: con ella se entra en el sitio de '
      'otro aparato',
  'groups.identity': 'la identidad anónima de esta instalación en el servicio',
  'assistant.api_key.': 'clave de pago del usuario: se escribe en cada aparato',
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

/// Lo único que sigue yendo «por modelo»: es físicamente de un aparato.
/// Vuelve al mismo modelo; en otro queda guardado e inactivo.
const _deCadaAparato = <String, String>{
  'rec_location': 'ruta del almacenamiento de ese aparato',
  'store_place': 'depende de si ese aparato tiene un USB conectado',
  'rec_back_minutes': 'gasta almacenamiento de ese aparato: cada uno decide',
  'dl_location': 'unidad conectada a ese aparato',
  'cast_tv_name': 'nombre de ese aparato en la red',
  'volume': 'el aparato no tiene otro control para subirlo: un 0 ajeno lo '
      'dejaría mudo',
  'audio_delay_ms.': 'medida con las salidas de ese aparato, que se llaman '
      'igual en todos (altavoces, ARC, HDMI)',
};

/// [name] (con su sufijo, si es de una familia) es de los de arriba.
bool _esDeAparato(String name) => _deCadaAparato.keys.any(name.startsWith);

/// Hasta la 2.24.2 viajaban «por modelo». Son ajustes de la aplicación: hoy
/// se aplican en cualquier aparato (`docs/AJUSTES-ENTRE-APARATOS.md`).
const _antesPorModelo = [
  'video_decoder_mode',
  'video_surface',
  'interlaced_copy',
  'afr_mode',
  'afr_scope',
  'tv_overscan',
  'audio_passthrough',
  'audio_night_mode',
  'audio_dialogue_boost',
  'live_shift_level',
  'launch_on_boot',
  'cast_receive',
];

/// Una TV de la que no se sabe el chip: pinta por textura y puede llevar el
/// decodificador que entrega basura al copiar.
const _tvDesconocida = DeviceVideoFacts(isTelevision: true);

/// La TV de referencia: MediaTek reconocida, el vídeo va por el plano.
const _tvMediaTek = DeviceVideoFacts(
  isTelevision: true,
  hardware: 'mt5896',
  platform: 'merak',
  socManufacturer: 'Mediatek',
  sdk: 31,
);

const _telefono = DeviceVideoFacts(hardware: 'qcom', platform: 'kalama', sdk: 34);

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
  // La clave de API se queda en el aparato (_secretosQueNoViajan).
  'assistant': _Fila(
    k: ['assistant_provider', 'assistant_model_', 'assistant_daily_cap'],
  ),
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
  // «Mi grupo»: quién soy (para recuperar mi sitio) y lo que no se comparte
  // por haberse visto en incógnito. El sitio en el grupo es de cada aparato.
  'grupos': _Fila(k: ['grupos_privado'], s: ['groups.person']),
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
  'alma_tu_anio': _Fila.nada(
    'abre «Tu año»: se calcula con el historial (que ya viaja) y no guarda nada',
  ),
  'licences': _Fila.nada('información'),
  'github': _Fila.nada('enlace'),
};

// ── Un valor que no es el de fábrica para cada clave ────────────────────────

/// Claves con formato propio: el valor genérico no pasa su validador.
final _muestras = <String, Object>{
  // Valores que la app ofrece de verdad: los valida el aparato que los recibe.
  'assistant_provider': 'openai',
  'video_decoder_mode': 'hw_direct',
  'video_surface': 'textura',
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
        _deCadaAparato.keys.toSet(),
        reason:
            'solo lo que es físicamente de un aparato va «por modelo»: '
            'un ajuste de la aplicación viaja a todos',
      );
      for (final name in _antesPorModelo) {
        expect(
          PrefsRegistry.find(name)!.scope,
          PrefScope.backup,
          reason: '«$name» es un ajuste de la aplicación',
        );
      }
      for (final all in [
        _clavesQueNoViajan,
        _secretosQueNoViajan,
        _tablasQueNoViajan,
        _deCadaAparato,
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
        PrefScope.backup,
      );
      expect(
        PrefsRegistry.find('interlaced_copy')!.scope,
        PrefScope.backup,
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
      // Lo mismo `live_relay_silence_ms`, que solo leen las compilaciones de
      // pruebas. Ninguna de las dos se escribe desde la app.
      expect(PrefsRegistry.find('live_relay_silence_ms'), isNull);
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

  group('entre aparatos distintos', () {
    bool deAparato(PrefKey<Object> k) => k.scope == PrefScope.backupPerModel;
    bool deLaApp(PrefKey<Object> k) => k.scope == PrefScope.backup;

    setUp(() {
      final before = DeviceFit.facts;
      addTearDown(() => DeviceFit.facts = before);
      DeviceFit.facts = () async => _tvMediaTek;
    });

    test('los ajustes de la aplicación se aplican TODOS en otro modelo, de '
        'ida y de vuelta', () async {
      DeviceModel.override = 'Marca TV-65';
      final escrito = await rellenar(solo: deLaApp);
      for (final name in _antesPorModelo) {
        expect(escrito.keys.where((k) => k.startsWith(name)), isNotEmpty,
            reason: name);
      }
      final deLa65 = await BackupService.exportBackupBytes();

      await env.wipe();
      DeviceModel.override = 'Marca TV-55';
      final report = await BackupService.importBackupBytes(deLa65,
          strategy: BackupMergeStrategy.replace);
      await comprobar(escrito, donde: 'en la 55');
      expect(report.adjustedForDevice, isEmpty);
      expect(report.waitingForModels, isEmpty);
      expect(report.ignoredKeys, isEmpty);

      // La 55 cambia uno y hace su copia: la 65 lo recibe.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('live_shift_level', 3);
      await prefs.setString('video_decoder_mode', 'software');
      final deLa55 = await BackupService.exportBackupBytes();
      await env.wipe();
      DeviceModel.override = 'Marca TV-65';
      await BackupService.importBackupBytes(deLa55);
      await comprobar({
        ...escrito,
        'live_shift_level': 3,
        'video_decoder_mode': 'software',
      }, donde: 'de vuelta en la 65');
    });

    test('de una TV a un teléfono y de un teléfono a una TV', () async {
      DeviceModel.override = 'Marca TV-65';
      final escrito = await rellenar(solo: deLaApp);
      final deLaTv = await BackupService.exportBackupBytes();
      await env.wipe();
      DeviceModel.override = 'Pixel 9';
      DeviceFit.facts = () async => _telefono;
      await BackupService.importBackupBytes(deLaTv);
      await comprobar(escrito, donde: 'en el teléfono');
      final delTelefono = await BackupService.exportBackupBytes();
      await env.wipe();
      DeviceModel.override = 'Otra TV';
      DeviceFit.facts = () async => _tvMediaTek;
      await BackupService.importBackupBytes(delTelefono);
      await comprobar(escrito, donde: 'en otra TV');
    });

    test('lo que es del aparato (carpetas, nombre de la TV) no se aplica en '
        'otro: queda guardado y vuelve al suyo', () async {
      DeviceModel.override = 'Marca TV-65';
      final escrito = await rellenar(solo: deAparato);
      expect(escrito.keys.where((k) => !_esDeAparato(k)), isEmpty);
      expect(escrito, hasLength(_deCadaAparato.length));
      final deLa65 = await BackupService.exportBackupBytes();

      await env.wipe();
      DeviceModel.override = 'Marca TV-55';
      final report = await BackupService.importBackupBytes(deLa65);
      expect(report.waitingForModels, ['Marca TV-65']);
      final prefs = await SharedPreferences.getInstance();
      for (final name in escrito.keys) {
        expect(prefs.containsKey(name), isFalse,
            reason: '«$name» es de la otra TV');
      }
      expect(
        (jsonDecode(prefs.getString(backupOtherModels.name)!)
            as Map<String, dynamic>)['Marca TV-65'],
        escrito,
      );
      final deLa55 = await BackupService.exportBackupBytes();

      await env.wipe();
      DeviceModel.override = 'Marca TV-65';
      await BackupService.importBackupBytes(deLa55);
      await comprobar(escrito, donde: 'de vuelta en su aparato');
    });

    test('reemplazar con la copia de otro aparato no borra lo que es de este',
        () async {
      DeviceModel.override = 'Pixel 9';
      await rellenar();
      final delTelefono = await BackupService.exportBackupBytes();

      await env.wipe();
      DeviceModel.override = 'Marca TV-65';
      final propios = await rellenar(solo: deAparato);
      await BackupService.importBackupBytes(delTelefono,
          strategy: BackupMergeStrategy.replace);
      await comprobar(propios, donde: 'los de esta TV');
    });

    test('el volumen es de cada aparato, y un 0 no se restaura ni en el '
        'suyo', () async {
      // Lo único que mueve el volumen de la app es el deslizador del envío:
      // con un 0 restaurado la TV quedaría muda sin forma de subirlo.
      DeviceModel.override = 'Marca TV-65';
      await UserPreferences.setVolume(35);
      final con35 = await BackupService.exportBackupBytes();
      await UserPreferences.setVolume(0);
      final con0 = await BackupService.exportBackupBytes();

      await env.wipe();
      DeviceModel.override = 'Marca TV-55';
      await BackupService.importBackupBytes(con35);
      expect(await UserPreferences.getVolume(), 100, reason: 'otro aparato');
      await BackupService.importBackupBytes(con0);
      expect(await UserPreferences.getVolume(), 100);

      for (final strategy in BackupMergeStrategy.values) {
        await env.wipe();
        DeviceModel.override = 'Marca TV-65';
        await BackupService.importBackupBytes(con35, strategy: strategy);
        expect(await UserPreferences.getVolume(), 35, reason: strategy.name);
        await BackupService.importBackupBytes(con0, strategy: strategy);
        expect(await UserPreferences.getVolume(), isNot(0),
            reason: 'un 0 no entra (${strategy.name})');
      }
    });

    test('el retraso del sonido no pasa a los altavoces de otro aparato',
        () async {
      DeviceModel.override = 'Marca TV-65';
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('audio_delay_ms.speaker', 120);
      await prefs.setInt('audio_delay_ms.arc', -80);
      final bytes = await BackupService.exportBackupBytes();
      await env.wipe();
      DeviceModel.override = 'Marca TV-55';
      await BackupService.importBackupBytes(bytes);
      final other = await SharedPreferences.getInstance();
      expect(other.getKeys().where((k) => k.startsWith('audio_delay_ms.')),
          isEmpty);
      final back = await BackupService.exportBackupBytes();
      await env.wipe();
      DeviceModel.override = 'Marca TV-65';
      await BackupService.importBackupBytes(back);
      final own = await SharedPreferences.getInstance();
      expect(own.getInt('audio_delay_ms.speaker'), 120);
      expect(own.getInt('audio_delay_ms.arc'), -80);
    });

    test('la copia escribe también en la sección por modelo lo que una app '
        'antigua busca allí', () async {
      DeviceModel.override = 'Marca TV-65';
      final escrito = await rellenar(solo: deLaApp);
      final made =
          await BackupCodec.decode(await BackupService.exportBackupBytes());
      final own = (made.payload['deviceSettings']
          as Map<String, dynamic>)['Marca TV-65'] as Map<String, dynamic>;
      expect(own.keys.toSet(), DeviceFit.formerlyPerModel);
      expect(DeviceFit.formerlyPerModel, _antesPorModelo.toSet());
      for (final name in DeviceFit.formerlyPerModel) {
        expect(own[name], escrito[name], reason: name);
        expect((made.payload['settings'] as Map<String, dynamic>)[name],
            escrito[name],
            reason: name);
      }
    });

    group('vídeo forzado a mano en otro aparato', () {
      Future<Uint8List> copiaDe(String model,
          {String? decoder, String? surface}) async {
        await env.wipe();
        DeviceModel.override = model;
        if (decoder != null) await UserPreferences.setVideoDecoder(decoder);
        if (surface != null) await UserPreferences.setVideoSurface(surface);
        await UserPreferences.setLocale('fr');
        final bytes = await BackupService.exportBackupBytes();
        await env.wipe();
        return bytes;
      }

      for (final decoder in ['hw_copy', 'software']) {
        test('«$decoder» en una TV donde saldría negro o corrupto: '
            '«Automático», con aviso, y lo demás entra', () async {
          final bytes = await copiaDe('Pixel 9', decoder: decoder);
          DeviceModel.override = 'TV sin datos';
          DeviceFit.facts = () async => _tvDesconocida;
          final report = await BackupService.importBackupBytes(bytes);
          expect(await UserPreferences.getVideoDecoder(), 'auto');
          expect(report.adjustedForDevice, ['video_decoder_mode']);
          expect(await UserPreferences.getLocale(), 'fr');
        });

        test('«$decoder» en la TV de referencia y en un teléfono: se respeta',
            () async {
          final bytes = await copiaDe('Pixel 9', decoder: decoder);
          for (final (model, facts) in [
            ('Marca TV-55', _tvMediaTek),
            ('Pixel 8', _telefono),
          ]) {
            await env.wipe();
            DeviceModel.override = model;
            DeviceFit.facts = () async => facts;
            final report = await BackupService.importBackupBytes(bytes);
            expect(await UserPreferences.getVideoDecoder(), decoder,
                reason: model);
            expect(report.adjustedForDevice, isEmpty);
          }
        });
      }

      test('«hw_direct» vale en todos', () async {
        final bytes = await copiaDe('Pixel 9', decoder: 'hw_direct');
        DeviceModel.override = 'TV sin datos';
        DeviceFit.facts = () async => _tvDesconocida;
        final report = await BackupService.importBackupBytes(bytes);
        expect(await UserPreferences.getVideoDecoder(), 'hw_direct');
        expect(report.adjustedForDevice, isEmpty);
      });

      test('«Plano de vídeo» fuera de las TV donde funciona: «Automático»; '
          '«Textura» se respeta', () async {
        final plano = await copiaDe('Marca TV-65', surface: 'plano');
        for (final (model, facts, expected) in [
          ('TV sin datos', _tvDesconocida, 'auto'),
          ('Pixel 9', _telefono, 'auto'),
          ('Marca TV-55', _tvMediaTek, 'plano'),
        ]) {
          await env.wipe();
          DeviceModel.override = model;
          DeviceFit.facts = () async => facts;
          final report = await BackupService.importBackupBytes(plano);
          expect(await UserPreferences.getVideoSurface(), expected,
              reason: model);
          expect(report.adjustedForDevice,
              expected == 'auto' ? ['video_surface'] : isEmpty,
              reason: model);
        }
        final textura = await copiaDe('Marca TV-65', surface: 'textura');
        DeviceModel.override = 'TV sin datos';
        DeviceFit.facts = () async => _tvDesconocida;
        await BackupService.importBackupBytes(textura);
        expect(await UserPreferences.getVideoSurface(), 'textura');
      });

      test('una copia del mismo modelo no se discute', () async {
        final bytes = await copiaDe('TV sin datos', decoder: 'software');
        DeviceModel.override = 'TV sin datos';
        DeviceFit.facts = () async => _tvDesconocida;
        final report = await BackupService.importBackupBytes(bytes);
        expect(await UserPreferences.getVideoDecoder(), 'software');
        expect(report.adjustedForDevice, isEmpty);
      });

      test('lo que ya estaba elegido aquí no se toca ni se avisa', () async {
        final bytes = await copiaDe('Pixel 9', decoder: 'software');
        DeviceModel.override = 'TV sin datos';
        DeviceFit.facts = () async => _tvDesconocida;
        await UserPreferences.setVideoDecoder('software');
        final report = await BackupService.importBackupBytes(bytes);
        expect(await UserPreferences.getVideoDecoder(), 'software');
        expect(report.adjustedForDevice, isEmpty);
        // Y con otro valor elegido aquí, lo que no vale tampoco lo pisa a
        // ciegas: queda «Automático», que es lo seguro.
        await UserPreferences.setVideoDecoder('hw_direct');
        final again = await BackupService.importBackupBytes(bytes);
        expect(await UserPreferences.getVideoDecoder(), 'auto');
        expect(again.adjustedForDevice, ['video_decoder_mode']);
      });

      test('si falla al aplicar, la restauración se deshace entera', () async {
        final bytes = await copiaDe('Pixel 9', decoder: 'software');
        DeviceModel.override = 'TV sin datos';
        DeviceFit.facts = () async => _tvDesconocida;
        await UserPreferences.setVideoDecoder('hw_direct');
        BackupRestorer.debugStep = (step) {
          if (step == 'secrets') throw StateError('corte');
        };
        await expectLater(
            BackupService.importBackupBytes(bytes), throwsStateError);
        BackupRestorer.debugStep = null;
        expect(await UserPreferences.getVideoDecoder(), 'hw_direct');
      });

      for (final (caso, facts) in <(String, Future<DeviceVideoFacts?> Function())>[
        ('no contesta', () async => null),
        ('falla', () async => throw StateError('sin canal')),
        ('tarda', () => Completer<DeviceVideoFacts?>().future),
      ]) {
        test('si el aparato $caso al preguntarle qué es, no se fuerza nada: '
            '«Automático» con aviso', () async {
          final bytes = await copiaDe('Pixel 9',
              decoder: 'hw_direct', surface: 'textura');
          DeviceModel.override = 'TV muda';
          DeviceFit.expectsFacts = () => true;
          DeviceFit.facts = facts;
          final report = await BackupService.importBackupBytes(bytes);
          expect(await UserPreferences.getVideoDecoder(), 'auto');
          expect(await UserPreferences.getVideoSurface(), 'auto');
          expect(report.adjustedForDevice,
              ['video_decoder_mode', 'video_surface']);
          expect(await UserPreferences.getLocale(), 'fr');
        }, timeout: const Timeout(Duration(seconds: 30)));
      }

      test('sin datos del aparato solo se rechaza lo que no se conoce', () {
        expect(
            DeviceFit.unsuitable(
                {'video_decoder_mode': 'hw_copy', 'video_surface': 'plano'},
                null),
            isEmpty);
        expect(
            DeviceFit.unsuitable({
              'video_decoder_mode': 'modo_del_futuro',
              'video_surface': 'holograma',
            }, _tvMediaTek),
            {'video_decoder_mode', 'video_surface'});
        expect(
            DeviceFit.unsuitable(
                {'video_decoder_mode': 'auto', 'video_surface': 'auto'},
                _tvDesconocida),
            isEmpty);
        expect(DeviceFit.unsuitable({'video_decoder_mode': 7}, _telefono),
            {'video_decoder_mode'});
      });
    });
  });

  group('copias de antes del cambio: ajustes etiquetados con el modelo', () {
    /// Un valor para cada uno de los que entonces iban por modelo.
    Future<Map<String, Object>> etiquetados() async {
      final all = await rellenar(
          solo: (k) =>
              _antesPorModelo.contains(k.name) ||
              _deCadaAparato.containsKey(k.name));
      await env.wipe();
      return all;
    }

    setUp(() {
      final before = DeviceFit.facts;
      addTearDown(() => DeviceFit.facts = before);
      DeviceFit.facts = () async => _tvMediaTek;
    });

    test('hecha en otro modelo: los ajustes de la aplicación se aplican; lo '
        'del aparato no', () async {
      final viejos = await etiquetados();
      final bytes = await v2({
        'settings': {'locale': 'fr'},
        'deviceSettings': {'Marca TV-65': viejos},
      }, model: 'Marca TV-65', appVersion: '2.24.2+1082');

      DeviceModel.override = 'Marca TV-55';
      final report = await BackupService.importBackupBytes(bytes);
      final deApp = {...viejos}
        ..removeWhere((name, _) => _esDeAparato(name));
      expect(deApp, hasLength(_antesPorModelo.length));
      await comprobar(deApp, donde: 'copia antigua de la 65 en la 55');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().where(_esDeAparato), isEmpty);
      expect(report.ignoredKeys, isEmpty);
      expect(report.invalidItems, 0);
      // Para la 65 solo queda guardado lo que es de ella; lo demás, ya
      // aplicado, no vuelve como valor viejo en las copias siguientes.
      expect(BackupCollector.otherModels(prefs), {
        'Marca TV-65': {
          for (final e in viejos.entries)
            if (_esDeAparato(e.key)) e.key: e.value,
        },
      });
      await prefs.remove('tv_overscan');
      final nueva = await BackupService.exportBackupBytes();
      await env.wipe();
      DeviceModel.override = 'Marca TV-65';
      await BackupService.importBackupBytes(nueva);
      expect((await SharedPreferences.getInstance()).get('tv_overscan'), isNull,
          reason: 'el margen de la copia antigua no resucita');
    });

    test('hecha en este modelo: entra entera, con lo del aparato', () async {
      final viejos = await etiquetados();
      final bytes = await v2({
        'settings': {'locale': 'fr'},
        'deviceSettings': {'Hisense 65': viejos},
      }, appVersion: '2.24.2+1082');
      final report = await BackupService.importBackupBytes(bytes);
      await comprobar(viejos);
      expect(report.ignoredKeys, isEmpty);
    });

    test('con varios modelos dentro: manda el de este aparato, luego el que '
        'hizo la copia; un tercero no', () async {
      final bytes = await v2({
        'settings': <String, Object>{},
        'deviceSettings': {
          'Pixel 9': {
            'live_shift_level': 2,
            'afr_mode': 'always',
            'tv_overscan': 2,
          },
          'Marca TV-55': {'live_shift_level': 3},
          'Tercero': {'live_shift_level': 0, 'audio_night_mode': true},
        },
      }, model: 'Pixel 9', appVersion: '2.24.2+1082');
      DeviceModel.override = 'Marca TV-55';
      await BackupService.importBackupBytes(bytes);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt('live_shift_level'), 3);
      expect(prefs.getString('afr_mode'), 'always');
      expect(prefs.getDouble('tv_overscan'), 2);
      expect(prefs.containsKey('audio_night_mode'), isFalse);
    });

    test('lo que la copia ya trae entre los generales manda sobre lo '
        'etiquetado', () async {
      final bytes = await v2({
        'settings': {'live_shift_level': 3},
        'deviceSettings': {
          'Marca TV-65': {'live_shift_level': 0, 'afr_mode': 'always'},
        },
      }, model: 'Marca TV-65');
      DeviceModel.override = 'Marca TV-55';
      await BackupService.importBackupBytes(bytes);
      expect((await SharedPreferences.getInstance()).getInt('live_shift_level'),
          3);
      expect((await SharedPreferences.getInstance()).getString('afr_mode'),
          'always');
    });

    test('un decodificador etiquetado que aquí no vale: «Automático» y aviso',
        () async {
      final bytes = await v2({
        'settings': {'locale': 'fr'},
        'deviceSettings': {
          'Pixel 9': {'video_decoder_mode': 'hw_copy', 'tv_overscan': 3},
        },
      }, model: 'Pixel 9', appVersion: '2.24.2+1082');
      DeviceModel.override = 'TV sin datos';
      DeviceFit.facts = () async => _tvDesconocida;
      final report = await BackupService.importBackupBytes(bytes);
      expect(await UserPreferences.getVideoDecoder(), 'auto');
      expect((await SharedPreferences.getInstance()).getDouble('tv_overscan'),
          3);
      expect(report.adjustedForDevice, ['video_decoder_mode']);
    });

    test('reemplazar con una copia antigua de otro modelo deja sus ajustes, '
        'no los de fábrica', () async {
      final viejos = await etiquetados();
      final bytes = await v2({
        'settings': {'locale': 'fr'},
        'deviceSettings': {'Marca TV-65': viejos},
        'credentials': <String, String>{},
        'playlists': <Object>[],
      }, model: 'Marca TV-65');
      DeviceModel.override = 'Marca TV-55';
      await (await SharedPreferences.getInstance()).setInt('live_shift_level', 0);
      await BackupService.importBackupBytes(bytes,
          strategy: BackupMergeStrategy.replace);
      await comprobar({...viejos}
        ..removeWhere((name, _) => _esDeAparato(name)));
    });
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
          'groups.person',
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
