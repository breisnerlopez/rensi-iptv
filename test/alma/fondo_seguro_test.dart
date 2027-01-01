// La regla única de privacidad: qué título se puede nombrar fuera de su ficha.
// Con la sesión bloqueada Y desbloqueada el resultado es el mismo.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/home_filter.dart';

WatchHistory _fila(String id, String titulo,
        {String? caratula = 'https://img.example/c.jpg',
        ContentType tipo = ContentType.vod,
        String lista = 'L'}) =>
    WatchHistory(
      playlistId: lista,
      contentType: tipo,
      streamId: id,
      lastWatched: DateTime(2027, 1, 1),
      title: titulo,
      imagePath: caratula,
    );

void main() {
  const categorias = {
    'libre': 'c-libre',
    'oculta': 'c-oculta',
    'candado': 'c-candado',
    'adultos': 'c-adultos',
    'sinCaratula': 'c-libre',
    'sinTitulo': 'c-libre',
    'tituloAdulto': 'c-libre',
    'canal': 'c-libre',
  };
  final filas = [
    _fila('libre', 'Película de ejemplo'),
    _fila('oculta', 'Ejemplo oculto'),
    _fila('candado', 'Ejemplo con candado'),
    _fila('adultos', 'Ejemplo de categoría de adultos'),
    _fila('sinCaratula', 'Ejemplo sin carátula', caratula: null),
    _fila('sinTitulo', '   '),
    _fila('tituloAdulto', 'Ejemplo XXX'),
    _fila('huerfana', 'Ejemplo que ya no está en el catálogo'),
    _fila('canal', 'Canal de ejemplo', tipo: ContentType.liveStream),
    _fila('libre', 'De otra lista', lista: 'OTRA'),
  ];

  for (final conPin in [false, true]) {
    test('solo sale lo libre (PIN configurado: $conPin)', () {
      final p = AlmaPrivacy(
        HomeFilter.debug(
          hidden: const {'c-oculta'},
          locked: const {'c-candado'},
          adult: const {'L|vod|c-adultos'},
          hasPin: conPin,
        ),
        appLocked: () => false,
        incognito: () => false,
      );
      expect([for (final h in p.mentionable('L', filas, categorias)) h.streamId],
          ['libre']);
    });
  }

  test('con la app bloqueada, nada con título', () {
    final p = AlmaPrivacy(const HomeFilter.debug(),
        appLocked: () => true, incognito: () => false);
    expect(p.silent, isTrue);
    expect(p.mentionable('L', filas, categorias), isEmpty);
    expect(
        p.canMention(
            playlistId: 'L',
            type: ContentType.vod,
            categoryId: 'c-libre',
            title: 'Película de ejemplo'),
        isFalse);
  });

  test('con una sesión en incógnito en marcha, nada con título', () {
    final p = AlmaPrivacy(const HomeFilter.debug(),
        appLocked: () => false, incognito: () => true);
    expect(p.silent, isTrue);
    expect(p.mentionable('L', filas, categorias), isEmpty);
  });

  test('el bloqueo se mira en cada consulta, no al crear la foto', () {
    var bloqueada = false;
    final p = AlmaPrivacy(const HomeFilter.debug(),
        appLocked: () => bloqueada, incognito: () => false);
    bool puede() => p.canMention(
        playlistId: 'L',
        type: ContentType.vod,
        categoryId: 'c-libre',
        title: 'Película de ejemplo');
    expect(puede(), isTrue);
    bloqueada = true;
    expect(puede(), isFalse);
  });

  test('sin categoría conocida no se nombra', () {
    final p = AlmaPrivacy(const HomeFilter.debug(),
        appLocked: () => false, incognito: () => false);
    expect(
        p.canMention(
            playlistId: 'L',
            type: ContentType.series,
            categoryId: null,
            title: 'Serie de ejemplo'),
        isFalse);
  });

  test('la misma categoría de adultos en otra lista u otro tipo no contagia',
      () {
    final p = AlmaPrivacy(
        const HomeFilter.debug(adult: {'L|vod|c-adultos'}),
        appLocked: () => false,
        incognito: () => false);
    bool puede(String lista, ContentType tipo) => p.canMention(
        playlistId: lista,
        type: tipo,
        categoryId: 'c-adultos',
        title: 'Ejemplo');
    expect(puede('L', ContentType.vod), isFalse);
    expect(puede('L', ContentType.series), isTrue);
    expect(puede('OTRA', ContentType.vod), isTrue);
  });

  test('por defecto mira AppLock y el incógnito reales', () {
    // Sin inyectar nada: ni bloqueada ni en incógnito en una prueba limpia.
    const p = AlmaPrivacy(HomeFilter.debug());
    expect(p.silent, isFalse);
  });
}
