import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/controllers/m3u_controller.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/progress_step.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/screens/onboarding/first_sync_view.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/catalog_sync.dart';
import 'package:rensi_iptv/widgets/confirm_exit_scope.dart';
import '../playlist_screen.dart';
import 'm3u_home_screen.dart';

class M3uDataLoaderScreen extends StatefulWidget {
  final Playlist playlist;
  final List<M3uItem> m3uItems;
  bool refreshAll = false;
  final List<M3uItem>? oldM3uItems;

  M3uDataLoaderScreen({
    super.key,
    required this.playlist,
    required this.m3uItems,
    this.refreshAll = false,
    this.oldM3uItems,
  });

  @override
  M3uDataLoaderScreenState createState() => M3uDataLoaderScreenState();
}

class M3uDataLoaderScreenState extends State<M3uDataLoaderScreen> {
  late M3uController _controller;
  late Future<bool> _loading;

  /// Ya se fue a Inicio: la descarga es de [CatalogSync].
  bool _left = false;

  @override
  void initState() {
    super.initState();
    _controller = M3uController(
      playlistId: widget.playlist.id,
      m3uItems: widget.m3uItems,
      refreshAll: widget.refreshAll,
    );

    _startLoading();
  }

  @override
  void dispose() {
    if (!_left) _controller.dispose();
    super.dispose();
  }

  Future<void> _startLoading() async {
    _loading = _controller.loadAllData();
    final success = await _loading;
    if (!success || !mounted || _left) return;
    // Un momento para ver los totales.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (!mounted || _left) return;
    AppState.currentPlaylist = widget.playlist;
    await UserPreferences.setLastPlaylist(widget.playlist.id);
    if (await UserPreferences.getFirstSyncPending() == widget.playlist.id) {
      await UserPreferences.setFirstSyncPending('');
    }
    if (mounted && !_left) _openHome(Navigator.of(context), widget.playlist);
  }

  static void _openHome(NavigatorState navigator, Playlist playlist) =>
      navigator.pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => M3UHomeScreen(playlist: playlist),
        ),
        (route) => false,
      );

  /// A Inicio con lo que ya hay; el resto llega en segundo plano.
  Future<void> _explore() async {
    if (_left) return;
    _left = true;
    final navigator = Navigator.of(context);
    AppState.currentPlaylist = widget.playlist;
    CatalogSync.instance.reopenHome = (playlist) {
      final state = appNavigatorKey.currentState;
      if (state != null) _openHome(state, playlist);
    };
    // Tras un error no queda nada en marcha: se vuelve a intentar desde cero.
    final result = _controller.errorMessage == null
        ? _loading
        : _controller.loadAllData();
    await CatalogSync.instance.adopt(widget.playlist, _controller, result);
    if (navigator.mounted) _openHome(navigator, widget.playlist);
  }

  void _close() => Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const PlaylistScreen()),
        (route) => false,
      );

  /// Sin nada debajo, ATRÁS cerraría la app en silencio y las teclas siguientes
  /// irían a parar al lanzador: se pregunta antes.
  @override
  Widget build(BuildContext context) {
    final screen = _screen(context);
    return ModalRoute.of(context)?.isFirst ?? true
        ? ConfirmExitScope(always: true, child: screen)
        : screen;
  }

  Widget _screen(BuildContext context) => ChangeNotifierProvider.value(
        value: _controller,
        child: Consumer<M3uController>(
          builder: (context, controller, _) => FirstSyncView(
            load: controller,
            title: widget.playlist.name,
            steps: [
              (ProgressStep.categories, context.loc.preparing_categories),
              (ProgressStep.liveChannels, context.loc.preparing_live_streams),
              (ProgressStep.movies, context.loc.preparing_movies),
              (ProgressStep.series, context.loc.preparing_series),
            ],
            errorText: controller.errorMessage == null
                ? null
                : _getLocalizedError(
                    controller.errorKey, controller.errorMessage!),
            onRetry: _startLoading,
            onClose: _close,
            onExplore:
                CatalogSync.canContinue(widget.playlist) ? _explore : null,
          ),
        ),
      );

  String _getLocalizedError(String? errorKey, String fallbackMessage) {
    // Was returning '' → the M3U error card showed a blank body. Surface the
    // real message so the user knows what failed (bad URL, timeout, parse…).
    return fallbackMessage;
  }

  //   if (errorKey == null) return fallbackMessage;
  //
  //   switch (errorKey) {
  //     // case 'preparing_m3u_exception_no_source':
  //     //   return context.loc.preparing_m3u_exception_no_source;
  //     // case 'preparing_m3u_exception_empty':
  //     //   return context.loc.preparing_m3u_exception_empty;
  //     // case 'preparing_m3u_exception_parse':
  //     //   return context.loc.preparing_m3u_exception_parse(fallbackMessage);
  //     // case 'preparing_categories_exception':
  //       return context.loc.preparing_categories_exception(fallbackMessage);
  //     case 'preparing_live_streams_exception_2':
  //       return context.loc.preparing_live_streams_exception_2(fallbackMessage);
  //     case 'preparing_movies_exception_2':
  //       return context.loc.preparing_movies_exception_2(fallbackMessage);
  //     case 'preparing_series_exception_2':
  //       return context.loc.preparing_series_exception_2(fallbackMessage);
  //     default:
  //       return fallbackMessage;
  //   }
  // }
}
