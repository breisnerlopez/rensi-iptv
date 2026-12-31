import 'package:flutter/material.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/resume_point.dart';

/// Decide por qué sección se abre la app antes de montar el Inicio de la lista.
/// Solo cuenta la primera vez en cada arranque y si nadie pidió una sección.
class StartGate extends StatefulWidget {
  const StartGate({
    super.key,
    required this.playlist,
    required this.initialIndex,
    required this.builder,
  });

  final Playlist playlist;
  final int initialIndex;
  final Widget Function(BuildContext context, StartPlan plan) builder;

  @override
  State<StartGate> createState() => _StartGateState();
}

class _StartGateState extends State<StartGate> {
  StartPlan? _plan;

  @override
  void initState() {
    super.initState();
    final asked = StartPlan(AppSection.fromIndex(widget.initialIndex));
    if (widget.initialIndex != 0) {
      _plan = asked;
      return;
    }
    ResumePoint.launch(widget.playlist.id).then((plan) {
      if (mounted) setState(() => _plan = plan ?? asked);
    });
  }

  @override
  Widget build(BuildContext context) {
    final plan = _plan;
    return plan == null ? const Scaffold() : widget.builder(context, plan);
  }
}
