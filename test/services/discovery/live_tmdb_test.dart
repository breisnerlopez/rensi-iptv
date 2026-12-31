import 'dart:io';
import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/discovery/discovery_storage.dart';
import 'package:rensi_iptv/services/discovery/discovery_tmdb.dart';

/// Contra TMDb de verdad: cinco peticiones. Solo con la clave en el entorno
/// (`TMDB_LIVE_KEY`); la lanza `scripts/qa-f5.4.sh`. No escribe nada de ella.
void main() {
  final key = Platform.environment['TMDB_LIVE_KEY'] ?? '';
  const es = Locale('es');

  test('saga, recomendados, identificación y último episodio', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final c = DiscoveryTmdb(
          storage: MemoryDiscoveryStorage(), credential: () async => key);
      final matrix = await c.related(603, series: false, locale: es);
      expect(matrix, isNotNull);
      expect(matrix!.recommended, isNotEmpty);
      expect(matrix.collectionId, 2344);
      final saga = await c.saga(2344, locale: es);
      expect(saga!.parts.map((p) => p.tmdb), containsAll([603, 604, 605]));
      expect(await c.identify('Matrix', year: 1999, series: false, locale: es),
          603);
      final show = await c.related(1396, series: true, locale: es);
      expect(show!.lastAired, (5, 16));
      expect(c.requests, lessThanOrEqualTo(5));
    }, _Real());
  }, skip: key.isEmpty ? 'sin TMDB_LIVE_KEY' : false);
}

class _Real extends HttpOverrides {}
