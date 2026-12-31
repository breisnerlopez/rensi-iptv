import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Campo de texto de las pantallas de la guía. En TV recibe el foco como una
/// fila más y OK abre el teclado (contrato §4.6).
class EpgTextField extends StatelessWidget {
  const EpgTextField({
    super.key,
    required this.controller,
    required this.label,
    this.icon,
    this.hint,
    this.error,
    this.keyboardType,
    this.onChanged,
    this.onDone,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String label;
  final IconData? icon;
  final String? hint, error;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onDone;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    OutlineInputBorder border(Color color, double width) => OutlineInputBorder(
          borderRadius: RensiRadius.controlAll,
          borderSide: BorderSide(color: color, width: width),
        );
    return TvFieldTraversal.editOnOk(
      builder: (context, field) => TextField(
        controller: controller,
        focusNode: field.focusNode,
        autofocus: autofocus,
        readOnly: field.readOnly,
        onTap: field.onTap,
        onEditingComplete: () {
          // Fuera de TV, «Hecho» cierra el teclado como siempre.
          (field.onEditingComplete ?? field.focusNode.unfocus)();
          onDone?.call();
        },
        onChanged: onChanged,
        keyboardType: keyboardType,
        autocorrect: false,
        style: t.bodyLarge.copyWith(color: c.text),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          errorText: error,
          filled: true,
          fillColor: c.surface2,
          labelStyle: t.body.copyWith(color: c.text2),
          hintStyle: t.body.copyWith(color: c.text3),
          errorStyle: t.label.copyWith(color: c.errorText),
          prefixIcon: icon == null ? null : Icon(icon, color: c.text2),
          border: border(c.hairline, 1),
          enabledBorder: border(c.hairline, 1),
          focusedBorder: border(c.focus, RensiFocusSpec.ringWidth),
        ),
      ),
    );
  }
}
