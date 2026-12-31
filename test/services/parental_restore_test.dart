import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/parental_service.dart';

import 'backup/backup_env.dart';

/// Restaurar no puede ser la forma de quitarse el PIN de encima.
void main() {
  final env = BackupEnv();
  final service = ParentalService.instance;
  setUp(env.setUp);
  tearDown(() async {
    service
      ..relock()
      ..clock = DateTime.now;
    await env.tearDown();
  });

  for (final strategy in BackupMergeStrategy.values) {
    test('${strategy.name}: con PIN, sin darlo no cambia nada', () async {
      final withoutPin = await BackupService.exportBackupBytes();
      await service.setPin('1234');
      await parentalScopePref.write(['app', 'settings']);
      final before = await env.dump();

      // El plazo tras dar el PIN para otra cosa no basta.
      expect(service.isUnlocked, isTrue);
      await expectLater(
          BackupService.importBackupBytes(withoutPin, strategy: strategy),
          throwsA(isA<ParentalPinRequired>()));
      expect(await env.dump(), before);
      expect(await service.verifyPin('1234'), isTrue);
    });
  }

  test('con el PIN actual, manda la copia; deshacer también lo pide', () async {
    await service.setPin('9999');
    final other = await BackupService.exportBackupBytes();
    await service.setPin('1234');

    expect(await service.verifyPin('1234'), isTrue);
    service.allowRestore();
    await BackupService.importBackupBytes(other);
    expect(await service.verifyPin('9999'), isTrue);

    await expectLater(BackupService.undoLastRestore(),
        throwsA(isA<ParentalPinRequired>()));
    service.allowRestore();
    await BackupService.undoLastRestore();
    expect(await service.verifyPin('1234'), isTrue);
  });

  test('el permiso caduca y se gasta al restaurar', () async {
    var now = DateTime(2026, 12, 31);
    service.clock = () => now;
    final copy = await BackupService.exportBackupBytes();
    await service.setPin('1234');
    service.allowRestore();
    now = now.add(ParentalService.restoreWindow);
    await expectLater(service.checkRestoreAllowed(),
        throwsA(isA<ParentalPinRequired>()));

    service.allowRestore();
    await BackupService.importBackupBytes(copy);
    await service.setPin('1234');
    await expectLater(service.checkRestoreAllowed(),
        throwsA(isA<ParentalPinRequired>()));
  });

  test('sin PIN no se pide nada', () async {
    final copy = await BackupService.exportBackupBytes();
    await BackupService.importBackupBytes(copy);
    await BackupService.undoLastRestore();
  });
}
