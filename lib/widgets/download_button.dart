// Botón de descarga de una película o un episodio: descargar → anillo de
// progreso (pausar, cancelar) → descargada (ver sin conexión, eliminar).
//
// Lee la tabla de forma puntual cada vez que el servicio avisa de un cambio, NO
// con un `watch()` de Drift: una consulta perpetuamente abierta cuelga
// `boundary.toImage` bajo `runAsync` en los tests de captura.
import 'package:flutter/material.dart';

import '../database/database.dart';
import '../design/design.dart';
import '../l10n/localization_extension.dart';
import '../models/content_type.dart';
import '../models/playlist_content_model.dart';
import '../repositories/prefs/descargas_prefs.dart';
import '../screens/downloads/download_menu.dart';
import '../screens/downloads/download_texts.dart';
import '../services/download_service.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';

class DownloadButton extends StatefulWidget {
  const DownloadButton({super.key, required this.item});

  final ContentItem item;

  @override
  State<DownloadButton> createState() => _DownloadButtonState();
}

class _DownloadButtonState extends State<DownloadButton> {
  final _service = DownloadService.instance;
  Download? _row;
  bool _offered = false;
  // Un doble toque no debe apilar dos diálogos.
  bool _busy = false;
  bool _loading = false, _loadAgain = false;

  ContentItem get item => widget.item;

  /// Los de Drive no se descargan: el testigo no puede ir a la cola del sistema.
  bool get _supported =>
      item.contentType != ContentType.liveStream &&
      !DriveLink.isDrive(item.url);

  @override
  void initState() {
    super.initState();
    if (!_supported) return;
    _service.revision.addListener(_load);
    _load();
  }

  @override
  void didUpdateWidget(DownloadButton old) {
    super.didUpdateWidget(old);
    if (_supported && old.item.id != item.id) _load();
  }

  @override
  void dispose() {
    _service.revision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) {
      _loadAgain = true;
      return;
    }
    _loading = true;
    try {
      do {
        _loadAgain = false;
        final id = DownloadRequest.fromItem(item).contentId;
        final row = await _service.findByContentId(id);
        final offered = _offered || await _service.isOffered();
        if (!mounted) return;
        if (row != _row || offered != _offered) {
          setState(() {
            _row = row;
            _offered = offered;
          });
        }
      } while (_loadAgain);
    } finally {
      _loading = false;
    }
  }

  Future<void> _press(BuildContext context) async {
    if (_busy) return;
    _busy = true;
    try {
      final row = _row;
      if (row == null) {
        await enqueueDownload(context, item);
      } else {
        await showDownloadMenu(context, row);
      }
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final row = _row;
    if (!_supported || (row == null && !_offered)) {
      return const SizedBox.shrink();
    }
    final loc = context.loc;
    final label = switch (row?.status) {
      null => loc.download_for_offline,
      'complete' => loc.download_available_offline,
      _ => downloadStatusText(loc, row!),
    };
    return Tooltip(
      message: label,
      child: Builder(
        // El menú se abre al lado de este elemento.
        builder: (context) => RensiFocusable(
          key: const ValueKey('f:descargar'),
          onPressed: () => _press(context),
          semanticLabel: label,
          showEmber: false,
          circle: true,
          child: SizedBox.square(
            dimension: RensiMetrics.of(context).buttonHeight,
            child: Center(child: DownloadMark(row: row)),
          ),
        ),
      ),
    );
  }
}

/// El dibujo del estado de una descarga: icono o anillo de progreso.
class DownloadMark extends StatelessWidget {
  const DownloadMark({super.key, required this.row});

  /// Null = sin descargar.
  final Download? row;

  @override
  Widget build(BuildContext context) {
    final tone = RensiTone.of(context);
    final size = RensiMetrics.of(context).iconSize;
    Icon icon(IconData data, Color color, {double? at}) =>
        Icon(data, size: at ?? size, color: color);
    final d = row;
    switch (d?.status) {
      case null:
        return icon(RensiIcons.download, tone.primary);
      case 'complete':
        return icon(RensiIcons.downloadDone, tone.accent);
      case 'failed':
        final c = RensiColors.of(context);
        return icon(
            RensiIcons.error, tone.onPlate ? c.errorInk : c.errorText);
    }
    return SizedBox.square(
      dimension: size + 4,
      child: Stack(
        alignment: Alignment.center,
        fit: StackFit.expand,
        children: [
          CircularProgressIndicator(
            // En cola no gira: no está pasando nada.
            value: downloadFraction(d!) ??
                (d.status == 'downloading' ? null : 0),
            strokeWidth: 2.5,
            color: tone.accent,
            backgroundColor: tone.tertiary.withValues(alpha: 0.35),
          ),
          icon(
            d.status == 'paused' ? RensiIcons.play : RensiIcons.pause,
            tone.primary,
            at: size * 0.6,
          ),
        ],
      ),
    );
  }
}

/// Encola la descarga de [item]; falso si no entró (el usuario se echó atrás o
/// no es un archivo).
Future<bool> enqueueDownload(BuildContext context, ContentItem item) async =>
    (await enqueueDownloads(context, [item]) ?? 0) > 0;

/// Encola [items] (una temporada) y devuelve cuántos entraron; null si el
/// usuario se echó atrás. No espera al proveedor.
Future<int?> enqueueDownloads(
  BuildContext context,
  List<ContentItem> items,
) async {
  final service = DownloadService.instance;
  var anyNetwork = false;
  if (await service.network() == DownloadNetwork.mobile &&
      await dlWifiOnly.read()) {
    if (!context.mounted) return null;
    final choice = await _askMobileData(context);
    if (choice == null) return null;
    anyNetwork = choice;
  }
  final batch = await service.enqueueAll(
    [for (final item in items) DownloadRequest.fromItem(item)],
    anyNetwork: anyNetwork,
  );
  if (batch.added == 0 && batch.unsupported > 0 && context.mounted) {
    RensiToast.show(context, context.loc.des_err_unsupported, isError: true);
  }
  return batch.added;
}

/// Verdadero = bajar ya con datos; falso = esperar al Wi‑Fi; null = nada.
Future<bool?> _askMobileData(BuildContext context) {
  final loc = context.loc;
  return showRensiDialog<bool?>(
    context,
    title: loc.download_on_cellular_title,
    message: loc.des_mobile_body,
    actions: [
      RensiDialogAction(
        label: loc.des_wait_for_wifi,
        value: false,
        style: RensiButtonStyle.primary,
        autofocus: true,
      ),
      RensiDialogAction(label: loc.des_use_mobile, value: true),
      RensiDialogAction(
          label: loc.cancel, value: null, style: RensiButtonStyle.text),
    ],
  );
}
