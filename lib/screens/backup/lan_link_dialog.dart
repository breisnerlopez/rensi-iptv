import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/copia_parts.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/services/backup/backup_lan_link.dart';
import '../../widgets/tv_only_guard.dart';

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
  bool _expired = false;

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
      unawaited(link.expired.then((_) {
        if (mounted) setState(() => _expired = true);
      }));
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
  Widget build(BuildContext context) =>
      TvOnlyGuard(reason: 'copia por la red local', child: _guarded(context));

  Widget _guarded(BuildContext context) {
    final loc = context.loc;
    final link = _link;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final tv = RensiFormFactor.of(context).isTv;
    final qr = link == null
        ? const SizedBox.square(
            dimension: CopiaQr.side,
            child: Center(child: CircularProgressIndicator()),
          )
        : CopiaQr(data: '${link.uri}');
    final text = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.receive ? loc.bak_qr_receive_body : loc.bak_qr_send_body,
          style: t.body.copyWith(color: c.text2),
        ),
        const SizedBox(height: RensiSpace.s3),
        if (link != null)
          Text(
            '${link.uri}',
            textDirection: TextDirection.ltr,
            style: t.bodyStrong,
          ),
        if (_done) ...[
          const SizedBox(height: RensiSpace.s3),
          Text(loc.bak_qr_sent,
              style: t.bodyStrong.copyWith(color: c.accentText)),
        ],
      ],
    );
    final message = _failed
        ? loc.bak_no_network
        : _expired
            ? loc.bak_qr_expired
            : null;
    return RensiTextScale(
      child: AlertDialog(
        scrollable: true,
        title: Text(
          widget.receive ? loc.bak_qr_receive_title : loc.bak_qr_send_title,
          style: t.title,
        ),
        content: message != null
            ? Text(message, style: t.bodyLarge)
            : SizedBox(
                width: 560,
                child: tv
                    ? Row(
                        children: [
                          qr,
                          const SizedBox(width: RensiSpace.s5),
                          Expanded(child: text),
                        ],
                      )
                    : Column(
                        children: [
                          qr,
                          const SizedBox(height: RensiSpace.s4),
                          text,
                        ],
                      ),
              ),
        actions: [
          RensiButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            label: _done || message != null ? loc.bak_close : loc.cancel,
          ),
        ],
      ),
    );
  }
}
