import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Muestra de un color, con su nombre si lo tiene.
class SettingSwatch extends StatelessWidget {
  const SettingSwatch({super.key, required this.color, this.label});

  final Color color;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final tone = RensiTone.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(end: RensiSpace.s2),
            child: ExcludeSemantics(
              child: Text(label!,
                  style: (m.isTv ? t.label : t.body)
                      .copyWith(color: tone.secondary)),
            ),
          ),
        Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: tone.secondary, width: 1.5),
          ),
        ),
      ],
    );
  }
}

/// Panel con las opciones de un ajuste. Null = ATRÁS.
Future<T?> askSettingChoice<T extends Object>(
  BuildContext context, {
  required String title,
  required List<(T, String)> options,
  required T current,
  Color Function(T value)? swatch,
}) {
  if (swatch == null) {
    return remoteNavigable(context, () => showRensiChoice<T>(context,
        title: title, options: options, current: current));
  }
  final active = options.indexWhere((o) => o.$1 == current);
  return remoteNavigable(context, () => showRensiPanel<T>(
    context,
    title: title,
    builder: (context) => ListView(
      shrinkWrap: true,
      padding: EdgeInsets.zero,
      children: [
        for (final (i, (value, label)) in options.indexed)
          RensiListRow(
            key: ValueKey('f:opcion:$i'),
            title: label,
            leading: SettingSwatch(color: swatch(value)),
            selected: i == active,
            autofocus: i == (active < 0 ? 0 : active),
            onPressed: () => Navigator.of(context).pop(value),
          ),
      ],
    ),
  ));
}

/// Pide un texto. Null si se cancela. Con [url], no deja guardar algo que no
/// sea una dirección http(s) (vacío sí: quita el ajuste).
Future<String?> askSettingText(
  BuildContext context, {
  required String title,
  String? message,
  String initial = '',
  String? hint,
  bool secret = false,
  bool url = false,
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(
        title: title,
        message: message,
        initial: initial,
        hint: hint,
        secret: secret,
        url: url,
      ),
    );

bool isWebAddress(String text) {
  final uri = Uri.tryParse(text);
  return uri != null &&
      (uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.host.isNotEmpty;
}

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.message,
    required this.initial,
    required this.hint,
    required this.secret,
    required this.url,
  });

  final String title, initial;
  final String? message, hint;
  final bool secret, url;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initial);
  final _field = FocusNode(debugLabel: 'ajuste-texto');
  bool _invalid = false;

  @override
  void dispose() {
    _text.dispose();
    _field.dispose();
    super.dispose();
  }

  void _save() {
    final value = _text.text.trim();
    if (widget.url && value.isNotEmpty && !isWebAddress(value)) {
      setState(() => _invalid = true);
      _field.requestFocus();
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return RensiTextScale(
      child: Builder(builder: (context) {
        final c = RensiColors.of(context);
        final t = RensiType.of(context);
        return AlertDialog(
          // El teclado del sistema deja media pantalla libre en la TV.
          scrollable: true,
          backgroundColor: c.surface,
          insetPadding: EdgeInsets.all(RensiMetrics.of(context).marginV),
          title: Text(widget.title, style: t.title.copyWith(color: c.text)),
          content: SizedBox(
            width: ResponsiveHelper.maxActionWidth,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (widget.message != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: RensiSpace.s3),
                    child: Text(widget.message!,
                        style: t.body.copyWith(color: c.text2)),
                  ),
                TvFieldTraversal.editOnOk(
                  focusNode: _field,
                  builder: (context, field) => TextField(
                    controller: _text,
                    autofocus: true,
                    focusNode: field.focusNode,
                    readOnly: field.readOnly,
                    onTap: field.onTap,
                    onEditingComplete: field.onEditingComplete,
                    obscureText: widget.secret,
                    keyboardType: widget.url ? TextInputType.url : null,
                    autocorrect: false,
                    textInputAction: TextInputAction.done,
                    style: t.bodyLarge.copyWith(color: c.text),
                    onChanged: (_) {
                      if (_invalid) setState(() => _invalid = false);
                    },
                    // Con mando, «Listo» cierra el teclado y vuelve al campo.
                    onSubmitted: ResponsiveHelper.isTenFoot(context)
                        ? null
                        : (_) => _save(),
                    decoration: InputDecoration(
                      hintText: widget.hint,
                      errorText: _invalid ? loc.aju_bad_address : null,
                      // Con error el borde sigue diciendo dónde está el foco. En
                      // la TV lo pone el tema: el anillo y, por dentro, el rojo.
                      focusedErrorBorder: ResponsiveHelper.isTenFoot(context)
                          ? null
                          : OutlineInputBorder(
                              borderRadius: RensiRadius.controlAll,
                              borderSide: BorderSide(color: c.focus, width: 2),
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            RensiButton(
              key: const ValueKey('f:ajuste-texto:cancelar'),
              label: loc.cancel,
              onPressed: () => Navigator.of(context).pop(),
            ),
            RensiButton.primary(
              key: const ValueKey('f:ajuste-texto:guardar'),
              label: loc.save,
              onPressed: _save,
            ),
          ],
        );
      }),
    );
  }
}
