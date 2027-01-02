// Guardián: TODA ventana emergente de `lib/` (diálogo, panel, menú, hoja,
// desplegable) tiene una decisión explícita sobre si se deja manejar desde
// fuera (el móvil o la página, con `nav.key`):
//
//   N  navegable: ni concede ni destruye nada; va envuelta en
//      `remoteNavigable(context, () => …)`, o lleva el widget
//      `RemoteNavigable` dentro de lo que abre, y se recorre desde fuera.
//   Q  pregunta: la contesta quien está delante de la TV (confirmar, borrar,
//      escribir, un aviso). Es lo que pasa por defecto: `busy`.
//   T  solo-TV: pertenece a una pantalla que solo se maneja delante de la TV
//      (conectar el móvil, PIN, permisos, listas). También `busy`.
//
// Una letra por apertura, en el orden en que aparecen en el archivo. Si
// añades, quitas o mueves una ventana emergente, este test falla hasta que
// decidas: pon su letra aquí y, si es N, envuélvela con `remoteNavigable`.
// Ante la duda, Q: negar una tecla no rompe nada; dejar confirmar desde
// fuera un «¿Borrar?» sí.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const decisions = <String, String>{
  'lib/design/diagnostico_sections.dart': 'Q',
  'lib/design/gallery/design_gallery_screen.dart': 'QQQQ',
  'lib/navigation/home/home_rows.dart': 'NQ',
  'lib/navigation/source_panel.dart': 'NN',
  'lib/navigation/title_menu.dart': 'NN',
  'lib/playback/software_trial.dart': 'Q',
  'lib/playback/video_surface_setting_tile.dart': 'QN',
  'lib/redesign/continue_watching_all_screen.dart': 'N',
  'lib/redesign/list_redesign.dart': 'Q',
  'lib/redesign/live_redesign.dart': 'NN',
  'lib/redesign/search_detail_sheet.dart': 'N',
  'lib/screens/about/about_screen.dart': 'N',
  'lib/screens/assistant/assistant_app_host.dart': 'Q',
  'lib/screens/assistant/assistant_screen.dart': 'Q',
  'lib/screens/assistant/assistant_settings_card.dart': 'QQQ',
  'lib/screens/assistant/assistant_voice.dart': 'Q',
  'lib/screens/backup/backup_widgets.dart': 'QQQQQ',
  'lib/screens/backup/lan_link_dialog.dart': 'QQ',
  'lib/screens/backup/restore_preview_screen.dart': 'QQ',
  'lib/screens/backup/restore_screen.dart': 'Q',
  'lib/screens/backup/upgrade_notice.dart': 'QQ',
  'lib/screens/catalog/catalog_filter_panel.dart': 'N',
  'lib/screens/catalog/catalog_letters.dart': 'N',
  'lib/screens/catalog/catalog_screen.dart': 'NNQNN',
  'lib/screens/category_detail_screen.dart': 'N',
  'lib/screens/companion/companion_connect_views.dart': 'Q',
  'lib/screens/companion/companion_entry_sheet.dart': 'QQ',
  'lib/screens/companion/companion_now_bar.dart': 'QQQQQQ',
  'lib/screens/detail/detail_player_page.dart': 'NN',
  'lib/screens/detail/detail_widgets.dart': 'QN',
  'lib/screens/detail/series_touch_view.dart': 'N',
  'lib/screens/devices/conectar_movil_screen.dart': 'TTT',
  'lib/screens/diagnostics/export_panel.dart': 'QQ',
  'lib/screens/diagnostics/log_view.dart': 'QQ',
  'lib/screens/downloads/download_menu.dart': 'Q',
  'lib/screens/downloads/download_settings.dart': 'QQQ',
  'lib/screens/downloads/import_video.dart': 'QQ',
  'lib/screens/drive/drive_devices_screen.dart': 'Q',
  'lib/screens/drive/received_settings.dart': 'Q',
  'lib/screens/epg/epg_actions.dart': 'N',
  'lib/screens/epg/epg_guide_screen.dart': 'NNNN',
  'lib/screens/epg/epg_number_pad.dart': 'N',
  'lib/screens/epg/epg_reminders.dart': 'NN',
  'lib/screens/epg/epg_sources_screen.dart': 'QQQ',
  'lib/screens/groups/group_home_screen.dart': 'QQQQQQ',
  'lib/screens/groups/group_invite_screen.dart': 'QQ',
  'lib/screens/groups/group_ui.dart': 'Q',
  'lib/screens/groups_content/group_activity_screen.dart': 'QQQ',
  'lib/screens/groups_content/group_list_screen.dart': 'QQ',
  'lib/screens/m3u/series/m3u_series_screen.dart': 'N',
  'lib/screens/playlist_screen.dart': 'T',
  'lib/screens/remote/press_key_dialog.dart': 'Q',
  'lib/screens/remote/remote_context_screen.dart': 'Q',
  'lib/screens/remote/remote_settings_screen.dart': 'Q',
  'lib/screens/remote/remote_widgets.dart': 'QQ',
  'lib/screens/search/search_screen.dart': 'NQN',
  'lib/screens/settings/category_settings_section.dart': 'TT',
  'lib/screens/settings/drive_settings_card.dart': 'QQ',
  'lib/screens/settings/sections/sources_section.dart': 'T',
  'lib/screens/settings/settings_actions.dart': 'Q',
  'lib/screens/settings/settings_dialogs.dart': 'NNQ',
  'lib/screens/settings/trakt_settings_card.dart': 'Q',
  'lib/screens/settings/tv_home_settings_card.dart': 'Q',
  'lib/screens/trakt/trakt_unmark.dart': 'Q',
  'lib/screens/trakt/trakt_widgets.dart': 'QQQ',
  'lib/screens/tv/tv_receiver_home.dart': 'N',
  'lib/services/open_with_service.dart': 'QQ',
  'lib/update/update_screen.dart': 'QQ',
  'lib/utils/show_loading_dialog.dart': 'Q',
  'lib/widgets/cast/cast_flow.dart': 'QQ',
  'lib/widgets/cast/cast_mini_controller.dart': 'Q',
  'lib/widgets/cast/cast_queue_sheet.dart': 'Q',
  'lib/widgets/cast/cast_remote_screen.dart': 'Q',
  'lib/widgets/cast/cast_settings_section.dart': 'T',
  'lib/widgets/cast/cast_tv_overlays.dart': 'TTT',
  'lib/widgets/cast/casting_screen.dart': 'QQQ',
  'lib/widgets/cast/handoff_host.dart': 'Q',
  'lib/widgets/cast/handoff_sheet.dart': 'QNQ',
  'lib/widgets/cast/paste_offer.dart': 'T',
  'lib/widgets/confirm_exit_scope.dart': 'Q',
  'lib/widgets/discovery/discovery_actions.dart': 'NN',
  'lib/widgets/download_button.dart': 'Q',
  'lib/widgets/dropdown_tile_widget.dart': 'Q',
  'lib/widgets/groups/group_recommend.dart': 'Q',
  'lib/widgets/live/channel_number_pad.dart': 'N',
  'lib/widgets/live/live_menus.dart': 'QQNNN',
  'lib/widgets/parental_pin_dialog.dart': 'TTT',
  'lib/widgets/player-buttons/sleep_timer_widget.dart': 'N',
  'lib/widgets/player-buttons/video_settings_widget.dart': 'Q',
  'lib/widgets/player/controls/tv_player_controls.dart': 'Q',
  'lib/widgets/player_widget.dart': 'QQ',
  'lib/widgets/playlist_card.dart': 'T',
  'lib/widgets/playlist_switcher_button.dart': 'N',
  'lib/widgets/recording/recording_bridge.dart': 'Q',
  'lib/widgets/recording/recording_switch_dialog.dart': 'Q',
  'lib/widgets/video_decoder_dropdown.dart': 'QN',
};

/// Lo que abre una ventana emergente.
final _opens = RegExp(
    r'\b(?:showDialog|showGeneralDialog|showMenu|showModalBottomSheet|'
    r'showBottomSheet|showRensiDialog|showRensiPanel|showRensiChoice|'
    r'showRensiMenu|showDatePicker|showTimePicker|showAboutDialog|'
    r'showLicensePage|showCupertino\w+)\s*(?:<[^>(]*(?:<[^>]*>)?[^>(]*>)?\(|'
    r'\b(?:PopupMenuButton|DropdownButton|DropdownButtonFormField|'
    r'DropdownMenu|MenuAnchor|RawDialogRoute|DialogRoute|'
    r'ModalBottomSheetRoute|CupertinoModalPopupRoute)\s*(?:<[^>(]*>)?\(|'
    r'extends\s+PopupRoute');

/// La apertura va envuelta: `remoteNavigable(context, () => showX(`.
final _wrapped = RegExp(r'remoteNavigable\(\s*[\w.]+,\s*\(\)\s*=>\s*$');

/// Donde se definen los ayudantes (`showRensi*` y su ruta): no abren nada.
const _helpers = 'lib/design/components/overlays.dart';

/// El texto entre el paréntesis que abre en [end] - 1 y el que lo cierra
/// (vacío si lo encontrado no es una llamada): ahí dentro puede ir el widget
/// `RemoteNavigable`.
String _argumentsOf(String source, int end) {
  if (end == 0 || source[end - 1] != '(') return '';
  var depth = 0;
  String? quote;
  for (var i = end - 1; i < source.length; i++) {
    final c = source[i];
    if (quote != null) {
      if (c == r'\') {
        i++;
      } else if (c == quote) {
        quote = null;
      }
    } else if (c == "'" || c == '"') {
      quote = c;
    } else if (c == '(' || c == '[' || c == '{') {
      depth++;
    } else if (c == ')' || c == ']' || c == '}') {
      if (--depth == 0) return source.substring(end, i);
    }
  }
  return '';
}

Map<String, String> scan() {
  final found = <String, String>{};
  final files = Directory('lib')
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart') && !f.path.endsWith('.g.dart'))
      .toList()
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in files) {
    final path = file.path.replaceAll(r'\', '/');
    if (path == _helpers || path.startsWith('lib/l10n/')) continue;
    final clean = file
        .readAsLinesSync()
        .map((l) => l.trimLeft().startsWith('//') ? '' : l)
        .join('\n');
    final letters = StringBuffer();
    for (final m in _opens.allMatches(clean)) {
      final before =
          clean.substring(m.start < 120 ? 0 : m.start - 120, m.start);
      final marked = _wrapped.hasMatch(before) ||
          _argumentsOf(clean, m.end).contains('RemoteNavigable(');
      letters.write(marked ? 'N' : '?');
    }
    if (letters.isNotEmpty) found[path] = letters.toString();
  }
  return found;
}

void main() {
  final found = scan();

  test('la tabla solo usa N, Q y T', () {
    for (final e in decisions.entries) {
      expect(RegExp(r'^[NQT]+$').hasMatch(e.value), isTrue, reason: e.key);
    }
  });

  test('ninguna ventana emergente de lib/ sin decisión', () {
    final problems = <String>[];
    for (final e in found.entries) {
      final decided = decisions[e.key];
      if (decided == null) {
        problems.add('${e.key}: ${e.value.length} ventana(s) emergente(s) sin '
            'decisión (añade el archivo a la tabla)');
      } else if (decided.length != e.value.length) {
        problems.add('${e.key}: hay ${e.value.length} aperturas y la tabla '
            'decide ${decided.length}');
      }
    }
    for (final path in decisions.keys) {
      if (!found.containsKey(path)) {
        problems.add('$path: está en la tabla y ya no abre nada (quítalo)');
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('lo decidido coincide con lo marcado: N ⇔ `remoteNavigable`', () {
    final problems = <String>[];
    for (final e in found.entries) {
      final decided = decisions[e.key];
      if (decided == null || decided.length != e.value.length) continue;
      for (var i = 0; i < decided.length; i++) {
        final wrapped = e.value[i] == 'N';
        if (wrapped && decided[i] != 'N') {
          problems.add('${e.key} #${i + 1}: va marcada como navegable y la '
              'tabla dice ${decided[i]}');
        }
        if (!wrapped && decided[i] == 'N') {
          problems.add('${e.key} #${i + 1}: la tabla dice N y no va envuelta '
              'en `remoteNavigable(context, () => …)` ni lleva '
              '`RemoteNavigable` dentro');
        }
      }
    }
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('el guardián ve las dos marcas: la función y el widget', () {
    const fn = 'remoteNavigable(context, () => showRensiPanel<int>(context, '
        "title: 'a', builder: (_) => const Text('x')))";
    const widget = "showRensiPanel<int>(context, title: 'b (c)', "
        'builder: (_) => const RemoteNavigable(child: Text(\'x\')))';
    const bare = "showRensiPanel<int>(context, title: 'c', "
        "builder: (_) => const Text('x')); RemoteNavigable(child: y)";
    String letter(String source) {
      final m = _opens.firstMatch(source)!;
      final before = source.substring(0, m.start);
      return _wrapped.hasMatch(before) ||
              _argumentsOf(source, m.end).contains('RemoteNavigable(')
          ? 'N'
          : '?';
    }

    expect(letter(fn), 'N');
    expect(letter(widget), 'N');
    expect(letter(bare), '?', reason: 'fuera de la llamada no cuenta');
  });

  test('el guardián ve las aperturas (no pasa por no mirar)', () {
    expect(found.length, greaterThan(60));
    expect(decisions.values.join().split('').where((l) => l == 'N').length,
        greaterThan(40));
  });
}
