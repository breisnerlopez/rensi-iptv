// Botón de descarga offline para una ficha de VOD o de un episodio de serie.
// Se coloca en las pantallas de detalle. Pinta: icono de descargar (nada
// encolado), progreso mientras descarga/pausa, o "disponible offline" cuando
// ya está completa.
//
// Refleja el estado con una consulta PUNTUAL (findByContentId) que se refresca
// en cada acción del propio botón, NO con un `watch()` Drift vivo: una consulta
// Drift perpetuamente abierta sobre NativeDatabase cuelga `boundary.toImage`
// bajo `runAsync` en los widget tests de captura. La progresión en vivo
// (barra que avanza sola) vive en DownloadsScreen, que no se captura.
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/material.dart';

import '../l10n/localization_extension.dart';
import '../database/database.dart';
import '../models/content_type.dart';
import '../models/playlist_content_model.dart';
import '../services/app_state.dart';
import '../services/download_service.dart';
import '../utils/connectivity_helper.dart';
import '../utils/credential_scrubber.dart';

class DownloadButton extends StatefulWidget {
  const DownloadButton({super.key, required this.item});

  final ContentItem item;

  @override
  State<DownloadButton> createState() => _DownloadButtonState();
}

class _DownloadButtonState extends State<DownloadButton> {
  Future<Download?>? _future;
  // Evita reentrancia: un doble-tap no debe apilar dos diálogos de confirmación
  // ni encolar dos veces (enqueue no es atómico: check-then-insert).
  bool _enqueuing = false;

  ContentItem get item => widget.item;

  bool get _supported =>
      item.contentType == ContentType.vod ||
      item.contentType == ContentType.series;

  @override
  void initState() {
    super.initState();
    if (_supported) _refresh();
  }

  @override
  void didUpdateWidget(DownloadButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != item.id) _refresh();
  }

  void _refresh() {
    if (!_supported) return;
    setState(() {
      _future = DownloadService.instance.findByContentId(item.id);
    });
  }

  Future<void> _enqueue() async {
    if (_enqueuing) return; // reentrancia: doble-tap en vuelo
    _enqueuing = true;
    try {
      if (await enqueueDownload(context, item) && mounted) _refresh();
    } finally {
      _enqueuing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_supported) return const SizedBox.shrink();

    return FutureBuilder<Download?>(
      future: _future,
      builder: (context, snapshot) {
        final row = snapshot.data;
        if (row == null) {
          return IconButton(
            tooltip: context.loc.download_for_offline,
            icon: const Icon(Icons.download_outlined),
            onPressed: _enqueue,
          );
        }
        switch (row.status) {
          case 'complete':
            return IconButton(
              tooltip: context.loc.download_available_offline,
              icon: const Icon(Icons.download_done, color: Colors.green),
              onPressed: null,
            );
          case 'failed':
            return IconButton(
              tooltip: context.loc.download_failed_retry,
              icon: const Icon(Icons.error_outline, color: Colors.redAccent),
              onPressed: () async {
                await DownloadService.instance.delete(row.id);
                await _enqueue();
              },
            );
          case 'paused':
            return IconButton(
              tooltip: context.loc.download_resume,
              icon: const Icon(Icons.play_circle_outline),
              onPressed: () async {
                await DownloadService.instance.resume(row.id);
                if (mounted) _refresh();
              },
            );
          case 'queued':
          case 'downloading':
          default:
            final total = row.totalBytes;
            final progress = (total != null && total > 0)
                ? row.bytesDownloaded / total
                : null;
            return IconButton(
              tooltip: context.loc.download_pause,
              icon: SizedBox(
                width: 24,
                height: 24,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: progress,
                      strokeWidth: 2,
                    ),
                    const Icon(Icons.pause, size: 14),
                  ],
                ),
              ),
              onPressed: () async {
                await DownloadService.instance.pause(row.id);
                if (mounted) _refresh();
              },
            );
        }
      },
    );
  }
}

/// Encola la descarga de [item]; false si el usuario la canceló.
Future<bool> enqueueDownload(BuildContext context, ContentItem item) async {
  if (!await _networkAllowed(context)) return false;
  await _enqueue(item);
  return true;
}

/// Encola [items] (una temporada) y devuelve cuántos entraron; null si el
/// usuario lo canceló. Uno falla y los demás siguen.
///
/// Se bajan de uno en uno: muchos proveedores solo admiten una conexión, y diez
/// a la vez fallarían todas. El límite lo pone la cola nativa, así que sigue
/// vigente con la app cerrada.
Future<int?> enqueueDownloads(
  BuildContext context,
  List<ContentItem> items,
) async {
  if (!await _networkAllowed(context)) return null;
  await FileDownloader().configure(
    globalConfig: (Config.holdingQueue, (1, null, null)),
  );
  var added = 0;
  for (final item in items) {
    try {
      await _enqueue(item);
      added++;
    } catch (e) {
      debugPrint('Descarga: ${scrubCredentials(e)}');
    }
  }
  return added;
}

/// En datos móviles una descarga puede consumir bastante (VOD de 1+ GB): no se
/// bloquea, pero se pide confirmación explícita. En Wi‑Fi/Ethernet arranca
/// directo. Conservador: solo pregunta cuando la red es exclusivamente celular
/// (ver ConnectivityHelper), nunca ante ambigüedad.
Future<bool> _networkAllowed(BuildContext context) async {
  if (!await ConnectivityHelper.isCellularOnly()) return true;
  if (!context.mounted) return false;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(ctx.loc.download_on_cellular_title),
          content: Text(ctx.loc.download_on_cellular_body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(ctx.loc.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(ctx.loc.download_anyway),
            ),
          ],
        ),
      ) ??
      false;
}

Future<void> _enqueue(ContentItem item) => DownloadService.instance.enqueue(
  contentId: item.id,
  contentType: item.contentType == ContentType.series ? 'series' : 'vod',
  title: item.name,
  imagePath: item.imagePath,
  ext: item.containerExtension,
  url: item.url,
  playlistId: AppState.currentPlaylist?.id ?? '',
);
