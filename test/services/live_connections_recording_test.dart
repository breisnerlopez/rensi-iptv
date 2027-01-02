// Grabando, la vista previa de la guía no se abre: sería una segunda conexión
// con el proveedor, abierta sin preguntar.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/services/live/live_connections.dart';
import 'package:rensi_iptv/services/player_state.dart';

void main() {
  final real = LiveConnections.recording;
  tearDown(() => LiveConnections.recording = real);

  test('mientras se graba no hay vista previa, ni con conexiones de sobra',
      () async {
    final playlist = Playlist(
        id: 'x', name: 'X', type: PlaylistType.m3u, createdAt: DateTime(2027));
    PlayerState.isPlayerActive = false;
    LiveConnections.recording = () => true;
    expect(await LiveConnections.mayPreview(playlist), isFalse);
  });
}
