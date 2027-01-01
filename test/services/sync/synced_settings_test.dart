import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/pref_key.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/sync/merge_rules.dart';
import 'package:rensi_iptv/services/sync/sync_collections.dart';
import 'package:rensi_iptv/utils/source_privacy.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Qué ajustes cruzan entre aparatos: los de la persona. Lo físicamente del
/// aparato, las cuentas y lo atado a una lista no cruzan nunca.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const synced = UserPreferences.driveSyncedKeys;
  const bound = UserPreferences.driveDeviceBoundKeys;

  test('cada ajuste sincronizado está declarado, es un valor suelto y no es '
      'estado del aparato, caché ni cuenta', () {
    expect(synced.toSet(), hasLength(synced.length), reason: 'repetidos');
    for (final name in synced) {
      final key = PrefsRegistry.find(name);
      expect(key, isNotNull, reason: '$name no está en el registro');
      expect(key!.family, isFalse, reason: name);
      expect(key.isAccount, isFalse, reason: name);
      expect(key.scope.travels, isTrue,
          reason: '$name es estado de un aparato: no puede sincronizarse');
      expect(key.defaultValue, anyOf(isA<bool>(), isA<num>(), isA<String>()),
          reason: '$name no es un valor suelto');
    }
  });

  test('lo físicamente del aparato no se sincroniza', () {
    expect(synced.toSet().intersection(bound.toSet()), isEmpty);
    for (final name in bound) {
      expect(PrefsRegistry.find(name), isNotNull,
          reason: '$name ya no existe: quítalo de la lista');
    }
  });

  test('lista cerrada: son 16, y ninguna es «por modelo»', () {
    expect(synced, hasLength(16));
    for (final name in synced) {
      expect(PrefsRegistry.find(name)!.scope, PrefScope.backup, reason: name);
    }
  });

  test('restaurar una copia en otro aparato no enciende la función, no clona '
      'su nombre ni trae lo que el otro recibió', () {
    for (final name in [
      'drive_sync_enabled',
      'drive_device_name',
      'drive_sync_state',
      'drive_sync_origins',
      'drive_sync_journal',
    ]) {
      final key = PrefsRegistry.find(name);
      expect(key, isNotNull, reason: name);
      expect(key!.scope, PrefScope.device, reason: name);
      expect(key.reason, isNotEmpty, reason: name);
    }
    expect(PrefsRegistry.find('drive_sync_enabled')!.defaultValue, isFalse,
        reason: 'nace apagada');
  });

  test('nada que hable de cuentas, direcciones, listas o el PIN', () {
    for (final name in synced) {
      expect(
        RegExp(r'url|token|pass|pin|account|user_agent|playlist|source|'
                r'client|epg|xmltv|drive|trakt|parental|hidden|locked|'
                r'matches|wishlist|recent_channels|searches|bindings')
            .hasMatch(name),
        isFalse,
        reason: name,
      );
    }
  });

  test('un valor con una dirección dentro no sale aunque la clave cruce',
      () async {
    SharedPreferences.setMockInitialValues({
      'locale': 'es',
      'accent_id': 'http://panel.example.org/get.php?username=u&password=p',
      'autoplay_next': false,
      'volume': 40.0,
    });
    final out = (await SettingsSync().read(SyncSources(const []))).items;
    expect(out.keys, containsAll(['locale', 'autoplay_next']));
    expect(out['autoplay_next']!.data, {'v': false});
    expect(out.containsKey('accent_id'), isFalse);
    expect(out.containsKey('volume'), isFalse);
    for (final item in out.values) {
      expect(SourcePrivacy.setting(item.data['v']), isNotNull);
    }
  });

  test('lo que llega se aplica, y un valor que esta versión no admite no '
      'consta como puesto', () async {
    SharedPreferences.setMockInitialValues({});
    final applied = await SettingsSync().apply({
      'autoplay_next': const SyncRecord(at: 5, data: {'v': false}),
      'seek_step_s': const SyncRecord(at: 5, data: {'v': 20}),
      'subtitle_forced': const SyncRecord(at: 5, data: {'v': 'sí'}),
      'volume': const SyncRecord(at: 5, data: {'v': 3.0}),
      'video_decoder_mode': const SyncRecord(at: 5, data: {'v': 'sw'}),
    }, SyncSources(const []));
    expect(applied, {'autoplay_next', 'seek_step_s'});
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('autoplay_next'), isFalse);
    expect(prefs.getInt('seek_step_s'), 20);
    expect(prefs.containsKey('volume'), isFalse);
    expect(prefs.containsKey('video_decoder_mode'), isFalse);
  });
}
