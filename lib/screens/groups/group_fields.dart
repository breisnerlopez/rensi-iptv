import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/backup/device_model.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Recorta como lo hará el servicio: sin espacios de más y con tope.
String clipGroupText(String text, int max) {
  final t = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  return t.length > max ? t.substring(0, max).trim() : t;
}

/// El nombre que se propone a quien crea o se une: el modelo del aparato, que
/// es como los demás lo reconocerán. Se puede cambiar antes y después.
Future<String> defaultGroupNick() async {
  try {
    return clipGroupText(await DeviceModel.current(), GroupService.maxNick);
  } catch (_) {
    return '';
  }
}

/// Campo de texto corto con su tope a la vista («12 de 20»). En la TV no abre
/// el teclado hasta pulsar OK, como el resto de campos de la app.
class GroupTextField extends StatelessWidget {
  const GroupTextField({
    super.key,
    required this.controller,
    required this.label,
    required this.maxLength,
    this.onChanged,
    this.onSubmitted,
    this.autofocus = false,
    this.error,
  });

  final TextEditingController controller;
  final String label;
  final int maxLength;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;
  final bool autofocus;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final remote = MediaQuery.maybeNavigationModeOf(context) ==
        NavigationMode.directional;
    Widget named(Widget field) => remote
        // Con el mando, lo que se enfoca es la fila: que diga qué campo es.
        ? Semantics(
            label: label, value: controller.text, textField: true, child: field)
        : field;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => named(TvFieldTraversal(
      child: TextField(
        controller: controller,
        autofocus: autofocus,
        autocorrect: false,
        enableSuggestions: false,
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.done,
        inputFormatters: [LengthLimitingTextInputFormatter(maxLength)],
        style: RensiType.of(context).bodyLarge,
        decoration: InputDecoration(
          labelText: label,
          errorText: error,
          errorMaxLines: 3,
          counterText: l.grupos_chars_of(controller.text.characters.length, maxLength),
        ),
        onChanged: onChanged,
        onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
      ),
      )),
    );
  }
}
