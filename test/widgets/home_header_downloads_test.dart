// Acceso directo a Descargas en la barra superior (solo teléfono): no desborda
// a 320 dp con un nombre de lista largo, y no aparece en el ancho de raíl,
// donde Descargas vive en Ajustes.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/design/design.dart' show RensiIcons;
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';

import '../integration/harness.dart';

void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness(tv: false));
  tearDown(tearDownHarness);

  HomeShell home(VoidCallback onDownloads) => HomeShell(
        playlist: Playlist(
          id: 'pl',
          name: 'Una lista con un nombre larguísimo para estresar el header',
          type: PlaylistType.xtream,
          createdAt: DateTime(2026, 1, 1),
        ),
        sections: AppSection.values,
        onSearch: () {},
        onDownloads: onDownloads,
        pageBuilder: (_, __) => const SizedBox(),
      );

  testWidgets('móvil angosto (320dp): NO desborda y abre Descargas',
      (tester) async {
    var opened = 0;
    await pumpScreen(tester, home(() => opened++), size: const Size(320, 800));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byIcon(RensiIcons.download));
    expect(opened, 1);
  });

  testWidgets('ancho de rail (>=600dp): sin icono de Descargas',
      (tester) async {
    await pumpScreen(tester, home(() {}), size: const Size(800, 800));
    expect(tester.takeException(), isNull);
    expect(find.byIcon(RensiIcons.download), findsNothing);
  });
}
