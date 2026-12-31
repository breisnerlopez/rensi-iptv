import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/services/trakt/trakt_models.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';
import 'package:rensi_iptv/widgets/tv/focus_highlight.dart';
import 'package:rensi_iptv/widgets/tv/tv_field_traversal.dart';

/// Mensaje para el usuario de cada fallo de Trakt.
String traktErrorText(BuildContext context, TraktErrorKind kind) {
  final loc = context.loc;
  return switch (kind) {
    TraktErrorKind.network => loc.trk_err_network,
    TraktErrorKind.rateLimited => loc.trk_err_busy,
    TraktErrorKind.client => loc.trk_err_client,
    TraktErrorKind.locked => loc.trk_err_locked,
    TraktErrorKind.accountLimit => loc.trk_limit,
    TraktErrorKind.sessionExpired ||
    TraktErrorKind.unauthorized =>
      loc.trk_reconnect_sub,
    _ => loc.trk_err_server,
  };
}

/// «Hay N elementos vistos sin enviar»: lo que dejó en cola una versión
/// anterior. Nada sale sin un «Enviar»; ATRÁS deja la pregunta para luego.
Future<void> askTraktHeld(BuildContext context, TraktService service) async {
  final loc = context.loc;
  final send = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(loc.trk_held_q(service.heldCount)),
      content: Text(loc.trk_held_body),
      actions: [
        TraktButton(
          key: const ValueKey('f:trakt:descartar_pendientes'),
          label: loc.trk_held_discard,
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
        ),
        TraktButton(
          key: const ValueKey('f:trakt:enviar_pendientes'),
          label: loc.trk_review_send,
          onPressed: () => Navigator.pop(context, true),
        ),
      ],
    ),
  );
  if (send != null) await service.answerHeld(send: send);
}

/// «El envío a Trakt está apagado». ATRÁS deja la pregunta para luego.
Future<void> askTraktSendOff(BuildContext context, TraktService service) async {
  final loc = context.loc;
  final on = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(loc.trk_send_off_q),
      content: Text(loc.trk_send_off_body),
      actions: [
        TraktButton(
          key: const ValueKey('f:trakt:envio_sigue_apagado'),
          label: loc.trk_send_off_keep,
          autofocus: true,
          onPressed: () => Navigator.pop(context, false),
        ),
        TraktButton(
          key: const ValueKey('f:trakt:envio_encender'),
          label: loc.trk_send_off_on,
          onPressed: () => Navigator.pop(context, true),
        ),
      ],
    ),
  );
  if (on != null) await service.answerSendOff(turnOn: on);
}

/// QR oscuro sobre crema con el margen de cuatro módulos que piden los
/// lectores: sobre el fondo oscuro de la app no se leería.
class TraktQr extends StatelessWidget {
  const TraktQr({super.key, required this.data, this.size = 220});

  final String data;
  final double size;

  static const _cream = Color(0xFFF2EBE3);
  static const _ink = Color(0xFF14100D);

  @override
  Widget build(BuildContext context) {
    final modules = QrValidator.validate(
          data: data,
          errorCorrectionLevel: QrErrorCorrectLevel.M,
        ).qrCode?.moduleCount ??
        33;
    return QrImageView(
      data: data,
      size: size,
      errorCorrectionLevel: QrErrorCorrectLevel.M,
      padding: EdgeInsets.all(size * 4 / (modules + 8)),
      backgroundColor: _cream,
      eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: _ink),
      dataModuleStyle: const QrDataModuleStyle(
        dataModuleShape: QrDataModuleShape.square,
        color: _ink,
      ),
    );
  }
}

/// Botón con el anillo de foco de la TV.
class TraktButton extends StatelessWidget {
  const TraktButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.autofocus = false,
    this.focusNode,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final bool autofocus;
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final shape =
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(10));
    const size = Size(48, 48);
    final text = Text(label, textAlign: TextAlign.center);
    return FocusHighlight(
      borderRadius: BorderRadius.circular(12),
      child: primary
          ? FilledButton(
              autofocus: autofocus,
              focusNode: focusNode,
              onPressed: onPressed,
              style: FilledButton.styleFrom(minimumSize: size, shape: shape),
              child: text,
            )
          : OutlinedButton(
              autofocus: autofocus,
              focusNode: focusNode,
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                minimumSize: size,
                shape: shape,
                foregroundColor: Theme.of(context).colorScheme.onSurface,
              ),
              child: text,
            ),
    );
  }
}

/// Fila enfocable de las listas de Trakt.
class TraktRow extends StatelessWidget {
  const TraktRow({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.trailing,
    this.autofocus = false,
    required this.onTap,
  });

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool autofocus;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final r = rensi(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: FocusHighlight(
        borderRadius: BorderRadius.circular(12),
        child: Material(
          color: r.surface2,
          borderRadius: BorderRadius.circular(10),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            autofocus: autofocus,
            leading: leading,
            trailing: trailing,
            title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
            subtitle: subtitle == null
                ? null
                : Text(subtitle!, style: TextStyle(color: r.text2)),
            onTap: onTap,
          ),
        ),
      ),
    );
  }
}

/// Pide un texto corto (código, identificador, búsqueda). Null = cancelado.
Future<String?> askTraktText(
  BuildContext context, {
  required String title,
  String? hint,
  String initial = '',
}) =>
    showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(title: title, hint: hint, initial: initial),
    );

class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, this.hint, required this.initial});
  final String title;
  final String? hint;
  final String initial;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initial);
  final _save = FocusNode(debugLabel: 'trakt-guardar');

  @override
  void dispose() {
    _text.dispose();
    _save.dispose();
    super.dispose();
  }

  void _done() => Navigator.pop(context, _text.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        scrollable: true,
        content: SizedBox(
          width: 440,
          // En TV el campo espera a OK para abrir el teclado; su tecla «Listo»
          // guarda, y ABAJO lleva a Guardar.
          child: TvFieldTraversal.editOnOk(
            downNode: _save,
            builder: (context, field) => TextField(
              key: const ValueKey('f:trakt:campo'),
              controller: _text,
              focusNode: field.focusNode,
              readOnly: field.readOnly,
              onTap: field.onTap,
              onEditingComplete: field.onEditingComplete,
              textInputAction: TextInputAction.done,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(helperText: widget.hint),
              onSubmitted: (_) => _done(),
            ),
          ),
        ),
        actions: [
          TraktButton(
            label: context.loc.trk_cancel,
            onPressed: () => Navigator.pop(context),
          ),
          TraktButton(
            key: const ValueKey('f:trakt:guardar'),
            label: context.loc.trk_save,
            primary: true,
            focusNode: _save,
            onPressed: _done,
          ),
        ],
      );
}
