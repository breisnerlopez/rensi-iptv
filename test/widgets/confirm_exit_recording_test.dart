// Salir de la app (ATRÁS en la raíz, en la TV) mientras se graba: se dice qué
// pasa con la grabación, y se puede parar antes de salir.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/confirm_exit_scope.dart';

void main() {
  final dvr = DvrService.instance;
  final realKept = ConfirmExitScope.keptAlive;
  late Directory dir;
  var exits = 0;

  setUp(() {
    exits = 0;
    dir = Directory.systemTemp.createTempSync('salir');
    dvr
      ..internalDirectory = (() async => dir)
      ..relayStop = ((_) async => 18800)
      ..relayBusy = (_) => false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') exits++;
      return null;
    });
  });
  tearDown(() async {
    ConfirmExitScope.keptAlive = realKept;
    if (dvr.isRecording) await dvr.stop(null);
    dvr.internalDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> back(WidgetTester t) async {
    await t.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const ConfirmExitScope(always: true, child: Scaffold()),
    ));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
  }

  testWidgets('sin grabar: la pregunta de siempre', (t) async {
    await back(t);
    expect(find.text('Estás a punto de salir de Rensi IPTV.'), findsOneWidget);
    expect(find.text('Parar la grabación y salir'), findsNothing);
  });

  testWidgets('grabando y mantenida por el sistema: dice que sigue; «Salir» '
      'no la para', (t) async {
    ConfirmExitScope.keptAlive = () => true;
    File('${dir.path}/a.ts').writeAsBytesSync(List.filled(18800, 0x47));
    dvr.debugRecording('${dir.path}/a.ts', channel: 'La 1 HD');
    await back(t);
    expect(find.textContaining('Estás grabando La 1 HD. La grabación sigue '
        'aunque salgas'), findsOneWidget);
    await t.tap(find.text('Salir'));
    await t.pumpAndSettle();
    expect(exits, 1);
    expect(dvr.isRecording, isTrue);
  });

  testWidgets('grabando sin que el sistema la mantenga: dice que puede '
      'cortarse', (t) async {
    ConfirmExitScope.keptAlive = () => false;
    dvr.debugRecording('${dir.path}/a.ts', channel: 'La 1 HD');
    await back(t);
    expect(find.textContaining('Si sales, la grabación puede cortarse'),
        findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(exits, 0, reason: 'ATRÁS es quedarse');
    expect(dvr.isRecording, isTrue);
  });

  testWidgets('«Parar la grabación y salir»: primero la cierra, luego sale',
      (t) async {
    ConfirmExitScope.keptAlive = () => true;
    File('${dir.path}/a.ts').writeAsBytesSync(List.filled(18800, 0x47));
    dvr.debugRecording('${dir.path}/a.ts', channel: 'La 1 HD');
    await back(t);
    final release = Completer<int>();
    dvr.relayStop = (_) => release.future;
    await t.tap(find.text('Parar la grabación y salir'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    // Mientras se cierra el archivo se ve que está en ello, y aún no se sale.
    expect(find.text('Guardando…'), findsOneWidget);
    expect(exits, 0);
    // Tarde lo que tarde (un aviso normal se iría a los pocos segundos), y
    // sin dejar pulsar nada debajo.
    await t.pump(const Duration(seconds: 40));
    expect(find.text('Guardando…'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('exit_saving_cover')),
            matching: find.byType(AbsorbPointer)),
        findsOneWidget);
    expect(exits, 0);
    release.complete(18800);
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(dvr.isRecording, isFalse);
    expect(exits, 1);
    expect(find.text('Guardando…'), findsNothing);
  });
}
