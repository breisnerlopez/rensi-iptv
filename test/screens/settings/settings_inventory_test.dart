import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/settings/registry/external_entries.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_category.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_entry.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/sections/subtitles_section.dart';
import 'package:rensi_iptv/screens/settings/settings_store.dart';
import 'package:rensi_iptv/services/app_state.dart';

import 'settings_harness.dart';

/// Lo que ofrecía la pantalla anterior → la entrada que lo ofrece ahora. Si
/// una fila desaparece del registro, esto falla.
const _before = {
  // Configuración general
  'Lista de Reproducción': 'sources_manage',
  'Actualizar Contenido': 'sources_refresh',
  'Ocultar categorías': 'sources_categories',
  'Token API TMDb': 'tmdb_key',
  // Guía
  'URL de guía XMLTV': 'xmltv_url',
  'Guardar y actualizar guía': 'epg_refresh',
  // Reproductor
  'Continuar en segundo plano': 'background_play',
  'PiP automático': 'auto_pip_on_home',
  'Decodificación de video': 'video_decoder_mode',
  'Audio preferido': 'audio_track',
  'Subtítulos preferidos': 'subtitle_track',
  'Velocidad': 'playback_speed',
  'Gesto de brillo': 'brightness_gesture',
  'Gesto de volumen': 'volume_gesture',
  'Gesto de búsqueda': 'seek_gesture',
  'Acelerar al mantener': 'speed_up_on_long_press',
  'Buscar con doble toque': 'seek_on_double_tap',
  // Subtítulos (era una pantalla aparte)
  'Tamaño de la letra': 'subtitle_font_size',
  'Altura de línea': 'subtitle_height',
  'Espaciado de letras': 'subtitle_letter_spacing',
  'Espaciado de palabras': 'subtitle_word_spacing',
  'Relleno': 'subtitle_padding',
  'Color del texto': 'subtitle_text_color',
  'Color de fondo': 'subtitle_background_color',
  'Grosor': 'subtitle_font_weight',
  'Alineación': 'subtitle_text_align',
  'Vista previa': 'subtitle_preview',
  'Restablecer': 'subtitle_reset',
  // Resto
  'Descargas': 'downloads_open',
  'Seguir viendo en la TV sin el móvil': 'tv_standalone_allowed',
  'Pausar al recibir una llamada': 'pause_cast_on_call',
  'Olvidar credenciales': 'tv_standalone_grants',
  'Idioma': 'locale',
  'Tema': 'theme_mode',
  'AMOLED': 'amoled_enabled',
  'Color de acento': 'accent_id',
  'Configurar PIN': 'parental_pin',
  'Quitar PIN': 'parental_remove',
  'Filas de Google TV': 'tv_home',
  'Exportar': 'backup_open',
  'Importar': 'backup_restore',
  'Importar desde URL': 'backup_from_url',
  'Borrar todo el historial': 'clear_history',
  'Versión': 'app_version',
  'Desarrollador': 'developer',
  'GitHub': 'github',
  // Fichas de la lista activa
  'Estado de la conexión': 'source_status',
  'Información de la lista': 'source_access',
  'Suscripción': 'sources_summary',
  'Servidor': 'source_access',
};

/// Preferencias que viajan en la copia y no tienen fila propia, con el sitio
/// donde se cambian. Una clave nueva tiene que aparecer aquí o en Ajustes.
const _elsewhere = {
  'assistant_provider': 'tarjeta «Asistente» de Cuentas',
  'assistant_model_': 'tarjeta «Asistente» de Cuentas: «Modelo»',
  'assistant_daily_cap': 'tarjeta «Asistente» de Cuentas: «Tope de llamadas al servicio al día»',
  'assistant_recent': 'apartado «Asistente»: «Pedido hace poco»',
  'last_playlist': 'la lista activa: se cambia al elegir otra',
  'volume': 'reproductor',
  'video_quality': 'reproductor',
  'hidden_categories': 'pantalla de categorías',
  'locked_categories': 'pantalla de categorías',
  'dvr_experimental_enabled': 'ya no se usa: grabar está siempre en el directo',
  'tv_home_publish_movies': 'tarjeta de Google TV',
  'tv_home_publish_series': 'tarjeta de Google TV',
  'tv_home_publish_live': 'tarjeta de Google TV',
  'tv_home_watch_next': 'tarjeta de Google TV',
  'recent.searches': 'búsqueda',
  'tmdb.wishlist': 'ficha de búsqueda',
  'tmdb.matches': 'ficha: corregir la coincidencia de TMDb',
  'grupos_privado': 'reproductor: incógnito activado a mitad de un título',
  'discovery_dismissed': 'Inicio → «Siguiente por ver», al quitar una obra',
  'backup_auto_target': 'pantalla de copia de seguridad',
  'parental_scope': 'filas parental_scope_*',
  'user_agent_source_': 'tarjeta user_agent_by_source',
  'live_hidden_channels': 'En vivo → menú del canal y «Ocultos»',
  'live_locked_channels': 'En vivo → menú del canal',
  'live_list_order': 'En vivo → menú del grupo',
  'live_recent_channels': 'En vivo → Recientes',
  'audio_delay_ms.': 'fila audio_delay_ms: una clave por equipo de sonido',
  'subtitle_delay_by_title': 'reproductor: el retraso de cada título',
};

/// Las de otros flujos, por su prefijo: se cambian en su tarjeta o pantalla.
const _byFlow = {
  'cast_': 'tarjeta de Enviar a la TV',
  'catalog_view_': 'cabecera de cada catálogo',
  'skip_intro_by_series': 'reproductor',
  // Las lee el reproductor; de momento, con su valor de fábrica y sin fila.
  'player_exit_confirm': 'sin fila',
  'long_press_ms': 'sin fila',
  'seek_step_': 'sin fila',
  'video_decoder_mode_device': 'la elige sola el reproductor',
  'update_skipped_tag': 'aviso de versión nueva → Omitir',
  'remote_': 'tarjeta del mando',
  'setup_card_dismissed': 'aviso del Inicio',
  'drive_': 'tarjeta de Google Drive',
  'epg_': 'pantalla de guías',
  'trakt_': 'tarjeta de Trakt',
  'home_rows': 'Inicio → Personalizar',
  'source_order': 'panel de fuentes → Ordenar',
};

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(() async {
    SettingsRegistry.debugReset();
    await tearDownHarness();
  });

  Map<String, SettingsEntry> byId() =>
      {for (final e in SettingsRegistry.entries) e.id: e};

  test('todo lo que ofrecía la pantalla anterior sigue en Ajustes', () {
    final ids = byId();
    final lost = [
      for (final MapEntry(key: what, value: id) in _before.entries)
        if (!ids.containsKey(id)) '$what ($id)',
    ];
    expect(lost, isEmpty);
  });

  test('toda preferencia que viaja en la copia se puede cambiar en algún sitio',
      () {
    final ids = byId();
    final orphan = [
      for (final k in PrefsRegistry.keys)
        if (k.scope.travels &&
            !ids.containsKey(k.name) &&
            !_elsewhere.containsKey(k.name) &&
            !_byFlow.keys.any(k.name.startsWith) &&
            !awaitingConsumer.contains(k.name))
          k.name,
    ];
    // tv_overscan y parental_grace_min tienen fila con ese mismo id.
    expect(orphan, isEmpty,
        reason: 'ponle `setting:` a su PrefKey o dilo en _elsewhere');
  });

  test('lo que espera consumidor existe y no se enseña', () {
    final ids = byId();
    for (final name in awaitingConsumer) {
      expect(PrefsRegistry.find(name), isNotNull, reason: name);
      expect(ids, isNot(contains(name)), reason: name);
    }
  });

  testWidgets('en TV y en teléfono: qué se ve en cada uno', (tester) async {
    AppState.currentPlaylist = await seedSource(tester);
    final store = SettingsStore();
    await tester.runAsync(store.load);
    await tester.runAsync(store.checkSource);
    store
      ..hasPin = true
      ..hasTmdbKey = true
      ..pipSupported = true
      ..tvHomeSupported = true;
    Set<String> shown({required bool tv}) => {
          for (final e in SettingsRegistry.entries)
            if (e.isVisible(store, tv: tv)) e.id,
        };
    final tv = shown(tv: true), phone = shown(tv: false);
    for (final id in _before.values) {
      expect(tv.contains(id) || phone.contains(id), isTrue, reason: id);
    }
    expect(phone.difference(tv), {
      'theme_mode',
      'discovery_notify_episodes',
      'background_play',
      'auto_pip_on_home',
      'brightness_gesture',
      'volume_gesture',
      'seek_gesture',
      'speed_up_on_long_press',
      'seek_on_double_tap',
      'tv_standalone_allowed',
      'pause_cast_on_call',
      'tv_standalone_grants',
      'dl_wifi_only',
      'github',
    });
    expect(tv.difference(phone), {
      'tv_home', 'tv_text_scale', 'remote', //
      'home_context_strip', 'zap_invert', 'dl_tv_preview',
      'video_surface', 'index_ahead', 'interlaced_copy',
    });
    // Con tema claro no hay negro puro; en la TV el tema es siempre oscuro.
    await tester.runAsync(() => store.write('theme_mode', 'light'));
    final amoled = byId()['amoled_enabled']!;
    expect(amoled.isEnabled(store), isFalse);
    store.tv = true;
    expect(amoled.isEnabled(store), isTrue);
    store.dispose();
  });

  testWidgets('sin nada guardado, cada fila enseña el valor real por defecto',
      (tester) async {
    final store = SettingsStore();
    await tester.runAsync(store.load);
    Object of(String id) => switch (byId()[id]!) {
          final ToggleEntry e => e.value(store),
          final ChoiceEntry e => e.value(store),
          final StepperEntry e => e.value(store),
          final TextEntry e => e.value(store),
          _ => throw StateError(id),
        };
    expect(of('background_play'), await UserPreferences.getBackgroundPlay());
    expect(of('playback_speed'), await UserPreferences.getPlaybackSpeed());
    expect(of('video_fit'), await UserPreferences.getVideoFit());
    expect(of('audio_track'), await UserPreferences.getAudioTrack());
    expect(of('subtitle_track'), await UserPreferences.getSubtitleTrack());
    expect(of('subtitle_font_size'), await UserPreferences.getSubtitleFontSize());
    expect(of('subtitle_height'), await UserPreferences.getSubtitleHeight());
    expect(of('subtitle_letter_spacing'),
        await UserPreferences.getSubtitleLetterSpacing());
    expect(of('subtitle_word_spacing'),
        await UserPreferences.getSubtitleWordSpacing());
    expect(of('subtitle_padding'), await UserPreferences.getSubtitlePadding());
    expect(of('subtitle_text_color'),
        (await UserPreferences.getSubtitleTextColor()).toARGB32());
    expect(of('subtitle_background_color'),
        (await UserPreferences.getSubtitleBackgroundColor()).toARGB32());
    expect(of('subtitle_font_weight'),
        (await UserPreferences.getSubtitleFontWeight()).index);
    expect(of('subtitle_text_align'),
        (await UserPreferences.getSubtitleTextAlign()).index);
    expect(of('theme_mode'), (await UserPreferences.getThemeMode()).name);
    expect(of('amoled_enabled'), await UserPreferences.getAmoled());
    expect(of('tv_reduce_motion'), await UserPreferences.getTvReduceMotion());
    expect(of('brightness_gesture'), await UserPreferences.getBrightnessGesture());
    expect(of('speed_up_on_long_press'),
        await UserPreferences.getSpeedUpOnLongPress());
    expect(of('tv_standalone_allowed'),
        await UserPreferences.getTvStandaloneAllowed());
    expect(of('pause_cast_on_call'), await UserPreferences.getPauseCastOnCall());
    // Y ese valor es una de las opciones que se ofrecen.
    for (final e in SettingsRegistry.entries.whereType<ChoiceEntry>()) {
      expect(e.options.map((o) => o.value), contains(e.value(store)),
          reason: e.id);
    }
    store.dispose();
  });

  test('los valores raros guardados no rompen ninguna fila', () async {
    await setUpHarness(prefs: {
      'playback_speed': 'rápido',
      'subtitle_font_size': true,
      'theme_mode': 7,
      'locale': <String>['es'],
    });
    final store = SettingsStore();
    await store.load();
    expect(store.value('playback_speed', 1.0), 1.0);
    expect(store.value('subtitle_font_size', 32.0), 32.0);
    expect(store.value('theme_mode', 'dark'), 'dark');
    expect(store.value('locale', ''), '');
    store.dispose();
  });

  test('un id repetido sustituye a la fila propia en su sitio', () {
    final before = SettingsRegistry.entries.map((e) => e.id).toList();
    final own = byId()['video_decoder_mode']!;
    final other = CardEntry(
      id: own.id,
      category: own.category,
      order: own.order,
      title: own.title,
      builder: (_, __) => const SizedBox(),
    );
    SettingsRegistry.add(other);
    expect(byId()[own.id], same(other));
    expect(SettingsRegistry.entries.map((e) => e.id), before);
  });

  test('las secciones de los PrefKey tienen sitio y las claves de estilo existen',
      () {
    for (final k in PrefsRegistry.settings) {
      expect(SettingsCategory.of(k.setting!.section), isNotNull);
    }
    for (final name in subtitleStyleKeys) {
      expect(PrefsRegistry.find(name), isNotNull, reason: name);
    }
  });

  test('las entradas pendientes se activan con tool/settings_enable.dart', () {
    const file = 'lib/screens/settings/registry/external_entries.dart';
    final source = File(file).readAsStringSync();
    final flows = {
      for (final m
          in RegExp(r'^ *// @(\w+) ', multiLine: true).allMatches(source))
        m[1]!,
    };
    for (final flow in flows) {
      final on = source.replaceAllMapped(
          RegExp('^( *)// @$flow ', multiLine: true), (m) => m[1]!);
      expect(on, contains('import '), reason: flow);
      // Un bloque abierto y cerrado: descomentado, sigue siendo Dart.
      int count(String s, String c) => c.allMatches(s).length;
      expect(count(on, '('), count(on, ')'), reason: flow);
      expect(count(on, '{'), count(on, '}'), reason: flow);
    }
  });
}
