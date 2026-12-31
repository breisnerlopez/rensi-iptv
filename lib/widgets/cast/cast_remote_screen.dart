// Modo Mando: el teléfono hace de mando de la TV (cruceta, OK, atrás, menú y
// texto), haya o no algo reproduciéndose. También envía la configuración.
import 'package:rensi_iptv/design/design.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../controllers/cast_sender_controller.dart';
import '../../l10n/localization_extension.dart';
import '../../redesign/rensi_widgets.dart';
import '../../services/cast/cast_protocol_v2.dart';

Future<void> openCastRemote(
        BuildContext context, CastSenderController controller) =>
    Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
        builder: (_) => CastRemoteScreen(controller: controller)));

/// Confirma y envía a la TV todo lo que lleva una copia: listas, ajustes,
/// favoritos, historial, recordatorios, cuentas, claves y PIN.
Future<void> confirmSendConfiguration(
    BuildContext context, CastSenderController controller) async {
  final loc = context.loc;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(loc.cst_send_config),
      content: Text(loc.cst_send_config_body),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.cst_cancel)),
        FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(loc.cst_send)),
      ],
    ),
  );
  if (ok != true) return;
  final sent = await controller.sendConfiguration();
  messenger?.showSnackBar(SnackBar(
      content: Text(sent ? loc.cst_config_sent : loc.cst_config_rejected)));
}

class CastRemoteScreen extends StatefulWidget {
  const CastRemoteScreen({super.key, required this.controller});
  final CastSenderController controller;

  @override
  State<CastRemoteScreen> createState() => _CastRemoteScreenState();
}

class _CastRemoteScreenState extends State<CastRemoteScreen> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _key(String k) {
    HapticFeedback.selectionClick();
    widget.controller.sendRemoteKey(k);
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(title: Text(c.device?.name ?? loc.cst_remote_mode)),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                children: [
                  // Una cruceta física no se invierte en idiomas RTL.
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Column(
                      children: [
                        _button(RensiIcons.chevronUp, loc.cst_remote_up, 'up'),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _button(RensiIcons.chevronStart,
                                loc.cst_remote_left, 'left'),
                            _button(null, loc.cst_remote_ok, 'ok'),
                            _button(RensiIcons.chevronEnd,
                                loc.cst_remote_right, 'right'),
                          ],
                        ),
                        _button(RensiIcons.chevronDown, loc.cst_remote_down,
                            'down'),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _button(RensiIcons.back, loc.cst_remote_back, 'back'),
                      const SizedBox(width: 24),
                      _button(RensiIcons.more, loc.cst_remote_menu, 'menu'),
                    ],
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _text,
                    decoration: InputDecoration(
                      labelText: loc.cst_remote_text,
                      border: const OutlineInputBorder(),
                      suffixIcon: IconButton(
                        tooltip: loc.cst_send,
                        icon: const Icon(RensiIcons.check),
                        onPressed: _submit,
                      ),
                    ),
                    // Cada cambio reemplaza el texto del campo que tenga el foco
                    // en la TV.
                    onChanged: (v) => c.sendRemoteKey('text', text: v),
                    onSubmitted: (_) => _submit(),
                  ),
                  if (c.can(CastCap.config)) ...[
                    const SizedBox(height: 16),
                    TextButton.icon(
                      onPressed: () => confirmSendConfiguration(context, c),
                      icon: const Icon(RensiIcons.share),
                      label: Text(loc.cst_send_config,
                          textAlign: TextAlign.center),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _submit() {
    widget.controller.sendRemoteKey('enter');
    _text.clear();
  }

  Widget _button(IconData? icon, String label, String key) {
    final r = rensi(context);
    final ok = key == 'ok';
    return Padding(
      padding: const EdgeInsets.all(6),
      child: Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: ok ? r.accentInk : r.surface3,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => _key(key),
            child: SizedBox.square(
              dimension: 76,
              child: Center(
                child: icon == null
                    ? FittedBox(
                        child: Text(label,
                            style: TextStyle(
                                color: r.onAccent,
                                fontWeight: FontWeight.bold)))
                    : Icon(icon,
                        size: 32,
                        color: Theme.of(context).colorScheme.onSurface),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
