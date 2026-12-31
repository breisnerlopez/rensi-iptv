import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/widgets/player/opening_status.dart';

import '../../design/design_harness.dart';

void main() {
  setUpAll(loadDesignFonts);

  for (final (name, surface) in [
    ('TV', tvSurface),
    ('móvil', phoneSurface),
    ('móvil apaisado', Size(844, 390)),
  ]) {
    testWidgets('«Preparando…» en $name: todo cabe y se lee', (tester) async {
      await pumpDesign(
        tester,
        PlayerOpeningStatus(
          icon: Icons.downloading,
          message: 'Preparando…',
          detail: '1.25 MB/s',
          progress: .4,
          note: '3 s / 7 s',
          actions: PlayerOpeningStatus.action('Reproducir ahora', () {}),
        ),
        surface: surface,
        raw: true,
      );
      double size(String text) =>
          tester.widget<Text>(find.text(text)).style!.fontSize!;
      expect(size('Preparando…'), greaterThanOrEqualTo(22));
      expect(size('1.25 MB/s'), greaterThanOrEqualTo(16));
      expect(size('3 s / 7 s'), greaterThanOrEqualTo(16));
      expect(tester.getRect(find.byType(RensiButton)).bottom,
          lessThanOrEqualTo(surface.height));
      expect(tester.takeException(), isNull);
    });
  }
}
