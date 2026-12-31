import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/catalogue_notice.dart';

void main() {
  testWidgets('says once that the catalogue was kept', (tester) async {
    CatalogueNotice.reset();
    CatalogueNotice.emptyAnswerIgnored(); // No app yet: nothing happens.
    await tester.pumpWidget(MaterialApp(
      navigatorKey: appNavigatorKey,
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(),
    ));
    for (var i = 0; i < 3; i++) {
      CatalogueNotice.emptyAnswerIgnored();
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('se conserva el contenido'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
}
