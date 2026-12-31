// Traer un vídeo propio a Descargas: elegir → copiar o mover → emparejar con
// TMDb si se puede.
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../../database/database.dart';
import '../../l10n/localization_extension.dart';
import '../../models/tmdb_search_result.dart';
import '../../services/download_service.dart';
import '../../services/tmdb_service.dart';
import '../../utils/imported_filename.dart';
import '../../utils/responsive_helper.dart';
import '../file_browser_screen.dart';

/// Extensiones de video aceptadas al importar (para el navegador in-app de la
/// TV; en móvil file_picker filtra por FileType.video).
const List<String> _importVideoExtensions = [
  'mp4', 'mkv', 'avi', 'mov', 'webm', 'm4v', 'ts', 'flv', 'wmv', 'mpg', 'mpeg',
  '3gp',
];

// Debounce: un import en vuelo bloquea otro (doble-tap del botón o mientras se
// copia) → evita abrir dos selectores y duplicar el archivo en disco.
bool _importInFlight = false;

/// Flujo de import de un video local: elegir → traer a la biblioteca → aparece
/// en Descargas → enriquecer con TMDb (best-effort). Botón "Importar".
Future<void> importLocalVideo(BuildContext context) async {
  if (_importInFlight) return;
  _importInFlight = true;
  try {
    final picked = await _pickVideoSource(context);
    if (picked == null || !context.mounted) return;

    // Móvil → `movePath` (file_picker ya cacheó el archivo; MOVERLO es
    // instantáneo, no hace falta barra). TV → `source` (copia del original, con
    // barra de progreso).
    final isCopy = picked.source != null;
    final progress = ValueNotifier<double?>(null);
    final navigator = Navigator.of(context, rootNavigator: true);
    if (isCopy) {
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) =>
            _ImportProgressDialog(name: picked.name, progress: progress),
      );
    }

    Download? row;
    Object? error;
    try {
      row = await DownloadService.instance.importLocalFile(
        source: picked.source,
        movePath: picked.movePath,
        fileName: picked.name,
        sizeBytes: picked.size,
        onProgress: (copied, total) {
          progress.value = (total != null && total > 0)
              ? (copied / total).clamp(0.0, 1.0)
              : null;
        },
      );
    } catch (e) {
      error = e;
    }

    if (isCopy && navigator.mounted) navigator.pop(); // cerrar el progreso
    progress.dispose();

    if (!context.mounted) return;
    if (error != null || row == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.loc.import_failed)));
      return;
    }
    // Best-effort, NO bloquea: la fila ya aparece con el nombre del archivo.
    unawaited(_enrichImportWithTmdb(row, picked.name));
  } finally {
    _importInFlight = false;
  }
}

/// Elige un video. Móvil: file_picker cachea el archivo → devolvemos `movePath`
/// (esa cache, para MOVERLA a la biblioteca; NO usamos `withReadStream`, que en
/// file_picker 8.x lanza si el `path` viene nulo). Muestra un overlay
/// "Importando…" mientras file_picker copia (paso opaco y lento en archivos
/// grandes → sin esto la app se ve congelada). TV: navegador in-app → `source`
/// (copia del original, sin moverlo).
Future<
    ({
      Stream<List<int>>? source,
      String? movePath,
      String name,
      int? size
    })?> _pickVideoSource(BuildContext context) async {
  if (ResponsiveHelper.isDesktopOrTV(context)) {
    final file = await Navigator.of(context).push<File?>(
      MaterialPageRoute(
        builder: (_) => FileBrowserScreen(
          title: context.loc.import_file,
          extensions: _importVideoExtensions,
        ),
      ),
    );
    if (file == null) return null;
    final size = await file.length();
    final name = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : file.path;
    return (source: file.openRead(), movePath: null, name: name, size: size);
  }

  final nav = Navigator.of(context, rootNavigator: true);
  var busyShown = false;
  void showBusy() {
    if (busyShown || !context.mounted) return;
    busyShown = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const _ImportBusyDialog(),
    );
  }

  void hideBusy() {
    if (busyShown && nav.mounted) {
      nav.pop();
      busyShown = false;
    }
  }

  FilePickerResult? result;
  try {
    result = await FilePicker.platform.pickFiles(
      type: FileType.video,
      allowMultiple: false,
      // file_picker copia el content:// a su cache DENTRO de este await (lento y
      // opaco en archivos grandes); el callback nos deja mostrar "Importando…".
      onFileLoading: (status) =>
          status == FilePickerStatus.picking ? showBusy() : hideBusy(),
    );
  } catch (e) {
    hideBusy();
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.loc.import_failed)));
    }
    return null;
  }
  hideBusy(); // seguridad si el 'done' no llegó
  if (result == null || result.files.isEmpty) return null; // cancelado
  final f = result.files.single;

  final path = f.path;
  if (path != null && path.isNotEmpty) {
    // file_picker ya cacheó el archivo aquí → MOVER esa copia a la biblioteca.
    return (source: null, movePath: path, name: f.name, size: f.size);
  }
  // Sin ruta (algún provider cloud sin archivo local): no se pudo leer → avisar.
  if (context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.loc.import_failed)));
  }
  return null;
}

/// Overlay indeterminado mientras file_picker copia el archivo elegido a su
/// cache (paso que no reporta progreso). Evita que la app se vea congelada.
class _ImportBusyDialog extends StatelessWidget {
  const _ImportBusyDialog();
  @override
  Widget build(BuildContext context) {
    // PopScope(canPop:false): el back no debe cerrar este overlay (si no, el pop
    // programático de cierre caería sobre DownloadsScreen y echaría al usuario).
    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 3),
            ),
            const SizedBox(width: 20),
            Expanded(child: Text(context.loc.importing)),
          ],
        ),
      ),
    );
  }
}

/// Empareja el import con TMDb (best-effort): parsea el nombre, busca como serie
/// o película según el patrón de episodio, y si hay match actualiza
/// título+póster. Silencioso ante sin-clave/sin-red/sin-match (queda el nombre).
Future<void> _enrichImportWithTmdb(Download row, String fileName) async {
  try {
    final info = parseImportedFilename(fileName);
    final results = await TmdbService().searchTitle(
      info.title,
      year: info.year,
      mediaType: info.isEpisode ? TmdbMediaType.tv : TmdbMediaType.movie,
    );
    if (results.isEmpty) return;
    final best = results.first;
    if (best.title.isEmpty) return;
    await DownloadService.instance.updateImportMetadata(
      row.id,
      title: best.title,
      imagePath: best.posterUrl,
    );
  } catch (_) {
    // sin clave / sin red / sin match → se conserva el nombre del archivo.
  }
}

class _ImportProgressDialog extends StatelessWidget {
  const _ImportProgressDialog({required this.name, required this.progress});
  final String name;
  final ValueNotifier<double?> progress;

  @override
  Widget build(BuildContext context) {
    // PopScope(canPop:false): el botón/mando ATRÁS no debe cerrar este diálogo
    // (si no, el pop de cierre programático caería sobre DownloadsScreen y
    // echaría al usuario). Solo se cierra por código al terminar el import.
    return PopScope(
      canPop: false,
      child: AlertDialog(
        title: Text(context.loc.importing),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 16),
            ValueListenableBuilder<double?>(
              valueListenable: progress,
              builder: (context, value, _) => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  LinearProgressIndicator(value: value),
                  if (value != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('${(value * 100).round()}%',
                          style: Theme.of(context).textTheme.bodySmall),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
