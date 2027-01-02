part of 'series_detail_screen.dart';

/// Ficha de serie en teléfono y tableta.
class _SeriesTouchView extends StatefulWidget {
  const _SeriesTouchView({super.key, required this.host});
  final _SeriesDetailScreenState host;

  @override
  State<_SeriesTouchView> createState() => _SeriesTouchViewState();
}

class _SeriesTouchViewState extends State<_SeriesTouchView> {
  final _scroll = ScrollController();
  final _seasonHeader = GlobalKey();

  _SeriesDetailScreenState get host => widget.host;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Desplaza la página hasta [e].
  void reveal(EpisodeView e) {
    final box = _seasonHeader.currentContext?.findRenderObject();
    final i = host.episodes.indexWhere((x) => x.id == e.id);
    if (box == null || i < 0 || !_scroll.hasClients) return;
    final top = RenderAbstractViewport.of(box).getOffsetToReveal(box, 0).offset;
    final p = _scroll.position;
    p.jumpTo(
      (top + i * _EpisodeTile.heightOf(context)).clamp(
        p.minScrollExtent,
        p.maxScrollExtent,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final episodes = host.episodes;
    final progress = host.progress();
    final alma = host.alma;

    Widget padded(Widget child) => SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: m.marginH),
        child: child,
      ),
    );

    return DetailTouchScaffold(
      title: host.name,
      backdrop: host.backdrop,
      poster: host.poster,
      scroll: _scroll,
      bottom: host.failed || (!host.loading && episodes.isEmpty)
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (progress != null) ...[progress, const SizedBox(height: 10)],
                Row(
                  children: [
                    Expanded(
                      child: detailAlmaHint(
                        alma,
                        RensiButton.primary(
                          key: const ValueKey('f:ficha:reproducir'),
                          icon: RensiIcons.play,
                          label: host.primaryLabel,
                          loading: host.loading,
                          expand: true,
                          onPressed: host.playUpNext,
                        ),
                      ),
                    ),
                    if (canCastFrom(context)) ...[
                      const SizedBox(width: 8),
                      DetailCastButton(
                        onPressed: host.upNext == null
                            ? null
                            : () => host.sendToTv(host.upNext!.episode),
                      ),
                    ],
                  ],
                ),
                DetailAlmaLine(
                  alma,
                  onReturn: host.refreshAlma,
                  center: true,
                  padding: const EdgeInsets.only(top: 6),
                ),
              ],
            ),
      header: [
        Text(
          loc.fic_series_kicker.toUpperCase(),
          style: t.caption.weight(700).copyWith(color: c.accentText),
        ),
        const SizedBox(height: 4),
        Text(
          host.name,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: t.display,
        ),
        const SizedBox(height: 10),
        DetailMetaLine(rating: host.rating, texts: host.metaTexts()),
      ],
      slivers: [
        padded(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  DetailTouchAction(
                    key: const ValueKey('f:ficha:mi-lista'),
                    icon: host.favorite
                        ? RensiIcons.myListOn
                        : RensiIcons.myList,
                    label: host.favorite ? loc.fic_in_my_list : loc.fic_my_list,
                    selected: host.favorite,
                    onPressed: host.toggleFavorite,
                  ),
                  DetailTouchAction(
                      key: const ValueKey('f:ficha:trailer'),
                      icon: RensiIcons.trailer,
                      label: loc.trailer,
                      onPressed: host.openTrailer,
                    ),
                  if (host.showGoto)
                    DetailTouchAction(
                      key: const ValueKey('f:ficha:ir'),
                      icon: DetailIcons.goto,
                      label: loc.fic_goto_episode,
                      onPressed: host.openGoto,
                    ),
                  DetailTouchAction(
                    key: const ValueKey('f:ficha:mas'),
                    icon: RensiIcons.more,
                    label: loc.fic_more,
                    onPressed: host.openMore,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DetailSynopsis(
                text: host.plot,
                maxLines: 3,
                style: t.bodyLarge,
                loading: host.loading || host.enriching,
                onOpen: host.openInfo,
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
        if (host.loading)
          const SliverToBoxAdapter(
            child: SizedBox(height: 420, child: _SeriesSkeleton()),
          )
        else if (host.failed)
          SliverToBoxAdapter(
            child: RensiStateView.error(
              title: loc.fic_error_title,
              message: loc.fic_error_body,
              actionLabel: loc.fic_retry,
              onAction: host.load,
            ),
          )
        else if (episodes.isEmpty)
          SliverToBoxAdapter(
            child: RensiStateView.empty(
              title: loc.fic_empty_title,
              message: loc.fic_empty_body,
              actionLabel: loc.fic_retry,
              onAction: host.load,
            ),
          )
        else ...[
          SliverToBoxAdapter(key: _seasonHeader, child: _seasonBar(context)),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: m.marginH - 8),
            sliver: SliverFixedExtentList.builder(
              itemExtent: _EpisodeTile.heightOf(context),
              itemCount: episodes.length,
              itemBuilder: (context, i) => _EpisodeTile(
                key: ValueKey('f:ficha:episodio:${episodes[i].id}'),
                host: host,
                episode: episodes[i],
              ),
            ),
          ),
          SliverToBoxAdapter(child: SizedBox(height: m.sectionGap)),
        ],
        if (host.versions.isNotEmpty)
          SliverToBoxAdapter(
            child: DetailVersionsSection(
              items: host.versions,
              onOpen: host.openSimilar,
            ),
          ),
        if (host.credits.isNotEmpty)
          SliverToBoxAdapter(
            child: DetailCastSection(
              credits: host.credits,
              onActor: host.openActor,
            ),
          ),
        if (host.similar.isNotEmpty || !host.related.isEmpty)
          SliverToBoxAdapter(
            child: RelatedRails(
              id: host.widget.contentItem.id,
              series: true,
              initial: host.related,
              fallback: host.similar.isEmpty
                  ? null
                  : DetailSimilarSection(
                      ownerId: host.widget.contentItem.id,
                      title: loc.fic_similar,
                      items: host.similar,
                      onOpen: host.openSimilar,
                    ),
            ),
          ),
      ],
    );
  }

  /// Hasta seis temporadas, chips a la vista; más, un botón que abre la lista.
  Widget _seasonBar(BuildContext context) {
    final m = RensiMetrics.of(context);
    final loc = context.loc;
    final seasons = host.detail!.seasons;
    final current = host.seasonView(host.season)!;
    final chips = seasons.length > 1 && seasons.length <= 6;
    return Padding(
      padding: EdgeInsets.fromLTRB(m.marginH, 4, m.marginH - 8, 8),
      child: Row(
        children: [
          Expanded(
            child: chips
                ? SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final s in seasons)
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 8),
                            child: RensiButton(
                              key: ValueKey('f:ficha:temporada:${s.number}'),
                              label: host.seasonName(s.number),
                              selected: s.number == host.season,
                              onPressed: () => host.selectSeason(s.number),
                              onLongPress: () => host.openSeasonMenu(s),
                            ),
                          ),
                      ],
                    ),
                  )
                : seasons.length == 1
                ? Text(
                    host.seasonName(current.number),
                    style: RensiType.of(context).heading,
                  )
                : Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: RensiButton(
                      key: const ValueKey('f:ficha:temporadas'),
                      label: host.seasonName(current.number),
                      trailingIcon: RensiIcons.chevronDown,
                      onPressed: _chooseSeason,
                    ),
                  ),
          ),
          IconButton(
            key: const ValueKey('f:ficha:temporada-mas'),
            tooltip: loc.fic_season_actions,
            icon: const Icon(DetailIcons.moreVertical),
            color: RensiColors.of(context).text2,
            onPressed: () => host.openSeasonMenu(current),
          ),
        ],
      ),
    );
  }

  Future<void> _chooseSeason() async {
    final n = await remoteNavigable(context, () => showRensiChoice<int>(
      context,
      title: host.name,
      current: host.season!,
      options: [
        for (final s in host.detail!.seasons)
          (s.number, host.seasonName(s.number)),
      ],
    ));
    if (n != null && mounted) host.selectSeason(n);
  }
}
