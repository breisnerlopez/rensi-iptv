import 'package:flutter/material.dart';

import '../../database/database.dart';
import '../../design/design.dart';
import '../../l10n/localization_extension.dart';
import '../../services/download_service.dart';
import '../../widgets/cast/cast_flow.dart';
import 'play_download.dart';

enum _Action { play, pause, resume, mobile, retry, cast, cancel, delete }

/// Lo que se puede hacer con [d] según cómo esté. [onDelete] sustituye al
/// borrado inmediato (la pantalla Descargas ofrece deshacer).
Future<void> showDownloadMenu(
  BuildContext context,
  Download d, {
  VoidCallback? onDelete,
}) async {
  final loc = context.loc;
  final service = DownloadService.instance;
  RensiMenuItem<_Action> item(_Action a, String label, IconData icon,
          {bool destructive = false}) =>
      RensiMenuItem(
          value: a, label: label, icon: icon, destructive: destructive);
  final cancel = item(_Action.cancel, loc.des_cancel, RensiIcons.close,
      destructive: true);
  final delete = item(_Action.delete, loc.download_delete, RensiIcons.delete,
      destructive: true);

  final chosen = await showRensiMenu<_Action>(
    context,
    title: d.title,
    items: switch (d.status) {
      'complete' => [
          item(_Action.play, loc.des_play_offline, RensiIcons.play),
          if (!RensiFormFactor.of(context).isTv)
            item(_Action.cast, loc.download_send_to_tv, RensiIcons.cast),
          delete,
        ],
      'failed' => [
          // Un import no tiene de dónde volver a bajarse.
          if (!d.imported)
            item(_Action.retry, loc.download_retry, RensiIcons.refresh),
          delete,
        ],
      'paused' => [
          item(_Action.resume, loc.download_resume, RensiIcons.play),
          cancel,
        ],
      _ => [
          if (d.error == DownloadWait.wifi)
            item(_Action.mobile, loc.des_use_mobile, RensiIcons.download),
          if (d.error == DownloadWait.provider || d.error == DownloadWait.retry)
            item(_Action.retry, loc.des_retry_now, RensiIcons.refresh),
          item(_Action.pause, loc.download_pause, RensiIcons.pause),
          cancel,
        ],
    },
  );
  if (chosen == null) return;
  switch (chosen) {
    case _Action.play:
      if (context.mounted) await playDownload(context, d);
    case _Action.pause:
      await service.pause(d.id);
    case _Action.resume:
      await service.resume(d.id);
    case _Action.mobile:
      await service.allowAnyNetwork(d.id);
    case _Action.retry:
      await service.retry(d.id);
    case _Action.cancel:
      await service.cancel(d.id);
    case _Action.delete:
      if (onDelete != null) {
        onDelete();
      } else if (!await service.delete(d.id) && context.mounted) {
        RensiToast.show(context, loc.des_delete_later);
      }
    case _Action.cast:
      // Serie: los episodios descargados van en cola y la TV pasa al siguiente.
      final (queue, index) = await buildDownloadedSeriesQueue(d);
      if (!context.mounted) return;
      await startLocalFileCastFlow(
        context,
        filePath: d.filePath!,
        contentId: d.contentId,
        title: d.title,
        ext: d.ext ?? '',
        queue: queue,
        index: index,
      );
  }
}
