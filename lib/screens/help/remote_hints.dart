import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';

/// Ayudas breves que enseñan lo que no se ve («Mantén OK para más opciones»).
/// Cada una sale unas pocas veces y no vuelve; las cuentas viajan en la copia.
class RemoteHints extends ChangeNotifier {
  static final RemoteHints instance = RemoteHints();

  Map<String, int>? _counts;
  bool _enabled = true;
  Future<void>? _loading;

  Future<void> _load() => _loading ??= () async {
    _enabled = await UserPreferences.getShowRemoteHints();
    _counts = await UserPreferences.getRemoteHintCounts();
  }();

  /// Verdadero si toca enseñar [id], y lo cuenta como enseñada.
  Future<bool> claim(String id, {int max = 3}) async {
    await _load();
    final counts = _counts!;
    final seen = counts[id] ?? 0;
    if (!_enabled || seen >= max) return false;
    counts[id] = seen + 1;
    await UserPreferences.setRemoteHintCounts(counts);
    return true;
  }

  /// Ajuste «Mostrar ayudas del mando». Al activarlo vuelven a empezar.
  Future<void> setEnabled(bool value) async {
    await _load();
    _enabled = value;
    if (value) _counts!.clear();
    await UserPreferences.setShowRemoteHints(value);
    await UserPreferences.setRemoteHintCounts(_counts!);
    notifyListeners();
  }

  /// Tras restaurar una copia, o entre tests.
  void reset() {
    _loading = null;
    _counts = null;
  }
}

/// Línea de ayuda para el pie de una pantalla de TV. No recibe el foco, no
/// ocupa sitio cuando ya se aprendió y no aparece en el móvil.
class RemoteHintLine extends StatefulWidget {
  const RemoteHintLine({
    super.key,
    required this.id,
    required this.text,
    this.max = 3,
  });

  /// Qué enseña: `long_press_ok`, `player_down`…
  final String id;
  final String text;
  final int max;

  @override
  State<RemoteHintLine> createState() => _RemoteHintLineState();
}

class _RemoteHintLineState extends State<RemoteHintLine> {
  bool _show = false, _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked || !RensiFormFactor.of(context).isTv) return;
    _asked = true;
    unawaited(
      RemoteHints.instance.claim(widget.id, max: widget.max).then((v) {
        if (mounted && v) setState(() => _show = true);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_show) return const SizedBox.shrink();
    final c = RensiColors.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(RensiIcons.info, size: 16, color: c.text2),
        const SizedBox(width: RensiSpace.s2),
        Flexible(
          child: Text(
            widget.text,
            style: RensiType.of(context).label.copyWith(color: c.text2),
          ),
        ),
      ],
    );
  }
}
