import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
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

  test('el modo elegido viaja en la copia, con el equipo donde se eligió',
      () async {
    await UserPreferences.setVideoDecoder('hw_copy', device: 'tele');
    final exported = await UserPreferences.exportSettings();
    SharedPreferences.setMockInitialValues({});
    await UserPreferences.importSettings(Map<String, dynamic>.from(exported));
    expect(await UserPreferences.getVideoDecoder(), 'hw_copy');
    expect(await UserPreferences.getVideoDecoderDevice(), 'tele');
  });

  test('importar ignora un modo desconocido', () async {
    await UserPreferences.importSettings(
        {'video_decoder_mode': 'rm -rf', 'video_decoder_mode_device': 3});
    expect(await UserPreferences.getVideoDecoder(), 'auto');
    expect(await UserPreferences.getVideoDecoderDevice(), '');
  });
}
