import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/database/title_cleaner.dart';
import 'package:rensi_iptv/utils/provider_title.dart';

void main() {
  test('las marcas del proveedor salen del título y pasan a insignias', () {
    for (final (raw, title, year, badges) in [
      ('La Película [60 FPS] (2013)', 'La Película', 2013, ['60 FPS']),
      ('Otra Cosa (DUAL) (2025)', 'Otra Cosa', 2025, ['DUAL']),
      ('Una Serie [LAT]', 'Una Serie', null, ['LATINO']),
      ('Primer Ejemplo [ENG] (2020)', 'Primer Ejemplo', 2020, ['ENG']),
      ('Excavadora [IMAX] (DUAL)', 'Excavadora', null, ['IMAX', 'DUAL']),
      ('Ratón [DCPRIP] (2026)', 'Ratón', 2026, ['HD']),
      ('★ Estreno ★', 'Estreno', null, <String>[]),
      // Lo que forma parte del título se queda.
      ('WALL★E', 'WALL★E', null, <String>[]),
      ('(500) días juntos', '(500) días juntos', null, <String>[]),
      ('Verano 1993', 'Verano 1993', null, <String>[]),
      ('Ovnis: La Película', 'Ovnis: La Película', null, <String>[]),
    ]) {
      final p = providerTitle(raw);
      expect((p.title, p.year), (title, year), reason: raw);
      expect(p.badges, badges, reason: raw);
    }
    expect(cardBadge('X (DUAL) [60 FPS]'), '60 FPS');
    expect(cardBadge('X (DUAL)'), isNull);
  });

  test('lo que es parte del nombre no se corta', () {
    for (final (raw, title) in [
      ('WWE | RAW', 'WWE | RAW'),
      ('THE DUAL', 'THE DUAL'),
      ('LA ESP', 'LA ESP'),
      ('THE DUAL 4K', 'THE DUAL'),
      for (final origin in [
        'NF', 'AMZ', 'NETFLIX', 'EXYU', 'EX-YU', 'ALB', 'PK', 'SC', 'KU', //
        'SO', 'PH', 'AFR',
      ])
        ('$origin | Una Serie', 'Una Serie'),
      ('EL ULTIMO SUB', 'EL ULTIMO SUB'),
      ('ES| X', 'ES| X'), // quedaría una letra
      ('ES| Una Película', 'Una Película'),
      ('|AR| Una Película', 'Una Película'),
      ('Una Película SUB', 'Una Película'),
      ('UNA PELICULA 4K SUB', 'UNA PELICULA'),
      ('UNA PELICULA SUB 4K', 'UNA PELICULA'),
    ]) {
      expect(providerTitle(raw).title, title, reason: raw);
    }
    for (final (raw, name) in [
      ('#1 HITS', '#1 HITS'),
      ('-18', '-18'),
      ('VOD-1', 'VOD-1'),
      ('WWE | RAW', 'WWE · RAW'),
    ]) {
      expect(cleanGroupName(raw), name, reason: raw);
    }
  });

  test('el limpiador no deja dos grupos con el mismo rótulo', () {
    expect(groupLabels(['★VOD-ACCION★', 'ACCION', '★VOD-TERROR★']),
        ['★VOD-ACCION★', 'ACCION', 'TERROR']);
    expect(groupLabels(['ACCION', '⭐Accion⭐']), ['ACCION', '⭐Accion⭐']);
    // Idénticos ya en el proveedor.
    expect(groupLabels(['CINE', 'CINE']), ['CINE', 'CINE · 2']);
    expect(groupLabels(const []), isEmpty);
  });

  test('nombres de grupo sin estrellas ni prefijos, pero con su país', () {
    for (final (raw, clean) in [
      ('★VOD-CINE-CLUB★', 'CINE-CLUB'),
      ('★VOD-120-FPS★', '120 FPS'),
      ('★VOD-NOCHE DE CINE★', 'NOCHE DE CINE'),
      ('★VOD-1984★', '1984'),
      ('★★EJEMPLO★★', 'EJEMPLO'),
      ('⭐GRUPO UNO ⭐', 'GRUPO UNO'),
      ('ES┃DEPORTES', 'ES · DEPORTES'),
      ('|MX| CINE', 'MX · CINE'),
      ('SERIES-AVENTURA', 'SERIES · AVENTURA'),
      ('SERIES', 'SERIES'),
      ('VOD', 'VOD'),
      ('EX-YU', 'EX-YU'),
      ('### Kids ###', 'Kids'),
      ('+18', '+18'),
      ('★★★', '★★★'),
      ('', ''),
    ]) {
      expect(cleanGroupName(raw), clean, reason: raw);
      expect(cleanGroupName(clean), clean, reason: 'dos veces: $raw');
    }
  });

  test('la estrella final se va también delante del año y de las marcas', () {
    for (final (raw, title) in [
      ('★ Una Obra ★ (1984)', 'Una Obra'),
      ('Una Obra ★ LATINO HDTS (1984)', 'Una Obra'),
      ('Una Obra ★ [60 FPS]', 'Una Obra'),
      ('Una Obra ★ 60 FPS', 'Una Obra'),
      ('WALL★E (2008)', 'WALL★E'),
      ('★★★ (1984)', '★★★ (1984)'),
    ]) {
      expect(cleanProviderTitle(raw), title, reason: raw);
    }
  });

  test('lo que se pregunta a TMDb no cambia con lo que se enseña', () {
    for (final (raw, asked) in [
      ('★ Una Obra ★ (1984)', 'Una Obra ★'),
      ('Una Obra ★ LATINO HDTS', 'Una Obra ★'),
      ('NF | Una Obra (1984)', 'Una Obra'),
      ('WWE | RAW', 'WWE | RAW'),
      ('Una Obra LATINO HDTS (1984)', 'Una Obra'),
    ]) {
      expect(searchTitle(raw), asked, reason: raw);
    }
  });

  test('el catálogo no corta el nombre de una competición', () {
    String shown(String raw) =>
        catalogTitle(raw, deriveKeys(CatalogRaw(name: raw)).title);
    for (final (raw, title) in [
      ('WWE | RAW', 'WWE | RAW'),
      ('WWE | RAW [60 FPS] (2019)', 'WWE | RAW'),
      ('★ UFC | 300 HD', 'UFC | 300'),
      ('NF | Una Obra', 'Una Obra'),
      ('XYZ | Una Obra', 'Una Obra'),
    ]) {
      expect(shown(raw), title, reason: raw);
    }
    // La columna, que es la que ordena y la que sale hacia fuera, no cambia.
    expect(deriveKeys(const CatalogRaw(name: 'WWE | RAW')).title, 'RAW');
  });

  test('una copia de cine lleva la misma insignia en todas partes', () {
    for (final (raw, badge) in [
      ('Una Obra LATINO HDTS (1982)', 'HDTS'),
      ('Una Obra 4K HDTS', 'HDTS'),
      ('Una Obra HDCAM', 'CAM'),
      ('Una Obra (CAM)', 'CAM'),
    ]) {
      final stored = deriveKeys(CatalogRaw(name: raw)).quality;
      expect(stored, 'CAM', reason: raw);
      expect(cardBadge(raw), badge, reason: raw);
      expect(qualityLabel(raw, stored), badge, reason: raw);
      expect(cleanProviderTitle(raw), 'Una Obra', reason: raw);
    }
    expect(qualityLabel('Una Obra', 'CAM'), 'CAM');
    expect(qualityLabel('Una Obra 4K', '4K'), '4K');
    expect(qualityLabel('Una Obra', null), isNull);
  });

  test('el género no enseña la plataforma', () {
    for (final (raw, shown) in [
      ('AMZN | Series', null),
      ('NF | Drama', 'Drama'),
      ('AMZN | Series, Comedia', 'Comedia'),
      ('Acción, Aventura', 'Acción, Aventura'),
      ('Action | Comedy', 'Action | Comedy'),
      ('Series', 'Series'),
      (' ', null),
      (null, null),
    ]) {
      expect(cleanGenre(raw), shown, reason: raw);
    }
  });
}
