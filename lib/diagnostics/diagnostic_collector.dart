import 'package:rensi_iptv/diagnostics/diagnostic_report.dart';
import 'package:rensi_iptv/diagnostics/list_stats.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/diagnostics/provider_response.dart';
import 'package:rensi_iptv/diagnostics/network_check.dart';
import 'package:rensi_iptv/diagnostics/playback_recorder.dart';
import 'package:rensi_iptv/diagnostics/storage_report.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/player_state.dart' as app;
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/services/service_locator.dart';
import 'package:rensi_iptv/database/database.dart';
import 'package:rensi_iptv/update/update_controller.dart';

/// Reúne los datos de la pantalla de Diagnóstico. Todo se lee de este aparato;
/// lo único que usa la red es [testNetwork], y solo cuando se pide.
class DiagnosticCollector {
  DiagnosticCollector({SystemBridge? bridge, NetworkCheck? network})
    : _bridge = bridge ?? SystemBridge.instance,
      _network = network ?? NetworkCheck();

  final SystemBridge _bridge;
  final NetworkCheck _network;

  /// Cada parte por separado: que falle una no deja la pantalla vacía.
  static Future<T> _safe<T>(Future<T> Function() read, T otherwise) async {
    try {
      return await read();
    } catch (_) {
      return otherwise;
    }
  }

  Future<DiagnosticData> collect({NetworkCheckResult? network}) async {
    final device = await _safe(_bridge.deviceReport, const <String, Object?>{});
    return DiagnosticData(
      app: await _safe(UpdateController.instance.loadInstalled, null),
      device: device,
      playback: PlaybackRecorder.instance.last,
      decoderPreference: await _safe(UserPreferences.getVideoDecoder, 'auto'),
      lists: await _safe(ListStatsReader.readAll, const []),
      storage: await _safe(() => const StorageInspector().read(), null),
      exits: await _safe(_bridge.exitReasons, const []),
      nativeLog: await _safe(_bridge.nativeLog, ''),
      network: network,
      liveLog: LiveEvents.instance.export(),
      responses: ProviderResponses.instance.recent,
    );
  }

  Future<NetworkCheckResult> testNetwork({
    void Function(double mbps)? onProgress,
  }) async {
    // La cuenta puede admitir una sola conexión: no se le quita al vídeo.
    if (app.PlayerState.isPlayerActive) {
      return const NetworkCheckResult(failure: 'playing');
    }
    final playlist =
        AppState.currentPlaylist ??
        (await _safe(PlaylistService.getPlaylists, const [])).firstOrNull;
    final sample = playlist == null
        ? null
        : await _safe(
            () => ListStatsReader(getIt<AppDatabase>()).sampleUrl(playlist),
            null,
          );
    final server = Uri.tryParse(playlist?.url ?? '');
    // Una lista M3U puede vivir en un sitio y sus vídeos en otro.
    final target = sample != null && sample.host.isNotEmpty ? sample : server;
    if (target == null || target.host.isEmpty) {
      return const NetworkCheckResult(failure: 'noList');
    }
    return _network.run(target, sample: sample, onProgress: onProgress);
  }
}
