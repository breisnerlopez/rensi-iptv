// La regla única de privacidad: qué título se puede nombrar fuera de su ficha.
// Con la sesión bloqueada Y desbloqueada el resultado es el mismo.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/watch_history.dart';
import 'package:rensi_iptv/services/discovery/discovery_library.dart';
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
  TestWidgetsFlutterBinding.ensureInitialized();
  String k(ContentType t, String id) => DiscoveryLibrary.watchKey(t, id);
  final categorias = {
    k(ContentType.vod, 'libre'): 'c-libre',
    k(ContentType.vod, 'oculta'): 'c-oculta',
    k(ContentType.vod, 'candado'): 'c-candado',
    k(ContentType.vod, 'adultos'): 'c-adultos',
    k(ContentType.vod, 'sinCaratula'): 'c-libre',
    k(ContentType.vod, 'sinTitulo'): 'c-libre',
    k(ContentType.vod, 'tituloAdulto'): 'c-libre',
    k(ContentType.vod, 'sinCategoria'): '',
    k(ContentType.liveStream, 'canal'): 'c-libre',
    // Mismo id que una película oculta, pero es un episodio de serie pública.
    k(ContentType.series, 'oculta'): 'c-libre',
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
    _fila('sinCategoria', 'Ejemplo con categoría vacía'),
    _fila('oculta', 'Episodio público con el id de la oculta',
        tipo: ContentType.series),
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
      expect([
        for (final h in p.mentionable('L', filas, categorias))
          '${h.contentType.name} ${h.streamId}',
      ], [
        'vod libre',
        // El episodio sale; la película oculta con su mismo id, no.
        'series oculta',
      ]);
    });
  }

  test('con la app bloqueada, nada con título', () {
    final p = AlmaPrivacy(HomeFilter.debug(),
        appLocked: () => true, incognito: () => false);
    expect(p.silent, isTrue);
    expect(p.mentionable('L', filas, categorias), isEmpty);
    expect(
        p.canMention(
            playlistId: 'L',
            type: ContentType.vod,
            categoryId: 'c-libre',
            title: 'Película de ejemplo',
            hasCover: true),
        isFalse);
  });

  test('con una sesión en incógnito en marcha, nada con título', () {
    final p = AlmaPrivacy(HomeFilter.debug(),
        appLocked: () => false, incognito: () => true);
    expect(p.silent, isTrue);
    expect(p.mentionable('L', filas, categorias), isEmpty);
  });

  test('el bloqueo se mira en cada consulta, no al crear la foto', () {
    var bloqueada = false;
    final p = AlmaPrivacy(HomeFilter.debug(),
        appLocked: () => bloqueada, incognito: () => false);
    bool puede() => p.canMention(
        playlistId: 'L',
        type: ContentType.vod,
        categoryId: 'c-libre',
        title: 'Película de ejemplo',
            hasCover: true);
    expect(puede(), isTrue);
    bloqueada = true;
    expect(puede(), isFalse);
  });

  test('una categoría vacía no es pública', () {
    final p = AlmaPrivacy(HomeFilter.debug(),
        appLocked: () => false, incognito: () => false);
    expect(
        p.canMention(
            playlistId: 'L',
            type: ContentType.vod,
            categoryId: '',
            title: 'Ejemplo',
            hasCover: true),
        isFalse);
  });

  test('sin categoría conocida no se nombra', () {
    final p = AlmaPrivacy(HomeFilter.debug(),
        appLocked: () => false, incognito: () => false);
    expect(
        p.canMention(
            playlistId: 'L',
            type: ContentType.series,
            categoryId: null,
            title: 'Serie de ejemplo',
            hasCover: true),
        isFalse);
  });

  test('la misma categoría de adultos en otra lista u otro tipo no contagia',
      () {
    final p = AlmaPrivacy(
        HomeFilter.debug(adult: {'L|vod|c-adultos'}),
        appLocked: () => false,
        incognito: () => false);
    bool puede(String lista, ContentType tipo) => p.canMention(
        playlistId: lista,
        type: tipo,
        categoryId: 'c-adultos',
        title: 'Ejemplo',
            hasCover: true);
    expect(puede('L', ContentType.vod), isFalse);
    expect(puede('L', ContentType.series), isTrue);
    expect(puede('OTRA', ContentType.vod), isTrue);
  });

  test('por defecto mira AppLock y el incógnito reales', () {
    // Sin inyectar nada: ni bloqueada ni en incógnito en una prueba limpia.
    final p = AlmaPrivacy(HomeFilter.debug());
    expect(p.silent, isFalse);
  });
}
