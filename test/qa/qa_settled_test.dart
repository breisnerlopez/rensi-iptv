import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/qa/qa_runtime.dart';
import 'package:rensi_iptv/screens/app_initializer_screen.dart';
import 'package:rensi_iptv/screens/onboarding/welcome_screen.dart';

import '../integration/harness.dart';
import '../screens/onboarding/support.dart';

/// Tras `pm clear` la app se queda en la bienvenida: la siembra tiene que darla
/// por arrancada, o se agota a los 30 s.
void main() {
  setUpAll(loadFonts);
  setUp(() => setUpHarness());
  tearDown(tearDownHarness);

  testWidgets('la bienvenida cuenta como app arrancada', (tester) async {
    await pumpOn(tester, const AppInitializerScreen(), tv: true);
    expect(QaRuntime.isSettled(const SizedBox()), isFalse);
    await real(tester);
    final screen = tester.widget(find.byType(WelcomeScreen));
    expect(QaRuntime.isSettled(screen), isTrue);
  });
}
