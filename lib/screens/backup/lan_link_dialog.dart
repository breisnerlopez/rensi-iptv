import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/backup/backup_lan_link.dart';

/// Enseña el código QR con el que un teléfono descarga la copia [bytes].
Future<void> showSendToPhone(
  BuildContext context, {
  required Uint8List bytes,
  required String fileName,
}) =>
    showDialog<void>(
      context: context,
      builder: (_) => LanLinkDialog(
        receive: false,
        open: (_) => BackupLanLink.send(bytes, fileName),
      ),
    );

/// Enseña el código QR con el que un teléfono envía una copia. Null si se
/// cierra antes.
Future<Uint8List?> showReceiveFromPhone(BuildContext context) =>
    showDialog<Uint8List>(
      context: context,
      builder: (_) => const LanLinkDialog(
        receive: true,
        open: BackupLanLink.receive,
      ),
    );

class LanLinkDialog extends StatefulWidget {
  const LanLinkDialog({super.key, required this.receive, required this.open});

  final bool receive;
  final Future<BackupLanLink> Function(LanPageTexts texts) open;

  @override
  State<LanLinkDialog> createState() => _LanLinkDialogState();
}

class _LanLinkDialogState extends State<LanLinkDialog> {
  BackupLanLink? _link;
  bool _failed = false;
  bool _done = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final loc = context.loc;
    unawaited(_open(LanPageTexts(
      title: loc.bak_web_title,
      body: loc.bak_web_body,
      choose: loc.bak_web_choose,
      sent: loc.bak_web_sent,
      failed: loc.bak_web_failed,
    )));
  }

  bool _started = false;

  Future<void> _open(LanPageTexts texts) async {
    try {
      final link = await widget.open(texts);
      if (!mounted) return unawaited(link.close());
      setState(() => _link = link);
      if (widget.receive) {
        final bytes = await link.received;
        if (mounted) Navigator.pop(context, bytes);
      } else {
        await link.downloaded;
        if (mounted) setState(() => _done = true);
      }
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    unawaited(_link?.close());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final link = _link;
    final small = MediaQuery.sizeOf(context).width < 600;
    final qr = link == null
        ? const SizedBox.square(
            dimension: 200,
            child: Center(child: CircularProgressIndicator()),
          )
        // Medida fija: el diálogo pregunta por el tamaño intrínseco y el código
        // no lo sabe calcular.
        : Container(
            width: 200,
            height: 200,
            color: Colors.white,
            padding: const EdgeInsets.all(12),
            child: QrImageView(
              data: '${link.uri}',
              size: 176,
              padding: EdgeInsets.zero,
              backgroundColor: Colors.white,
            ),
          );
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.receive ? loc.bak_qr_receive_body : loc.bak_qr_send_body),
        const SizedBox(height: 12),
        if (link != null)
          Text(
            '${link.uri}',
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        if (_done) ...[
          const SizedBox(height: 12),
          Text(
            loc.bak_qr_sent,
            style: TextStyle(color: Theme.of(context).colorScheme.primary),
          ),
        ],
      ],
    );
    return AlertDialog(
      scrollable: true,
      title: Text(
          widget.receive ? loc.bak_qr_receive_title : loc.bak_qr_send_title),
      content: _failed
          ? Text(loc.bak_no_network)
          : SizedBox(
              width: 560,
              child: small
                  ? Column(children: [qr, const SizedBox(height: 16), text])
                  : Row(
                      children: [
                        qr,
                        const SizedBox(width: 24),
                        Expanded(child: text),
                      ],
                    ),
            ),
      actions: [
        FilledButton(
          autofocus: true,
          onPressed: () => Navigator.pop(context),
          child: Text(_done || _failed ? loc.bak_close : loc.cancel),
        ),
      ],
    );
  }
}
