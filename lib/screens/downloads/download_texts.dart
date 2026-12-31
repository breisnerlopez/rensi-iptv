import '../../database/database.dart';
import '../../l10n/app_localizations.dart';
import '../../services/download_service.dart';

String formatDownloadBytes(int bytes) {
  const mb = 1024 * 1024, gb = 1024 * mb;
  if (bytes >= gb) {
    final n = bytes / gb;
    return '${n.toStringAsFixed(n >= 10 ? 0 : 1)} GB';
  }
  if (bytes >= mb) return '${(bytes / mb).round()} MB';
  return '${(bytes / 1024).round()} KB';
}

/// Por qué falló, en una frase. [code] es lo que guarda la tabla.
String downloadErrorText(AppLocalizations loc, String? code) {
  if (code != null && code.startsWith('http:')) {
    return '${loc.download_err_http} ${code.substring(5)}'.trim();
  }
  return switch (code) {
    'start_failed' => loc.download_err_start_failed,
    'file_missing' => loc.download_err_file_missing,
    'canceled_or_notfound' => loc.download_err_canceled,
    'server_error_page' => loc.download_err_server_page,
    'no_space' => loc.des_err_no_space,
    'too_big' => loc.des_err_too_big,
    'unsupported' => loc.des_err_unsupported,
    _ => loc.download_err_generic,
  };
}

/// Por qué espera una que está en la cola; null si solo espera su turno.
String? downloadWaitText(AppLocalizations loc, String? wait) => switch (wait) {
      DownloadWait.wifi => loc.des_wait_wifi,
      DownloadWait.network => loc.des_wait_network,
      DownloadWait.playing => loc.des_wait_playing,
      DownloadWait.quota => loc.des_wait_quota,
      DownloadWait.space => loc.des_wait_space,
      DownloadWait.storage => loc.des_wait_storage,
      DownloadWait.provider => loc.des_wait_provider,
      DownloadWait.retry => loc.des_wait_retry,
      _ => null,
    };

/// La segunda línea de una descarga: cómo va y cuánto ocupa.
String downloadStatusText(AppLocalizations loc, Download d) {
  final fraction = downloadFraction(d);
  final size = d.totalBytes == null
      ? (d.bytesDownloaded > 0 ? formatDownloadBytes(d.bytesDownloaded) : null)
      : d.status == 'complete'
          ? formatDownloadBytes(d.totalBytes!)
          : loc.des_size_of(formatDownloadBytes(d.bytesDownloaded),
              formatDownloadBytes(d.totalBytes!));
  final percent = fraction == null ? null : '${(fraction * 100).floor()} %';
  final parts = switch (d.status) {
    'complete' => [
        if (d.watched) loc.des_watched,
        size ?? loc.download_status_complete,
      ],
    'downloading' => [
        percent ?? loc.download_status_downloading,
        size,
      ],
    'paused' => [loc.download_status_paused, percent],
    'failed' => [downloadErrorText(loc, d.error)],
    _ => [
        downloadWaitText(loc, d.error) ?? loc.download_status_queued,
        if (d.bytesDownloaded > 0) percent,
      ],
  };
  return parts.whereType<String>().join(' · ');
}
