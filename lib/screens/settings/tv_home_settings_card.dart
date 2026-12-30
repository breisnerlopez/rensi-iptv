import 'package:flutter/material.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_settings.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/tv_home_service.dart';
import 'package:rensi_iptv/widgets/section_title_widget.dart';

/// Settings → "Pantalla de inicio de Google TV": which rows Rensi publishes on
/// the TV home screen and whether unfinished titles feed "Seguir viendo".
///
/// Renders nothing on devices without a TV home screen (phones, old TVs), so
/// the host can include it unconditionally. Each switch saves and republishes
/// at once; the subtitle shows what the launcher actually holds afterwards.
class TvHomeSettingsCard extends StatefulWidget {
  const TvHomeSettingsCard({super.key});

  @override
  State<TvHomeSettingsCard> createState() => _TvHomeSettingsCardState();
}

class _TvHomeSettingsCardState extends State<TvHomeSettingsCard> {
  bool _supported = false;
  bool _movies = true, _series = true, _live = true, _watchNext = true;
  Map<String, int> _published = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final supported = await TvHomeService.instance.isSupported();
    if (!supported) return;
    final movies = await UserPreferences.getTvHomePublishMovies();
    final series = await UserPreferences.getTvHomePublishSeries();
    final live = await UserPreferences.getTvHomePublishLive();
    final watchNext = await UserPreferences.getTvHomeWatchNext();
    final published = await _readStatus();
    if (!mounted) return;
    setState(() {
      _supported = true;
      _movies = movies;
      _series = series;
      _live = live;
      _watchNext = watchNext;
      _published = published;
    });
  }

  Future<Map<String, int>> _readStatus() async {
    final status = await TvHomeService.instance.status();
    final channels = (status['channels'] as Map?) ?? const {};
    return {
      for (final e in channels.entries) '${e.key}': (e.value as num).toInt(),
      'watchNext': (status['watchNext'] as num?)?.toInt() ?? 0,
    };
  }

  Future<void> _set(Future<void> Function(bool) save, bool value,
      void Function() apply) async {
    // Row titles follow the app language (read before the first await).
    final loc = context.loc;
    setState(apply);
    await save(value);
    TvHomeService.instance.rowTitle = (row) => switch (row) {
          TvHomeRow.movies => loc.tv_home_row_movies,
          TvHomeRow.series => loc.tv_home_row_series,
          TvHomeRow.live => loc.tv_home_row_live,
        };
    await TvHomeService.instance.sync();
    final published = await _readStatus();
    if (mounted) setState(() => _published = published);
  }

  String _state(String key) {
    final n = _published[key] ?? 0;
    return n > 0
        ? context.loc.tv_home_published(n)
        : context.loc.tv_home_not_published;
  }

  @override
  Widget build(BuildContext context) {
    if (!_supported) return const SizedBox.shrink();
    final loc = context.loc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitleWidget(title: loc.tv_home_section),
        RensiSettingsCard(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.tv),
                title: Text(loc.tv_home_section_subtitle),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const ValueKey('tvHomeMovies'),
                secondary: const Icon(Icons.movie_outlined),
                title: Text(loc.tv_home_movies),
                subtitle: Text(_state(TvHomeRow.movies.key)),
                value: _movies,
                onChanged: (v) => _set(UserPreferences.setTvHomePublishMovies,
                    v, () => _movies = v),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const ValueKey('tvHomeSeries'),
                secondary: const Icon(Icons.video_library_outlined),
                title: Text(loc.tv_home_series),
                subtitle: Text(_state(TvHomeRow.series.key)),
                value: _series,
                onChanged: (v) => _set(UserPreferences.setTvHomePublishSeries,
                    v, () => _series = v),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const ValueKey('tvHomeLive'),
                secondary: const Icon(Icons.live_tv_outlined),
                title: Text(loc.tv_home_live),
                subtitle: Text(_state(TvHomeRow.live.key)),
                value: _live,
                onChanged: (v) => _set(
                    UserPreferences.setTvHomePublishLive, v, () => _live = v),
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const ValueKey('tvHomeWatchNext'),
                secondary: const Icon(Icons.history),
                title: Text(loc.tv_home_watch_next),
                subtitle: Text(loc.tv_home_watch_next_subtitle),
                value: _watchNext,
                onChanged: (v) => _set(UserPreferences.setTvHomeWatchNext, v,
                    () => _watchNext = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}
