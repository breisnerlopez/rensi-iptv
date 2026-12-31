import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('la app se reinicia sola como mucho dos veces cada diez minutos', () async {
    SharedPreferences.setMockInitialValues({});
    final t = DateTime(2026, 1, 1, 12);
    Future<bool> at(int min) => UserPreferences.claimDecoderRestart(
        now: t.add(Duration(minutes: min)));
    expect([await at(0), await at(1), await at(9)], [true, true, false]);
    expect([await at(10), await at(10)], [true, false]);
  });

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
