import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:rensi_iptv/diagnostics/sensitive_mask.dart';

enum LogLevel { debug, info, warning, error }

@immutable
class LogEntry {
  const LogEntry(this.time, this.level, this.tag, this.message);

  final DateTime time;
  final LogLevel level;

  /// Qué parte de la app lo escribió: `flutter`, `update`, `player`…
  final String tag;
  final String message;

  String toJsonLine() => jsonEncode({
    't': time.millisecondsSinceEpoch,
    'l': level.index,
    'g': tag,
    'm': message,
  });

  /// Null si la línea está cortada (la app murió escribiéndola).
  static LogEntry? tryParse(String line) {
    try {
      final j = jsonDecode(line) as Map<String, dynamic>;
      return LogEntry(
        DateTime.fromMillisecondsSinceEpoch(j['t'] as int),
        LogLevel.values[j['l'] as int],
        j['g'] as String,
        j['m'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  String toText() {
    String two(int n) => n.toString().padLeft(2, '0');
    final d = time;
    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)} '
        '${level.name[0].toUpperCase()} $tag: $message';
  }
}

/// Registro circular de lo que pasa en la app: las últimas [memoryLimit]
/// entradas en memoria y hasta [diskLimit] bytes en disco, repartidos en dos
/// archivos (al llenarse el actual, sustituye al anterior).
///
/// Nunca sale del aparato por sí solo, y lo que se guarda ya va tachado por
/// [mask]: ni siquiera el archivo del disco contiene credenciales.
class DiagnosticLog extends ChangeNotifier {
  DiagnosticLog({
    this.memoryLimit = 500,
    this.diskLimit = 2 * 1024 * 1024,
    SensitiveMask? mask,
  }) : mask = mask ?? SensitiveMask();

  static final DiagnosticLog instance = DiagnosticLog();

  final int memoryLimit;
  final int diskLimit;
  SensitiveMask mask;

  final Queue<LogEntry> _entries = ListQueue();
  final StringBuffer _pending = StringBuffer();
  Directory? _dir;
  Timer? _flushTimer;
  int _size = 0;

  /// De la más antigua a la más reciente.
  List<LogEntry> get entries => List.unmodifiable(_entries);

  List<LogEntry> get errors => [
    for (final e in _entries)
      if (e.level == LogLevel.error) e,
  ];

  File _file(int n) => File('${_dir!.path}/registro.$n.jsonl');

  /// Empieza a guardar en [dir] y recupera lo último de la sesión anterior.
  void attach(Directory dir) {
    try {
      dir.createSync(recursive: true);
      _dir = dir;
      final before = <LogEntry>[];
      for (final n in const [1, 0]) {
        final file = _file(n);
        if (!file.existsSync()) continue;
        if (n == 0) _size = file.lengthSync();
        before.addAll(_tail(file).map(LogEntry.tryParse).whereType<LogEntry>());
      }
      final now = _entries.toList();
      _entries
        ..clear()
        ..addAll(before)
        ..addAll(now);
      _trim();
      for (final e in now) {
        _pending.writeln(e.toJsonLine());
      }
      flush();
    } catch (_) {
      _dir = null; // Sin disco sigue funcionando en memoria.
    }
  }

  /// Líneas del final de [file]: con el tope de memoria no hace falta más.
  static List<String> _tail(File file, {int bytes = 256 * 1024}) {
    final raf = file.openSync();
    try {
      final length = raf.lengthSync();
      if (length > bytes) raf.setPositionSync(length - bytes);
      return const LineSplitter().convert(
        utf8.decode(raf.readSync(bytes), allowMalformed: true),
      );
    } finally {
      raf.closeSync();
    }
  }

  void debug(String tag, Object? message) => add(LogLevel.debug, tag, message);
  void info(String tag, Object? message) => add(LogLevel.info, tag, message);
  void warning(String tag, Object? message) =>
      add(LogLevel.warning, tag, message);
  void error(String tag, Object? message, [StackTrace? stack]) => add(
    LogLevel.error,
    tag,
    stack == null ? message : '$message\n${_shortStack(stack)}',
  );

  static String _shortStack(StackTrace stack) =>
      stack.toString().trim().split('\n').take(25).join('\n');

  /// Un mismo error puede llegar cientos de veces por segundo (reconexión de un
  /// canal): se apunta una vez y se cuenta, y el disco se toca como mucho una
  /// vez por segundo.
  static const _burst = Duration(seconds: 1);
  String? _lastError;
  int _repeats = 0;
  final Stopwatch _sinceError = Stopwatch(), _sinceFlush = Stopwatch();

  void add(LogLevel level, String tag, Object? message) {
    if (level == LogLevel.error) {
      final key = '$tag|$message';
      final same =
          key == _lastError &&
          _sinceError.elapsed < const Duration(seconds: 10);
      if (same) {
        _repeats++;
        if (_dir != null) _flushTimer ??= Timer(_burst, flush);
        return;
      }
      _closeRepeats();
      _lastError = key;
      _sinceError
        ..reset()
        ..start();
    }
    _append(level, tag, message);
  }

  void _closeRepeats() {
    final n = _repeats;
    if (n == 0) return;
    _repeats = 0;
    final tag = _lastError!.split('|').first;
    _append(LogLevel.warning, tag, 'el error anterior se repitió $n veces');
  }

  void _append(LogLevel level, String tag, Object? message) {
    var text = mask(message).trim();
    if (text.isEmpty) return;
    if (text.length > 6000) text = '${text.substring(0, 6000)}…';
    final entry = LogEntry(DateTime.now(), level, tag, text);
    _entries.add(entry);
    _trim();
    if (_dir != null) {
      _pending.writeln(entry.toJsonLine());
      final first = !_sinceFlush.isRunning || _sinceFlush.elapsed >= _burst;
      if (_pending.length > diskLimit ~/ 8 ||
          (level == LogLevel.error && first)) {
        flush(); // Puede ser lo último que haga la app.
      } else if (level == LogLevel.error) {
        _flushTimer?.cancel();
        _flushTimer = Timer(_burst, flush);
      } else {
        _flushTimer ??= Timer(const Duration(seconds: 3), flush);
      }
    }
    notifyListeners();
  }

  void _trim() {
    while (_entries.length > memoryLimit) {
      _entries.removeFirst();
    }
  }

  void flush() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _closeRepeats();
    if (_dir == null || _pending.isEmpty) return;
    _sinceFlush
      ..reset()
      ..start();
    final bytes = utf8.encode(_pending.toString());
    _pending.clear();
    try {
      if (_size > 0 && _size + bytes.length > diskLimit ~/ 2) {
        final old = _file(1);
        if (old.existsSync()) old.deleteSync();
        _file(0).renameSync(old.path);
        _size = 0;
      }
      _file(0).writeAsBytesSync(bytes, mode: FileMode.append, flush: true);
      _size += bytes.length;
    } catch (_) {
      // Disco lleno o carpeta borrada: el registro nunca rompe la app.
    }
  }

  void clear() {
    _lastError = null;
    _repeats = 0;
    _entries.clear();
    _pending.clear();
    _size = 0;
    if (_dir != null) {
      for (final n in const [0, 1]) {
        try {
          final f = _file(n);
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
    }
    notifyListeners();
  }

  /// Deja de escribir en disco (tests).
  void detach() {
    flush();
    _flushTimer?.cancel();
    _flushTimer = null;
    _dir = null;
  }
}
