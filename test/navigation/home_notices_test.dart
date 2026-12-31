import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/diagnostics_boot.dart';
import 'package:rensi_iptv/diagnostics/system_bridge.dart';
import 'package:rensi_iptv/models/category.dart';
import 'package:rensi_iptv/models/category_type.dart';
import 'package:rensi_iptv/models/category_view_model.dart';
import 'package:rensi_iptv/models/content_type.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/navigation/app_section.dart';
import 'package:rensi_iptv/navigation/home_shell.dart';
import 'package:rensi_iptv/redesign/home_redesign.dart';
import 'package:rensi_iptv/repositories/prefs/ajustes_prefs.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/screens/tmdb_onboarding_screen.dart';
import 'package:rensi_iptv/services/app_state.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/trakt/trakt_service.dart';

import '../screens/settings/settings_harness.dart' show letDataIn;
import '../services/drive/drive_test_support.dart';
import 'nav_harness.dart';

const _crash = 'Rensi se cerró sin querer';
const _setup = 'Completa tu configuración';

Widget _home() => HomeShell(
      playlist: fakePlaylist,
      sections: AppSection.values,
      onSearch: () {},
      onDownloads: () {},
      pageBuilder: (_, s) => s != AppSection.home
          ? const SizedBox()
          : RedesignHome(
              movieCategories: [
                for (var n = 0; n < 4; n++)
                  CategoryViewModel(
                    category: Category(
                        categoryId: 'c$n',
                        categoryName: 'Categoría $n',
                        parentId: 0,
                        playlistId: 'p1',
                        type: CategoryType.vod),
                    contentItems: [
                      for (var i = 0; i < 8; i++)
                        ContentItem('$n-$i', 'Peli $n $i', '', ContentType.vod),
                    ],
                  ),
              ],
              seriesCategories: const [],
              onOpen: (_) {},
              onPlay: (_) {},
              onResume: (_) {},
              onRemove: (_) {},
            ),
    );

/// Los avisos dentro del Inicio de verdad, con el mando.
void main() {
  setUpAll(loadFonts);
  setUp(resetNavigation);
  var tv = true;
  setUp(() async {
    await setUpHarness(tv: tv);
    AppState.currentPlaylist = fakePlaylist;
  });
  tearDown(() async {
    DiagnosticsBoot.crash.value = null;
    DriveService.debugInstance = null;
    await tearDownHarness();
  });

  void crashed() => DiagnosticsBoot.crash.value =
      ExitRecord(reason: 4, time: DateTime(2026, 12, 31));

  testWidgets('tras un cierre: se ve al abrir, no roba el foco y se descarta',
      (tester) async {
    await UserPreferences.setSetupCardDismissed(true);
    crashed();
    await pumpAt(tester, _home(), tv960);
    await letDataIn(tester);
    await shot(tester, 'nav_home_aviso_tv.png');
    expect(find.text(_crash), findsOneWidget);
    expect(focusedKey(), 'f:home:vod:0-0');
    final card = tester.getRect(find.byKey(const ValueKey('f:home:vod:0-0')));
    final last = tester.getRect(find.text('Descartar'));
    expect(last.bottom, lessThan(card.top - 20), reason: 'no tapa la fila');
    expect(card.bottom, lessThanOrEqualTo(540 - 24), reason: 'cabe entera');

    await key(tester, kUp);
    expect(focusedKey(), 'f:aviso:cierre:0');
    await key(tester, kDown);
    expect(focusedKey(), 'f:home:vod:0-0', reason: 'ABAJO vuelve a la fila');
    await key(tester, kUp);
    await key(tester, kLeft);
    expect(focusedKey(), isNot(startsWith('f:aviso')), reason: 'al raíl');
    await key(tester, kRight);
    if (!(focusedKey() ?? '').startsWith('f:aviso')) await key(tester, kUp);
    await key(tester, kRight);
    expect(focusedKey(), 'f:aviso:cierre:1');
    await key(tester, kOk);
    await letDataIn(tester);
    expect(find.text(_crash), findsNothing);
    expect(focusedKey(), startsWith('f:home:vod:0-'));
    expectFocusVisible(tester, 'tras descartar');
    expect(tester.takeException(), isNull);
  });

  testWidgets('más abajo deja el sitio a la franja, y al subir reaparece',
      (tester) async {
    crashed();
    await pumpAt(tester, _home(), tv960);
    await letDataIn(tester);
    await key(tester, kDown);
    expect(focusedKey(), 'f:home:vod:1-0');
    expect(find.text(_crash).hitTestable(), findsNothing);
    await key(tester, kUp, times: 2);
    expect(find.text(_crash).hitTestable(), findsOneWidget);
    expect(focusedKey(), 'f:aviso:cierre:0');
  });

  testWidgets('bajar varias filas, subir del todo y ABAJO: el foco se mueve',
      (tester) async {
    crashed();
    await pumpAt(tester, _home(), tv960);
    await letDataIn(tester);
    for (var round = 0; round < 2; round++) {
      await key(tester, kDown, times: 3);
      // Rápido, sin dejar que acabe el desplazamiento.
      for (var i = 0; i < 6; i++) {
        await tester.sendKeyEvent(kUp);
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(focusedKey(), 'f:aviso:cierre:0');
      await key(tester, kDown);
      expect(focusedKey(), startsWith('f:home:vod:0-'));
      expectFocusVisible(tester, 'vuelta $round');
    }
    // Con dos botones, desde el segundo también.
    await key(tester, kUp);
    await key(tester, kRight);
    await key(tester, kDown);
    expect(focusedKey(), startsWith('f:home:vod:0-'));
  });

  testWidgets('«Enviar informe» abre el diagnóstico', (tester) async {
    crashed();
    await pumpAt(tester, _home(), tv960);
    await letDataIn(tester);
    await key(tester, kUp);
    await key(tester, kOk);
    await letDataIn(tester);
    expect(find.byType(DiagnosticsScreen), findsOneWidget);
  });

  testWidgets('«Completa tu configuración» lleva a Cuentas y, hecho todo, se va',
      (tester) async {
    // Se carga con archivos de verdad: aquí, en tiempo real.
    TraktService.instance = null;
    await tester.runAsync(TraktService.instance.load);
    final drive = DriveService(auth: fakeAuth(FakeGoogleDrive()));
    DriveService.debugInstance = drive;
    await pumpAt(tester, _home(), tv960);
    await letDataIn(tester);
    await shot(tester, 'nav_home_configurar_tv.png');
    expect(find.text(_setup), findsOneWidget);
    await key(tester, kUp);
    expect(focusedKey(), 'f:aviso:configurar:0');
    await key(tester, kRight);
    expect(focusedLabel(), 'Google Drive');
    await key(tester, kOk);
    await letDataIn(tester);
    expect(find.byType(SettingsScreen), findsOneWidget);
    expect(find.text('Cuentas'), findsWidgets);

    // Allí se dan por hechas; al volver no queda nada que ofrecer.
    await UserPreferences.setSetupCardDismissed(true);
    await androidBack(tester);
    await letDataIn(tester);
    expect(find.text(_setup), findsNothing);
    expect(focusedKey(), startsWith('f:home:vod:0-'), reason: 'foco perdido');
    await tester.pumpWidget(const SizedBox());
    drive.dispose();
  });

  testWidgets('con Ajustes protegido, la clave de TMDb también pide el PIN',
      (tester) async {
    TraktService.instance = null;
    await tester.runAsync(TraktService.instance.load);
    final parental = ParentalService.instance;
    await tester.runAsync(() async {
      await parental.setPin('1234');
      await parentalScopePref.write([ParentalScope.settings.name]);
      parental.relock();
    });
    addTearDown(() => parental.relock());
    await pumpAt(tester, _home(), tv960);
    await letDataIn(tester);
    await key(tester, kUp);
    expect(focusedKey(), 'f:aviso:configurar:0');
    await key(tester, kOk);
    await letDataIn(tester);
    expect(find.text('Ajustes está protegido'), findsOneWidget);
    expect(find.byType(TmdbOnboardingScreen), findsNothing);
  });

  group('en el teléfono', () {
    // Antes que el `setUp` de arriba, que ya lo lee.
    setUpAll(() => tv = false);
    tearDownAll(() => tv = true);

    testWidgets('lo primero del Inicio, sin desbordes', (tester) async {
      crashed();
      await pumpAt(tester, _home(), phone390);
      await letDataIn(tester);
      await shot(tester, 'nav_home_aviso_movil.png');
      expect(find.text(_crash).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      // Lo que Descubrir dejó a medias termina antes de cerrar la base.
      await tester.pumpWidget(const SizedBox());
      await letDataIn(tester);
    });
  });
}
