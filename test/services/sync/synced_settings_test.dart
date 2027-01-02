import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/utils/source_privacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Qué ajustes cruzan entre aparatos: los de la aplicación, derivados del
/// registro. Lo físicamente del aparato, las cuentas y lo atado a una lista no
/// cruzan nunca.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Lo que cruza hoy. Una clave nueva del registro que viaje en la copia
  /// cruza sola: esta lista obliga a decidirlo a sabiendas (o a apuntarla en
  /// `SettingsSync.notPersonal` con su porqué).
  const expected = {
    'accent_id',
    'alma_detalles',
    'alma_huevos',
    'alma_juegos',
    'amoled_enabled',
    'audio_dialogue_boost',
    'audio_night_mode',
    'audio_track',
    'auto_pip_on_home',
    'autoplay_next',
    'background_play',
    'brightness_gesture',
    'cast_auto_next',
    'cast_volume_keys',
    'catalog_view_movies',
    'catalog_view_series',
    'discovery_notify_episodes',
    'dl_delete_watched',
    'dl_max_parallel',
    'dl_smart',
    'dl_tv_preview',
    'dl_wifi_only',
    'epg_auto_refresh_h',
    'epg_future_days',
    'epg_mobile_data',
    'epg_phone_list',
    'epg_preview',
    'epg_retention_days',
    'home_context_strip',
    'live_all_sources',
    'live_recents_count',
    'locale',
    'long_press_ms',
    'next_episode_card_s',
    'pause_cast_on_call',
    'playback_speed',
    'player_exit_confirm',
    'player_menu_duration',
    'provider_response_text',
    'rec_max_minutes',
    'remote_bindings_v1',
    'seek_gesture',
    'seek_on_double_tap',
    'seek_step_long_s',
    'seek_step_s',
    'show_remote_hints',
    'sources_refresh_h',
    'speed_up_on_long_press',
    'start_section',
    'still_there_enabled',
    'subtitle_background_color',
    'subtitle_font_size',
    'subtitle_font_weight',
    'subtitle_forced',
    'subtitle_height',
    'subtitle_letter_spacing',
    'subtitle_outline',
    'subtitle_padding',
    'subtitle_position',
    'subtitle_text_align',
    'subtitle_text_color',
    'subtitle_track',
    'subtitle_track_second',
    'subtitle_word_spacing',
    'theme_mode',
    'tv_reduce_motion',
    'tv_text_scale',
    'video_fit',
    'video_quality',
    'volume_gesture',
    'zap_invert',
  };

  final synced = {
    for (final k in PrefsRegistry.keys)
      if (SettingsSync.crosses(k.name)) k.name,
  };

  test('cruza exactamente lo esperado: una clave nueva se decide a sabiendas',
      () {
    expect(synced.difference(expected), isEmpty,
        reason: 'claves nuevas que cruzarían sin haberlo decidido');
    expect(expected.difference(synced), isEmpty,
        reason: 'claves que han dejado de cruzar');
  });

  test('sale del registro: solo lo que la copia lleva a cualquier aparato, '
      'valor suelto, ni familia ni cuenta', () {
    for (final name in synced) {
      final key = PrefsRegistry.find(name)!;
      expect(key.scope, PrefScope.backup, reason: name);
      expect(key.family, isFalse, reason: name);
      expect(key.isAccount, isFalse, reason: name);
      expect(key.defaultValue, anyOf(isA<bool>(), isA<num>(), isA<String>()),
          reason: '$name no es un valor suelto');
    }
  });

  test('lo físicamente del aparato no cruza, ni lo atado a lo que tiene '
      'enchufado o instalado (decodificador, salida, pantalla, sonido…)', () {
    for (final name in [
      'volume',
      'audio_delay_ms.hdmi',
      'rec_location',
      'dl_location',
      'cast_tv_name',
      'cast_device_id',
      'video_decoder_auto_memory',
      'drive_sync_enabled',
    ]) {
      expect(SettingsSync.crosses(name), isFalse, reason: name);
    }
    SettingsSync.deviceTied.forEach((name, reason) {
      final key = PrefsRegistry.find(name);
      expect(key, isNotNull, reason: '$name ya no existe: quítala');
      expect(key!.scope, PrefScope.backup,
          reason: '$name ya no viaja en la copia: sobra aquí');
      expect(reason, isNotEmpty);
      expect(SettingsSync.crosses(name), isFalse, reason: name);
    });
    expect(
        SettingsSync.deviceTied.keys
            .toSet()
            .intersection(SettingsSync.notPersonal.keys.toSet()),
        isEmpty);
    expect(synced, hasLength(71));
  });

  test('los seis de la 2.24.1 siguen cruzando; con «Ahora no» solo ellos',
      () async {
    expect(synced.containsAll(SettingsSync.basic), isTrue);
    SharedPreferences.setMockInitialValues({
      'locale': 'es',
      'autoplay_next': false,
      'seek_step_s': 20,
      'drive_sync_settings_basic': true,
    });
    final sync = SettingsSync();
    expect((await sync.read(SyncSources(const []))).items.keys, ['locale']);
    final applied = await sync.apply({
      'theme_mode': const SyncRecord(at: 5, data: {'v': 'dark'}),
      'zap_invert': const SyncRecord(at: 5, data: {'v': true}),
    }, SyncSources(const []));
    expect(applied, {'theme_mode'});
    expect((await SharedPreferences.getInstance()).containsKey('zap_invert'),
        isFalse);
    expect(sync.belongs('zap_invert', SyncSources(const [])), isFalse);
  });

  test('las excepciones existen en el registro, viajan en la copia y dicen '
      'por qué no cruzan', () {
    SettingsSync.notPersonal.forEach((name, reason) {
      final key = PrefsRegistry.find(name);
      expect(key, isNotNull, reason: '$name ya no existe: quítala');
      expect(key!.scope, PrefScope.backup,
          reason: '$name ya no viaja en la copia: sobra aquí');
      expect(reason, isNotEmpty);
    });
  });

  test('restaurar una copia en otro aparato no enciende la función, no clona '
      'su nombre ni trae lo que el otro recibió', () {
    for (final name in [
      'drive_sync_enabled',
      'drive_device_name',
      'drive_sync_state',
      'drive_sync_origins',
      'drive_sync_journal',
    ]) {
      final key = PrefsRegistry.find(name);
      expect(key, isNotNull, reason: name);
      expect(key!.scope, PrefScope.device, reason: name);
      expect(key.reason, isNotEmpty, reason: name);
    }
    expect(PrefsRegistry.find('drive_sync_enabled')!.defaultValue, isFalse,
        reason: 'nace apagada');
  });

  test('nada que hable de cuentas, direcciones, listas o el PIN', () {
    for (final name in synced) {
      expect(
        RegExp(r'url|token|password|pin|account|user_agent|playlist|'
                r'client|xmltv|drive|trakt|parental|hidden|locked|'
                r'matches|wishlist|recent_channels|searches')
            .hasMatch(name),
        isFalse,
        reason: name,
      );
    }
  });

  test('un valor con una dirección dentro no sale aunque la clave cruce',
      () async {
    SharedPreferences.setMockInitialValues({
      'locale': 'es',
      'accent_id': 'http://panel.example.org/get.php?username=u&password=p',
      'autoplay_next': false,
      'volume': 40.0,
    });
    final out = (await SettingsSync().read(SyncSources(const []))).items;
    expect(out.keys, containsAll(['locale', 'autoplay_next']));
    expect(out['autoplay_next']!.data, {'v': false});
    expect(out.containsKey('accent_id'), isFalse);
    expect(out.containsKey('volume'), isFalse);
    for (final item in out.values) {
      expect(SourcePrivacy.setting(item.data['v']), isNotNull);
    }
  });

  test('lo que llega se aplica, y un valor que esta versión no admite no '
      'consta como puesto', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs0 = await SharedPreferences.getInstance();
    final applied = await SettingsSync().apply({
      'autoplay_next': const SyncRecord(at: 5, data: {'v': false}),
      'seek_step_s': const SyncRecord(at: 5, data: {'v': 20}),
      'subtitle_forced': const SyncRecord(at: 5, data: {'v': 'sí'}),
      'volume': const SyncRecord(at: 5, data: {'v': 3.0}),
      'video_decoder_mode': const SyncRecord(at: 5, data: {'v': 'software'}),
      'video_surface': const SyncRecord(at: 5, data: {'v': 'auto'}),
      'tv_overscan': const SyncRecord(at: 5, data: {'v': 3.0}),
      'hidden_categories': const SyncRecord(at: 5, data: {'v': 'x'}),
    }, SyncSources(const []));
    expect(applied, {'autoplay_next', 'seek_step_s'});
    expect(prefs0.containsKey('video_surface'), isFalse);
    expect(prefs0.containsKey('tv_overscan'), isFalse);
    expect(prefs0.containsKey('hidden_categories'), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('autoplay_next'), isFalse);
    expect(prefs.getInt('seek_step_s'), 20);
    expect(prefs.containsKey('volume'), isFalse);
    expect(prefs.containsKey('video_decoder_mode'), isFalse);
  });
}
