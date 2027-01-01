import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/drive/drive_player_screen.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/services/drive/drive_client.dart';
import 'package:rensi_iptv/services/drive/drive_exception.dart';
import 'package:rensi_iptv/services/drive/drive_library.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';

/// Lo que devuelve el explorador al elegir: las carpetas marcadas y si se
/// conservan los vídeos sueltos elegidos en Google.
typedef DriveFolderChoice = ({List<DriveFolderRef> folders, bool keepLoose});

/// Explorador de carpetas de Drive.
///
/// Eligiendo ([pick]): OK marca, DERECHA entra, ATRÁS sube; devuelve la lista
/// elegida al guardar. Explorando: OK entra o reproduce, ATRÁS sube.
class DriveFolderScreen extends StatefulWidget {
  const DriveFolderScreen({
    super.key,
    required this.service,
    this.pick = false,
    this.onPlay,
  });

  final DriveService service;
  final bool pick;

  /// Sustituible en los tests.
  final void Function(BuildContext context, DriveVideo video)? onPlay;

  @override
  State<DriveFolderScreen> createState() => _DriveFolderScreenState();
}

/// Las raíces «compartido conmigo» no son carpetas: se listan aparte y no se
/// pueden elegir.
const _sharedId = '__shared_with_me__';

/// Tampoco es una carpeta: los vídeos sueltos elegidos en Google.
const _looseId = '__loose_videos__';

class _DriveFolderScreenState extends State<DriveFolderScreen> {
  final _path = <DriveFolderRef>[];
  // Solo lo que aquí se puede ver y desmarcar: el contador cuenta esto. Los
  // enlaces compartidos y los vídeos sueltos los conserva la biblioteca.
  late final Set<DriveFolderRef> _chosen = {
    for (final f in widget.service.library.folders)
      if (!f.isPicked && !f.file && (!f.byLink || f.missing)) f,
  };

  /// Lo elegido está a veces muy dentro: en la raíz se enseña también, para
  /// que lo marcado se vea sin ir a buscarlo. Lo que se desmarca sigue ahí
  /// hasta salir, por si fue sin querer.
  late final Set<DriveFolderRef> _pinned = {
    for (final f in _chosen)
      if (!f.missing) f,
  };
  late final int _loose = widget.service.library.looseFiles.length;
  late bool _keepLoose = _loose > 0;

  int get _count => _chosen.length + (_keepLoose ? 1 : 0);
  List<DriveFile>? _items;
  DriveError? _error;
  String? _cameFrom;
  int _request = 0;

  DriveClient get _client => widget.service.library.client;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() => _items = _error = null);
    try {
      final items = await _list();
      if (!mounted || request != _request) return;
      setState(() => _items = [
            for (final f in items)
              if (f.isFolder || (!widget.pick && f.isVideo)) f,
          ]);
    } on DriveException catch (e) {
      if (mounted && request == _request) setState(() => _error = e.error);
    }
  }

  /// Subtítulos de la carpeta abierta, para acompañar a sus vídeos.
  List<DriveFile> _subtitles = const [];

  Future<List<DriveFile>> _list() async {
    if (_path.isEmpty) {
      var drives = const <DriveFile>[];
      try {
        drives = await _client.listSharedDrives();
      } on DriveException catch (e) {
        // Las cuentas personales pueden no tener unidades compartidas; perder
        // la red o el permiso sí hay que contarlo.
        if (e.error == DriveError.offline || e.error == DriveError.reconnect) {
          rethrow;
        }
      }
      final top = {'root', _sharedId, for (final d in drives) d.id};
      return [
        const DriveFile(
            id: 'root', name: '', mimeType: DriveFile.folderMime),
        const DriveFile(
            id: _sharedId, name: '', mimeType: DriveFile.folderMime),
        ...drives,
        if (widget.pick)
          for (final f in _pinned)
            if (!top.contains(f.id))
              DriveFile(id: f.id, name: f.name, mimeType: DriveFile.folderMime),
        // Los vídeos elegidos uno a uno en Google: una fila para quitarlos.
        if (widget.pick && _loose > 0)
          const DriveFile(
              id: _looseId, name: '', mimeType: DriveFile.folderMime),
        // Las que ya no existen no salen en ninguna carpeta: aquí se quitan.
        if (widget.pick)
          for (final f in widget.service.library.missingFolders)
            DriveFile(id: f.id, name: f.name, mimeType: DriveFile.folderMime),
      ];
    }
    final id = _path.last.id;
    final items = id == _sharedId
        ? await _client.listSharedWithMe()
        : await _client.listChildren(id);
    _subtitles = items.where((f) => f.isSubtitle).toList();
    return items;
  }

  String _name(DriveFile f) => switch (f.id) {
        'root' => context.loc.drv_my_drive,
        _sharedId => context.loc.drv_shared_with_me,
        _looseId => context.loc.drv_loose_videos(_loose),
        _ => f.name,
      };

  void _enter(DriveFile f) {
    _path.add(DriveFolderRef(f.id, _name(f)));
    _cameFrom = null;
    unawaited(_load());
  }

  void _up() {
    _cameFrom = _path.removeLast().id;
    unawaited(_load());
  }

  DriveFolderRef? _missing(DriveFile f) => widget.service.library.missingFolders
      .where((m) => m.id == f.id)
      .firstOrNull;

  bool _canPick(DriveFile f) => widget.pick && f.id != _sharedId;

  void _toggle(DriveFile f) {
    if (f.id == _looseId) return setState(() => _keepLoose = !_keepLoose);
    if (!_canPick(f)) return _enter(f);
    final ref = _missing(f) ?? DriveFolderRef(f.id, _name(f));
    setState(() {
      if (_chosen.remove(ref)) return;
      _chosen.add(ref);
      _pinned.add(ref);
    });
  }

  void _play(DriveFile f) {
    final video = DriveVideo.fromFile(
      f,
      folders: [for (final p in _path.reversed) p.name],
      siblings: _subtitles,
    );
    // Si está indexado, se usa esa ficha (título y carátula de TMDb, cola).
    final known = widget.service.library.byId(f.id) ?? video;
    final play = widget.onPlay;
    if (play != null) return play(context, known);
    openDriveVideo(context, widget.service, known);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final items = _items, error = _error;
    final Widget body;
    if (error != null) {
      body = RensiStateView.error(
          message: driveErrorText(l, error), onAction: _load);
    } else if (items == null) {
      body = DriveBusy(label: l.drv_loading_folder);
    } else if (items.isEmpty) {
      body = RensiStateView.empty(
        title: widget.pick ? l.drv_no_subfolders : l.drv_folder_empty,
        message: _path.map((p) => p.name).join(' › '),
        actionLabel: l.drv_back,
        onAction: _up,
      );
    } else {
      final focusAt = items.indexWhere((f) => f.id == _cameFrom);
      final rowHeight = widget.pick ? m.rowHeight : m.rowHeightTall;
      body = ListView.builder(
        // Una lista nueva por carpeta: arranca arriba, o donde estaba la
        // carpeta de la que se sube.
        key: ValueKey(_path.map((p) => p.id).join('/')),
        controller: ScrollController(
          initialScrollOffset:
              focusAt <= 2 ? 0 : (focusAt - 2) * rowHeight,
        ),
        padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
        itemCount: items.length,
        itemBuilder: (context, i) =>
            _row(context, items[i], i == (focusAt < 0 ? 0 : focusAt)),
      );
    }
    return PopScope(
      canPop: _path.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _up();
      },
      child: DrivePage(
        title: _path.isEmpty
            ? (widget.pick ? l.drv_choose_folders : l.drv_browse)
            : _path.last.name,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.pick)
              Padding(
                padding: EdgeInsets.fromLTRB(
                    m.marginH, 0, m.marginH, RensiSpace.s3),
                child: Row(children: [
                  RensiButton.primary(
                    key: const ValueKey('f:drive-carpetas:guardar'),
                    label: l.drv_save_folders(_count),
                    onPressed: () => Navigator.of(context).pop<DriveFolderChoice>(
                        (folders: _chosen.toList(), keepLoose: _keepLoose)),
                  ),
                  const SizedBox(width: RensiSpace.s4),
                  if (m.isTv)
                    Expanded(
                      child: Text(l.drv_pick_hint,
                          maxLines: 2,
                          style: t.label.copyWith(color: c.text2)),
                    ),
                ]),
              ),
            Expanded(child: body),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, DriveFile f, bool autofocus) {
    final l = context.loc;
    final tv = RensiMetrics.of(context).isTv;
    final chosen = f.id == _looseId
        ? _keepLoose
        : _chosen.any((r) => r.id == f.id);
    if (f.id == _looseId) {
      return RensiListRow(
        key: const ValueKey('f:drive-explorar:sueltos'),
        autofocus: autofocus,
        icon: chosen ? RensiIcons.watchedOn : RensiIcons.movies,
        title: _name(f),
        selected: chosen,
        semanticValue: chosen ? l.drv_chosen : null,
        onPressed: () => _toggle(f),
      );
    }
    if (!f.isFolder) {
      return RensiListRow(
        key: ValueKey('f:drive-explorar:${f.id}'),
        autofocus: autofocus,
        icon: RensiIcons.movies,
        title: f.name,
        subtitle: [
          driveBytes(f.size),
          if (f.duration != null) l.drv_minutes(f.duration!.inMinutes),
        ].join(' · '),
        onPressed: () => _play(f),
      );
    }
    final pickable = _canPick(f);
    final gone = _missing(f) != null;
    final row = RensiListRow(
      key: ValueKey('f:drive-explorar:${f.id}'),
      autofocus: autofocus,
      icon: chosen ? RensiIcons.watchedOn : DriveIcons.folder,
      title: _name(f),
      subtitle: gone ? l.drv_src_gone : null,
      selected: chosen,
      semanticValue: chosen ? l.drv_chosen : null,
      chevron: !gone && (tv || !pickable),
      onPressed: () => gone || (pickable && tv) ? _toggle(f) : _enter(f),
      onKeyEvent: (_, event) {
        final forward = Directionality.of(context) == TextDirection.rtl
            ? LogicalKeyboardKey.arrowLeft
            : LogicalKeyboardKey.arrowRight;
        if (event.logicalKey != forward) return KeyEventResult.ignored;
        if (event is KeyDownEvent && !gone) _enter(f);
        return KeyEventResult.handled;
      },
    );
    if (tv || !pickable) return row;
    // En táctil no hay DERECHA: tocar la fila entra y este botón marca. Va
    // fuera de la fila para que el lector de pantalla lo encuentre.
    return Row(children: [
      Expanded(child: row),
      RensiIconButton(
        key: ValueKey('f:drive-elegir:${f.id}'),
        icon: chosen ? RensiIcons.watchedOn : RensiIcons.add,
        label: chosen ? l.drv_chosen : l.drv_choose,
        filled: false,
        onPressed: () => _toggle(f),
      ),
    ]);
  }
}
