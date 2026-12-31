import 'package:flutter_test/flutter_test.dart';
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
}
