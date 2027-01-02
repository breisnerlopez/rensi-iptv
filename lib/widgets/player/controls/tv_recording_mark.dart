// Marca de «grabando»: punto rojo y lo que lleva, siempre visible.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/player_tokens.dart';
import 'package:rensi_iptv/design/rensi_tokens.dart';

/// «02:35», «1:02:35».
String recordingElapsed(Duration d) {
  final s = d.isNegative ? 0 : d.inSeconds;
  String two(int n) => n.toString().padLeft(2, '0');
  final h = s ~/ 3600;
  final m = (s % 3600) ~/ 60;
  return h > 0 ? '$h:${two(m)}:${two(s % 60)}' : '${two(m)}:${two(s % 60)}';
}

class TvRecordingMark extends StatefulWidget {
  const TvRecordingMark({
    super.key,
    required this.since,
    required this.label,
    this.spoken,
    this.now = DateTime.now,
  });
  final DateTime since;
  final String label;

  /// Lo que oye quien usa un lector de pantalla, con los minutos que lleva
  /// («Grabando, 12 minutos»): «REC 12:03» leído en voz alta no dice nada.
  final String Function(int minutes)? spoken;

  /// El reloj (las pruebas llevan el suyo).
  final DateTime Function() now;

  @override
  State<TvRecordingMark> createState() => _TvRecordingMarkState();
}

class _TvRecordingMarkState extends State<TvRecordingMark> {
  late final Timer _timer =
      Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    _timer; // arranca el segundero
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = recordingElapsed(widget.now().difference(widget.since));
    final minutes = widget.now().difference(widget.since).inMinutes;
    return Semantics(
      label: widget.spoken?.call(minutes < 0 ? 0 : minutes) ??
          '${widget.label} $elapsed',
      // El texto pintado no se lee además: ya está dicho.
      excludeSemantics: true,
      child: Container(
        key: const ValueKey('player_recording_mark'),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
            color: PlayerTokens.overVideo, borderRadius: RensiRadius.badgeAll),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            width: 10,
            height: 10,
            decoration:
                BoxDecoration(color: PlayerTokens.live, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text('${widget.label} $elapsed', style: PlayerTokens.bodyStrong),
        ]),
      ),
    );
  }
}
