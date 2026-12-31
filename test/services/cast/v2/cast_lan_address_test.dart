import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_lan_address.dart';

void main() {
  String? pick(Map<String, String> m) => pickLanAddress(
      [for (final e in m.entries) (e.key, InternetAddress(e.value))])?.address;

  test('elige la interfaz de la red local y nunca VPN, móvil ni IP pública', () {
    expect(pick({'tun0': '10.8.0.2', 'wlan0': '192.168.1.50'}), '192.168.1.50');
    expect(pick({'rmnet_data0': '10.20.30.40'}), isNull);
    expect(pick({'eth0': '203.0.113.7'}), isNull);
    expect(pick({'eth0': '203.0.113.7', 'wlan0': '10.0.0.4'}), '10.0.0.4');
    expect(pick({'wlan0': '169.254.3.3', 'eth0': '172.20.1.9'}), '172.20.1.9');
    expect(pick({'xx0': '192.168.7.7', 'eth0': '192.168.1.9'}), '192.168.1.9');
    expect(pick({'eth0': '172.32.0.1'}), isNull);
    expect(pick({}), isNull);
  });
}
