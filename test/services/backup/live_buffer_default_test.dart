import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/playback/live_buffer.dart';
import 'package:rensi_iptv/playback/live_start.dart';
import 'package:rensi_iptv/repositories/prefs/bufer_prefs.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'backup_env.dart';

// El búfer de TV en vivo pasa a 60 s de fábrica. Quien nunca tocó el ajuste
// los lleva; lo elegido a mano (también 15) se respeta; y una copia de antes
// de existir el ajuste, que no trae la clave, deja el de fábrica.
void main() {
  final env = BackupEnv();
  setUp(env.setUp);
  tearDown(env.tearDown);

  Future<int> enUso() async =>
      LiveBuffer.nearest(await liveBufferSeconds.read());

  test('quien nunca tocó el ajuste pasa a 60 s, con el controlador', () async {
    expect(await liveBufferSeconds.readOrNull(), isNull);
    expect(await enUso(), 60);
    expect(LiveBuffer.paced(await enUso()), isTrue);
    expect(LiveBuffer.cacheOptions(seconds: await enUso())['cache-pause'],
        'yes');
  });

  test('lo elegido a mano se respeta, también 15 (y va como antes del ajuste)',
      () async {
    for (final elegido in [15, 30, 60]) {
      // Lo que dejó guardado una versión anterior al elegirlo en Ajustes.
      SharedPreferences.setMockInitialValues({'live_buffer_seconds': elegido});
      expect(await enUso(), elegido);
    }
    SharedPreferences.setMockInitialValues({'live_buffer_seconds': 15});
    expect(LiveBuffer.paced(await enUso()), isFalse);
    expect(LiveBuffer.cacheOptions(seconds: await enUso()), {
      'cache': 'yes',
      'cache-on-disk': 'no',
      'demuxer-max-bytes': '128MiB',
      'demuxer-max-back-bytes': '32MiB',
      'demuxer-readahead-secs': '15',
      'cache-pause': 'no',
    });
  });

  test('una copia antigua, sin la clave, deja el de fábrica; una con 15 '
      'elegidos los trae', () async {
    // La copia de un aparato que nunca tocó el ajuste no lleva la clave.
    final antigua = await BackupService.exportBackupBytes();
    await liveBufferSeconds.write(15);
    final conQuince = await BackupService.exportBackupBytes();

    // En un aparato que tenía 30 elegidos, reemplazar con la antigua: fábrica.
    await env.wipe();
    await liveBufferSeconds.write(30);
    await BackupService.importBackupBytes(antigua,
        strategy: BackupMergeStrategy.replace);
    expect(await liveBufferSeconds.readOrNull(), isNull);
    expect(await enUso(), 60);

    // Combinando (lo de aquí se queda), lo elegido en este aparato sigue.
    await liveBufferSeconds.write(30);
    await BackupService.importBackupBytes(antigua);
    expect(await enUso(), 30);

    // Y la copia que lleva 15 elegidos a mano los trae.
    await env.wipe();
    await BackupService.importBackupBytes(conQuince,
        strategy: BackupMergeStrategy.replace);
    expect(await liveBufferSeconds.readOrNull(), 15);
    expect(await enUso(), 15);
  });

  test('«Empezar cuando haya»: de fábrica 8 s; lo elegido (también «Enseguida») '
      'se respeta y viaja en la copia; una copia sin la clave deja el de '
      'fábrica', () async {
    expect(await liveStartSeconds.readOrNull(), isNull);
    expect(LiveStart.nearest(await liveStartSeconds.read()), 8);
    final antigua = await BackupService.exportBackupBytes();
    await liveStartSeconds.write(0);
    expect(LiveStart.nearest(await liveStartSeconds.read()), 0);
    final conCero = await BackupService.exportBackupBytes();
    await env.wipe();
    await liveStartSeconds.write(10);
    await BackupService.importBackupBytes(antigua,
        strategy: BackupMergeStrategy.replace);
    expect(await liveStartSeconds.readOrNull(), isNull);
    await BackupService.importBackupBytes(conCero,
        strategy: BackupMergeStrategy.replace);
    expect(await liveStartSeconds.readOrNull(), 0);
    // Un valor de otra versión: la opción más cercana.
    expect([for (final n in [1, 3, 5, 7, 9, 30]) LiveStart.nearest(n)],
        [0, 2, 4, 6, 8, 10]);
  });
}
