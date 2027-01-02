// Tras restaurar una copia, los interruptores que pintan las pantallas
// (`AlmaSwitches.now`) son los de la copia, sin esperar a otra lectura.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/alma/alma.dart';
import 'package:rensi_iptv/repositories/prefs/alma_prefs.dart';
import 'package:rensi_iptv/services/backup/restore_hooks.dart';
import 'package:rensi_iptv/services/backup_service.dart';

import '../services/backup/backup_env.dart';

void main() {
  final env = BackupEnv();
  setUp(env.setUp);
  tearDown(() async {
    AlmaSwitches.debugSet(AlmaSwitches.off);
    await env.tearDown();
  });

  test('restaurar una copia refresca AlmaSwitches.now', () async {
    await almaDetalles.write(false);
    await almaJuegos.write(false);
    final copia = await BackupService.exportBackupBytes();

    // El aparato sigue con otros valores, ya leídos por alguna pantalla.
    await almaDetalles.write(true);
    await almaJuegos.write(true);
    expect((await AlmaSwitches.read()).detalles, isTrue);

    await BackupService.importBackupBytes(copia);
    expect(AlmaSwitches.now.detalles, isFalse);
    expect(AlmaSwitches.now.juegos, isFalse);
    expect(AlmaSwitches.now.sorpresas, isTrue);
  });

  test('si releer los interruptores falla, la restauración sigue hecha y '
      'se avisa a los demás', () async {
    await almaDetalles.write(false);
    final copia = await BackupService.exportBackupBytes();
    await almaDetalles.write(true);
    await AlmaSwitches.read();

    var avisados = 0;
    await RestoreHooks.register('prueba_alma', (_) async => avisados++);
    final antes = avisados;
    AlmaSwitches.debugReadError = StateError('preferencias ilegibles');
    addTearDown(() => AlmaSwitches.debugReadError = null);

    final informe = await BackupService.importBackupBytes(copia);
    expect(informe, isNotNull);
    // La copia entró…
    expect(await almaDetalles.read(), isFalse);
    // …los demás interesados se enteraron…
    expect(avisados, antes + 1);
    // …y lo último leído se queda como estaba, sin romper nada.
    expect(AlmaSwitches.now.detalles, isTrue);

    AlmaSwitches.debugReadError = null;
    expect((await AlmaSwitches.read()).detalles, isFalse);
  });

  test('deshacer la restauración también', () async {
    await almaDetalles.write(true);
    final copia = await BackupService.exportBackupBytes();
    await almaDetalles.write(false);
    await AlmaSwitches.read();
    await BackupService.importBackupBytes(copia);
    expect(AlmaSwitches.now.detalles, isTrue);
    final deshecho = await BackupService.undoLastRestore();
    expect(deshecho, isNotNull);
    expect(AlmaSwitches.now.detalles, isFalse);
  });
}
