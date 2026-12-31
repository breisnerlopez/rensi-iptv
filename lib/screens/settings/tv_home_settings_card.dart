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
///
/// Publishing a row is not the same as the TV showing it: only an app's first
/// row appears on its own, the others need the user to accept a system dialog.
/// Turning a row on asks for it, and a row that is still not shown says so and
/// offers to ask again.
class TvHomeSettingsCard extends StatefulWidget {
  const TvHomeSettingsCard({super.key});

  @override
  State<TvHomeSettingsCard> createState() => _TvHomeSettingsCardState();
}

class _TvHomeSettingsCardState extends State<TvHomeSettingsCard> {
  bool _supported = false;
  bool _movies = true, _series = true, _live = true, _watchNext = true;
  Map<String, int> _published = const {};
  Map<String, bool> _visible = const {};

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
    final status = await TvHomeService.instance.status();
    if (!mounted) return;
    setState(() {
      _supported = true;
      _movies = movies;
      _series = series;
      _live = live;
      _watchNext = watchNext;
      _applyStatus(status);
    });
  }

  void _applyStatus(Map<String, dynamic> status) {
    final channels = (status['channels'] as Map?) ?? const {};
    final browsable = (status['browsable'] as Map?) ?? const {};
    _published = {
      for (final e in channels.entries) '${e.key}': (e.value as num).toInt(),
      'watchNext': (status['watchNext'] as num?)?.toInt() ?? 0,
    };
    _visible = {for (final e in browsable.entries) '${e.key}': e.value == true};
  }

  Future<void> _refreshStatus() async {
    final status = await TvHomeService.instance.status();
    if (mounted) setState(() => _applyStatus(status));
  }

  /// Published but not shown by the TV (an unknown state counts as shown, so
  /// an older native side never produces a bogus warning).
  bool _isHidden(TvHomeRow row) =>
      (_published[row.key] ?? 0) > 0 && _visible[row.key] == false;

  /// [row] is set for the three row switches; turning one on is the user
  /// action the system requires before it offers to add the row.
  Future<void> _set(
    Future<void> Function(bool) save,
    bool value,
    void Function() apply, {
    TvHomeRow? row,
  }) async {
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
    await _refreshStatus();
    if (value && row != null && mounted && _isHidden(row)) await _show(row);
  }

  Future<void> _show(TvHomeRow row) async {
    await TvHomeService.instance.requestRowVisible(row);
    await _refreshStatus();
  }

  String _state(TvHomeRow row) {
    final n = _published[row.key] ?? 0;
    if (n <= 0) return context.loc.tv_home_not_published;
    return _isHidden(row)
        ? context.loc.tv_home_published_hidden(n)
        : context.loc.tv_home_published(n);
  }

  List<Widget> _row({
    required TvHomeRow row,
    required String id,
    required IconData icon,
    required String title,
    required bool value,
    required Future<void> Function(bool) save,
    required void Function(bool) apply,
  }) =>
      [
        const Divider(height: 1),
        SwitchListTile(
          key: ValueKey('tvHome$id'),
          secondary: Icon(icon),
          title: Text(title),
          subtitle: Text(_state(row)),
          value: value,
          onChanged: (v) => _set(save, v, () => apply(v), row: row),
        ),
        if (value && _isHidden(row))
          ListTile(
            key: ValueKey('tvHomeShow$id'),
            leading: const Icon(Icons.add_to_home_screen),
            title: Text(context.loc.tv_home_add_row),
            subtitle: Text(context.loc.tv_home_add_row_subtitle),
            onTap: () => _show(row),
          ),
      ];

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
              ..._row(
                row: TvHomeRow.movies,
                id: 'Movies',
                icon: Icons.movie_outlined,
                title: loc.tv_home_movies,
                value: _movies,
                save: UserPreferences.setTvHomePublishMovies,
                apply: (v) => _movies = v,
              ),
              ..._row(
                row: TvHomeRow.series,
                id: 'Series',
                icon: Icons.video_library_outlined,
                title: loc.tv_home_series,
                value: _series,
                save: UserPreferences.setTvHomePublishSeries,
                apply: (v) => _series = v,
              ),
              ..._row(
                row: TvHomeRow.live,
                id: 'Live',
                icon: Icons.live_tv_outlined,
                title: loc.tv_home_live,
                value: _live,
                save: UserPreferences.setTvHomePublishLive,
                apply: (v) => _live = v,
              ),
              const Divider(height: 1),
              SwitchListTile(
                key: const ValueKey('tvHomeWatchNext'),
                secondary: const Icon(Icons.history),
                title: Text(loc.tv_home_watch_next),
                subtitle: Text(loc.tv_home_watch_next_subtitle),
                value: _watchNext,
                onChanged: (v) => _set(
                  UserPreferences.setTvHomeWatchNext,
                  v,
                  () => _watchNext = v,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
      ],
    );
  }
}
