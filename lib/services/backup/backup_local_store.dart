import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../backup_service.dart';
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
///   sobrevive a desinstalar la app o borrar sus datos (ver [visibleMark]);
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
  /// un `.json`; y en una TV no hay selector con el que abrirlo. Por eso las
  /// copias de esa carpeta se llaman `….json.srt`: es lo que permite volver a
  /// encontrarlas (comprobado en Google TV 12 y 16).
  static const visibleMark = '.srt';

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
    final plain = await BackupService.suggestedFileName(
      encrypted: BackupCodec.looksEncrypted(bytes),
      automatic: automatic,
      now: now,
    );
    final name = location.place == BackupPlace.downloads
        ? '$plain$visibleMark'
        : plain;
    final part = File('${location.directory.path}/$name.part');
    try {
      await part.writeAsBytes(bytes, flush: true);
      final written = await part.readAsBytes();
      if (written.length != bytes.length ||
          !Iterable<int>.generate(bytes.length)
              .every((i) => written[i] == bytes[i])) {
        throw FileSystemException('la copia escrita no coincide', part.path);
      }
      final file = await part.rename('${location.directory.path}/$name');
      if (automatic) await _rotate(location.directory);
      return file;
    } catch (_) {
      try {
        await part.delete();
      } catch (_) {/* no llegó a crearse */}
      rethrow;
    }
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

  static bool _isBackupName(String path) {
    var name = _name(path).toLowerCase();
    if (name.endsWith(visibleMark)) {
      name = name.substring(0, name.length - visibleMark.length);
    }
    return name.endsWith('.json') || name.endsWith('.aipbak');
  }

  /// Pone [visibleMark] a las copias que versiones anteriores dejaron en
  /// Descargas. Solo puede hacerse mientras son de esta instalación.
  Future<void> keepFindable() async {
    for (final root in _downloadRoots) {
      try {
        final dir = Directory('$root/$_downloadFolder');
        if (!await dir.exists()) continue;
        final old = await dir
            .list(followLinks: false)
            .where((e) =>
                e is File &&
                _isBackupName(e.path) &&
                !e.path.toLowerCase().endsWith(visibleMark))
            .toList();
        for (final file in old) {
          await file.rename('${file.path}$visibleMark');
        }
      } on FileSystemException {/* sin permiso: siguen como estaban */}
    }
  }

  /// Las copias que hay en este aparato, de la más reciente a la más antigua.
  /// Incluye las que el usuario haya dejado en Descargas con su propio nombre.
  Future<List<LocalBackup>> list() async {
    await keepFindable();
    final folders = <(BackupPlace, Directory)>[
      for (final l in await locations()) (l.place, l.directory),
      for (final root in _downloadRoots)
        (BackupPlace.downloads, Directory(root)),
    ];
    final out = <LocalBackup>[];
    for (final (place, dir) in folders) {
      try {
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is! File || !_isBackupName(entity.path)) continue;
          final backup = await _inspect(entity, place);
          if (backup != null) out.add(backup);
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
        prefix = await reader.read(4096);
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
