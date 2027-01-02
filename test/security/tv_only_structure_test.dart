// Lo que el móvil emparejado (Modo Mando) NO puede pulsar, aceptar ni
// escribir, fijado por estructura: quien añada un diálogo destructivo, un
// diálogo crudo, una pantalla de cuentas/PIN/aparatos/copia o una sección de
// Ajustes tiene que decir aquí de qué lado cae, o la prueba falla.
//
// Cómo se protege cada cosa:
//  · confirmación con botón destructivo → `showRensiDialog` (solo-TV sola);
//  · teclado del PIN parental y app cerrada → `TvOnlyPrompts` / `AppLock`;
//  · pantallas y filas delicadas → `TvOnlyGuard` (el móvil pasa y sale);
//  · un diálogo crudo que confirma algo → `TvOnlyGuard.during`.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_category.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_registry.dart';
import 'package:rensi_iptv/screens/settings/registry/tv_only_settings.dart';

/// Pantallas (o su página común) que son zona delicada entera.
const guardedScreens = <String>{
  // listas y cuentas del proveedor
  'lib/screens/playlist_screen.dart',
  'lib/screens/playlist_type_screen.dart',
  'lib/screens/xtream-codes/new_xtream_code_playlist_screen.dart',
  'lib/screens/m3u/new_m3u_playlist_screen.dart',
  // copia y restaurar (BackupPage es la página de todas)
  'lib/screens/backup/backup_widgets.dart',
  'lib/screens/backup/lan_link_dialog.dart',
  'lib/screens/drive/drive_backup_screen.dart',
  'lib/screens/drive/drive_restore_screen.dart',
  'lib/screens/drive/drive_passphrase.dart',
  // aparatos y permisos
  'lib/screens/drive/drive_devices_screen.dart',
  'lib/widgets/cast/cast_settings_section.dart',
  // cuentas
  'lib/screens/drive/drive_link_screen.dart',
  'lib/screens/drive/drive_connect_screen.dart',
  'lib/screens/drive/drive_library_connect_screen.dart',
  'lib/screens/assistant/assistant_key_screen.dart',
  // mi grupo
  'lib/screens/groups/group_home_screen.dart',
  'lib/screens/groups/group_invite_screen.dart',
};

/// Pantallas cuyo nombre suena a delicado y no llevan zona propia: por qué.
const screensWithoutGuard = <String, String>{
  'lib/screens/backup/backup_screen.dart': 'se pinta dentro de BackupPage',
  'lib/screens/backup/restore_screen.dart': 'se pinta dentro de BackupPage',
  'lib/screens/backup/restore_preview_screen.dart':
      'se pinta dentro de BackupPage',
  'lib/screens/backup/restore_flow.dart':
      'sin pantalla propia: abre las de BackupPage y pide el PIN',
  'lib/screens/backup/upgrade_notice.dart': 'un aviso, no decide nada',
  'lib/screens/groups/group_device_screen.dart':
      'GroupSensitiveScope: pregunta solo-TV entera',
  'lib/screens/playlist_access_gate.dart':
      'solo enseña el estado de la cuenta y lleva a PlaylistScreen',
  'lib/screens/playlist_form_support.dart':
      'piezas de los formularios, que ya son zona delicada',
  'lib/screens/xtream-codes/xtream_code_playlist_settings_screen.dart':
      'es Ajustes: sus filas delicadas llevan zona',
  'lib/screens/m3u/m3u_playlist_settings_screen.dart':
      'es Ajustes: sus filas delicadas llevan zona',
  'lib/screens/settings/parental_visit_scope.dart':
      'no es pantalla: pide el PIN (solo-TV)',
  'lib/screens/drive/drive_player_host.dart': 'reproductor',
  'lib/screens/drive/drive_library_screen.dart': 'catálogo, no cuenta',
  'lib/screens/settings/sections/parental_section.dart':
      'filas de Ajustes de la sección parental: llevan zona por sección',
  'lib/screens/groups/group_invite_opener.dart':
      'abre la pantalla de invitar, que es zona delicada',
  'lib/screens/trakt/trakt_connect_screen.dart':
      'enseña un código para el móvil; no se escribe nada en la TV',
  'lib/screens/search/tmdb_key_screen.dart':
      'PENDIENTE (siguiente versión): clave de TMDB, solo afecta a carátulas',
};

final _sensitiveName = RegExp(
    r'(backup|restore|passphrase|devices?_screen|_link_|connect|invite|'
    r'key_screen|parental|playlist_(screen|type|form|access)|'
    r'new_\w*playlist|playlist_settings|drive_(library|player_host))');

/// Archivos con un diálogo crudo (`showDialog` y familia) que NO necesitan
/// zona: por qué lo que preguntan lo puede contestar el móvil.
const rawDialogsOpen = <String, String>{
  'lib/widgets/player/controls/tv_player_controls.dart':
      'dirección de un subtítulo, dentro del reproductor',
  'lib/redesign/live_redesign.dart': 'hojas de canal y de grupos: elegir qué ver',
  'lib/redesign/search_detail_sheet.dart': 'ficha de un resultado',
  'lib/widgets/cast/handoff_sheet.dart': 'enviar a otro aparato: elegir destino',
  'lib/widgets/cast/cast_flow.dart': 'lado emisor (el móvil): su propio código',
  'lib/widgets/cast/casting_screen.dart': 'lado emisor (el móvil)',
  'lib/widgets/cast/cast_remote_screen.dart': 'lado emisor (el móvil)',
  'lib/widgets/cast/cast_queue_sheet.dart': 'cola de lo que se envía',
  'lib/widgets/cast/cast_mini_controller.dart': 'lado emisor (el móvil)',
  'lib/screens/epg/epg_guide_screen.dart': 'hoja de un programa de la guía',
  'lib/navigation/source_panel.dart': 'cambiar de lista para ver, sin editar',
  'lib/widgets/playlist_switcher_button.dart':
      'cambiar de lista para ver, sin editar',
  'lib/widgets/player-buttons/video_settings_widget.dart':
      'ajustes de imagen del reproductor',
  'lib/widgets/player-buttons/sleep_timer_widget.dart': 'temporizador',
  'lib/widgets/video_decoder_dropdown.dart': 'decodificador',
  'lib/widgets/live/channel_number_pad.dart': 'número de canal',
  'lib/utils/show_loading_dialog.dart': 'espera, sin botones',
  'lib/screens/tv/tv_receiver_home.dart': 'inicio del receptor: ayuda',
  'lib/screens/remote/remote_context_screen.dart': 'elegir acción de un botón',
  'lib/screens/remote/remote_widgets.dart': 'elegir acción de un botón',
  'lib/screens/remote/press_key_dialog.dart':
      'espera una tecla FÍSICA: las del móvil no cuentan como botón nuevo',
  'lib/screens/category_detail_screen.dart': 'ordenar y filtrar',
  'lib/screens/trakt/trakt_widgets.dart': 'valorar y marcar como visto',
  'lib/screens/settings/tv_home_settings_card.dart': 'filas del Inicio',
  'lib/screens/settings/settings_dialogs.dart':
      'elegir un valor o un texto de una fila: las filas delicadas llevan zona',
  'lib/screens/m3u/series/m3u_series_screen.dart': 'elegir temporada',
  'lib/screens/downloads/import_video.dart': 'importar un vídeo propio',
  'lib/playback/video_surface_setting_tile.dart': 'superficie de vídeo',
  'lib/playback/software_trial.dart': 'prueba del decodificador',
};

/// Filas de Ajustes de secciones abiertas cuyo nombre suena a delicado: por
/// qué las puede tocar el móvil.
const openSettingsRows = <String, String>{
  'subtitle_preset': 'aspecto de los subtítulos',
  'subtitle_reset': 'devuelve el aspecto de los subtítulos al de fábrica',
  'dl_delete_watched': 'interruptor de limpieza de descargas ya vistas',
  'clear_history': 'confirma con showRensiDialog destructivo: solo-TV',
};

final _sensitiveRow = RegExp(r'(pin|parental|backup|restore|remove|delete|'
    r'forget|reset|wipe|clear|account|token|_key|companion|cast_|handoff|'
    r'assistant|grupos|drive|trakt|standalone|grant)');

Iterable<File> _dart(String dir) => Directory(dir)
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'));

String _p(File f) => f.path.replaceAll(r'\', '/');

void main() {
  String read(String path) => File(path).readAsStringSync();

  test('toda confirmación con botón destructivo es solo-TV, la abra quien la '
      'abra, y todo teclado del PIN y la app cerrada también', () {
    final overlays = read('lib/design/components/overlays.dart');
    expect(
        overlays,
        contains('final counted = '
            'actions.any((a) => a.style == RensiButtonStyle.destructive);'),
        reason: 'sin condiciones: no depende de quién la abrió');
    expect(overlays, isNot(contains('tvOnly')));

    final pin = read('lib/widgets/parental_pin_dialog.dart');
    final dialogs = 'showDialog<'.allMatches(pin).length;
    expect(dialogs, 3, reason: 'si hay un teclado nuevo, que sea solo-TV');
    expect('TvOnlyPrompts.enter('.allMatches(pin).length, 2,
        reason: 'pedir el PIN y poner uno nuevo');
    expect(pin, isNot(contains('TvOnlyPrompts.originating')));

    final checks = read('lib/widgets/tv_only_checks.dart');
    expect(checks, contains('[_destructive, _appLocked]'));
    expect(checks, contains('AppLock.locked.value'));
  });

  test('un botón destructivo solo vive dentro de una confirmación '
      '(`RensiDialogAction`) o en una zona delicada', () {
    final loose = <String>[];
    for (final f in _dart('lib')) {
      final path = _p(f);
      if (path.startsWith('lib/design/')) continue;
      final lines = f.readAsLinesSync();
      final guarded = lines.any((l) => l.contains('TvOnlyGuard'));
      for (var i = 0; i < lines.length; i++) {
        if (!lines[i].contains('RensiButtonStyle.destructive')) continue;
        final before = lines.sublist(i < 6 ? 0 : i - 6, i + 1).join('\n');
        if (!before.contains('RensiDialogAction') && !guarded) {
          loose.add('$path:${i + 1}');
        }
      }
    }
    expect(loose, isEmpty,
        reason: 'un «Borrar» directo lo pulsaría el móvil: pásalo por '
            'showRensiDialog o envuelve la pantalla en TvOnlyGuard');
  });

  test('las teclas del móvil solo entran por una puerta: pase con permiso, '
      'mando sin apagar y app abierta; y de una en una', () {
    final runtime = read('lib/widgets/cast/cast_receiver_runtime.dart');
    expect('CastRemoteInput.handle('.allMatches(runtime).length, 1);
    final gate = runtime.indexOf('if (!await _mayPressKeys(from))');
    expect(gate, greaterThan(0));
    expect(gate, lessThan(runtime.indexOf('CastRemoteInput.handle(')));
    final may = runtime.substring(runtime.indexOf('Future<bool> _mayPressKeys'),
        runtime.indexOf('Future<void> _onRemoteKey'));
    for (final needed in [
      'remoteKeysOn',
      '_sessions.find(from.token)',
      'HubPermission.control',
      '!await _locked()',
    ]) {
      expect(may, contains(needed));
    }
    expect(runtime, contains('_keyTail = _keyTail'));
    final callers = [
      for (final f in _dart('lib'))
        if (f.readAsStringSync().contains('CastRemoteInput.handle(')) _p(f)
    ];
    expect(callers, ['lib/widgets/cast/cast_receiver_runtime.dart']);
  });

  test('las pantallas delicadas llevan zona, y una pantalla nueva con nombre '
      'de delicada tiene que apuntarse', () {
    for (final path in guardedScreens) {
      expect(read(path), contains(RegExp(r'TvOnlyGuard(\.during)?\(')),
          reason: '$path dejó de ser zona delicada');
    }
    final unknown = <String>[];
    for (final f in [..._dart('lib/screens'), ..._dart('lib/widgets/cast')]) {
      final path = _p(f);
      final name = path.split('/').last;
      if (!path.startsWith('lib/screens/') &&
          !name.contains('settings_section')) {
        continue;
      }
      if (!_sensitiveName.hasMatch(name)) continue;
      if (guardedScreens.contains(path) ||
          screensWithoutGuard.containsKey(path)) {
        continue;
      }
      unknown.add(path);
    }
    expect(unknown, isEmpty,
        reason: 'envuélvela en TvOnlyGuard y apúntala en guardedScreens, o '
            'di en screensWithoutGuard por qué no hace falta');
    for (final path in screensWithoutGuard.keys) {
      expect(File(path).existsSync(), isTrue, reason: '$path ya no existe');
    }
  });

  test('un diálogo crudo nuevo tiene que decir si lo contesta el móvil', () {
    final raw = RegExp(
        r'show(Dialog|GeneralDialog|ModalBottomSheet|CupertinoDialog)\s*[<(]');
    final found = <String>{}, unprotected = <String>{};
    for (final f in _dart('lib')) {
      final src = f.readAsStringSync();
      if (!raw.hasMatch(src)) continue;
      found.add(_p(f));
      if (!src.contains('TvOnlyGuard') && !src.contains('TvOnlyPrompts.')) {
        unprotected.add(_p(f));
      }
    }
    expect(unprotected.difference(rawDialogsOpen.keys.toSet()), isEmpty,
        reason: 'si confirma, borra o escribe algo delicado: '
            'TvOnlyGuard.during; si no, apúntalo en rawDialogsOpen con el '
            'porqué');
    expect(rawDialogsOpen.keys.toSet().difference(found), isEmpty,
        reason: 'ya no tienen diálogo crudo: quítalos de la lista');
  });

  test('cada sección de Ajustes está en un lado, y una fila con nombre de '
      'delicada no queda en una sección abierta sin decir por qué', () {
    expect(tvOnlySettingsCategories.intersection(openSettingsCategories),
        isEmpty);
    expect(tvOnlySettingsCategories.union(openSettingsCategories),
        SettingsCategory.values.toSet(),
        reason: 'una sección nueva tiene que caer de un lado');
    expect(tvOnlySettingsCategories, {
      SettingsCategory.sources,
      SettingsCategory.accounts,
      SettingsCategory.parental,
      SettingsCategory.casting,
      SettingsCategory.backup,
    });
    final open = [
      for (final e in SettingsRegistry.entries)
        if (!settingIsTvOnly(e) &&
            _sensitiveRow.hasMatch(e.id) &&
            !openSettingsRows.containsKey(e.id))
          '${e.id} (${e.category.name})'
    ];
    expect(open, isEmpty);
    expect(read('lib/screens/settings/settings_entry_list.dart'),
        contains('if (settingIsTvOnly(e)) {'));
  });
}
