import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/qa/qa_commands.dart';

void main() {
  T single<T extends QaCommand>(List<QaCommand> list) {
    expect(list, hasLength(1));
    expect(list.single, isA<T>());
    return list.single as T;
  }

  group('siembra por extra', () {
    test('Xtream completa, con nombre y barra final', () {
      final s = single<QaSeed>(parseQaIntent(
        extras: {'qa_seed_xtream': 'http://10.0.2.2:8799/|ana|c l@ve|Panel'},
      ));
      expect(s.xtream, isTrue);
      expect(s.url, 'http://10.0.2.2:8799');
      expect((s.username, s.password, s.name), ('ana', 'c l@ve', 'Panel'));
      expect(s.refresh, isFalse);
    });

    test('sin nombre usa uno que la app acepta', () {
      final s = single<QaSeed>(
          parseQaIntent(extras: {'qa_seed_xtream': 'http://h|u|p|x'}));
      expect(s.name, 'QA');
    });

    test('M3U conserva los parámetros de la URL', () {
      final s = single<QaSeed>(parseQaIntent(extras: {
        'qa_seed_m3u': 'https://h/get.php?username=u&password=p&type=m3u|Mi lista',
        'qa_refresh': 'true',
      }));
      expect(s.xtream, isFalse);
      expect(s.url, 'https://h/get.php?username=u&password=p&type=m3u');
      expect((s.username, s.password), (null, null));
      expect((s.name, s.refresh), ('Mi lista', true));
    });

    for (final bad in ['', 'http://h|solo', 'http://h||p', 'ftp://h|u|p', '|u|p']) {
      test('rechaza "$bad" sin repetir lo recibido', () {
        final e = single<QaInvalid>(parseQaIntent(extras: {'qa_seed_xtream': bad}));
        if (bad.isNotEmpty) expect(e.reason, isNot(contains(bad)));
      });
    }
  });

  group('qa-seed.json', () {
    test('Xtream con preferencias primero', () {
      final list = parseQaSeedFile('''{"type":"xtream","url":"http://h:80",
        "username":"u","password":"a|b","refresh":true,
        "prefs":{"video_decoder_mode":"software","x":1}}''');
      expect(list, hasLength(3));
      expect((list[0] as QaPref).value, 'software');
      expect((list[1] as QaPref).value, 1);
      final s = list[2] as QaSeed;
      expect((s.password, s.refresh, s.name), ('a|b', true, 'QA'));
    });

    test('un JSON roto no filtra su contenido', () {
      final e = single<QaInvalid>(parseQaSeedFile('{"password":"secreto'));
      expect(e.reason, isNot(contains('secreto')));
    });

    test('no objeto, tipo desconocido', () {
      single<QaInvalid>(parseQaSeedFile('[]'));
      single<QaInvalid>(parseQaSeedFile('{"type":"otro","url":"http://h"}'));
    });
  });

  group('abrir y reproducir', () {
    test('por id: ficha o reproducción', () {
      final o = single<QaOpen>(parseQaIntent(extras: {'qa_open': 'series|5001'}));
      expect((o.type, o.id, o.play), (QaContent.series, '5001', false));
      final p = single<QaOpen>(
          parseQaIntent(extras: {'qa_play': 'episode|5001|2|3'}));
      expect((p.type, p.season, p.episode, p.play), (QaContent.episode, 2, 3, true));
    });

    test('URL suelta', () {
      final u = single<QaPlayUrl>(parseQaIntent(extras: {
        'qa_play_url': 'http://h/a.ts',
        'qa_live': 'true',
        'qa_title': 'Clip',
        'qa_ms': '60000',
      }));
      expect((u.url, u.live, u.title, u.positionMs),
          ('http://h/a.ts', true, 'Clip', 60000));
    });

    test('un solo intent: preferencia, siembra y reproducción en ese orden', () {
      final list = parseQaIntent(extras: {
        'qa_play': 'movie|1001',
        'qa_seed_xtream': 'http://h|u|p',
        'qa_decoder': 'hw_direct',
      });
      expect(list.map((c) => c.runtimeType), [QaPref, QaSeed, QaOpen]);
    });

    test('salida de vídeo: plano o textura, y nada más', () {
      final p = single<QaPref>(parseQaIntent(extras: {'qa_surface': 'plano'}));
      expect((p.key, p.value), ('video_surface', 'plano'));
      single<QaInvalid>(parseQaIntent(extras: {'qa_surface': 'plana'}));
    });

    test('tipos e ids no válidos', () {
      single<QaInvalid>(parseQaIntent(extras: {'qa_play': 'peli|1'}));
      single<QaInvalid>(parseQaIntent(extras: {'qa_play': 'movie|'}));
      single<QaInvalid>(parseQaIntent(extras: {'qa_play_url': 'nada'}));
      single<QaInvalid>(parseQaIntent(extras: {'qa_otro': '1'}));
    });
  });

  group('enlaces rensi://qa', () {
    test('equivalen a los extras', () {
      final u = single<QaPlayUrl>(parseQaIntent(
          uri: 'rensi://qa/play?url=http%3A%2F%2Fh%2Fa.mkv%3Fx%3D1&ms=5'));
      expect((u.url, u.positionMs), ('http://h/a.mkv?x=1', 5));
      final o = single<QaOpen>(
          parseQaIntent(uri: 'rensi://qa/play?type=episode&id=7&s=1&e=4'));
      expect((o.type, o.episode, o.play), (QaContent.episode, 4, true));
      final s = single<QaSeed>(parseQaIntent(
          uri: 'rensi://qa/add-playlist?url=http%3A%2F%2Fh&user=u&pass=p'));
      expect((s.xtream, s.password), (true, 'p'));
      expect(single<QaSeek>(parseQaIntent(uri: 'rensi://qa/seek?ms=9')).positionMs, 9);
      expect(single<QaControl>(parseQaIntent(uri: 'rensi://qa/pause')).action,
          QaAction.pause);
    });

    test('los enlaces normales de la app no son órdenes', () {
      single<QaInvalid>(parseQaIntent(uri: 'rensi://open?p=1&t=movie&id=2'));
      single<QaInvalid>(parseQaIntent(uri: 'rensi://qa/borrar-todo'));
      single<QaInvalid>(parseQaIntent(uri: 'rensi://qa/seek'));
    });
  });

  group('órdenes con argumento', () {
    T cmd<T extends QaCommand>(String name, {String? arg, String? ms}) =>
        single<T>(parseQaIntent(
            extras: {'qa_cmd': name, 'qa_arg': ?arg, 'qa_ms': ?ms}));

    test('hold', () {
      final h = cmd<QaHold>('hold', arg: 'DPAD_DOWN', ms: '3000');
      expect((h.key, h.ms), ('DPAD_DOWN', 3000));
      cmd<QaInvalid>('hold', arg: 'DPAD_DOWN');
      cmd<QaInvalid>('hold', ms: '3000');
      cmd<QaInvalid>('hold', arg: '20', ms: '999999');
      final u = single<QaHold>(
          parseQaIntent(uri: 'rensi://qa/hold?key=20&ms=700'));
      expect((u.key, u.ms), ('20', 700));
    });

    test('seed-db: tamaños por defecto y propios', () {
      final d = cmd<QaSeedDb>('seed-db');
      expect((d.movies, d.series, d.live), (40000, 5000, 2900));
      final c = cmd<QaSeedDb>('seed-db', arg: '100|0|7|http://h:1/');
      expect((c.movies, c.series, c.live, c.url), (100, 0, 7, 'http://h:1'));
      cmd<QaInvalid>('seed-db', arg: '1|1|1|nada');
      final u = single<QaSeedDb>(
          parseQaIntent(uri: 'rensi://qa/seed-db?movies=5'));
      expect((u.movies, u.series), (5, 5000));
    });

    test('las demás, y los nombres del plan', () {
      expect(cmd<QaFrame>('frame', arg: '240').number, 240);
      expect(cmd<QaControl>('audio-probe').action, QaAction.audio);
      expect(cmd<QaTvRows>('tv-rows', arg: '0').on, isFalse);
      expect(cmd<QaLocale>('locale', arg: 'es').code, 'es');
      cmd<QaInvalid>('locale', arg: 'español');
      expect(cmd<QaVoice>('voice-result', arg: 'dune').text, 'dune');
      cmd<QaInvalid>('voice-result');
      expect(cmd<QaSearchProbe>('search-probe', arg: 'dune').text, 'dune');
      cmd<QaInvalid>('search-probe');
      expect(cmd<QaControl>('dump-state').action, QaAction.state);
      expect(cmd<QaControl>('keep-real-playlist').action, QaAction.keep);
      expect(cmd<QaControl>('reset').action, QaAction.reset);
    });
  });

  test('preferencias: tipo deducido o forzado', () {
    final values = parseQaIntent(
            extras: {'qa_pref': 'a=true,b=3,c=0.5,d=hola,e=s:1,f=x=y'})
        .cast<QaPref>()
        .map((p) => p.value);
    expect(values, [true, 3, 0.5, 'hola', '1', 'x=y']);
    single<QaInvalid>(parseQaIntent(extras: {'qa_pref': 'sin-igual'}));
  });
}
