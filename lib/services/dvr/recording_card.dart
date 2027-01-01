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
  provider;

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
  });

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
  }) =>
      RecordingCard(
        channel: channel,
        program: program,
        end: end ?? this.end,
        watched: watched ?? this.watched,
        seen: seen ?? this.seen,
        title: title ?? this.title,
      );

  Map<String, Object?> toJson() => {
        'v': 1,
        if (channel.isNotEmpty) 'channel': channel,
        if (program.isNotEmpty) 'program': program,
        if (end != null) 'end': end!.name,
        if (watched > Duration.zero) 'watched_ms': watched.inMilliseconds,
        if (seen) 'seen': true,
        if (title.isNotEmpty) 'title': title,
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
      return RecordingCard(
        channel: _text(json['channel']),
        program: _text(json['program']),
        end: RecordingEnd.parse(json['end']),
        watched: Duration(milliseconds: ms is int && ms > 0 ? ms : 0),
        seen: json['seen'] == true,
        title: _text(json['title']),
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
      return true;
    } catch (_) {
      return false;
    }
  }

  static void delete(String recordingPath) {
    for (final path in [
      fileFor(recordingPath).path,
      '${fileFor(recordingPath).path}.tmp',
    ]) {
      try {
        final f = File(path);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }
}
