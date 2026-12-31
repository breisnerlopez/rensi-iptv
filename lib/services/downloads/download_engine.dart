import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:path/path.dart' as p;

import '../../utils/credential_scrubber.dart';

/// Una descarga lista para empezar o seguir.
class DownloadJob {
  const DownloadJob({
    required this.rowId,
    required this.url,
    required this.headers,
    required this.directory,
    required this.fileName,
    required this.title,
    required this.wifiOnly,
  });

  final int rowId;
  final String url;
  final Map<String, String> headers;
  final Directory directory;
  final String fileName;
  final String title;

  /// Que el sistema no la mueva por una red de pago, ni con la app cerrada.
  final bool wifiOnly;

  String get path => p.join(directory.path, fileName);
}

/// Qué le pasó a una descarga.
sealed class DownloadEvent {
  const DownloadEvent(this.rowId);
  final int rowId;
}

class DownloadRunning extends DownloadEvent {
  const DownloadRunning(super.rowId);
}

class DownloadProgressed extends DownloadEvent {
  const DownloadProgressed(super.rowId, {required this.fraction, this.total});
  final double fraction;
  final int? total;
}

class DownloadPaused extends DownloadEvent {
  const DownloadPaused(super.rowId);
}

class DownloadCanceled extends DownloadEvent {
  const DownloadCanceled(super.rowId);
}

class DownloadFinished extends DownloadEvent {
  const DownloadFinished(super.rowId, {required this.path, this.mimeType});
  final String path;
  final String? mimeType;
}

class DownloadFailed extends DownloadEvent {
  const DownloadFailed(
    super.rowId, {
    this.httpCode,
    this.noSpace = false,
    this.detail,
  });

  /// Null = no llegó a haber respuesta (red, servidor caído).
  final int? httpCode;
  final bool noSpace;

  /// Sin credenciales.
  final String? detail;
}

/// Quien mueve los bytes. La cola, los límites y los reintentos son del
/// `DownloadService`; un motor nunca reintenta por su cuenta.
abstract class DownloadEngine {
  Stream<DownloadEvent> get events;

  /// Entrega lo ocurrido con la app cerrada. Se llama una vez, ya suscritos.
  Future<void> restore();

  /// Sigue donde se quedó o, si no se puede, empieza de cero. False si no
  /// arrancó.
  Future<bool> start(DownloadJob job);

  /// El final llega como evento: [DownloadPaused] si se podrá seguir, o
  /// [DownloadFailed] si el servidor no sabe continuar.
  Future<void> pause(int rowId);

  /// Para y borra lo que llevara.
  Future<void> cancel(int rowId);

  /// Las que siguen vivas (bajando o en espera del sistema).
  Future<Set<int>> alive();
}

/// Memoria interna, con `background_downloader`: sigue con la app en segundo
/// plano. Escribe primero en la memoria interna y mueve al terminar, así que
/// para una unidad USB sin sitio dentro no sirve (ver `DirectDownloadEngine`).
class BackgroundDownloadEngine implements DownloadEngine {
  static const _group = 'rensi_offline_downloads';
  static const _idPrefix = 'dl_';

  static String taskIdOf(int rowId) => '$_idPrefix$rowId';

  late final Stream<DownloadEvent> _events = FileDownloader()
      .updates
      .asyncMap(_translate)
      .where((e) => e != null)
      .cast<DownloadEvent>();

  @override
  Stream<DownloadEvent> get events => _events;

  /// Textos de los avisos del sistema, en el idioma de la app.
  void configureNotifications({
    required String running,
    required String complete,
    required String failed,
    required String paused,
  }) =>
      FileDownloader().configureNotification(
        running: TaskNotification(running, '{displayName}'),
        complete: TaskNotification(complete, '{displayName}'),
        error: TaskNotification(failed, '{displayName}'),
        paused: TaskNotification(paused, '{displayName}'),
        progressBar: true,
      );

  @override
  Future<void> restore() async {
    await FileDownloader().configure(globalConfig: [
      (Config.checkAvailableSpace, 512),
      // Sin servicio en primer plano Android corta cada tarea a los 9 minutos:
      // se pausa y sigue sola, pero un servidor sin Range empieza de cero.
      // Desde Android 14 el servicio exige declarar su tipo en el manifiesto.
      (
        Config.runInForeground,
        await _sdk() < 34 ? Config.always : Config.never
      ),
    ]);
    await FileDownloader().trackTasks();
    await FileDownloader().resumeFromBackground();
  }

  static Future<int> _sdk() async {
    try {
      final out = await Process.run(
          '/system/bin/getprop', const ['ro.build.version.sdk']);
      return int.parse('${out.stdout}'.trim());
    } catch (_) {
      return 99;
    }
  }

  @override
  Future<bool> start(DownloadJob job) async {
    final (base, directory, _) =
        await Task.split(filePath: job.path);
    final task = DownloadTask(
      taskId: taskIdOf(job.rowId),
      url: job.url,
      filename: job.fileName,
      headers: job.headers,
      baseDirectory: base,
      directory: directory,
      group: _group,
      displayName: job.title,
      updates: Updates.statusAndProgress,
      requiresWiFi: job.wifiOnly,
      allowPause: true,
      retries: 0,
      metaData: '${job.rowId}',
    );
    try {
      // Sin este permiso (Android 13+) la descarga va igual, sin aviso.
      await FileDownloader().permissions.request(PermissionType.notifications);
    } catch (_) {/* la descarga no depende de él */}
    if (await FileDownloader().resume(task)) return true;
    return FileDownloader().enqueue(task);
  }

  @override
  Future<void> pause(int rowId) async {
    final task = await FileDownloader().taskForId(taskIdOf(rowId));
    if (task is DownloadTask) await FileDownloader().pause(task);
  }

  @override
  Future<void> cancel(int rowId) =>
      FileDownloader().cancelTaskWithId(taskIdOf(rowId));

  @override
  Future<Set<int>> alive() async {
    final out = <int>{};
    for (final task in await FileDownloader().allTasks(group: _group)) {
      final id = int.tryParse(task.metaData);
      if (id == null) continue;
      // `allTasks` incluye las pausadas.
      final record = await FileDownloader().database.recordForId(task.taskId);
      if (record?.status != TaskStatus.paused) out.add(id);
    }
    return out;
  }

  Future<DownloadEvent?> _translate(TaskUpdate update) async {
    final id = int.tryParse(update.task.metaData);
    if (id == null) return null;
    switch (update) {
      case TaskProgressUpdate():
        // Los negativos son estados y ya llegan como tales.
        if (update.progress < 0 || update.progress >= 1) return null;
        return DownloadProgressed(
          id,
          fraction: update.progress,
          total: update.hasExpectedFileSize ? update.expectedFileSize : null,
        );
      case TaskStatusUpdate():
        switch (update.status) {
          case TaskStatus.enqueued:
          case TaskStatus.waitingToRetry:
            return null;
          case TaskStatus.running:
            return DownloadRunning(id);
          case TaskStatus.paused:
            return DownloadPaused(id);
          case TaskStatus.canceled:
            return DownloadCanceled(id);
          case TaskStatus.complete:
            return DownloadFinished(
              id,
              path: await update.task.filePath(),
              mimeType: update.mimeType,
            );
          case TaskStatus.notFound:
            return DownloadFailed(id, httpCode: 404);
          case TaskStatus.failed:
            final e = update.exception;
            final code = update.responseStatusCode ??
                (e is TaskHttpException ? e.httpResponseCode : null);
            return DownloadFailed(
              id,
              // Un 200 aquí es «no sé continuar», no una respuesta de error.
              httpCode: code != null && code >= 400 ? code : null,
              noSpace: e is TaskFileSystemException &&
                  e.description.contains('nsufficient space'),
              detail: e == null ? null : scrubCredentials(e.description),
            );
        }
    }
  }
}
