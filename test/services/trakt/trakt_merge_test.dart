import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/trakt/trakt_match.dart';
import 'package:rensi_iptv/services/trakt/trakt_merge.dart';

void main() {
  final t0 = DateTime(2026, 6, 1, 20);
  DateTime day(int d) => t0.add(Duration(days: d));
  TraktLocalState local(double f, int d) => TraktLocalState(
        position: const Duration(minutes: 100) * f,
        total: const Duration(minutes: 100),
        at: day(d),
      );
  TraktRemoteState seen(int d) => TraktRemoteState(watchedAt: day(d));
  TraktRemoteState at(double p, int d, {int? seen}) => TraktRemoteState(
        progress: p,
        pausedAt: day(d),
        watchedAt: seen == null ? null : day(seen),
      );
  const nothing = TraktRemoteState();

  final table = <(String, TraktLocalState?, TraktRemoteState, TraktMergeAction)>[
    ('nada en ningún lado', null, nothing, TraktMergeAction.none),
    ('visto solo en Trakt', null, seen(1), TraktMergeAction.applyWatched),
    ('a medias solo en Trakt', null, at(.4, 1), TraktMergeAction.applyPosition),
    ('Trakt: visto y luego a medias', null, at(.4, 5, seen: 1),
        TraktMergeAction.applyPosition),
    ('Trakt: a medias y luego visto', null, at(.4, 1, seen: 5),
        TraktMergeAction.applyWatched),
    ('visto solo aquí', local(.97, 1), nothing, TraktMergeAction.uploadWatched),
    ('visto en ambos', local(.97, 1), seen(3), TraktMergeAction.none),
    ('visto aquí; Trakt a medias, sin visto: no se pierde', local(.97, 1),
        at(.4, 5), TraktMergeAction.uploadWatched),
    ('visto en ambos y se vuelve a ver fuera', local(.97, 1), at(.4, 5, seen: 1),
        TraktMergeAction.applyPosition),
    ('a medias solo aquí', local(.4, 1), nothing,
        TraktMergeAction.uploadPosition),
    ('a medias aquí, visto después fuera', local(.4, 1), seen(3),
        TraktMergeAction.applyWatched),
    ('visto fuera, se vuelve a ver aquí', local(.4, 5), seen(3),
        TraktMergeAction.uploadPosition),
    ('posición más reciente fuera', local(.4, 1), at(.2, 3),
        TraktMergeAction.applyPosition),
    ('posición más reciente aquí', local(.4, 3), at(.8, 1),
        TraktMergeAction.uploadPosition),
    ('misma fecha: gana la más avanzada (Trakt)', local(.4, 1), at(.6, 1),
        TraktMergeAction.applyPosition),
    ('misma fecha: gana la más avanzada (aquí)', local(.6, 1), at(.4, 1),
        TraktMergeAction.uploadPosition),
    ('misma posición, otra fecha', local(.4, 1), at(.405, 3),
        TraktMergeAction.none),
    ('abierto sin querer no pisa la posición', local(.001, 9), at(.5, 1),
        TraktMergeAction.applyPosition),
  ];
  for (final (name, l, r, want) in table) {
    test('fusión: $name', () => expect(mergeTraktTitle(l, r), want));
  }

  group('deseos a tres bandas', () {
    TraktWishMerge m(Set<String> b, Set<String> l, Set<String> r) =>
        mergeTraktWishlist(base: b, local: l, remote: r);

    test('primera vez: unión', () {
      final x = m({}, {'a'}, {'b'});
      expect(x.addLocal, {'b'});
      expect(x.addRemote, {'a'});
      expect(x.removeLocal, isEmpty);
      expect(x.removeRemote, isEmpty);
    });

    test('un borrado viaja en cada sentido', () {
      final x = m({'a', 'b', 'c'}, {'a', 'b'}, {'b', 'c'});
      expect(x.removeRemote, {'c'});
      expect(x.removeLocal, {'a'});
      expect(x.addLocal, isEmpty);
      expect(x.addRemote, isEmpty);
    });

    test('un vaciado repentino no borra nada: se recupera', () {
      final all = {for (var i = 0; i < 20; i++) '$i'};
      expect(m(all, {}, all).removeRemote, isEmpty);
      expect(m(all, {}, all).addLocal, all);
      expect(m(all, all, {}).removeLocal, isEmpty);
    });
  });

  group('títulos', () {
    test('año y limpieza', () {
      expect(TraktMatch.yearOf('Dune (2021) 4K'), 2021);
      expect(TraktMatch.yearOf('Dune 2021'), 2021);
      expect(TraktMatch.yearOf('1917'), isNull);
      expect(TraktMatch.clean('ES| El Camión 1080p LATINO (2010).mkv'),
          'El Camión');
      expect(TraktMatch.clean('IT: Capítulo dos'), 'IT: Capítulo dos');
      expect(TraktMatch.normalize('El Camión: Ñandú & Cía'),
          'el camion nandu and cia');
    });

    test('año exacto y similitud de 0,9', () {
      bool same(String l, String t, int? y) => TraktMatch.isSame(l, t, y);
      expect(same('Forest Gump (1994)', 'Forrest Gump', 1994), isTrue);
      expect(same('Forrest Gump (1995)', 'Forrest Gump', 1994), isFalse);
      expect(same('Forrest Gump', 'Forrest Gump', 1994), isFalse);
      expect(same('Halloween Kills (2021)', 'Halloween', 2021), isFalse);
      expect(same('Начало (2010)', 'Начало', 2010), isTrue);
    });
  });
}
