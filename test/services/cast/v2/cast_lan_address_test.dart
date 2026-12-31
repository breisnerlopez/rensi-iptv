import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_lan_address.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';
import 'package:rensi_iptv/services/cast/phone_sender_service.dart';

void main() {
  List<String> pick(Map<String, String> m) => [
        for (final a in pickLanAddresses(
            [for (final e in m.entries) (e.key, InternetAddress(e.value))]))
          a.address
      ];

  test('todas las interfaces de red local; nunca VPN, móvil ni IP pública', () {
    expect(pick({'tun0': '10.8.0.2', 'wlan0': '192.168.1.50'}),
        ['192.168.1.50']);
    expect(pick({'eth0': '192.168.1.9', 'wlan0': '192.168.1.50'}),
        ['192.168.1.9', '192.168.1.50']);
    expect(pick({'xx0': '10.1.1.1', 'wlan0': '192.168.1.50'}),
        ['192.168.1.50', '10.1.1.1']);
    expect(pick({'rmnet_data0': '10.20.30.40', 'v4-rmnet0': '10.2.3.4'}),
        isEmpty);
    expect(pick({'eth0': '203.0.113.7', 'wlan0': '10.0.0.4'}), ['10.0.0.4']);
    expect(pick({'wlan0': '169.254.3.3', 'eth0': '172.20.1.9'}),
        ['172.20.1.9']);
    expect(pick({'wlan0': '169.254.3.3'}), ['169.254.3.3']);
    expect(pick({'eth0': '172.32.0.1'}), isEmpty);
  });

  test('el teléfono junta la dirección resuelta y las anunciadas', () {
    final tv = castDeviceFrom('Salón', '192.168.1.9', 41000, {
      'id': 'tv-1',
      'ip': '192.168.1.9,192.168.1.50,203.0.113.7,no-es-ip',
    })!;
    expect(tv.hosts, ['192.168.1.9', '192.168.1.50']);
    expect(castDeviceFrom('S', null, 1, {'ip': '10.0.0.2'})!.host, '10.0.0.2');
    expect(castDeviceFrom('S', null, 1, {}), isNull);
    // Una TV anterior, sin direcciones anunciadas.
    expect(castDeviceFrom('S', '10.0.0.2', 1, {})!.hosts, ['10.0.0.2']);
  });

  group('servidor con cable y Wi-Fi', () {
    InternetAddress ip(int n) => InternetAddress('127.0.0.$n');
    late CastReceiverServer server;
    setUp(() {
      HttpOverrides.global = null;
      server = CastReceiverServer(deviceName: 'TV', pin: '123456');
    });
    tearDown(() async {
      await server.stop();
      server.dispose();
    });

    Future<bool> pairs(int n) async {
      final c = CastSenderChannel();
      try {
        await c.connect('127.0.0.$n', server.port);
        return await c.pair('123456');
      } on SocketException {
        return false;
      } finally {
        await c.close();
      }
    }

    test('atiende por las dos en el mismo puerto y por ninguna más', () async {
      await server.startServer(addresses: [ip(2), ip(3)]);
      expect(await pairs(2), isTrue);
      expect(await pairs(3), isTrue);
      expect(await pairs(4), isFalse);
      expect(await pairs(1), isFalse);
      expect(await castReachableHost(['127.0.0.9', '127.0.0.3'], server.port),
          '127.0.0.3');
      await expectLater(
          castReachableHost(['127.0.0.8', '127.0.0.9'], server.port),
          throwsA(isA<SocketException>()));
    });

    test('quitar y poner el cable no corta a quien está por Wi-Fi', () async {
      final port = await server.startServer(addresses: [ip(3)]);
      final wifi = CastSenderChannel();
      var lost = false;
      wifi.onDisconnected = () => lost = true;
      await wifi.connect('127.0.0.3', port);
      expect(await wifi.pair('123456'), isTrue);
      await server.moveTo([ip(2), ip(3)]);
      expect(server.port, port);
      expect(await pairs(2), isTrue);
      await server.moveTo([ip(3)]);
      expect(await pairs(2), isFalse);
      expect(await pairs(3), isTrue);
      expect(lost, isFalse);
      await wifi.close();
    });

    test('puerto ocupado en una de las dos: otro, y el mismo en ambas', () async {
      final busy = await ServerSocket.bind(ip(2), 0);
      await server
          .startServer(preferredPort: busy.port, addresses: [ip(2), ip(3)]);
      expect(server.port, isNot(busy.port));
      expect(await pairs(2), isTrue);
      expect(await pairs(3), isTrue);
      await busy.close();
    });
  });

  test('un nombre de la red de casa se cambia por su dirección', () async {
    Future<List<InternetAddress>> lookup(String host) async =>
        host == 'salon.lan'
            ? [InternetAddress('fe80::1'), InternetAddress('10.0.0.5')]
            : throw const SocketException('no existe');
    expect(
        await castNumericHosts(['10.0.0.4', 'salon.lan', 'nadie.lan'],
            lookup: lookup),
        ['10.0.0.4', '10.0.0.5', 'fe80::1', 'nadie.lan']);
  });
}
