import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';
import 'package:rensi_iptv/services/subtitles/subtitle_choice.dart';
import 'package:rensi_iptv/services/subtitles/subtitle_delays.dart';
import 'package:shared_preferences/shared_preferences.dart';

SubtitleTrack _t(String id, [String? lang, String? title, String? codec]) =>
    SubtitleTrack(id, title, lang, codec: codec);

void main() {
  group('idioma de una pista', () {
    test('por código, región o nombre', () {
      for (final l in ['spa', 'es', 'es-419', 'ES_es', 'Spanish']) {
        expect(languageMatches(l, null, 'spa'), isTrue, reason: l);
      }
      expect(languageMatches('pt-BR', null, 'por'), isTrue);
      expect(languageMatches('rus', null, 'rus'), isTrue);
    });
    test('sin confundir palabras que contienen el código', () {
      expect(languageMatches('por', 'Portuguese', 'spa'), isFalse);
      expect(languageMatches('fre', 'French', 'eng'), isFalse);
      expect(languageMatches('ca-ES', null, 'spa'), isFalse);
      expect(languageMatches(null, 'Versión de cine', 'deu'), isFalse);
      expect(languageMatches('eng', 'Spanish commentary', 'spa'), isFalse);
    });
    test('por el título si la pista no lo dice', () {
      expect(languageMatches(null, 'Castellano', 'spa'), isTrue);
      expect(languageMatches('und', 'Español (Latino)', 'spa'), isTrue);
      expect(languageMatches('', 'Subs ES', 'spa'), isTrue);
      expect(languageMatches(null, 'en', 'eng'), isTrue);
    });
    test('sin preferencia no hay idioma', () {
      for (final p in ['auto', 'null', 'off', 'none', '']) {
        expect(languageMatches('spa', null, p), isFalse);
      }
    });
  });

  group('pista inicial', () {
    final tracks = [
      _t('auto'), _t('no'), //
      _t('1', 'eng'), _t('2', 'spa', 'Forzados'), _t('3', 'spa', 'SDH'),
      _t('4', 'spa'), _t('5', 'fre'),
    ];
    String pick(String preferred,
            {String second = 'none',
            bool forced = true,
            String? audio,
            SubtitleFlags flags = const SubtitleFlags(),
            List<SubtitleTrack>? of,
            bool Function(SubtitleTrack)? canShow}) =>
        chooseSubtitle(
                tracks: of ?? tracks,
                preferred: preferred,
                second: second,
                forced: forced,
                audioLanguage: audio,
                flags: flags,
                canShow: canShow)
            .id;

    test('el idioma preferido, completo y sin descripciones para sordos', () {
      expect(pick('spa'), '4');
      expect(pick('fra'), '5');
    });
    test('segundo idioma si falta el primero', () {
      expect(pick('ita', second: 'eng'), '1');
      expect(pick('ita'), 'no');
    });
    test('sin preferencia: solo forzados, en el idioma del sonido', () {
      expect(pick('auto'), 'no');
      expect(pick('auto', audio: 'spa'), '2');
      expect(pick('null', audio: 'es'), '2');
      expect(pick('auto', audio: 'eng'), 'no');
      expect(pick('auto', audio: 'spa', forced: false), 'no');
    });
    test('de fábrica no se enciende nada; con idioma pedido, lo que haya', () {
      final only = [_t('2', 'spa', 'Forzados')];
      expect(
          chooseSubtitle(
                  tracks: only,
                  preferred: 'auto',
                  audioLanguage: 'spa',
                  forced: subtitleForcedPref.defaultValue)
              .id,
          'no');
      expect(pick('spa', of: only, forced: false), '2');
    });
    test('«Desactivados» es desactivados', () {
      expect(pick('off', audio: 'spa'), 'no');
    });
    test('forzado por la marca del archivo, sin nombre que lo diga', () {
      final of = [_t('7', 'spa'), _t('8', 'spa')];
      const flags = SubtitleFlags(forced: {'7'});
      expect(pick('spa', of: of, flags: flags), '8');
      expect(pick('auto', of: of, flags: flags, audio: 'spa'), '7');
    });
    test('el archivo de al lado vale aunque no diga su idioma', () {
      final of = [_t('1', 'eng'), _t('9', null, 'pelicula.srt')];
      const flags = SubtitleFlags(external: {'9'});
      expect(pick('spa', of: of, flags: flags), '9');
      expect(pick('auto', of: of, flags: flags), 'no');
      expect(pick('spa', of: of), 'no');
    });
    test('lo que el motor no sabe pintar no se elige', () {
      const android =
          EngineFeatures(passthrough: false, missing: {'hdmv_pgs_subtitle'});
      final of = [
        _t('1', 'spa', null, 'hdmv_pgs_subtitle'),
        _t('2', 'eng', null, 'subrip'),
      ];
      expect(
          pick('spa',
              second: 'eng',
              of: of,
              canShow: (t) => android.canShowSubtitle(t.codec)),
          '2');
    });
  });

  test('track-list de mpv: forzados y externos; basura, nada', () {
    final f = SubtitleFlags.parse('[{"id":1,"type":"audio","forced":true},'
        '{"id":2,"type":"sub","forced":true,"external":false},'
        '{"id":3,"type":"sub","forced":false,"external":true}]');
    expect(f.forced, {'2'});
    expect(f.external, {'3'});
    expect(SubtitleFlags.parse('').forced, isEmpty);
    expect(SubtitleFlags.parse('{"a":1}').external, isEmpty);
  });

  test('el retraso se recuerda por título y no crece sin fin', () async {
    SharedPreferences.setMockInitialValues({});
    await SubtitleDelays.save('a', -250);
    expect(await SubtitleDelays.of('a'), -250);
    expect(await SubtitleDelays.of('b'), 0);
    for (var i = 0; i < SubtitleDelays.maxTitles; i++) {
      await SubtitleDelays.save('t$i', 50);
    }
    expect(await SubtitleDelays.of('a'), 0);
    expect(await SubtitleDelays.of('t0'), 50);
    await SubtitleDelays.save('t0', 0);
    expect(await SubtitleDelays.of('t0'), 0);
  });
}
