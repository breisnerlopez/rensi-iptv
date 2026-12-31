import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/supported_languages.dart';

import '../../tool/l10n_check.dart';
import 'spanish_text.dart';

/// Los diez idiomas dicen lo mismo: ninguna clave ausente ni de más, y los
/// mismos marcadores `{x}`.
void main() {
  test('todos los idiomas tienen las mismas claves y marcadores', () {
    final problems = checkL10n();
    expect(problems, isEmpty, reason: problems.join('\n'));
  });

  test('el comprobador ve lo que tiene que ver', () {
    expect(compareTexts('Hi {name}', 'Hola {name}'), isEmpty);
    expect(compareTexts('Hi {name}', 'Hola'), ['le falta {name}']);
    expect(compareTexts('Hi {name}', 'Hola {name} {x}'), ['le sobra {x}']);
    expect(compareTexts('Hi', '  '), ['está vacía']);
    expect(compareTexts('Hi {name}', 'Hola {name'), isNotEmpty);
    expect(compareTexts('Hi', 'Hola}'), isNotEmpty);
    // Una palabra entre las llaves de una rama no es un marcador.
    expect(
      compareTexts('{n, plural, =1{one} other{{n} items}}',
          '{n,plural, =1{واحد} =2{اثنان} few{{n} عناصر} other{{n} عنصر}}'),
      isEmpty,
    );
    expect(compareTexts('{n, plural, other{{n}}}', '{n, plural, =1{uno}}'),
        ['el plural no tiene «other»']);
    expect(
      compareTexts('{n, plural, other{{n}}}',
          '{n, plural, =1{uno} one{{n}} other{{n}}}'),
      ['«one» tapa a «=1» en el plural'],
    );
  });

  test('los idiomas que se ofrecen son los que hay', () {
    final offered = {for (final l in supportedLanguages) l['code'] as String};
    expect(offered,
        {for (final l in AppLocalizations.supportedLocales) l.languageCode});
    expect(offered, {
      for (final f in Directory('lib/l10n/src/base').listSync())
        f.uri.pathSegments.last.split('.').first,
    });
  });

  group('español', () {
    Map<String, String> read(String lang) => {
          for (final d
              in Directory('lib/l10n/src').listSync().whereType<Directory>())
            for (final e in (jsonDecode(
                    File('${d.path}/$lang.arb').readAsStringSync())
                    as Map<String, dynamic>)
                .entries)
              if (!e.key.startsWith('@'))
                e.key: '${e.value}'.replaceAll(RegExp(r'\{\w+\}'), ''),
        };
    final texts = read('es');
    final english = read('en');
    // Los mira el banco de pruebas del reproductor; se cambian con él.
    const pending = {'try_again', 'audio_track', 'video_info'};

    void none(String what, RegExp re, {Set<String> except = const {}}) {
      test('sin $what', () {
        final found = [
          for (final e in texts.entries)
            if (!except.contains(e.key) && re.hasMatch(e.value))
              '${e.key}: ${e.value}',
        ];
        expect(found, isEmpty, reason: found.join('\n'));
      });
    }

    none('«usted» (la app tutea)', RegExp(
        r'\b(usted|ustedes|ingrese|introduzca|seleccione|pulse|elija|escriba|'
        r'compruebe|verifique|intente|desea)\b',
        caseSensitive: false));
    none('voseo', RegExp(r'\b(podés|tenés|querés|elegí|ingresá|tocá)\b',
        caseSensitive: false));
    none(
        'palabras que en el resto de la app son otras (ingresa → introduce o '
        'escribe, agrega → añade, respaldo → copia, video → vídeo)',
        RegExp(r'\b(ingresa|ingresar|agrega|agregar|agregado|respaldo|'
            r'respaldar|videos?)\b(?!\.)',
            caseSensitive: false),
        except: pending);
    // Mayúsculas a la inglesa: «Guardar Lista», «Seleccionar Tipo de Lista».
    test('solo el principio, las marcas y los nombres propios llevan mayúscula',
        () {
      final found = [
        for (final e in texts.entries)
          if (!pending.contains(e.key))
            for (final w in englishCapitals(e.value))
              '${e.key}: ${e.value} («$w»)',
      ];
      expect(found, isEmpty,
          reason: 'en español se escribe «Guardar lista»; si es una marca o el '
              'nombre de una sección, añádelo a properNames:\n'
              '${found.join('\n')}');
    });

    test('ninguna cadena se quedó en inglés', () {
      final found = <String>[];
      for (final e in texts.entries) {
        final words = englishWords(e.value);
        if (words.isNotEmpty) found.add('${e.key}: ${e.value} ($words)');
        if (sameAsEnglish(e.value, english[e.key]!)) {
          found.add('${e.key}: ${e.value} (igual que en inglés)');
        }
      }
      expect(found, isEmpty,
          reason: 'tradúcela en lib/l10n/src/<flujo>/es.arb; si de verdad se '
              'dice igual, añádela a spanish_text.dart:\n${found.join('\n')}');
    });

    test('las dos reglas ven lo que se vio en la TV', () {
      for (final bad in [
        'Seleccionar Tipo de Lista',
        'Guardar Lista',
        'Nombre de la Lista',
        'Tu lista. Pulsa Guardar Ahora',
      ]) {
        expect(englishCapitals(bad), isNotEmpty, reason: bad);
      }
      for (final good in [
        'Guardar lista',
        'Buscar en Ajustes',
        'Conectar Google Drive',
        'Listo. Ya puedes volver a Rensi.',
        'Decodificador: «Automático (recomendado)»',
        'Sin conexión\nRevisa la red',
      ]) {
        expect(englishCapitals(good), isEmpty, reason: good);
        expect(englishWords(good), isEmpty, reason: good);
      }
      for (final bad in ['M3U Playlist', 'Playlist-1', 'Save']) {
        expect(englishWords(bad), isNotEmpty, reason: bad);
      }
      expect(sameAsEnglish('Quality', 'Quality'), isTrue);
      expect(sameAsEnglish('Audio', 'Audio'), isFalse);
    });

    none('tres puntos en vez de «…»', RegExp(r'\.\.\.'));
    none('comillas inglesas', RegExp('[“”]'));
  });
}
