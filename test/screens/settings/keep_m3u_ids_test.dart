import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/screens/settings/settings_actions.dart';

/// Al cambiar la clave de una lista M3U cambian todas sus direcciones: qué
/// elemento conserva su id, y con él sus favoritos e historial.
void main() {
  M3uItem item(String id, String? name, String url, {String? group}) => M3uItem(
        id: id,
        playlistId: 'p',
        url: url,
        contentType: ContentType.liveStream,
        name: name,
        groupTitle: group,
      );
  String a(Object file) => 'http://h.example/live/uno/clave1/$file';
  String b(Object file) => 'http://h.example/live/uno/clave2/$file';

  List<String> keep(List<M3uItem> before, List<M3uItem> now) => [
        for (final i
            in keepM3uItemIds(oldItems: before, newItems: now, byName: true))
          i.id,
      ];

  test('títulos repetidos: los distingue el número, aunque cambie el orden',
      () {
    expect(
      keep([
        item('o1', 'Uno', a('10.ts'), group: 'TV'),
        item('o2', 'Uno', a('11.ts'), group: 'TV'),
      ], [
        item('n1', 'Uno', b('11.ts'), group: 'TV'),
        item('n2', 'Uno', b('10.ts'), group: 'TV'),
        item('n3', 'Uno', b('12.ts'), group: 'TV'),
      ]),
      ['o2', 'o1', 'n3'],
    );
  });

  test('renombrado: mismo número en el mismo servidor, no en otro', () {
    final before = [item('o1', 'Uno', a('10.ts'))];
    expect(keep(before, [item('n1', 'Uno HD', b('10.ts'))]), ['o1']);
    expect(
        keep(before,
            [item('n1', 'Otra cosa', 'http://otro.example/u/c/10.ts')]),
        ['n1']);
  });

  test('sin número, los distingue el grupo y después la posición', () {
    expect(
      keep([
        item('o1', 'Uno', a('x?t=1'), group: 'España'),
        item('o2', 'Uno', a('x?t=2'), group: 'México'),
        item('o3', 'Dos', a('y?t=1'), group: 'España'),
        item('o4', 'Dos', a('y?t=2'), group: 'España'),
      ], [
        item('n2', 'Uno', b('x?t=8'), group: 'México'),
        item('n1', 'Uno', b('x?t=9'), group: 'España'),
        item('n3', 'Dos', b('y?t=8'), group: 'España'),
        item('n4', 'Dos', b('y?t=9'), group: 'España'),
      ]),
      ['o2', 'o1', 'o3', 'o4'],
    );
  });

  test('lo ambiguo se queda sin enlazar', () {
    // Ya no son los mismos: no se sabe cuál falta.
    expect(
      keep([
        item('o1', 'Uno', a('x?t=1'), group: 'TV'),
        item('o2', 'Uno', a('x?t=2'), group: 'TV'),
      ], [
        item('n1', 'Uno', b('x?t=8'), group: 'TV'),
      ]),
      ['n1'],
    );
    // Uno se reconoce por su número; el otro es nuevo.
    expect(
      keep([
        item('o1', 'Uno', a('10.ts'), group: 'TV'),
        item('o2', 'Uno', a('11.ts'), group: 'TV'),
      ], [
        item('n1', 'Uno', b('11.ts'), group: 'TV'),
        item('n2', 'Uno', b('12.ts'), group: 'TV'),
      ]),
      ['o2', 'n2'],
    );
  });

  test('ningún id se reparte dos veces', () {
    final before = [
      for (var i = 0; i < 6; i++)
        item('o$i', i.isEven ? 'Uno' : 'Dos', a('${i ~/ 2}.ts'), group: 'TV'),
    ];
    final now = [
      item('n0', 'Uno', a('0.ts'), group: 'TV'),
      item('n1', 'Uno', b('0.ts'), group: 'TV'),
      item('n2', 'Dos', b('2.ts')),
      item('n3', 'Tres', b('1.ts')),
      item('n4', null, b('2.ts')),
    ];
    final ids = keep(before, now);
    expect(ids.toSet(), hasLength(ids.length));
    expect(ids.first, 'o0');
  });
}
