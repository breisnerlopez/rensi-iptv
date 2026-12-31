import 'dart:async';

import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/controllers/iptv_controller.dart';
import 'package:rensi_iptv/models/api_configuration_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/models/progress_step.dart';
import 'package:rensi_iptv/repositories/iptv_repository.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/screens/onboarding/first_sync_view.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/catalog_sync.dart';
import 'package:rensi_iptv/widgets/confirm_exit_scope.dart';
import 'xtream_code_home_screen.dart';
import '../playlist_screen.dart';

class XtreamCodeDataLoaderScreen extends StatefulWidget {
  final Playlist playlist;
  bool refreshAll = false;

  XtreamCodeDataLoaderScreen({
    super.key,
    required this.playlist,
    this.refreshAll = false,
  });

  @override
  XtreamCodeDataLoaderScreenState createState() =>
      XtreamCodeDataLoaderScreenState();
}

class XtreamCodeDataLoaderScreenState extends State<XtreamCodeDataLoaderScreen> {
  late IptvController _controller;
  late Future<bool> _loading;

  /// Ya se fue a Inicio: la descarga es de [CatalogSync].
  bool _left = false;

  @override
  void initState() {
    super.initState();
    final repository = IptvRepository(
      ApiConfig(
        baseUrl: widget.playlist.url!,
        username: widget.playlist.username!,
        password: widget.playlist.password!,
      ),
      widget.playlist.id,
    );
    _controller = IptvController(repository, widget.refreshAll);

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
    // A full load counts as a sync; the background refresh measures from here
    // so a fresh login/refresh doesn't immediately re-fetch.
    await UserPreferences.setLastSync(widget.playlist.id, DateTime.now());
    if (await UserPreferences.getFirstSyncPending() == widget.playlist.id) {
      await UserPreferences.setFirstSyncPending('');
    }
    if (mounted && !_left) _openHome(Navigator.of(context), widget.playlist);
  }

  static void _openHome(NavigatorState navigator, Playlist playlist) =>
      navigator.pushAndRemoveUntil(
        MaterialPageRoute<void>(
          builder: (_) => XtreamCodeHomeScreen(playlist: playlist),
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

  /// Actualizar solo se pide desde Ajustes: si falla, se vuelve allí, con el
  /// catálogo que ya estaba guardado. En una lista nueva no hay adónde volver.
  void _close() => Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(
            builder: (_) => widget.refreshAll
                ? XtreamCodeHomeScreen(
                    playlist: widget.playlist,
                    initialIndex: AppSection.settings.index)
                : const PlaylistScreen()),
        (route) => false,
      );

  /// Sin nada debajo, ATRÁS cerraría la app en silencio y las teclas siguientes
  /// irían a parar al lanzador: se pregunta antes.
  @override
  Widget build(BuildContext context) {
    final screen = _screen(context);
    if (widget.refreshAll) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          // Aún bajando: se entra ya y el resto llega en segundo plano.
          _controller.errorMessage == null ? unawaited(_explore()) : _close();
        },
        child: screen,
      );
    }
    return ModalRoute.of(context)?.isFirst ?? true
        ? ConfirmExitScope(always: true, child: screen)
        : screen;
  }

  Widget _screen(BuildContext context) => ChangeNotifierProvider.value(
        value: _controller,
        child: Consumer<IptvController>(
          builder: (context, controller, _) => FirstSyncView(
            load: controller,
            title: widget.playlist.name,
            steps: [
              (ProgressStep.userInfo, context.loc.connecting),
              (ProgressStep.categories, context.loc.preparing_categories),
              (ProgressStep.liveChannels, context.loc.preparing_live_streams),
              (ProgressStep.movies, context.loc.preparing_movies),
              (ProgressStep.series, context.loc.preparing_series),
            ],
            errorText: controller.errorMessage == null
                ? null
                : widget.refreshAll &&
                        (controller.errorKey ?? '')
                            .startsWith('preparing_user_info')
                    ? context.loc.nav_refresh_offline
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
    if (errorKey == null) return fallbackMessage;

    switch (errorKey) {
      case 'preparing_user_info_exception_1':
        return context.loc.preparing_user_info_exception_1;
      case 'preparing_user_info_exception_2':
        return context.loc.preparing_user_info_exception_2(fallbackMessage);
      case 'preparing_categories_exception':
        return context.loc.preparing_categories_exception(fallbackMessage);
      case 'preparing_live_streams_exception_1':
        return context.loc.preparing_live_streams_exception_1;
      case 'preparing_live_streams_exception_2':
        return context.loc.preparing_live_streams_exception_2(fallbackMessage);
      case 'preparing_movies_exception_1':
        return context.loc.preparing_movies_exception_1;
      case 'preparing_movies_exception_2':
        return context.loc.preparing_movies_exception_2(fallbackMessage);
      case 'preparing_series_exception_1':
        return context.loc.preparing_series_exception_1;
      case 'preparing_series_exception_2':
        return context.loc.preparing_series_exception_2(fallbackMessage);
      default:
        return fallbackMessage;
    }
  }
}
