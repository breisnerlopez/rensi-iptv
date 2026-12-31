// Pistas de subtítulos que el motor no sabe leer (PGS en Android).
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/widgets/player/controls/player_controls_delegate.dart';
import 'package:rensi_iptv/widgets/player/controls/tv_panels.dart';

import 'fake_controls_delegate.dart';

void main() {
  const off = PlayerTrack(id: 'no');
  const pgs = PlayerTrack(id: '7', language: 'spa', codec: 'hdmv_pgs_subtitle');
  const srt = PlayerTrack(id: '8', language: 'eng', codec: 'subrip');

  Future<ControlsHarness> open(WidgetTester t, FakeControlsDelegate d) async {
    d.push();
    final h = await ControlsHarness.pump(t, d);
    h.c.openPanel(TvPanelKind.subtitles);
    await t.pump(const Duration(milliseconds: 500));
    return h;
  }

  Future<void> close(WidgetTester t, ControlsHarness h) async {
    await t.pump(const Duration(seconds: 6));
    await h.close();
  }

  testWidgets('sale apagada, lo dice antes de elegirla y OK no la elige',
      (t) async {
    final d = FakeControlsDelegate()..subs = const [off, pgs, srt];
    final h = await open(t, d);
    expect(find.textContaining('No compatible en este aparato'), findsOneWidget);
    expect(h.c.toast, isNull);
    final row = buildTvPanel(TvPanelKind.subtitles, h.c)
        .rows
        .firstWhere((r) => r.id == 'subs_7');
    expect(row.enabled, isFalse);
    row.onOk!();
    expect(d.subsId, 'no');
    expect(h.c.toast, isNotNull);
    await close(t, h);
  });

  testWidgets('si es la única, avisa al abrir el selector', (t) async {
    final d = FakeControlsDelegate()..subs = const [off, pgs];
    final h = await open(t, d);
    expect(find.textContaining('solo trae subtítulos de imagen'), findsOneWidget);
    expect(d.subsId, 'no');
    await close(t, h);
  });
}
