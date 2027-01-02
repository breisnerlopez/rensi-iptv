import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/drive/drive_ui.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';
import '../../widgets/tv_only_guard.dart';

/// Pide una contraseña nueva para las copias, dos veces: si se teclea mal, la
/// copia no se podría abrir.
Future<String?> askNewDrivePassphrase(BuildContext context) =>
    Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const _PassphraseScreen()),
    );

class _PassphraseScreen extends StatefulWidget {
  const _PassphraseScreen();

  @override
  State<_PassphraseScreen> createState() => _PassphraseScreenState();
}

class _PassphraseScreenState extends State<_PassphraseScreen> {
  static const _minLength = 4;

  final _first = TextEditingController();
  final _second = TextEditingController();
  final _secondFocus = FocusNode();
  String? _error;
  bool _visible = false;

  @override
  void dispose() {
    _first.dispose();
    _second.dispose();
    _secondFocus.dispose();
    super.dispose();
  }

  void _submit() {
    final l = context.loc;
    if (_first.text.length < _minLength) {
      return setState(() => _error = l.drv_pass_short(_minLength));
    }
    if (_first.text != _second.text) {
      return setState(() => _error = l.drv_pass_mismatch);
    }
    Navigator.of(context).pop(_first.text);
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    required Key key,
    bool autofocus = false,
    FocusNode? focusNode,
    required VoidCallback onDone,
    TextInputAction action = TextInputAction.done,
  }) =>
      Padding(
        padding: const EdgeInsets.only(bottom: RensiSpace.s3),
        child: TvFieldTraversal(
          child: TextField(
            key: key,
            controller: controller,
            focusNode: focusNode,
            autofocus: autofocus,
            obscureText: !_visible,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: action,
            decoration: InputDecoration(labelText: label),
            onSubmitted: (_) => onDone(),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) =>
      TvOnlyGuard(reason: 'clave de la copia', child: _guarded(context));

  Widget _guarded(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final error = _error;
    return DrivePage(
      title: l.drv_pass_title,
      child: DriveSettingsList(children: [
        Text(l.drv_pass_new_help, style: t.bodyLarge),
        const SizedBox(height: RensiSpace.s4),
        _field(
          _first,
          l.drv_pass_field,
          key: const ValueKey('f:drive-clave:campo'),
          autofocus: true,
          action: TextInputAction.next,
          onDone: _secondFocus.requestFocus,
        ),
        _field(
          _second,
          l.drv_pass_repeat,
          key: const ValueKey('f:drive-clave:repetir'),
          focusNode: _secondFocus,
          onDone: _submit,
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: RensiSpace.s3),
            child: Text(error, style: t.body.copyWith(color: c.errorText)),
          ),
        RensiListRow.toggle(
          key: const ValueKey('f:drive-clave:ver'),
          title: l.drv_pass_show,
          on: _visible,
          onChanged: (v) => setState(() => _visible = v),
        ),
        const SizedBox(height: RensiSpace.s3),
        Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
          RensiButton.primary(
            key: const ValueKey('f:drive-clave:aceptar'),
            label: l.drv_accept,
            onPressed: _submit,
          ),
          RensiButton(
            key: const ValueKey('f:drive-clave:cancelar'),
            label: l.drv_cancel,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]),
      ]),
    );
  }
}
