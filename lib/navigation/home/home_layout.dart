import 'package:flutter/widgets.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';

/// Los bloques del Inicio que se pueden ordenar y esconder, en su orden de
/// fábrica.
enum HomeBlock {
  continueWatching('continue'),
  fromPhone('from_phone'),
  upNext('up_next'),
  newEpisodes('new_episodes'),
  myList('mylist'),
  group('group'),
  recentMovies('recent_movies'),
  recentSeries('recent_series'),
  because('because'),
  popular('popular'),
  categories('categories');

  const HomeBlock(this.id);

  /// Lo que se guarda en `home_rows`. No cambiar: está en copias de seguridad.
  final String id;

  String title(BuildContext context) => switch (this) {
        continueWatching => context.loc.continue_watching,
        fromPhone => context.loc.cst_sent_row,
        upNext => context.loc.dsc_up_next,
        newEpisodes => context.loc.dsc_new_episodes,
        because => context.loc.dsc_because('…'),
        myList => context.loc.nav_my_list,
        group => context.loc.grp_fila_title,
        recentMovies => context.loc.nav_home_recent_movies,
        recentSeries => context.loc.nav_home_recent_series,
        popular => context.loc.popular_section_title,
        categories => context.loc.cat_categories,
      };
}

/// Cómo quiere el usuario su Inicio.
@immutable
class HomeLayout {
  const HomeLayout(
      {this.order = HomeBlock.values,
      this.hidden = const {},
      this.strip = true});

  final List<HomeBlock> order;
  final Set<HomeBlock> hidden;

  /// Franja con los datos del título enfocado. Sin ella queda una línea.
  final bool strip;

  Iterable<HomeBlock> get visible => order.where((b) => !hidden.contains(b));

  /// Tolera lo que no conoce (copias de otra versión): un bloque que falta
  /// entra detrás del que le precede de fábrica, y uno desconocido se ignora.
  factory HomeLayout.decode(List<String> saved, {bool strip = true}) {
    final byId = {for (final b in HomeBlock.values) b.id: b};
    final order = <HomeBlock>[];
    final hidden = <HomeBlock>{};
    for (final raw in saved) {
      final off = raw.startsWith('-');
      final block = byId[off ? raw.substring(1) : raw];
      if (block == null || order.contains(block)) continue;
      order.add(block);
      if (off) hidden.add(block);
    }
    for (final b in HomeBlock.values) {
      if (order.contains(b)) continue;
      order.insert(
          b.index == 0 ? 0 : order.indexOf(HomeBlock.values[b.index - 1]) + 1,
          b);
    }
    return HomeLayout(order: order, hidden: hidden, strip: strip);
  }

  List<String> encode() =>
      [for (final b in order) hidden.contains(b) ? '-${b.id}' : b.id];

  static Future<HomeLayout> load() async => HomeLayout.decode(
        await UserPreferences.getHomeRows(),
        strip: await UserPreferences.getHomeContextStrip(),
      );

  Future<void> save() async {
    await UserPreferences.setHomeRows(encode());
    await UserPreferences.setHomeContextStrip(strip);
  }

  HomeLayout copyWith(
          {List<HomeBlock>? order, Set<HomeBlock>? hidden, bool? strip}) =>
      HomeLayout(
          order: order ?? this.order,
          hidden: hidden ?? this.hidden,
          strip: strip ?? this.strip);
}
