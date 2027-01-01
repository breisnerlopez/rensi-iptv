// «Grabaciones»: se ven, se abren y se borran.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/screens/recordings_screen.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  final dvr = DvrService.instance;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('grab');
    dvr.internalDirectory = () async => dir;
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    dvr.internalDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const RecordingsScreen(),
    ));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle();
  }

  void put(String name, int bytes) =>
      File('${dir.path}/$name').writeAsBytesSync(List.filled(bytes, 0));

  testWidgets('vacía: dice cómo grabar', (t) async {
    await pump(t);
    expect(find.textContaining('OK › Más › Grabar'), findsOneWidget);
  });

  testWidgets('lista con canal y tamaño; ver abre el archivo; borrar pide confirmación',
      (t) async {
    put('Canal_Uno-${DateTime(2027, 1, 1, 21).millisecondsSinceEpoch}.ts',
        3 * 1024 * 1024);
    put('Canal_Dos-${DateTime(2027, 1, 1, 22).millisecondsSinceEpoch}.ts', 100);
    await pump(t);
    expect(find.text('Canal Uno'), findsOneWidget);
    expect(find.text('Canal Dos'), findsOneWidget);
    expect(find.text('3 MB'), findsOneWidget);
    // La más reciente, arriba.
    expect(t.getTopLeft(find.text('Canal Dos')).dy,
        lessThan(t.getTopLeft(find.text('Canal Uno')).dy));

    final opened = <ContentItem>[];
    final real = recordingPlayer;
    addTearDown(() => recordingPlayer = real);
    recordingPlayer = (item) {
      opened.add(item);
      return const Scaffold(body: Text('reproductor'));
    };
    await t.tap(find.text('Canal Uno'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ver'));
    await t.pumpAndSettle();
    expect(opened.single.url, endsWith('.ts'));
    expect(opened.single.name, 'Canal Uno');
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pumpAndSettle();

    await t.tap(find.text('Canal Uno'));
    await t.pumpAndSettle();
    await t.tap(find.text('Borrar'));
    await t.pumpAndSettle();
    expect(find.text('¿Borrar «Canal Uno»?'), findsOneWidget);
    await t.tap(find.text('Borrar').last);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('Canal Uno'), findsNothing);
    expect(find.text('Canal Dos'), findsOneWidget);
    expect(dir.listSync(), hasLength(1));
    await t.pump(const Duration(seconds: 8)); // el aviso se va solo
  });
}
