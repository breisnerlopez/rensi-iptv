// El mapa del mando en la copia de seguridad real: todas las pantallas, corta
// y larga, y las teclas aprendidas, en el mismo televisor y en otro.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/remote_key_table.dart';
import 'package:rensi_iptv/services/backup/backup_format.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/backup/backup_env.dart';
import 'support.dart';

void main() {
  final store = RemoteBindingsStore.instance;
  final env = BackupEnv();
  final extra = RemoteKey.fromAndroid(291, 0); // se dirá que es Netflix
  final propia = RemoteKey.fromAndroid(292, 0); // botón sin nombre

  setUp(env.setUp);
  tearDown(env.tearDown);

  /// Este aparato pasa a ser [model], con lo que haya guardado.
  Future<void> enTv(String model) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      rawKeysChannel,
      (call) async => call.method == 'deviceInfo'
          ? {
              'model': model,
              'remotes': ['RC'],
              'declared': <int>[],
            }
          : null,
    );
    addTearDown(() => messenger.setMockMethodCallHandler(rawKeysChannel, null));
    await store.reload();
  }

  /// Deja que termine de guardarse lo último.
  Future<void> guardado() => store.refreshIfChanged();

  /// Qué hace cada botón en cada pantalla, corta y larga.
  Map<String, String> mapa() => {
    for (final c in RemoteContext.remappableValues)
      for (final k in [...RemoteKeys.known, extra, propia])
        for (final p in KeyPress.values)
          '${c.name}/${k.id}/${p.name}': store.bindings.actionOf(c, k, p).name,
  };

  /// Una asignación corta y otra larga, distintas de fábrica, en cada
  /// pantalla, más dos teclas que el catálogo no conoce.
  Future<int> personalizar() async {
    var changes = 0;
    for (final c in RemoteContext.remappableValues) {
      for (final press in KeyPress.values) {
        final factory = store.bindings.factoryActionOf(
          c,
          RemoteKeys.star,
          press,
        );
        final action = KeyBindings.actionsFor(c).firstWhere(
          (a) =>
              a != factory &&
              a != RensiAction.none &&
              store.assign(c, RemoteKeys.star, press, a).isOk,
        );
        expect(store.bindings.actionOf(c, RemoteKeys.star, press), action);
        changes++;
      }
    }
    await store.learn(extra, alias: 'netflix', remote: 'RC');
    await store.learn(propia, remote: 'RC');
    expect(
      store.assign(
        RemoteContext.livePlayer,
        RemoteKeys.netflix,
        KeyPress.short,
        RensiAction.lastChannel,
      ),
      AssignResult.ok,
    );
    expect(
      store.assign(
        RemoteContext.vodPlayer,
        propia,
        KeyPress.short,
        RensiAction.streamInfo,
      ),
      AssignResult.ok,
    );
    await guardado();
    return changes + 2;
  }

  test('mismo televisor: vuelve entero, pantalla a pantalla', () async {
    await enTv('Marca TV-65');
    final deFabrica = mapa();
    final cambios = await personalizar();
    final antes = mapa();
    expect(
      antes.entries.where((e) => deFabrica[e.key] != e.value).length,
      greaterThanOrEqualTo(cambios),
    );
    final bytes = await BackupService.exportBackupBytes();

    await env.wipe();
    await enTv('Marca TV-65');
    expect(mapa(), deFabrica, reason: 'recién borrado, todo de fábrica');

    await BackupService.importBackupBytes(
      bytes,
      strategy: BackupMergeStrategy.replace,
    );
    await store.refreshIfChanged();
    expect(mapa(), antes);
    expect(store.bindings.canonical(extra), RemoteKeys.netflix);
    expect(store.bindings.customKeys, [propia]);
    expect(
      store.bindings.actionOf(RemoteContext.livePlayer, extra, KeyPress.short),
      RensiAction.lastChannel,
      reason: 'la tecla identificada hace lo que su botón',
    );
    expect([for (final l in store.bindings.learned) l.remote], ['RC', 'RC']);
  });

  test('otro televisor: los botones de siempre se aplican; los aprendidos '
      'esperan a verse, y verlos aquí no los apaga allí', () async {
    await enTv('Marca TV-65');
    await personalizar();
    final en65 = mapa();
    final de65 = await BackupService.exportBackupBytes();

    await env.wipe();
    await enTv('Marca TV-55');
    await BackupService.importBackupBytes(de65);
    await store.refreshIfChanged();
    final en55 = mapa();
    // Todo lo que no depende de una tecla aprendida es igual.
    bool aprendida(String slot) =>
        slot.contains('/${extra.id}/') || slot.contains('/${propia.id}/');
    expect(
      {...en55}..removeWhere((k, _) => aprendida(k)),
      {...en65}..removeWhere((k, _) => aprendida(k)),
    );
    // Las aprendidas se conservan, inactivas.
    expect(store.bindings.learned, hasLength(2));
    expect(store.bindings.isActive(extra), isFalse);
    expect(store.bindings.canonical(extra), extra);
    expect(
      store.bindings.actionOf(RemoteContext.vodPlayer, propia, KeyPress.short),
      RensiAction.none,
    );

    // Se ven llegar en esta TV («Probar mando»): quedan confirmadas.
    for (final (key, code) in [(extra, 291), (propia, 292)]) {
      await store.recordPress(
        RawKeyPress(key: key, keyCode: code, scanCode: 0, down: true),
        long: false,
      );
    }
    await guardado();
    expect(mapa(), en65);

    // La copia de esta vuelve a la primera: allí siguen activas.
    final de55 = await BackupService.exportBackupBytes();
    expect(
      utf8.decode(de55),
      isNot(contains('remote_keys_seen_v1')),
      reason: 'la tabla de teclas vistas es de cada aparato',
    );
    await env.wipe();
    await enTv('Marca TV-65');
    await BackupService.importBackupBytes(de55);
    await store.refreshIfChanged();
    expect(mapa(), en65);
    // Y de nuevo en la segunda, sin volver a «Probar mando».
    final otraVez = await BackupService.exportBackupBytes();
    await env.wipe();
    await enTv('Marca TV-55');
    await BackupService.importBackupBytes(otraVez);
    await store.refreshIfChanged();
    expect(mapa(), en65);
  });

  test('un mapa de una versión futura no entra ni borra el de aquí', () async {
    await enTv('Marca TV-65');
    await personalizar();
    final antes = mapa();
    final made = await BackupCodec.decode(
      await BackupService.exportBackupBytes(),
    );
    final bytes = await BackupCodec.encode(made.header, {
      ...made.payload,
      'settings': {
        ...made.payload['settings'] as Map<String, dynamic>,
        'remote_bindings_v1': jsonEncode({
          'v': 2,
          'bindings': {
            'vodPlayer': {
              'star': {'short': 'stop'},
            },
          },
        }),
      },
    });
    final report = await BackupService.importBackupBytes(bytes);
    await store.refreshIfChanged();
    expect(report.invalidItems, 1);
    expect(mapa(), antes);
    expect(
      KeyBindings.isValid(
        (await SharedPreferences.getInstance()).getString('remote_bindings_v1'),
      ),
      isTrue,
    );
  });
}
