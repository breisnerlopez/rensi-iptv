// `AssistantToolbox.scrubDeep`: lo que recibe el modelo de una orden se tapa
// texto a texto, por dentro de listas y mapas, sin romper la forma.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/assistant/assistant_tools.dart';

import 'assistant_harness.dart';

void main() {
  final lists = [assistantPlaylist];

  test('tapa direcciones y datos de acceso a cualquier profundidad', () {
    final clean = AssistantToolbox.scrubDeep({
      'title': 'Duna http://anuncios.example/promo',
      'items': [
        {
          'ref': 't1',
          'title': 'Visto en $canaryHost',
          'extra': [
            'usuario $canaryUser',
            ['clave $canaryPassword', 'rtmp://otro.example/vivo'],
          ],
        },
      ],
      'nested': {
        'deep': {'plot': 'Más en HTTPS://Sitio.example/x?y=1 y fin'},
      },
    }, lists);
    final text = jsonEncode(clean);
    for (final secret in [
      'anuncios.example', 'otro.example', 'Sitio.example', '://', //
      canaryHost, canaryUser, canaryPassword,
    ]) {
      expect(text, isNot(contains(secret)), reason: secret);
    }
    // Lo que no es secreto sigue ahí, en su sitio.
    final map = clean as Map;
    expect(map['title'], 'Duna […]');
    expect(((map['items'] as List).single as Map)['ref'], 't1');
    expect((map['nested'] as Map)['deep'], {'plot': 'Más en […] y fin'});
  });

  test('conserva la forma: claves, números, booleanos, nulos y el orden', () {
    final original = {
      'ok': true,
      'count': 3,
      'rating': 8.5,
      'none': null,
      'items': [1, 'dos', false, null, <String, Object?>{}],
      'empty': <Object?>[],
    };
    final clean = AssistantToolbox.scrubDeep(original, lists);
    expect(clean, original);
    expect(jsonEncode(clean), jsonEncode(original));
    expect(AssistantToolbox.scrubDeep(null, lists), isNull);
    expect(AssistantToolbox.scrubDeep(7, lists), 7);
  });

  test('tapa por valor, no sobre el JSON: un usuario llamado como una clave '
      'del resultado no la rompe', () {
    final odd = Playlist(
      id: 'rara',
      name: 'rara',
      type: PlaylistType.xtream,
      url: 'http://host-raro.example',
      username: 'ok_title',
      password: 'items99',
      createdAt: DateTime(2026),
    );
    final clean = AssistantToolbox.scrubDeep({
      'ok_title': 'de ok_title',
      'items99': ['items99'],
    }, [odd]) as Map;
    expect(clean.keys, ['ok_title', 'items99'], reason: 'las claves no se tocan');
    expect(clean['ok_title'], 'de […]');
    expect(clean['items99'], ['[…]']);
    // Y lo que sale hacia el modelo es JSON válido con esas claves.
    final sent = jsonDecode(AssistantToolbox.forModel(
        {'ok_title': 'de ok_title', 'n': 1}, [odd])) as Map;
    expect(sent, {'ok_title': 'de […]', 'n': 1});
  });
}
