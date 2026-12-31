import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/video_decoder_service.dart';
import 'package:rensi_iptv/utils/video_decoder_policy.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('se recuerda por equipo', () async {
    await UserPreferences.setVideoDecoderMemory('tv', {'av1': 'software'});
    expect(await UserPreferences.getVideoDecoderMemory('tv'),
        {'av1': 'software'});
    expect(await UserPreferences.getVideoDecoderMemory('otro'), isEmpty);
  });

  test('no viaja en la copia de seguridad', () async {
    await UserPreferences.setVideoDecoderMemory('tv', {'av1': 'software'});
    expect(await UserPreferences.exportSettings(), isEmpty);
  });

  test('elegir un modo a mano olvida lo aprendido', () async {
    await UserPreferences.setVideoDecoderMemory('tv', {'av1': 'software'});
    await UserPreferences.setVideoDecoder('hw_direct');
    expect(await UserPreferences.getVideoDecoderMemory('tv'), isEmpty);
  });

  test('un valor corrupto no rompe la reproducción', () async {
    SharedPreferences.setMockInitialValues(
        {'video_decoder_auto_memory': 'no es json'});
    expect(await UserPreferences.getVideoDecoderMemory('tv'), isEmpty);
  });

  group('copia de seguridad entre equipos', () {
    const channel = MethodChannel('info.breisner.rensi.iptv/pip');
    void device(String hardware) {
      VideoDecoderService.resetForTests();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async => {'hardware': hardware});
    }

    tearDown(() {
      VideoDecoderService.resetForTests();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    Future<void> restoreOn(String hardware, Map<String, Object> copy) async {
      SharedPreferences.setMockInitialValues({});
      device(hardware);
      await UserPreferences.importSettings(Map<String, dynamic>.from(copy));
    }

    test('el modo viaja con el equipo donde se eligió', () async {
      device('mt5896');
      await UserPreferences.setVideoDecoder('hw_copy');
      final copy = await UserPreferences.exportSettings();
      await restoreOn('qcom', copy);
      expect(await UserPreferences.getVideoDecoder(), 'hw_copy');
      expect(await UserPreferences.getVideoDecoderDevice(),
          const DeviceVideoFacts(hardware: 'mt5896').deviceId);
    });

    test('elegido con una versión que no lo anotaba: se anota al exportar',
        () async {
      SharedPreferences.setMockInitialValues(
          {'video_decoder_mode': 'hw_direct'});
      device('mt5896');
      final copy = await UserPreferences.exportSettings();
      await restoreOn('qcom', copy);
      expect(await UserPreferences.getVideoDecoderDevice(),
          const DeviceVideoFacts(hardware: 'mt5896').deviceId);
    });

    test('copia sin equipo: no se da por elegida aquí', () async {
      await restoreOn('qcom', {'video_decoder_mode': 'hw_direct'});
      expect(await UserPreferences.getVideoDecoderDevice(), 'desconocido');
    });
  });

  test('importar ignora un modo desconocido', () async {
    await UserPreferences.importSettings(
        {'video_decoder_mode': 'rm -rf', 'video_decoder_mode_device': 3});
    expect(await UserPreferences.getVideoDecoder(), 'auto');
  });
}
