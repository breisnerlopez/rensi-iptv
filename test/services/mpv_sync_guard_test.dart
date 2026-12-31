import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Único archivo que puede hablar con mpv de forma síncrona (en otro isolate).
const _onlyAllowed = 'lib/services/mpv_properties.dart';

/// Los métodos de media_kit y las funciones de libmpv que esperan al núcleo de
/// mpv. `observeProperty` también: por dentro lee cada cambio de forma síncrona.
final _forbidden = RegExp(
    r'\.\s*(getProperty|setProperty|observeProperty|unobserveProperty|'
    r'mpv_get_property(?:_string|_osd_string)?|'
    r'mpv_set_property(?:_string)?|'
    r'mpv_command(?:_string|_node|_ret)?)\b');

List<String> findSyncCalls(String path, String source) {
  // Los comentarios se vacían sin mover las líneas. `://` no abre comentario.
  final code = source.replaceAllMapped(
      RegExp(r'/\*[\s\S]*?\*/|(?<!:)//[^\n]*'),
      (m) => m[0]!.replaceAll(RegExp(r'[^\n]'), ' '));
  return [
    for (final m in _forbidden.allMatches(code))
      '$path:${'\n'.allMatches(code.substring(0, m.start)).length + 1}  ${m[1]}'
  ];
}

void main() {
  test('nada en lib/ llama a mpv de forma síncrona', () {
    final found = [
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            f.path.replaceAll(r'\', '/') != _onlyAllowed)
          ...findSyncCalls(f.path, f.readAsStringSync())
    ]..sort();
    if (found.isEmpty) return;
    fail('''
Llamadas SÍNCRONAS a mpv:

  ${found.join('\n  ')}

Paran el hilo de Flutter hasta que mpv responde y, con el decodificador de la TV en
marcha, mpv puede estar esperando a su vez a ese hilo: la app se congela en negro.
En su lugar (`$_onlyAllowed`):

  getProperty(n)      →  await MpvProperties.read(player, n)
  setProperty(n, v)   →  await MpvProperties.write(player, n, v)
  observeProperty(n)  →  player.stream.*, o MpvProperties.read cada cierto tiempo

No añadas excepciones a este test.''');
  });

  test('la guarda reconoce las formas de llamarlas', () {
    int count(String s) => findSyncCalls('x.dart', s).length;
    expect(count("await p.setProperty('a', 'b');"), 1);
    expect(count("await (p as dynamic)\n    ?.\n    getProperty('a');"), 1);
    expect(count("x.addAll(names.map(p.getProperty));"), 1);
    expect(count('mpv.mpv_get_property_string(ctx, name);'), 1);
    expect(count('mpv.mpv_set_property_async(ctx, 1, n, f, d);'), 0);
    expect(count("// nunca p.getProperty('a')\n/* p.setProperty() */"), 0);
    expect(count("f('http://x'); p.getProperty('a');"), 1);
    expect(findSyncCalls('x.dart', "\n\np.setProperty('a', 'b');").single,
        'x.dart:3  setProperty');
  });
}
