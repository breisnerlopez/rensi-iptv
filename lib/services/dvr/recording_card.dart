// La ficha de una grabación: un JSON pequeño junto al archivo
// (`Canal-20270101-210000.ts.json`) con lo que el vídeo no dice de sí mismo.
//
// Solo lleva lo que se ve en pantalla: canal, programa, por qué terminó y
// por dónde se dejó de ver. Nunca la dirección del canal (lleva el usuario y
// la clave del proveedor). Sin ficha, una grabación sigue valiendo: sale con
// el nombre del archivo.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Por qué terminó una grabación.
enum RecordingEnd {
  /// La paró quien la veía.
  stopped,

  /// Quedaba poco espacio.
  space,

  /// Donde se guarda no daba abasto.
  slow,

  /// Falló la escritura.
  error,

  /// Se cerró el canal o se cambió.
  channel,

  /// Llegó a la duración máxima de Ajustes.
  limit,

  /// La app se cerró a la fuerza; se recuperó al volver.
  killed,

  /// El canal se puso en pausa (o la app pasó a segundo plano).
  paused,

  /// El archivo llegó al tope de la unidad (4 GB en FAT32).
  fileLimit,

  /// El proveedor dejó de dar el canal y no volvió.
  provider,

  /// La unidad donde se grababa dejó de estar (un USB retirado).
  storage;

  static RecordingEnd? parse(Object? name) {
    for (final v in values) {
      if (v.name == name) return v;
    }
    return null;
  }
}

@immutable
class RecordingCard {
  const RecordingCard({
    this.channel = '',
    this.program = '',
    this.end,
    this.watched = Duration.zero,
    this.seen = false,
    this.title = '',
    this.locked = false,
    this.gap = false,
    this.partial = false,
  });

  /// Empezó por lo ya visto y le falta un trozo en medio (lo ya visto dejó
  /// de guardarse mientras se copiaba).
  final bool gap;

  /// No dio tiempo a copiar todo lo ya visto antes de cerrarla.
  final bool partial;

  /// De un canal protegido (categoría oculta o con PIN, canal con candado,
  /// contenido para adultos) o grabada en incógnito: hereda la protección.
  /// Su archivo lleva un nombre neutro y esta ficha, que va junto al vídeo
  /// (quizá en un USB), NO dice ni el canal ni el programa: esos nombres se
  /// guardan aparte, en la carpeta privada de la app ([privateDir]).
  final bool locked;

  /// Dónde se guardan los nombres de las grabaciones protegidas: dentro de
  /// la carpeta de la app, nunca en una unidad externa. Lo pone `DvrService`.
  static String? privateDir;

  static File? _privateFor(String recordingPath) {
    final dir = privateDir;
    if (dir == null) return null;
    return File('$dir/${recordingPath.split('/').last}$suffix');
  }

  /// El nombre del canal tal como se veía (el del archivo va sin acentos).
  final String channel;

  /// El programa de la guía al empezar; vacío si el canal no tiene guía.
  final String program;

  /// Null mientras se graba.
  final RecordingEnd? end;

  /// Por dónde se dejó de ver, para continuar.
  final Duration watched;

  /// Vista hasta el final.
  final bool seen;

  /// El nombre que le puso el usuario (solo se puede en el teléfono).
  final String title;

  static const suffix = '.json';
  static const _maxBytes = 16 * 1024;

  static File fileFor(String recordingPath) => File('$recordingPath$suffix');

  RecordingCard copyWith({
    RecordingEnd? end,
    Duration? watched,
    bool? seen,
    String? title,
    bool? gap,
    bool? partial,
  }) =>
      RecordingCard(
        channel: channel,
        program: program,
        end: end ?? this.end,
        watched: watched ?? this.watched,
        seen: seen ?? this.seen,
        title: title ?? this.title,
        locked: locked,
        gap: gap ?? this.gap,
        partial: partial ?? this.partial,
      );

  Map<String, Object?> toJson() => {
        'v': 1,
        if (locked) 'locked': true,
        if (gap) 'gap': true,
        if (partial) 'partial': true,
        if (!locked && channel.isNotEmpty) 'channel': channel,
        if (!locked && program.isNotEmpty) 'program': program,
        if (end != null) 'end': end!.name,
        if (watched > Duration.zero) 'watched_ms': watched.inMilliseconds,
        if (seen) 'seen': true,
        if (!locked && title.isNotEmpty) 'title': title,
      };

  static String _text(Object? v) {
    if (v is! String) return '';
    // Una ficha ajena (un USB tocado fuera) no mete textos enormes ni saltos.
    final clean = v.replaceAll(RegExp(r'[\u0000-\u001f]'), ' ').trim();
    return clean.length > 120 ? clean.substring(0, 120) : clean;
  }

  /// La ficha de [recordingPath]; null si no tiene o no se entiende.
  static RecordingCard? read(String recordingPath) {
    try {
      final f = fileFor(recordingPath);
      if (!f.existsSync() || f.lengthSync() > _maxBytes) return null;
      final json = jsonDecode(f.readAsStringSync());
      if (json is! Map) return null;
      final ms = json['watched_ms'];
      final locked = json['locked'] == true;
      // Los nombres de una protegida están aparte (si se grabó aquí).
      Object? names = json;
      if (locked) {
        names = null;
        try {
          final private = _privateFor(recordingPath);
          if (private != null &&
              private.existsSync() &&
              private.lengthSync() <= _maxBytes) {
            names = jsonDecode(private.readAsStringSync());
          }
        } catch (_) {}
      }
      final n = names is Map ? names : const <Object?, Object?>{};
      return RecordingCard(
        channel: _text(n['channel']),
        program: _text(n['program']),
        end: RecordingEnd.parse(json['end']),
        watched: Duration(milliseconds: ms is int && ms > 0 ? ms : 0),
        seen: json['seen'] == true,
        title: _text(n['title']),
        locked: locked,
        gap: json['gap'] == true,
        partial: json['partial'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  /// Guarda la ficha (entera, y luego cambia el nombre: un corte a media
  /// escritura no deja media ficha). Falso si no se pudo. Nunca lanza.
  bool write(String recordingPath) {
    try {
      final f = fileFor(recordingPath);
      final tmp = File('${f.path}.tmp')
        ..writeAsStringSync(jsonEncode(toJson()), flush: true);
      tmp.renameSync(f.path);
      if (locked) {
        final private = _privateFor(recordingPath);
        if (private != null) {
          private.parent.createSync(recursive: true);
          final t = File('${private.path}.tmp')
            ..writeAsStringSync(
                jsonEncode({
                  if (channel.isNotEmpty) 'channel': channel,
                  if (program.isNotEmpty) 'program': program,
                  if (title.isNotEmpty) 'title': title,
                }),
                flush: true);
          t.renameSync(private.path);
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static void delete(String recordingPath) {
    for (final path in [
      fileFor(recordingPath).path,
      '${fileFor(recordingPath).path}.tmp',
      if (_privateFor(recordingPath) case final p?) ...[p.path, '${p.path}.tmp'],
    ]) {
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }
}
