// Cómo se dicen el tamaño y la duración de una grabación.
import 'package:intl/intl.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/dvr_service.dart';

/// «1,4 GB», «320 MB»: con los números y las unidades del idioma.
String recordingSize(int bytes, AppLocalizations loc) {
  const mb = 1024 * 1024;
  if (bytes >= 1024 * mb) {
    return loc.ret_size_gb(
        NumberFormat('0.0', loc.localeName).format(bytes / (1024 * mb)));
  }
  return loc.ret_size_mb(
      NumberFormat('0', loc.localeName).format((bytes / mb).ceil()));
}

/// «1:02:35», «02:35».
String recordingLength(Duration d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final s = d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60;
  return h > 0 ? '$h:${two(m)}:${two(s % 60)}' : '${two(m)}:${two(s % 60)}';
}

/// «2 h 10 min», «45 min»: un tiempo aproximado, dicho con palabras.
String recordingRoughTime(Duration d, AppLocalizations loc) {
  final minutes = d.inMinutes;
  if (minutes < 60) return loc.ret_dur_m(minutes);
  // De una hora en adelante, de diez en diez minutos: es una estimación.
  return loc.ret_dur_hm(minutes ~/ 60, minutes % 60 ~/ 10 * 10);
}

/// Lo que se dice cuando una grabación se para sola: qué pasó y que lo
/// grabado está guardado. [saved] null: no quedó nada.
String recordingStopText(AppLocalizations loc, DvrProblem problem, String? saved) =>
    switch (problem) {
      DvrProblem.noSpace => loc.ret_rec_stopped_space,
      DvrProblem.slow => loc.ret_rec_stopped_slow,
      DvrProblem.channelClosed =>
        saved == null ? loc.dvr_failed : loc.ret_rec_stopped_channel,
      DvrProblem.failed => loc.ret_rec_stopped_error,
      DvrProblem.maxDuration => loc.ret_rec_stopped_limit,
      // Pausado antes de que llegara a guardarse nada: no es un fallo.
      DvrProblem.paused =>
        saved == null ? loc.ret_rec_need_play : loc.ret_rec_stopped_pause,
      DvrProblem.fileTooBig => loc.ret_rec_stopped_filesize,
      DvrProblem.provider =>
        saved == null ? loc.dvr_failed : loc.ret_rec_stopped_provider,
      DvrProblem.saving => loc.ret_rec_wait_saving,
      DvrProblem.storageGone => loc.ret_rec_stopped_storage,
      DvrProblem.spaceUnknown => loc.ret_rec_no_storage,
    };

/// ¿Es una mala noticia? (Cerrar al cambiar de canal o llegar a la duración
/// máxima, con lo grabado guardado, no lo son.)
bool recordingStopIsError(DvrProblem problem, String? saved) =>
    saved == null ||
    (problem != DvrProblem.channelClosed &&
        problem != DvrProblem.maxDuration &&
        problem != DvrProblem.paused);

/// El canal que se está grabando, para decirlo en pantalla. De uno protegido
/// no se dice cuál es (quien mira puede no ser quien lo puso a grabar).
String recordingChannelLabel(AppLocalizations loc) {
  final dvr = DvrService.instance;
  return dvr.recordingLocked
      ? loc.ret_rec_protected_channel
      : dvr.recordingChannel;
}
