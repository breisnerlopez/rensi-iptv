import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../utils/responsive_helper.dart';
import '../backup_service.dart';
import '../shared_files.dart';
import 'backup_format.dart';

enum BackupPlace { app, downloads, usb }

/// Una carpeta de este aparato donde se puede guardar una copia.
class BackupLocation {
  const BackupLocation(this.place, this.directory, {this.freeBytes});
  final BackupPlace place;
  final Directory directory;

  /// Null si no se pudo saber.
  final int? freeBytes;
}

/// Una copia encontrada en este aparato.
class LocalBackup {
  const LocalBackup({
    required this.file,
    required this.place,
    required this.size,
    required this.date,
    required this.encrypted,
    this.header,
  });

  final File file;
  final BackupPlace place;
  final int size;

  /// La de la cabecera o, si está cifrada, la del archivo.
  final DateTime date;
  final bool encrypted;
  final BackupHeader? header;

  bool get automatic =>
      header?.automatic ?? file.path.contains(LocalBackupStore.autoMark);
}

/// Copias guardadas en el propio aparato, sin selector de documentos ni
/// permiso de acceso a todos los archivos:
///
/// - la carpeta de la app en el almacenamiento externo;
/// - `Download/Rensi`, si el sistema deja escribir en ella. Es la única que
///   sobrevive a desinstalar la app o borrar sus datos (ver [twinFolder]);
/// - la carpeta de la app en cada unidad USB o tarjeta que Android exponga.
class LocalBackupStore {
  LocalBackupStore({
    Future<List<Directory>> Function()? appDirectories,
    List<String>? downloadRoots,
    Future<int?> Function(String path)? freeSpace,
  })  : _appDirectories = appDirectories ?? _externalDirectories,
        _downloadRoots =
            downloadRoots ?? const ['/storage/emulated/0/Download'],
        _freeSpace = freeSpace ?? _df;

  static LocalBackupStore instance = LocalBackupStore();

  static const autoMark = '-auto';

  /// Cuántas copias automáticas se conservan.
  static const autoKept = 5;

  /// Al reinstalar Rensi, sus archivos de Descargas pasan a ser «de otra app».
  /// Con permiso, Android enseña los de audio, listas y subtítulos, pero nunca
  /// un `.json`. Donde hay selector de documentos se abre con él; en una TV no
  /// lo hay (comprobado en Google TV 12 y 16), y la copia se perdería.
  ///
  /// Por eso allí, además de la copia con su nombre de siempre, se guarda una
  /// gemela en esta subcarpeta, terminada en [visibleMark]. En la lista las dos
  /// son una.
  ///
  /// A la gemela también la ven otras apps con ese permiso: solo la tienen las
  /// copias nuevas cifradas o sin claves ([save]). Nunca se le hace a un archivo
  /// que ya estuviera: las antiguas sin contraseña llevan las claves, y con
  /// `.json` Android 11 y posteriores no se las enseñan a nadie.
  static const twinFolder = 'Para reinstalar';

  /// También acaban así, sin gemela, las copias de Descargas de las versiones de
  /// prueba: se siguen listando y restaurando.
  static const visibleMark = '.srt';

  /// La cabecera cabe de sobra en el principio del archivo.
  static const _headerBytes = 4096;

  static const _folder = 'backups';
  static const _downloadFolder = 'Rensi';

  final Future<List<Directory>> Function() _appDirectories;
  final List<String> _downloadRoots;
  final Future<int?> Function(String path) _freeSpace;

  static Future<List<Directory>> _externalDirectories() async {
    if (Platform.isAndroid) {
      final dirs = await getExternalStorageDirectories();
      if (dirs != null && dirs.isNotEmpty) return dirs;
    }
    return [await getApplicationSupportDirectory()];
  }

  // Dart no expone el espacio libre; `df` está en todos los Android.
  static Future<int?> _df(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      final result = await Process.run('/system/bin/df', ['-k', path]);
      final columns =
          '${result.stdout}'.trim().split('\n').last.split(RegExp(r'\s+'));
      return int.parse(columns[3]) * 1024;
    } catch (_) {
      return null;
    }
  }

  /// Sitios donde se puede escribir ahora mismo. El primero es siempre la
  /// carpeta de la app.
  Future<List<BackupLocation>> locations() async {
    final out = <BackupLocation>[];
    final dirs = await _appDirectories();
    for (var i = 0; i < dirs.length; i++) {
      await _addIfWritable(
        out,
        i == 0 ? BackupPlace.app : BackupPlace.usb,
        Directory('${dirs[i].path}/$_folder'),
      );
      if (i > 0) continue;
      for (final root in _downloadRoots) {
        if (!await Directory(root).exists()) continue;
        await _addIfWritable(
          out,
          BackupPlace.downloads,
          Directory('$root/$_downloadFolder'),
        );
      }
    }
    return out;
  }

  Future<void> _addIfWritable(
    List<BackupLocation> out,
    BackupPlace place,
    Directory dir,
  ) async {
    try {
      await dir.create(recursive: true);
      // Que la carpeta exista no significa que Android deje escribir en ella.
      final probe = File('${dir.path}/.rensi-probe');
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      out.add(
          BackupLocation(place, dir, freeBytes: await _freeSpace(dir.path)));
    } on FileSystemException {
      // Unidad de solo lectura, sin permiso o recién desconectada.
    }
  }

  /// El sitio preferido, o la carpeta de la app si ahora no está.
  Future<BackupLocation?> locationFor(String place) async {
    final all = await locations();
    return all.where((l) => l.place.name == place).firstOrNull ??
        all.firstOrNull;
  }

  /// Escribe la copia y comprueba lo escrito antes de darla por buena.
  Future<File> save(
    Uint8List bytes,
    BackupLocation location, {
    bool automatic = false,
    DateTime? now,
  }) async {
    final name = await BackupService.suggestedFileName(
      encrypted: BackupCodec.looksEncrypted(bytes),
      automatic: automatic,
      now: now,
    );
    final file = await _write(bytes, location.directory, name);
    if (automatic) await _rotate(location.directory);
    if (location.place == BackupPlace.downloads &&
        _safeInSight(bytes) &&
        await _needsTwin()) {
      try {
        final twins = await _twins(location.directory).create();
        await _write(bytes, twins, '$name$visibleMark');
        if (automatic) await _rotate(twins);
      } on FileSystemException catch (e) {
        // La copia ya está hecha y comprobada: esto no la estropea.
        debugPrint('copia gemela: ${e.osError?.errorCode}');
      }
    }
    return file;
  }

  static Directory _twins(Directory folder) =>
      Directory('${folder.path}/$twinFolder');

  static bool _safeInSight(Uint8List bytes) =>
      BackupCodec.looksEncrypted(bytes) ||
      BackupCodec.peekHeader(Uint8List.sublistView(
                  bytes, 0, min(bytes.length, _headerBytes)))
              ?.includesSecrets ==
          false;

  /// En una TV, aunque diga tener selector: algunos no funcionan.
  static Future<bool> _needsTwin() async {
    final files = SharedFiles.instance;
    return !await files.seesEveryFile() &&
        (ResponsiveHelper.isTelevisionDevice ||
            await files.hasSystemPicker() != true);
  }

  static Future<File> _write(
      Uint8List bytes, Directory folder, String name) async {
    final part = File('${folder.path}/$name.part');
    try {
      await part.writeAsBytes(bytes, flush: true);
      final written = await part.readAsBytes();
      if (!listEquals(written, bytes)) {
        throw FileSystemException('la copia escrita no coincide', part.path);
      }
      return await part.rename('${folder.path}/$name');
    } catch (_) {
      try {
        await part.delete();
      } catch (_) {/* no llegó a crearse */}
      rethrow;
    }
  }

  /// Borra una copia de la lista, con su gemela.
  Future<void> delete(LocalBackup backup) async {
    await backup.file.delete();
    try {
      await _twinOf(backup.file).delete();
    } on FileSystemException {/* no la tiene, o Android ya no deja */}
  }

  /// La otra mitad de una copia de Descargas: ver [twinFolder].
  static File _twinOf(File file) {
    final folder = file.parent;
    final name = _name(file.path);
    return _name(folder.path) == twinFolder
        ? File('${folder.parent.path}/${_withoutMark(name)}')
        : File('${_twins(folder).path}/$name$visibleMark');
  }

  /// Sustituye el contenido de una copia, y el de su gemela, sin cambiarle el
  /// nombre. O queda la nueva entera o la que había.
  Future<void> rewrite(LocalBackup backup, Uint8List bytes) async {
    final file = backup.file, twin = _twinOf(file);
    // La gemela primero: si se corta en medio, la otra sigue diciendo que queda
    // algo por hacer.
    if (await twin.exists()) {
      await _write(bytes, twin.parent, _name(twin.path));
    }
    await _write(bytes, file.parent, _name(file.path));
  }

  Future<void> _rotate(Directory dir) async {
    final autos = await dir
        .list()
        .where((e) => e is File && _isBackupName(e.path))
        .cast<File>()
        .where((f) => _name(f.path).contains('$autoMark.'))
        .toList();
    // La fecha va en el nombre, pero detrás del modelo: se ordena por ella.
    autos.sort((a, b) => _stamp(b.path).compareTo(_stamp(a.path)));
    for (final old in autos.skip(autoKept)) {
      try {
        await old.delete();
      } on FileSystemException {/* lo intentará la próxima */}
    }
  }

  static String _name(String path) => path.split(Platform.pathSeparator).last;

  static String _stamp(String path) =>
      RegExp(r'\d{8}-\d{6}').firstMatch(_name(path))?.group(0) ?? '';

  static String _withoutMark(String name) => name.endsWith(visibleMark)
      ? name.substring(0, name.length - visibleMark.length)
      : name;

  static bool _isBackupName(String path) {
    final name = _withoutMark(_name(path).toLowerCase());
    return name.endsWith('.json') || name.endsWith('.aipbak');
  }

  /// Las copias que hay en este aparato, de la más reciente a la más antigua.
  /// Incluye las que el usuario haya dejado en Descargas con su propio nombre.
  Future<List<LocalBackup>> list() async {
    final folders = <(BackupPlace, Directory)>[
      for (final l in await locations()) ...[
        (l.place, l.directory),
        if (l.place == BackupPlace.downloads) (l.place, _twins(l.directory)),
      ],
      for (final root in _downloadRoots)
        (BackupPlace.downloads, Directory(root)),
    ];
    return _collect(folders);
  }

  /// Como [list], mirando también donde ahora no se puede escribir, y con los
  /// archivos de copia que no se pueden leer o están rotos desde la cabecera.
  Future<(List<LocalBackup>, List<File>)> inspectAll() async {
    final dirs = await _appDirectories();
    final folders = <(BackupPlace, Directory)>[
      for (var i = 0; i < dirs.length; i++)
        (
          i == 0 ? BackupPlace.app : BackupPlace.usb,
          Directory('${dirs[i].path}/$_folder'),
        ),
      for (final root in _downloadRoots) ...[
        (BackupPlace.downloads, Directory('$root/$_downloadFolder')),
        (BackupPlace.downloads, _twins(Directory('$root/$_downloadFolder'))),
        (BackupPlace.downloads, Directory(root)),
      ],
    ];
    final unreadable = <File>[];
    final found = await _collect(folders, unreadable);
    return (found, unreadable);
  }

  /// Los nombres que pone Rensi: en Descargas hay `.json` de cualquiera.
  static bool _isOurName(String path) => _name(path).startsWith('rensi-backup');

  Future<List<LocalBackup>> _collect(
    List<(BackupPlace, Directory)> folders, [
    List<File>? unreadable,
  ]) async {
    final out = <LocalBackup>[];
    final seen = <String>{};
    for (final (place, dir) in folders) {
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File || !_isBackupName(entity.path)) continue;
          final twin = _name(dir.path) == twinFolder;
          if (twin && seen.contains(_withoutMark(_name(entity.path)))) continue;
          final backup = await _inspect(entity, place);
          if (backup == null) {
            if (_isOurName(entity.path)) unreadable?.add(entity);
            continue;
          }
          out.add(backup);
          if (place == BackupPlace.downloads) seen.add(_name(entity.path));
        }
      } on FileSystemException {/* carpeta que ya no está o sin permiso */}
    }
    return out..sort((a, b) => b.date.compareTo(a.date));
  }

  /// Null si el archivo no es una copia de Rensi. Lee solo el principio.
  static Future<LocalBackup?> _inspect(File file, BackupPlace place) async {
    try {
      final stat = await file.stat();
      final reader = await file.open();
      final Uint8List prefix;
      try {
        prefix = await reader.read(_headerBytes);
      } finally {
        await reader.close();
      }
      final encrypted = BackupCodec.looksEncrypted(prefix);
      final header = BackupCodec.peekHeader(prefix);
      if (!encrypted && header == null) return null;
      return LocalBackup(
        file: file,
        place: place,
        size: stat.size,
        date: header?.createdAt ?? stat.modified,
        encrypted: encrypted,
        header: header,
      );
    } on FileSystemException {
      return null;
    }
  }
}
