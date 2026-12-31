// Filas de cine en casa y subtítulos de los paneles del mando.
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_panels.dart';

import 'fake_controls_delegate.dart';

void main() {
  void run(String name, FakeControlsDelegate d,
      void Function(TvPanelRow? Function(TvPanelKind, String) row, ControlsHarness h) body) {
    testWidgets(name, (t) async {
      d.push(); // los campos se cambian después de crearlo
      final h = await ControlsHarness.pump(t, d);
      body(
          (kind, id) => buildTvPanel(kind, h.c)
              .rows
              .where((r) => r.id == id)
              .firstOrNull,
          h);
      await t.pump(const Duration(seconds: 4)); // caduca el aviso
      await h.close();
    });
  }

  final sound = FakeControlsDelegate()
    ..nightMode = false
    ..dialogueBoost = 1;
  run('modo noche y diálogos', sound, (row, h) {
    row(TvPanelKind.audio, 'audio_night')!.onOk!();
    row(TvPanelKind.audio, 'audio_dialogue')!.onAdjust!(1);
    expect(sound.log, containsAllInOrder(['night true', 'dialogue 2']));
    row(TvPanelKind.audio, 'audio_dialogue')!.onAdjust!(1);
    expect(sound.dialogueBoost, 2, reason: 'tiene tope');
    row(TvPanelKind.audio, 'audio_dialogue')!.onOk!();
    expect(sound.dialogueBoost, 0);
  });

  run('si no se pueden cambiar, no salen', FakeControlsDelegate(), (row, h) {
    expect(row(TvPanelKind.audio, 'audio_night'), isNull);
    expect(row(TvPanelKind.audio, 'audio_dialogue'), isNull);
  });

  final style = FakeControlsDelegate();
  run('posición y borde, con tope', style, (row, h) {
    row(TvPanelKind.subtitles, 'subs_position')!.onAdjust!(-1);
    expect(style.subtitlePosition, 0);
    for (var i = 0; i < 12; i++) {
      row(TvPanelKind.subtitles, 'subs_position')!.onAdjust!(1);
      row(TvPanelKind.subtitles, 'subs_outline')!.onAdjust!(1);
    }
    expect(style.subtitlePosition, kSubtitlePositionMax);
    expect(style.subtitleOutline, 2);
  });

  final images = FakeControlsDelegate()
    ..subs = const [
      PlayerTrack(id: 'no'),
      PlayerTrack(id: '7', language: 'spa', codec: 'hdmv_pgs_subtitle'),
      PlayerTrack(id: '8', language: 'spa', codec: 'subrip'),
    ];
  run('una pista que el motor no sabe leer se ve, pero avisa en vez de elegirse',
      images, (row, h) {
    row(TvPanelKind.subtitles, 'subs_7')!.onOk!();
    expect(images.subsId, 'no');
    expect(h.c.toast, isNotNull);
    row(TvPanelKind.subtitles, 'subs_8')!.onOk!();
    expect(images.subsId, '8');
  });
}
