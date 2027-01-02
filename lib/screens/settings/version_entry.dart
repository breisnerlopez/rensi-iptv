import 'package:flutter/material.dart';
import 'package:rensi_iptv/alma/sala.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

import 'registry/settings_entry.dart';
import 'settings_store.dart';

/// La fila de la versión. Es un dato, como cualquier [InfoEntry]… y la puerta
/// de la sala de atrás: con «Juegos de la sala de atrás» encendido, OK cinco
/// veces seguidas sobre ella abre el juego (a la tercera da una pista). Al
/// cerrarlo, el foco vuelve a esta fila.
///
/// Apagado (o con la app cerrada con PIN) es la fila de siempre: OK no hace
/// nada y aquí no se cuenta nada. No hay temporizador: la cuenta vuelve a
/// cero cuando la fila pierde el foco.
class VersionEntry extends InfoEntry {
  const VersionEntry({
    required super.id,
    required super.category,
    required super.title,
    super.value,
    super.group,
    super.order,
  });

  /// El tipo de su fila (para pruebas).
  @visibleForTesting
  static const Type fila = _VersionRow;

  @override
  Widget build(BuildContext context, SettingsStore store, EntryHost host) =>
      _VersionRow(
        title: title(context.loc),
        value: value?.call(context.loc, store),
        host: host,
      );
}

class _VersionRow extends StatefulWidget {
  const _VersionRow({required this.title, required this.value, required this.host});
  final String title;
  final String? value;
  final EntryHost host;

  @override
  State<_VersionRow> createState() => _VersionRowState();
}

class _VersionRowState extends State<_VersionRow> {
  int _toques = 0;

  void _toque() {
    if (!salaDisponible(context)) return;
    _toques++;
    if (_toques == salaPista) {
      RensiToast.show(context, context.loc.jue_hint);
    } else if (_toques >= salaToques) {
      _toques = 0;
      RensiToast.hide();
      abrirSala(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Se mira al pintar, sin oyentes: con la sala cerrada (apagada, o con
    // algo reproduciéndose o enviándose) es una fila de información.
    final disponible = salaDisponible(context);
    return Semantics(
        // Para el lector de pantalla es un dato, no un botón (pulsarla no
        // hace nada que se pueda anunciar), pero se puede pulsar igual.
        container: true,
        label: widget.title,
        value: widget.value,
        onTap: disponible ? _toque : null,
        child: ExcludeSemantics(
          child: RensiListRow(
            title: widget.title,
            subtitleLines: 4,
            value: widget.value,
            onPressed: disponible ? _toque : null,
            focusNode: widget.host.focusNode,
            onFocusChange: (focused) {
              if (!focused) _toques = 0;
              widget.host.onFocusChange?.call(focused);
            },
          ),
        ),
      );
  }
}
