import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/widgets/player/controls/player_links.dart';
import 'package:rensi_iptv/widgets/player/player_app_links.dart';
import 'package:rensi_iptv/widgets/player/player_category_gate.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// El control parental REAL dentro del reproductor.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final parental = ParentalService.instance;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'hidden_categories': ['oculta', 'las-dos'],
      'locked_categories': ['bloqueada', 'las-dos'],
    });
    FlutterSecureStorage.setMockInitialValues({});
    parental.relock();
    PlayerCategoryGate.enter(null);
    await PlayerAppLinks.install();
  });
  tearDown(() {
    parental.relock();
    PlayerCategoryGate.accessOf = null;
    PlayerCategoryGate.unlock = null;
    PlayerLinks.openSection = null;
  });

  test('lo guardado manda, y un cambio en Ajustes vale al momento', () async {
    expect(PlayerCategoryGate.access('libre'), CategoryAccess.open);
    expect(PlayerCategoryGate.access(null), CategoryAccess.open);
    expect(PlayerCategoryGate.access('oculta'), CategoryAccess.hidden);
    expect(PlayerCategoryGate.access('bloqueada'), CategoryAccess.locked);
    expect(PlayerCategoryGate.access('las-dos'), CategoryAccess.hidden);

    await UserPreferences.setLockedCategories(['libre']);
    await UserPreferences.setHiddenCategories([]);
    expect(PlayerCategoryGate.access('libre'), CategoryAccess.locked);
    expect(PlayerCategoryGate.access('bloqueada'), CategoryAccess.open);
    expect(PlayerCategoryGate.access('oculta'), CategoryAccess.open);
  });

  testWidgets('con la sesión desbloqueada no pregunta; al bloquearla, sí',
      (tester) async {
    await tester.runAsync(() => parental.setPin('1234')); // deja desbloqueado
    expect(PlayerCategoryGate.access('bloqueada'), CategoryAccess.open);
    expect(PlayerCategoryGate.access('oculta'), CategoryAccess.hidden);
    parental.relock();
    expect(PlayerCategoryGate.access('bloqueada'), CategoryAccess.locked);
  });

  testWidgets('pide el PIN de verdad: cancelar no deja pasar', (tester) async {
    await tester.runAsync(() => parental.setPin('1234'));
    parental.relock();
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Builder(builder: (c) {
        context = c;
        return const Scaffold();
      }),
    ));
    final answer = PlayerCategoryGate.request(context, 'bloqueada');
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
    expect(PlayerCategoryGate.access('bloqueada'), CategoryAccess.locked);
  });
}
