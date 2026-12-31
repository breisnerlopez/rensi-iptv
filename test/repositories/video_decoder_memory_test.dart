import 'package:flutter_test/flutter_test.dart';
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

  test('no viaja entre los ajustes generales', () async {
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
}
