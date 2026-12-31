import 'package:flutter/material.dart';
import 'package:rensi_iptv/utils/provider_title.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/catalog_repository.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/discovery/discovery_labels.dart';
import 'package:rensi_iptv/services/discovery/discovery_service.dart';

import 'discovery_actions.dart';

/// Tarjeta de «Siguiente por ver». Suelta, para los Inicios que montan sus
/// propias filas.
class UpNextCard extends StatelessWidget {
  const UpNextCard({
    super.key,
    required this.item,
    this.focusNode,
    this.width,
    this.actions,
    this.reveal = const RensiReveal.minimal(),
  });
  final UpNextItem item;
  final FocusNode? focusNode;
  final double? width;
  final DiscoveryActions? actions;
  final RensiReveal reveal;

  @override
  Widget build(BuildContext context) {
    final a = actions ?? DiscoveryActions();
    return RensiLandscapeCard(
      title: catalogTitle(item.version.name, item.title),
      subtitle: DiscoveryLabels.upNext(context.loc, item),
      imageUrl: item.image,
      badge: item.version.label,
      isNew: item.isNew,
      progress: item.kind == UpNextAction.resume ? item.progress : null,
      width: width,
      focusNode: focusNode,
      reveal: reveal,
      onPressed: () => a.openUpNext(context, item),
      onLongPress: () => a.upNextMenu(context, item),
    );
  }
}

/// Tarjeta de «Nuevos episodios».
class NewEpisodesCard extends StatelessWidget {
  const NewEpisodesCard({
    super.key,
    required this.item,
    this.focusNode,
    this.width,
    this.actions,
    this.reveal = const RensiReveal.minimal(),
  });
  final NewEpisodesItem item;
  final FocusNode? focusNode;
  final double? width;
  final DiscoveryActions? actions;
  final RensiReveal reveal;

  @override
  Widget build(BuildContext context) {
    final a = actions ?? DiscoveryActions();
    return RensiLandscapeCard(
      title: catalogTitle(item.version.name, item.title),
      subtitle: DiscoveryLabels.newEpisodes(context.loc, item),
      imageUrl: item.image,
      isNew: item.episodes.isNotEmpty,
      width: width,
      focusNode: focusNode,
      reveal: reveal,
      onPressed: () => a.openNew(context, item),
      onLongPress: () => a.newMenu(context, item),
    );
  }
}

/// Carátula de un título del catálogo («Porque viste…», similares y saga).
class DiscoveryPosterCard extends StatelessWidget {
  const DiscoveryPosterCard({
    super.key,
    required this.entry,
    required this.series,
    this.focusNode,
    this.width,
    this.actions,
    this.reveal = const RensiReveal.minimal(),
  });
  final CatalogEntry entry;
  final bool series;
  final FocusNode? focusNode;
  final double? width;
  final DiscoveryActions? actions;
  final RensiReveal reveal;

  @override
  Widget build(BuildContext context) => RensiPosterCard(
        title: entry.title,
        imageUrl: entry.image,
        watched: entry.watched,
        favorite: entry.favorite,
        progress: entry.progress,
        width: width,
        focusNode: focusNode,
        reveal: reveal,
        onPressed: () => (actions ?? DiscoveryActions())
            .openEntry(context, entry, series: series),
      );
}

/// «Siguiente por ver» lista para poner en una columna. Sin contenido no ocupa.
class UpNextRail extends StatelessWidget {
  const UpNextRail({
    super.key,
    this.service,
    this.besideContinueWatching = true,
  });
  final DiscoveryService? service;

  /// «Seguir viendo» está a la vista en la misma pantalla.
  final bool besideContinueWatching;

  @override
  Widget build(BuildContext context) {
    final s = service ?? DiscoveryService.instance;
    final actions = DiscoveryActions(service: s);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final items =
            s.upNextRow(besideContinueWatching: besideContinueWatching);
        if (items.isEmpty) return const SizedBox.shrink();
        return _Gap(
          RensiCarousel.landscape(
            id: 'descubrir:siguiente',
            title: context.loc.dsc_up_next,
            itemCount: items.length,
            itemId: (i) => items[i].id,
            itemBuilder: (context, i) =>
                UpNextCard(item: items[i], actions: actions),
          ),
        );
      },
    );
  }
}

/// «Nuevos episodios». En el móvil ofrece activar los avisos, una sola vez.
class NewEpisodesRail extends StatelessWidget {
  const NewEpisodesRail({super.key, this.service});
  final DiscoveryService? service;

  @override
  Widget build(BuildContext context) {
    final s = service ?? DiscoveryService.instance;
    final actions = DiscoveryActions(service: s);
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) {
        final items = s.newEpisodes;
        if (items.isEmpty) return const SizedBox.shrink();
        final offer = s.canOfferNotifications;
        return _Gap(Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (offer)
              RensiSectionTitle(
                title: context.loc.dsc_new_episodes,
                actionLabel: context.loc.dsc_notify_offer,
                onAction: () => actions.enableNotifications(context),
              ),
            RensiCarousel.landscape(
              id: 'descubrir:nuevos',
              title: offer ? null : context.loc.dsc_new_episodes,
              itemCount: items.length,
              itemId: (i) => items[i].id,
              itemBuilder: (context, i) => NewEpisodesCard(
                  item: items[i], actions: actions),
            ),
          ],
        ));
      },
    );
  }
}

/// «Porque viste…», hasta dos filas. Se prepara al construirse, o sea, cuando el
/// desplazamiento llega hasta ella si está en una lista perezosa.
class BecauseRails extends StatefulWidget {
  const BecauseRails({super.key, this.service});
  final DiscoveryService? service;

  @override
  State<BecauseRails> createState() => _BecauseRailsState();
}

class _BecauseRailsState extends State<BecauseRails> {
  late final DiscoveryService _s = widget.service ?? DiscoveryService.instance;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.localeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) => _s.loadBecause(locale));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _s,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final r in _s.because)
              _Gap(DiscoveryPosterRail(
                id: 'descubrir:porque:${r.id}',
                title: context.loc.dsc_because(r.seed),
                items: r.items,
                series: r.id.startsWith('s:'),
                service: _s,
              )),
          ],
        ),
      );
}

class DiscoveryPosterRail extends StatelessWidget {
  const DiscoveryPosterRail({
    super.key,
    required this.id,
    required this.title,
    required this.items,
    required this.series,
    this.trailing,
    this.service,
  });
  final String id, title;
  final List<CatalogEntry> items;
  final bool series;
  final String? trailing;
  final DiscoveryService? service;

  @override
  Widget build(BuildContext context) {
    final actions = DiscoveryActions(service: service);
    return RensiCarousel.posters(
      id: id,
      title: title,
      titleTrailing: trailing,
      itemCount: items.length,
      itemId: (i) => items[i].key,
      itemBuilder: (context, i) => DiscoveryPosterCard(
          entry: items[i], series: series, actions: actions),
    );
  }
}

/// «Saga» y «Similares en tu biblioteca» de una ficha.
///
/// Con [initial] (lo que la ficha ya cargó) no pide nada. Mientras carga, y si no
/// hay nada, enseña [fallback]: los afines por categoría de la ficha. No reserva
/// hueco: va debajo de todo, y así nada se mueve bajo el foco.
class RelatedRails extends StatefulWidget {
  const RelatedRails({
    super.key,
    required this.id,
    required this.series,
    this.playlistId,
    this.tmdbId,
    this.initial,
    this.fallback,
    this.service,
  });
  final String id;
  final bool series;

  /// Por defecto, la lista activa.
  final String? playlistId;
  final int? tmdbId;
  final RelatedTitles? initial;
  final Widget? fallback;
  final DiscoveryService? service;

  @override
  State<RelatedRails> createState() => _RelatedRailsState();
}

class _RelatedRailsState extends State<RelatedRails> {
  late final DiscoveryService _s = widget.service ?? DiscoveryService.instance;
  RelatedTitles? _data;
  Locale? _locale;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.localeOf(context);
    if (locale == _locale) return;
    _locale = locale;
    _load();
  }

  @override
  void didUpdateWidget(RelatedRails old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id ||
        old.tmdbId != widget.tmdbId ||
        old.initial != widget.initial) {
      _load();
    }
  }

  Future<void> _load() async {
    _data = widget.initial;
    if (_data != null) return;
    final playlist = widget.playlistId ?? AppState.currentPlaylist?.id;
    if (playlist == null) return;
    final id = widget.id;
    final r = await _s.relatedTo(
      playlistId: playlist,
      id: id,
      series: widget.series,
      locale: _locale!,
      tmdbId: widget.tmdbId,
    );
    if (mounted && id == widget.id) setState(() => _data = r);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data ?? RelatedTitles.none;
    final l = context.loc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (d.saga.isNotEmpty)
          _Gap(DiscoveryPosterRail(
            id: 'descubrir:${widget.id}:saga',
            title: d.sagaName ?? l.dsc_saga,
            trailing: l.dsc_saga_count(d.saga.length + 1, d.sagaTotal),
            items: d.saga,
            series: false,
            service: _s,
          )),
        if (d.similar.isNotEmpty)
          _Gap(DiscoveryPosterRail(
            id: 'descubrir:${widget.id}:similares',
            title: l.dsc_similar,
            items: d.similar,
            series: widget.series,
            service: _s,
          ))
        else if (widget.fallback case final Widget f)
          f,
      ],
    );
  }
}

class _Gap extends StatelessWidget {
  const _Gap(this.child);
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: RensiMetrics.of(context).sectionGap),
        child: child,
      );
}
