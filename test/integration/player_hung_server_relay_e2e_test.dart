import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';

import 'player_hung_server_e2e_test.dart' as directo;

/// Lo mismo que sin él, pero con el canal pasando por el relevo local.
void main() {
  setUp(() {
    LiveRelay.allowLoopback = true;
    LiveRelay.forced = true;
  });
  tearDown(() async {
    await LiveRelay.stop();
    LiveRelay.allowLoopback = false;
    LiveRelay.forced = null;
  });
  directo.main();
}
