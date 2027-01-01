import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/active_playlist_controller.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';
import 'package:rensi_iptv/screens/drive/drive_library_screen.dart';
import 'package:rensi_iptv/services/event_bus.dart';

/// El formulario de alta con los datos de [playlist], que conserva su id: de él
/// cuelgan favoritos, historial y progreso.
Widget playlistEditor(Playlist playlist, {bool atRoot = false}) =>
    // Solo delante de la TV; desde el móvil se escribe en el campo enfocado.
    TvOnlyScreen(
      reason: 'listas:editar',
      allowsText: true,
      child: switch (playlist.type) {
        _ when DriveLink.isSource(playlist) => const DriveSourceScreen(),
        PlaylistType.xtream =>
          NewXtreamCodePlaylistScreen(editing: playlist, atRoot: atRoot),
        PlaylistType.m3u =>
          NewM3uPlaylistScreen(editing: playlist, atRoot: atRoot),
      },
    );

enum _Access { ready, locked, ask }

/// Abre una lista solo si se puede: a la que le faltan sus datos de acceso
/// ([Playlist.lacksAccess]) se los pide antes, y con las listas protegidas
/// pide primero el PIN, como «Editar lista».
class PlaylistAccessGate extends StatefulWidget {
  const PlaylistAccessGate({
    super.key,
    required this.playlist,
    required this.builder,
  });

  final Playlist playlist;
  final WidgetBuilder builder;

  @override
  State<PlaylistAccessGate> createState() => _PlaylistAccessGateState();
}

class _PlaylistAccessGateState extends State<PlaylistAccessGate> {
  late Future<_Access> _access = _check();
  StreamSubscription<void>? _catalogue;

  /// La de Drive no guarda datos de acceso: lo que le puede faltar es la cuenta,
  /// las carpetas o el primer recorrido, y de eso se ocupa su pantalla.
  bool get _isDrive => DriveLink.isSource(widget.playlist);

  @override
  void initState() {
    super.initState();
    if (!_isDrive) return;
    _catalogue = EventBus().on<dynamic>('catalogue_changed').listen((_) async {
      // Abierta no se cierra sola: se perdería dónde se estaba.
      if (await _access == _Access.ready ||
          !await _hasRows() ||
          !mounted) {
        return;
      }
      setState(() {
        _access = Future.value(_Access.ready);
      });
    });
  }

  @override
  void dispose() {
    _catalogue?.cancel();
    super.dispose();
  }

  Future<_Access> _check() async {
    if (await _hasCatalogue()) return _Access.ready;
    try {
      return await ParentalService.instance.asksFor(ParentalScope.sources)
          ? _Access.locked
          : _Access.ask;
    } catch (_) {
      return _Access.locked; // sin saberlo, no se abre
    }
  }

  Future<void> _enterPin() async {
    if (!await parentalAllows(context, ParentalScope.sources) || !mounted) {
      return;
    }
    // Ya está dado: con «pedirlo cada vez» volver a mirar lo pediría otra vez.
    setState(() {
      _access = Future.value(_Access.ask);
    });
  }

  Future<bool> _hasCatalogue() async {
    final p = widget.playlist;
    // Quien mire la lista activa (diagnóstico, guía…) ve esta, no la anterior.
    AppState.currentPlaylist = p;
    return p.type == PlaylistType.m3u && await _hasRows();
  }

  Future<bool> _hasRows() async {
    try {
      final db = getIt<AppDatabase>();
      return await db.hasCatalogueRows(db.m3uItems, widget.playlist.id);
    } catch (_) {
      return false;
    }
  }

  @override
  void didUpdateWidget(PlaylistAccessGate old) {
    super.didUpdateWidget(old);
    if (old.playlist.id != widget.playlist.id) _access = _check();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isDrive && !widget.playlist.lacksAccess) {
      return widget.builder(context);
    }
    return FutureBuilder<_Access>(
      future: _access,
      builder: (context, access) => switch (access.data) {
        null => const RensiScreen(child: SizedBox.shrink()),
        _Access.ready => widget.builder(context),
        _Access.locked => _BackToLists(
            child: RensiScreen(
              child: RensiStateView.empty(
                icon: RensiIcons.lock,
                title: context.loc.aju_list_no_access,
                message: context.loc.aju_list_no_access_help,
                messageLines: 8,
                actionLabel: context.loc.aju_enter_pin,
                onAction: _enterPin,
                secondaryLabel: context.loc.my_playlists,
                onSecondary: () => openPlaylistsAtRoot(context),
              ),
            ),
          ),
        _Access.ask => _BackToLists(
            child: playlistEditor(widget.playlist, atRoot: true)),
      },
    );
  }
}

/// Debajo no hay nada: ATRÁS lleva a las listas, no fuera de la app.
class _BackToLists extends StatelessWidget {
  const _BackToLists({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: !(ModalRoute.of(context)?.isFirst ?? true),
        onPopInvokedWithResult: (didPop, _) async {
          // Un campo está cerrando su teclado con esta misma pulsación.
          if (didPop || TvFieldTraversal.ownsBack) return;
          if (View.of(context).viewInsets.bottom > 0) {
            await SystemChannels.textInput
                .invokeMethod<void>('TextInput.hide');
            return;
          }
          openPlaylistsAtRoot(context);
        },
        child: child,
      );
}

void openPlaylistsAtRoot(BuildContext context) =>
    Navigator.of(context).pushAndRemoveUntil<void>(
      MaterialPageRoute(builder: (_) => const PlaylistScreen()),
      (_) => false,
    );

/// Lo que se ve en el formulario cuando faltan datos: por qué y qué se conserva.
class PlaylistAccessNote extends StatelessWidget {
  const PlaylistAccessNote({super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: RensiSpace.s2),
        child: Text(context.loc.aju_list_no_access_help,
            style: RensiType.of(context)
                .body
                .copyWith(color: RensiColors.of(context).text)),
      );
}

/// Salida hacia las demás listas cuando el formulario ocupa el arranque.
class PlaylistOtherListsButton extends StatelessWidget {
  const PlaylistOtherListsButton({super.key});

  @override
  Widget build(BuildContext context) => RensiButton(
        key: const ValueKey('f:lista:otras'),
        label: context.loc.my_playlists,
        style: RensiButtonStyle.secondary,
        onPressed: () => openPlaylistsAtRoot(context),
      );
}

/// [playlist] ha cambiado: quien tenga la versión anterior en memoria debe
/// dejar de usarla. No la activa si no lo estaba.
Future<void> onPlaylistEdited(BuildContext context, Playlist playlist) async {
  if (AppState.currentPlaylist?.id != playlist.id) return;
  await context.read<ActivePlaylistController>().selectPlaylist(playlist);
}
