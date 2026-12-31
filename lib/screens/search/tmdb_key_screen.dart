import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/tmdb_credentials_service.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Pide la clave de TMDb desde Buscar. Devuelve true si se guardó.
class TmdbKeyScreen extends StatefulWidget {
  const TmdbKeyScreen({super.key});

  @override
  State<TmdbKeyScreen> createState() => _TmdbKeyScreenState();
}

class _TmdbKeyScreenState extends State<TmdbKeyScreen> {
  final _text = TextEditingController();
  final _field = FocusNode(debugLabel: 'tmdb:clave');
  bool _saving = false;

  @override
  void dispose() {
    _text.dispose();
    _field.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final value = _text.text.trim();
    if (value.isEmpty) {
      _field.requestFocus();
      return;
    }
    if (_saving) return;
    _saving = true;
    await TmdbCredentialsService.saveCredential(value);
    if (!mounted) return;
    RensiToast.show(context, context.loc.tmdb_credential_saved,
        icon: RensiIcons.check);
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return RensiScreen(
      appBar:
          m.isTv ? null : AppBar(title: Text(loc.tmdb_credential_label)),
      child: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: m.screenPadding,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (m.isTv) ...[
                    Semantics(
                      header: true,
                      child: Text(loc.tmdb_credential_label,
                          style: t.title.copyWith(color: c.text)),
                    ),
                    const SizedBox(height: RensiSpace.s2),
                  ],
                  Text(loc.tmdb_credential_missing,
                      style: t.body.copyWith(color: c.text2)),
                  const SizedBox(height: RensiSpace.s4),
                  TvFieldTraversal.editOnOk(
                    focusNode: _field,
                    builder: (context, field) => TextField(
                      controller: _text,
                      focusNode: field.focusNode,
                      readOnly: field.readOnly,
                      onTap: field.onTap,
                      onEditingComplete: field.onEditingComplete,
                      autofocus: true,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) {
                        if (!m.isTv) _save();
                      },
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        labelText: loc.tmdb_credential_field_label,
                      ),
                    ),
                  ),
                  const SizedBox(height: RensiSpace.s4),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: RensiButton.primary(
                      key: const ValueKey('f:tmdb:guardar'),
                      label: loc.save,
                      onPressed: _save,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
