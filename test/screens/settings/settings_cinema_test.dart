import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/repositories/prefs/cine_prefs.dart';
import 'package:rensi_iptv/repositories/prefs/prefs_registry.dart';
import 'package:rensi_iptv/screens/settings/registry/settings_entry.dart';
import 'package:rensi_iptv/screens/settings/sections/cinema_section.dart';
import 'package:rensi_iptv/screens/settings/settings_store.dart';
import 'package:rensi_iptv/services/cinema/cinema_device.dart';
import 'package:rensi_iptv/services/cinema/engine_features.dart';

import '../../helpers/television.dart';

void main() {
  tearDown(() {
    CinemaDevice.debugReset();
    EngineFeatures.debugOverride = null;
  });

  List<Object> surround() =>
      (cinemaEntries.firstWhere((e) => e.id == audioPassthroughPref.name)
              as ChoiceEntry<Object>)
          .options
          .map((o) => o.value)
          .toList();

  void engine({required bool passthrough}) => EngineFeatures.debugOverride =
      EngineFeatures(passthrough: passthrough, missing: const {});

  test('«Paso directo» solo se ofrece si el equipo y el motor pueden', () {
    engine(passthrough: true);
    expect(surround(), ['auto', 'stereo']);
    CinemaDevice.output.value = const AudioOutput(
        kind: 'arc', codecs: {'eac3'}, iec61937: true, maxChannels: 6);
    expect(surround(), ['auto', 'stereo', 'passthrough']);
    engine(passthrough: false);
    expect(surround(), ['auto', 'stereo']);
  });

  test('igualar la frecuencia solo sale en una TV cuya pantalla tiene otra',
      () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await pretendTelevision(true);
    addTearDown(() => pretendTelevision(false));
    final afr = cinemaEntries.firstWhere((e) => e.id == afrModePref.name);
    ScreenMode mode(int id, double hz, {int w = 3840}) =>
        ScreenMode(id: id, width: w, height: 2160, hz: hz);
    bool shown(List<ScreenMode> modes) {
      CinemaDevice.screen.value = ScreenModes(active: 1, modes: modes);
      return afr.visibleWhen!(SettingsStore());
    }

    expect(shown([mode(1, 60)]), isFalse, reason: 'como la TV del dueño');
    expect(shown([mode(1, 60), mode(2, 24, w: 1920)]), isFalse);
    expect(shown([mode(1, 60), mode(2, 24)]), isTrue);
    await pretendTelevision(false);
    expect(shown([mode(1, 60), mode(2, 24)]), isFalse);
  });

  test('los aspectos ya hechos usan claves que existen y valores que valen', () {
    for (final MapEntry(key: name, value: preset) in subtitlePresets.entries) {
      for (final MapEntry(:key, :value) in preset.entries) {
        final pref = PrefsRegistry.find(key);
        expect(pref, isNotNull, reason: '$name: $key');
        expect(value.runtimeType, pref!.defaultValue.runtimeType,
            reason: '$name: $key');
      }
    }
  });
}
