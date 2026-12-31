import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/epg/epg_matcher.dart';
import 'package:rensi_iptv/services/epg/epg_models.dart';

EpgGuideChannel _g(int row, String id, String name, [int order = 0]) =>
    EpgGuideChannel(rowId: row, guideId: id, name: name, order: order);

EpgChannelRef _c(String name, [String guideId = '']) =>
    EpgChannelRef(id: name, key: name, name: name, guideId: guideId);

void main() {
  test('normaliza país, calidad, tildes y adornos', () {
    String core(String s) => EpgMatcher.normalize(s).core;
    expect(core('PE: América TV HD'), 'americatv');
    expect(core('|ES| La 1 FHD'), 'la1');
    expect(core('[ES] La 1 ᴴᴰ'), 'la1');
    expect(core('ES - Teledeporte 1080p HEVC'), 'teledeporte');
    expect(core('PE| LATINA HD OP2'), 'latina');
    expect(core('Discovery +1'), 'discoveryplus1');
    expect(core('Canal+ Deportes'), 'canalplusdeportes');
    expect(core('4K TV'), '4ktv', reason: 'la primera palabra es el nombre');
    expect(core('Первый канал HD'), 'первыйканал');
    expect(EpgMatcher.normalize('PE: América TV').country, 'pe');
    expect(EpgMatcher.normalize('americatv.pe').country, 'pe');
    expect(EpgMatcher.normalize('ESP | Cuatro').country, 'es');
    expect(EpgMatcher.normalize('TNT: Series').country, '',
        reason: 'no es un país');
  });

  final guide = [
    _g(1, 'La1.es', 'La 1'),
    _g(2, 'Discovery.es', 'Discovery Channel'),
    _g(3, 'Discovery.pe', 'Discovery Channel'),
    _g(4, 'americatv.pe', 'América Televisión'),
    _g(5, 'la1.es', 'La 1', 1),
    _g(6, 'discovery1.es', 'Discovery Channel +1'),
    _g(7, 'canal5.mx', 'Canal 5'),
  ];
  final m = EpgMatcher(guide);
  int? row(EpgChannelRef c, {String? manual}) =>
      m.candidates(c, manual: manual).firstOrNull?.$1.rowId;

  test('el identificador manda, sin distinguir mayúsculas', () {
    expect(row(_c('Lo que sea', 'LA1.ES')), 1);
    expect(m.candidates(_c('x', 'La1.es')).map((e) => e.$1.rowId), [1, 5],
        reason: 'primero la fuente más prioritaria');
  });

  test('por nombre, el del mismo país', () {
    expect(row(_c('PE: Discovery Channel HD')), 3);
    expect(row(_c('ES: Discovery Channel HD')), 2);
    expect(row(_c('ES: Discovery Channel +1')), 6);
    expect(row(_c('MX: Discovery Channel')), isNull,
        reason: 'mejor sin guía que con la de otro país');
  });

  test('las palabras de relleno solo se quitan si no hay duda', () {
    expect(row(_c('PE: AMERICA TV HD')), 4);
    expect(row(_c('Discovery')), isNotNull);
    expect(row(_c('5')), isNull);
  });

  test('la asignación a mano gana, y vacía significa sin guía', () {
    expect(row(_c('La 1', 'La1.es'), manual: 'canal5.mx'), 7);
    expect(row(_c('La 1', 'La1.es'), manual: ''), isNull);
  });
}
