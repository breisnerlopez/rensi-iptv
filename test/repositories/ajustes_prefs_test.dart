import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('User-Agent: manda el contenido, luego la lista, luego el general',
      () async {
    expect(await resolveUserAgent(playlistId: 'a'), isNull);
    await userAgentGlobal.write('General/1');
    expect(await resolveUserAgent(playlistId: 'a'), 'General/1');
    await userAgentBySource.of('a').write('Lista/1');
    expect(await resolveUserAgent(playlistId: 'a'), 'Lista/1');
    expect(await resolveUserAgent(playlistId: 'b'), 'General/1');
    expect(await resolveUserAgent(playlistId: 'a', itemUserAgent: ' Canal/1 '),
        'Canal/1');
  });

  test('User-Agent: nada que rompa la cabecera HTTP', () {
    expect(cleanUserAgent('  VLC/3.0 '), 'VLC/3.0');
    expect(cleanUserAgent('a\r\nCookie: b'), isNull);
    expect(cleanUserAgent('ñ'), isNull);
    expect(cleanUserAgent('x' * 301), isNull);
  });
}
