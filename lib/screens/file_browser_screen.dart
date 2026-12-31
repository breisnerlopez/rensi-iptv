import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:rensi_iptv/design/copia_parts.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/backup/backup_widgets.dart';
import 'package:rensi_iptv/screens/backup/restore_flow.dart' show showBackupMessage;
import 'package:rensi_iptv/services/shared_files.dart';
import 'package:rensi_iptv/utils/picker_helper.dart';

/// Explorador de archivos para el mando: Descargas, el almacenamiento, los USB
/// y la carpeta de la app. Devuelve el archivo elegido ya leído, o null.
///
/// Que Android no deje ver nada no puede dejar una pantalla sin salida: siempre
/// hay un botón enfocado y ATRÁS sube una carpeta o cierra.
class FileBrowserScreen extends StatefulWidget {
  const FileBrowserScreen({
    super.key,
    required this.title,
    required this.extensions,
    this.systemPicker,
    this.places = findFilePlaces,
  });

  final String title;

  /// En minúsculas y sin punto delante. `json.srt` vale.
  final List<String> extensions;

  /// El selector de Android, si este aparato lo tiene.
  final Future<PickedFileBytes?> Function()? systemPicker;

  final Future<List<Directory>> Function() places;

  @override
  State<FileBrowserScreen> createState() => _FileBrowserScreenState();
}

/// Sitios por los que empezar a buscar.
Future<List<Directory>> findFilePlaces() async {
  const shared = '/storage/emulated/0';
  final places = <Directory>[
    for (final path in const ['$shared/Download', shared])
      if (await Directory(path).exists()) Directory(path),
  ];
  try {
    for (final own in await getExternalStorageDirectories() ??
        const <Directory>[]) {
      // `/storage/1234-ABCD/Android/data/…` está en un USB: interesa entero.
      final volume = own.path.split('/Android/').first;
      if (volume != shared &&
          volume != own.path &&
          await Directory(volume).exists()) {
        places.add(Directory(volume));
      }
      places.add(own);
    }
  } catch (_) {/* solo Android tiene almacenamiento externo */}
  return places;
}

class _FileBrowserScreenState extends State<FileBrowserScreen> {
  List<Directory> _places = const [];

  /// Null: se está eligiendo por dónde empezar.
  Directory? _dir;

  /// Null: cargando.
  List<_Entry>? _entries;
  bool _unreadable = false;
  FileAccess _access = FileAccess.granted;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // El permiso puede haberse dado en los ajustes de Android.
    _lifecycle = AppLifecycleListener(onResume: () {
      if (_access == FileAccess.blocked) unawaited(_recheck());
    });
    unawaited(_start());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final files = SharedFiles.instance;
    var access = await files.access();
    if (access == FileAccess.askable) access = await files.request();
    // Sin permiso se sigue: la carpeta de la app no lo necesita.
    final places = await widget.places();
    if (!mounted) return;
    _access = access;
    _places = places;
    await _open(places.firstOrNull);
  }

  Future<void> _recheck() async {
    if (await SharedFiles.instance.access() != FileAccess.granted) return;
    if (!mounted) return;
    _access = FileAccess.granted;
    await _open(_dir ?? _places.firstOrNull);
  }

  Future<void> _grant() async {
    if (_access == FileAccess.blocked) {
      await SharedFiles.instance.openSettings();
      return;
    }
    final access = await SharedFiles.instance.request();
    if (!mounted) return;
    setState(() => _access = access);
    if (access == FileAccess.granted) await _open(_dir ?? _places.firstOrNull);
  }

  /// Null lleva a la lista de sitios.
  Future<void> _open(Directory? dir) async {
    setState(() {
      _entries = null;
      _unreadable = false;
      _dir = dir;
    });
    // La espera se llega a pintar: así la primera fila de la carpeta nueva
    // recibe el foco que tenía la anterior.
    await WidgetsBinding.instance.endOfFrame;
    var entries = const <_Entry>[];
    var unreadable = false;
    if (dir != null) {
      try {
        entries = await _list(dir);
      } on FileSystemException {
        unreadable = true;
      }
    }
    if (!mounted || _dir?.path != dir?.path) return;
    setState(() {
      _entries = entries;
      _unreadable = unreadable;
    });
  }

  Future<List<_Entry>> _list(Directory dir) async {
    final out = <_Entry>[];
    await for (final entity in dir.list(followLinks: false)) {
      final name = _nameOf(entity.path);
      if (name.startsWith('.')) continue;
      if (entity is Directory) {
        out.add(_Entry(entity, name));
      } else if (entity is File && _wanted(name.toLowerCase())) {
        final stat = await entity.stat();
        out.add(_Entry(entity, name, stat));
      }
    }
    return out
      ..sort((a, b) => a.isFolder != b.isFolder
          ? (a.isFolder ? -1 : 1)
          : a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  /// Las copias de Rensi acaban en `.srt` y no son subtítulos.
  bool _wanted(String name) => widget.extensions.any((e) =>
      name.endsWith('.$e') &&
      (e.contains('.') || !RegExp(r'\.(json|aipbak)\.srt$').hasMatch(name)));

  static String _nameOf(String path) => path.split(Platform.pathSeparator).last;

  /// No se sube por encima del sitio por el que se entró.
  bool get _canGoUp =>
      _dir != null && !_places.any((place) => place.path == _dir!.path);

  Future<void> _choose(File file) async {
    try {
      final picked = await readPickedFile(file);
      if (mounted) Navigator.of(context).pop(picked);
    } catch (_) {
      if (mounted) showBackupMessage(context, context.loc.file_selection_error);
    }
  }

  Future<void> _useSystemPicker() async {
    try {
      final picked = await widget.systemPicker!();
      if (picked != null && mounted) Navigator.of(context).pop(picked);
    } catch (_) {
      if (mounted) showBackupMessage(context, context.loc.file_selection_error);
    }
  }

  void _close() => Navigator.of(context).pop();

  String _placeName(Directory place) {
    final loc = context.loc;
    final path = place.path;
    if (path.contains('/Android/')) return loc.bak_place_app;
    if (path.endsWith('/Download')) return loc.bak_place_downloads;
    return path == '/storage/emulated/0'
        ? loc.bak_files_storage
        : loc.bak_place_usb;
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_canGoUp,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) unawaited(_open(_dir!.parent));
        },
        child: _body(context),
      );

  Widget _body(BuildContext context) {
    final entries = _entries;
    if (entries == null) return BackupPage(title: widget.title);
    if (_unreadable || (_dir != null || _places.isEmpty) && entries.isEmpty) {
      return RensiScreen(
        appBar: RensiMetrics.of(context).isTv
            ? null
            : AppBar(title: Text(widget.title)),
        child: SafeArea(child: _nothing(context)),
      );
    }
    final dir = _dir;
    if (dir == null) {
      return BackupPage(
        title: widget.title,
        children: [
          BackupGroup(rows: [
            for (final (index, place) in _places.indexed)
              BackupRow(
                key: ValueKey(place.path),
                autofocus: index == 0,
                icon: CopiaIcons.folder,
                title: _placeName(place),
                subtitle: place.path,
                chevron: true,
                onPressed: () => _open(place),
              ),
          ]),
        ],
      );
    }
    return BackupPage(
      title: widget.title,
      children: [
        BackupGroup(
          title: _canGoUp ? _nameOf(dir.path) : _placeName(dir),
          rows: [
            for (final (index, entry) in entries.indexed)
              BackupRow(
                key: ValueKey(entry.entity.path),
                autofocus: index == 0,
                icon: entry.isFolder ? CopiaIcons.folder : CopiaIcons.file,
                title: entry.name,
                subtitle: entry.stat == null
                    ? null
                    : '${backupSize(entry.stat!.size)} · '
                        '${_date(context, entry.stat!.modified)}',
                chevron: entry.isFolder,
                onPressed: () => switch (entry.entity) {
                  final Directory folder => _open(folder),
                  final FileSystemEntity file => _choose(file as File),
                },
              ),
          ],
        ),
        if (_more(context) case final rows when rows.isNotEmpty)
          BackupGroup(rows: rows),
      ],
    );
  }

  List<Widget> _more(BuildContext context) {
    final loc = context.loc;
    return [
      if (_canGoUp)
        BackupRow(
          icon: CopiaIcons.folderUp,
          title: loc.file_browser_parent_directory,
          onPressed: () => _open(_dir!.parent),
        ),
      if (_access != FileAccess.granted)
        BackupRow(
          icon: RensiIcons.unlock,
          title: loc.bak_files_grant,
          subtitle: loc.bak_files_no_access,
          onPressed: _grant,
        ),
      if (_places.length > 1)
        BackupRow(
          icon: CopiaIcons.folder,
          title: loc.file_browser_root_picker,
          onPressed: () => _open(null),
        ),
      if (widget.systemPicker != null)
        BackupRow(
          icon: CopiaIcons.file,
          title: loc.bak_files_system,
          onPressed: _useSystemPicker,
        ),
    ];
  }

  /// Sin nada que elegir: por qué, y qué se puede hacer.
  Widget _nothing(BuildContext context) {
    final loc = context.loc;
    final otherPlace = _places.length > 1
        ? (loc.file_browser_root_picker, () => unawaited(_open(null)))
        : null;
    final (label, action) = _access != FileAccess.granted
        ? (loc.bak_files_grant, () => unawaited(_grant()))
        : widget.systemPicker != null
            ? (loc.bak_files_system, () => unawaited(_useSystemPicker()))
            : otherPlace ?? (loc.bak_close, _close);
    // Con el botón ocupado en otra cosa, el segundo cierra (o cambia de sitio;
    // ATRÁS cierra siempre).
    final (String, VoidCallback)? second = label == loc.bak_close
        ? null
        : label != loc.file_browser_root_picker && otherPlace != null
            ? otherPlace
            : (loc.bak_close, _close);
    return RensiStateView.empty(
      icon: CopiaIcons.folder,
      title: loc.bak_files_none_title,
      message: _access != FileAccess.granted
          ? loc.bak_files_no_access
          : _places.isEmpty
              ? loc.file_browser_no_roots
              : _unreadable
                  ? loc.file_browser_unreadable
                  : loc.bak_files_none([
                      for (final e in widget.extensions)
                        if (!e.contains('.')) '.$e',
                    ].join(', ')),
      actionLabel: label,
      onAction: action,
      secondaryLabel: second?.$1,
      onSecondary: second?.$2,
    );
  }

  static String _date(BuildContext context, DateTime date) =>
      DateFormat.yMMMd(Localizations.localeOf(context).toString())
          .format(date.toLocal());
}

class _Entry {
  const _Entry(this.entity, this.name, [this.stat]);

  final FileSystemEntity entity;
  final String name;

  /// Solo de los archivos.
  final FileStat? stat;

  bool get isFolder => stat == null;
}
