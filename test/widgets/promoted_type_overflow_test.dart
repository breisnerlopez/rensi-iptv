import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

import '../integration/harness.dart';
import '../integration/seed.dart';

// Text that grows inside a box that did not is how the settings screen once
// rendered its theme as "Oscur". Overflows are assertion failures, but a
// clipped or ellipsized line is not: it has to be measured. So every section is
// opened at every width and each row must show its name and its value in full.
Future<void> _expectNothingClipped(
  WidgetTester tester, {
  required Size size,
  required bool tv,
  Locale locale = const Locale('es'),
}) async {
  await setUpHarness(tv: tv);
  await tester.runAsync(
      () async => AppState.currentPlaylist = await seedXtreamHome(harnessDb));
  var rows = 0;
  final clipped = <String>[];
  for (final section in SettingsCategory.values) {
    await tester.pumpWidget(const SizedBox());
    await pumpScreen(tester, SettingsScreen(initial: section),
        size: size, locale: locale);
    for (var i = 0; i < 4; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
    await settle(tester);
    expect(tester.takeException(), isNull, reason: '${section.name} at $size');
    final texts = find.descendant(
        of: find.byType(RensiListRow, skipOffstage: false),
        matching: find.byType(RichText, skipOffstage: false),
        skipOffstage: false);
    for (final e in texts.evaluate()) {
      final p = e.renderObject! as RenderParagraph;
      rows++;
      if (p.didExceedMaxLines) {
        clipped.add('${section.name}: ${p.text.toPlainText()}');
      }
    }
  }
  expect(rows, greaterThan(40), reason: 'nothing was measured');
  expect(clipped, isEmpty, reason: 'clipped at $size');
}

void main() {
  setUpAll(loadFonts);
  tearDown(tearDownHarness);

  testWidgets('a television promotes the poster title too', (tester) async {
    // Same class of gap, different widget: RensiPoster picks its overlay size
    // with a conditional rather than through tenFoot, so nothing here was
    // asserting that the 10-foot arm is the one a television gets.
    await setUpHarness(tv: true);
    late Playlist p;
    await tester.runAsync(() async => p = await seedXtreamHome(harnessDb));
    AppState.currentPlaylist = p;
    await pumpScreen(
      tester,
      RensiPoster(
        item: ContentItem('m1', 'Una Película', '', ContentType.vod,
            containerExtension: 'mp4'),
        onTap: () {},
        showMeta: true,
      ),
      size: tvSize,
    );
    await tester.pumpAndSettle();
    final title = tester.widget<Text>(find.text('Una Película'));
    expect(title.style?.fontSize, greaterThanOrEqualTo(AppThemes.bodySize),
        reason: 'the poster title rendered at ${title.style?.fontSize}dp on a '
            'television, the same size a handset gets');
  });

  // 960x540: a 1080p Android TV reports 960 LOGICAL dp.
  for (final size in const [Size(960, 540), tvSize]) {
    testWidgets('settings on a ${size.width.toInt()}dp television',
        (tester) => _expectNothingClipped(tester, size: size, tv: true));
  }

  testWidgets('settings in German on a television',
      (tester) => _expectNothingClipped(tester,
          size: const Size(960, 540), tv: true, locale: const Locale('de')));

  testWidgets('settings in English on a phone',
      (tester) => _expectNothingClipped(tester,
          size: const Size(390, 844), tv: false, locale: const Locale('en')));

  // A handset, a small tablet, and the narrowest two-pane layout.
  for (final w in [360.0, 640.0, 840.0]) {
    testWidgets('settings at ${w.toInt()}dp by touch',
        (tester) => _expectNothingClipped(tester, size: Size(w, 780), tv: false));
  }
}
