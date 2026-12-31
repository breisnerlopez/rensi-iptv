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
  const BackupLocation(
    this.place,
    this.directory, {
    this.freeBytes,
    this.public = false,
  });
  final BackupPlace place;
  final Directory directory;

  /// Está fuera de las carpetas de la app: sigue ahí al desinstalarla.
  final bool public;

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
/// - lo mismo en cada unidad USB o tarjeta que Android exponga: su
///   `Download/Rensi` (desde Android 11) o, si no se puede, la carpeta de la app
///   en ella, que Android borra al desinstalar.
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
  /// A la gemela también la ven otras apps con ese permiso, y sin contraseña
  /// lleva las claves: las pantallas lo dicen. Solo se hace al guardar una copia
  /// nueva ([save]), nunca a un archivo que ya estuviera.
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
      final own = Directory('${dirs[i].path}/$_folder');
      if (i > 0) {
        final public = _publicOf(dirs[i]);
        if (public == null ||
            !await _addIfWritable(out, BackupPlace.usb, public, public: true)) {
          await _addIfWritable(out, BackupPlace.usb, own);
        }
        continue;
      }
      await _addIfWritable(out, BackupPlace.app, own);
      for (final root in _downloadRoots) {
        if (!await Directory(root).exists()) continue;
        await _addIfWritable(
          out,
          BackupPlace.downloads,
          Directory('$root/$_downloadFolder'),
          public: true,
        );
      }
    }
    return out;
  }

  /// `Download/Rensi` de la unidad en la que está la carpeta [own] de la app
  /// (`<unidad>/Android/data/<paquete>/files`).
  static Directory? _publicOf(Directory own) {
    final at = own.path.indexOf('/Android/data/');
    return at <= 0
        ? null
        : Directory('${own.path.substring(0, at)}/Download/$_downloadFolder');
  }

  Future<bool> _addIfWritable(
    List<BackupLocation> out,
    BackupPlace place,
    Directory dir, {
    bool public = false,
  }) async {
    try {
      await dir.create(recursive: true);
      // Que la carpeta exista no significa que Android deje escribir en ella.
      final probe = File('${dir.path}/.rensi-probe');
      await probe.writeAsString('ok', flush: true);
      await probe.delete();
      out.add(BackupLocation(place, dir,
          freeBytes: await _freeSpace(dir.path), public: public));
      return true;
    } on FileSystemException {
      // Unidad de solo lectura, sin permiso o recién desconectada.
      return false;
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
    if (location.public &&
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
        if (l.public) (l.place, _twins(l.directory)),
      ],
      // Las que las versiones anteriores dejaron en la carpeta de la app del USB.
      for (final d in (await _appDirectories()).skip(1))
        if (_publicOf(d) != null)
          (BackupPlace.usb, Directory('${d.path}/$_folder')),
      for (final root in _downloadRoots)
        (BackupPlace.downloads, Directory(root)),
    ];
    final out = <LocalBackup>[];
    final seen = <String>{}, visited = <String>{};
    for (final (place, dir) in folders) {
      if (!visited.add(dir.path)) continue;
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File || !_isBackupName(entity.path)) continue;
          final twin = _name(dir.path) == twinFolder;
          final at = '${dir.path}/${_withoutMark(_name(entity.path))}';
          if (twin && seen.contains(at)) continue;
          final backup = await _inspect(entity, place);
          if (backup == null) continue;
          out.add(backup);
          // Donde estaría su gemela, sin la marca.
          seen.add('${_twins(dir).path}/${_name(entity.path)}');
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
