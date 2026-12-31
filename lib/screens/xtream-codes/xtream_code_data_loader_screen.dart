import 'dart:async';

import 'package:drift/drift.dart' show TableInfo;
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/services/playlist_problem.dart';
import 'package:rensi_iptv/services/service_locator.dart';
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
import '../playlist_access_gate.dart';
import '../playlist_screen.dart';

class XtreamCodeDataLoaderScreen extends StatelessWidget {
  final Playlist playlist;
  final bool refreshAll;

  /// Se abrió encima de la app en marcha («Actualizar contenido»): salir es
  /// volver allí, no cerrar nada.
  final bool overApp;

  const XtreamCodeDataLoaderScreen({
    super.key,
    required this.playlist,
    this.refreshAll = false,
    this.overApp = false,
  });

  @override
  Widget build(BuildContext context) => PlaylistAccessGate(
        playlist: playlist,
        builder: (_) => _XtreamLoader(
          playlist: playlist,
          refreshAll: refreshAll,
          overApp: overApp,
        ),
      );
}

class _XtreamLoader extends StatefulWidget {
  const _XtreamLoader({
    required this.playlist,
    required this.refreshAll,
    required this.overApp,
  });

  final Playlist playlist;
  final bool refreshAll, overApp;

  @override
  State<_XtreamLoader> createState() => _XtreamLoaderState();
}

class _XtreamLoaderState extends State<_XtreamLoader> {
  late IptvController _controller;
  late Future<bool> _loading;

  /// Ya se fue a Inicio: la descarga es de [CatalogSync].
  bool _left = false;

  /// La descarga está en marcha, o se está averiguando por qué falló.
  bool _busy = true;

  /// Por qué falló, si el panel o la red lo explican.
  String? _problem;

  /// La lista ya tenía catálogo: un fallo no deja sin nada que ver.
  bool _stored = false;

  @override
  void initState() {
    super.initState();
    final repository = IptvRepository(
      ApiConfig(
        baseUrl: widget.playlist.url ?? '',
        username: widget.playlist.username ?? '',
        password: widget.playlist.password ?? '',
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
    if (_problem != null || !_busy) {
      setState(() {
        _busy = true;
        _problem = null;
      });
    }
    _loading = _controller.loadAllData();
    final success = await _loading;
    if (!mounted || _left) return;
    if (!success) return _explain();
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

  /// «No se pudo obtener la información del usuario» no dice qué hacer: se
  /// pregunta al panel y a la red, y se mira si hay catálogo al que volver.
  Future<void> _explain() async {
    var stored = false;
    try {
      final db = getIt<AppDatabase>();
      for (final table in <TableInfo>[
        db.liveStreams,
        db.vodStreams,
        db.seriesStreams,
      ]) {
        stored = stored || await db.hasCatalogueRows(table, widget.playlist.id);
      }
    } catch (_) {
      // Sin base de datos no hay catálogo que ofrecer.
    }
    if (!mounted) return;
    final problem = await playlistProblem(context.loc, widget.playlist);
    if (!mounted || _left) return;
    setState(() {
      _busy = false;
      _stored = stored;
      _problem = problem;
    });
  }

  /// Vuelve a donde se estaba, con el catálogo que ya había.
  void _backToCatalogue() {
    if (_left) return;
    if (widget.overApp && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
      return;
    }
    AppState.currentPlaylist = widget.playlist;
    _openHome(Navigator.of(context), widget.playlist);
  }

  /// Salir a mitad de una actualización no la corta: sigue detrás.
  void _onPopped(bool didPop, Object? _) {
    if (!didPop || _left || !_busy || _controller.errorMessage != null) return;
    _left = true;
    unawaited(CatalogSync.instance.adopt(widget.playlist, _controller, _loading));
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

  void _close() => Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => const PlaylistScreen()),
        (route) => false,
      );

  /// Sin nada debajo, ATRÁS cerraría la app en silencio y las teclas siguientes
  /// irían a parar al lanzador: con catálogo guardado se vuelve a él, y si no, se
  /// pregunta antes.
  @override
  Widget build(BuildContext context) {
    final screen = _screen(context);
    if (!(ModalRoute.of(context)?.isFirst ?? true)) {
      return widget.overApp
          ? PopScope<Object?>(onPopInvokedWithResult: _onPopped, child: screen)
          : screen;
    }
    final downloading = widget.refreshAll && _busy;
    if (downloading || (!_busy && _stored)) {
      return PopScope<Object?>(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          // Aún bajando: se entra ya y el resto llega en segundo plano.
          downloading ? unawaited(_explore()) : _backToCatalogue();
        },
        child: screen,
      );
    }
    return ConfirmExitScope(always: true, child: screen);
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
            errorText: controller.errorMessage == null || _busy
                ? null
                : _problem ??
                    _getLocalizedError(
                        controller.errorKey, controller.errorMessage!),
            onStored: _stored ? _backToCatalogue : null,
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
