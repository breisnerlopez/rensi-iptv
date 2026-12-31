import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Ningún texto escrito a mano en el código: todo sale de
/// `lib/l10n/src/<flujo>/<idioma>.arb`. Lo que ya había en archivos de otros
/// frentes está en [_pending], con su sustituto; al arreglarlo, borra su línea
/// (que sobre una no hace fallar la prueba; que aparezca otro texto, sí).
const _pending = {
  // Los corrige `fix/validacion-datos`: al fusionarla sobran estas líneas.
  'lib/screens/xtream-codes/new_xtream_code_playlist_screen.dart': [
    'Playlist-',
  ],
  'lib/screens/playlist_type_screen.dart': ['M3U Playlist'],
  // Solo sale en el registro.
  'lib/controllers/favorites_controller.dart': [
    r'FavoritesController: Hata: ${scrubCredentials(e)}',
  ],
  'lib/screens/m3u/new_m3u_playlist_screen.dart': ['M3U Playlist-', 'Playlist-'],
  'lib/utils/playlist_utils.dart': ['Bugün', 'Dün', r'${difference.inDays} gün önce'],
  // tv_ready_subtitle, cast_enter_pin (la entrada antigua de la TV).
  'lib/main_tv.dart': [
    'Listo para recibir contenido desde tu móvil',
    'Código de emparejamiento',
  ],
  'lib/screens/settings/general_settings_section.dart': ['Loading...'],
  // acc_cast_channel, acc_cast_channel_help.
  'lib/services/cast/cast_foreground_service.dart': [
    'Casting',
    'Se muestra mientras envías contenido a la TV',
  ],
  // acc_slow_open_tv, acc_slow_open.
  'lib/widgets/player_widget.dart': [
    'Está tardando más de lo normal. Puede que la TV no esté ',
    'Está tardando más de lo normal. Puede que no se logre abrir el ',
  ],
};

/// Marcas, formatos y muestras de dirección: iguales en todos los idiomas.
final _brand = RegExp(
    r'^(?:Rensi(?: (?:IPTV|TV|QA))?|Xtream(?: Codes?)?|M3U|TMDb|Trakt|'
    r'Google(?: (?:TV|Drive))?|YouTube|Netflix|GitHub|OK|TV|USB|QR|PIN|EPG|'
    r'https?:\S*)$');

/// Un literal donde se pinta o se lee en voz alta.
final _painted = RegExp(
    r"\b(?:(?:Text|SelectableText|RensiBadge(?:\.\w+)?|suggestPlaylistName)\(\s*|"
    r'(?:label|title|subtitle|message|hintText|labelText|helperText|errorText|'
    r'tooltip|semanticLabel|semanticsLabel|actionLabel|channelName|'
    r'channelDescription):\s*(?:const\s+)?(?:Text\(\s*)?)'
    r"'((?:[^'\\\n]|\\.)*)'");

final _literal = RegExp(r"'((?:[^'\\\n]|\\.)*)'");
final _turkish = RegExp(
    r'[ığşİĞŞ]|\b(?:Hata\b|Favori(?:ler)?\b|Kategori|bulunamad|hata olu|gün önce|Bugün|Dün|'
    r'Filmler|Diziler|Canl)');

/// Tablas de letras y nombres de idiomas: el turco es su contenido.
const _turkishTables = {
  'lib/l10n/supported_languages.dart',
  'lib/database/title_cleaner.dart',
  'lib/repositories/search_text.dart',
  'lib/services/epg/epg_matcher.dart',
  'lib/utils/adult_content.dart',
  'lib/widgets/player/controls/track_labels.dart',
};

Iterable<(String path, String source)> _sources() sync* {
  final files = Directory('lib').listSync(recursive: true).whereType<File>();
  for (final f in files) {
    final p = f.path;
    if (!p.endsWith('.dart') ||
        p.endsWith('.g.dart') ||
        p.startsWith('lib/l10n/app_') ||
        // Galería, herramientas de prueba e informe técnico: no son de la app.
        p.startsWith('lib/design/gallery/') ||
        p == 'lib/main_gallery.dart' ||
        p.startsWith('lib/qa/')) {
      continue;
    }
    yield (
      p,
      f.readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n')
    );
  }
}

List<String> _find({required bool turkish}) {
  final out = <String>[];
  for (final (path, source) in _sources()) {
    if (turkish && _turkishTables.contains(path)) continue;
    for (final m in (turkish ? _literal : _painted).allMatches(source)) {
      final text = m[1]!;
      if (_pending[path]?.contains(text) ?? false) continue;
      if (turkish) {
        if (_turkish.hasMatch(text)) out.add('$path: «$text»');
        continue;
      }
      // Lo interpolado no cuenta; sin una palabra de verdad, tampoco.
      final fixed = text
          .replaceAll(RegExp(r'\$\{[^}]*(?:\}|$)|\$\w+'), '')
          .trim();
      if (!RegExp(r'[^\W\d_]{3,}', unicode: true).hasMatch(fixed)) continue;
      if (_brand.hasMatch(fixed)) continue;
      out.add('$path: «$text»');
    }
  }
  return out;
}

void main() {
  test('no quedan textos en turco en el código', () {
    final found = _find(turkish: true);
    expect(found, isEmpty, reason: found.join('\n'));
  });

  test('lo que se pinta sale de los textos traducidos', () {
    final found = _find(turkish: false);
    expect(found, isEmpty,
        reason: 'ponlo en lib/l10n/src/<flujo>/ y usa context.loc:\n'
            '${found.join('\n')}');
  });

  test('el detector reconoce lo que busca', () {
    expect(_painted.hasMatch("Text('Listo')"), isTrue);
    expect(_painted.hasMatch("tooltip: 'Close'"), isTrue);
    expect(_painted.hasMatch('Text(context.loc.close)'), isFalse);
    expect(_turkish.hasMatch('İçerik yüklenirken'), isTrue);
    expect(_brand.hasMatch('Xtream Codes'), isTrue);
  });
}
