import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/voice_search_service.dart';

void main() {
  test('el dictado se limpia sin comerse el título', () {
    for (final (heard, want) in [
      ('busca Niño.', 'Niño'),
      ('búscame dune', 'dune'),
      ('Search Party', 'Search Party'),
      ('  rick   y morty ', 'rick y morty'),
      ('buscando a Nemo', 'buscando a Nemo'),
      ('busca', 'busca'),
    ]) {
      expect(VoiceSearchService.cleanDictation(heard), want, reason: heard);
    }
  });
}
