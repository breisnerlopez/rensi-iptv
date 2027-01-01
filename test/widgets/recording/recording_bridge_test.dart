// La marca «REC» sobre cualquier pantalla mientras se graba sin reproductor
// delante, y el aviso si la grabación se para sola.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/widgets/recording/recording_bridge.dart';

void main() {
  final dvr = DvrService.instance;
  late Directory dir;
  final mark = find.byKey(const ValueKey('recording_global_mark'));

  setUp(() {
    dir = Directory.systemTemp.createTempSync('marca');
    dvr.internalDirectory = () async => dir;
  });
  tearDown(() async {
    if (dvr.isRecording) {
      dvr.relayStop = (_) async => 0;
      dvr.relayBusy = (_) => false;
      await dvr.stop(null);
    }
    dvr.internalDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<void> pump(WidgetTester t, DateTime Function() now) => t.pumpWidget(
        MaterialApp(
          navigatorKey: appNavigatorKey,
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Stack(children: [child!, RecordingBridge(now: now)]),
          home: const Scaffold(body: Text('Películas')),
        ),
      );

  testWidgets('sin grabar no hay marca; grabando sin reproductor sale, con lo '
      'que lleva; con el reproductor de ese canal delante, no (tiene la suya)',
      (t) async {
    final begun = DateTime(2027, 1, 1, 21);
    var now = begun;
    await pump(t, () => now);
    expect(mark, findsNothing);

    dvr.debugRecording('${dir.path}/a.ts', channel: 'La 1 HD', begun: begun);
    await t.pump();
    expect(mark, findsOneWidget);
    expect(find.text('REC 00:00'), findsOneWidget);
    now = begun.add(const Duration(minutes: 12, seconds: 3));
    await t.pump(const Duration(seconds: 1));
    expect(find.text('REC 12:03'), findsOneWidget);
    // Lo que oye un lector de pantalla no es «REC».
    expect(find.bySemanticsLabel(RegExp('Grabando.*12')), findsOneWidget);
    expect(find.text('Películas'), findsOneWidget, reason: 'no tapa la pantalla');

    final someone = Object();
    dvr.presenter.value = someone;
    await t.pump();
    expect(mark, findsNothing);
    dvr.detach(someone);
    await t.pump();
    expect(mark, findsOneWidget);
  });

  testWidgets('se para sola sin nadie delante: se dice por qué, y la marca se va',
      (t) async {
    await pump(t, DateTime.now);
    final path = '${dir.path}/a.ts';
    File(path).writeAsBytesSync(List.filled(188 * 100, 0x47));
    dvr.debugRecording(path, channel: 'La 1 HD');
    await t.pump();
    expect(mark, findsOneWidget);
    await t.runAsync(() async {
      dvr.relayEvent('grabación fin', {'motivo': 'proveedor', 'bytes': 18800});
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await t.pump();
    expect(dvr.isRecording, isFalse);
    expect(mark, findsNothing);
    expect(
        find.text('La grabación se paró: el proveedor dejó de enviar el canal. '
            'Lo grabado está guardado.'),
        findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('tocar la marca (teléfono) pregunta; «Parar» la cierra y lo dice; '
      '«Seguir grabando» no toca nada', (t) async {
    await pump(t, DateTime.now);
    final path = '${dir.path}/a.ts';
    File(path).writeAsBytesSync(List.filled(188 * 100, 0x47));
    final stopped = <String>[];
    dvr
      ..relayStop = (u) async {
        stopped.add(u);
        return 18800;
      }
      ..relayBusy = (_) => false;
    dvr.debugRecording(path, channel: 'La 1 HD');
    await t.pump();

    await t.tap(mark);
    await t.pumpAndSettle();
    expect(find.text('¿Parar la grabación de La 1 HD?'), findsOneWidget);
    expect(find.text('Lo grabado hasta ahora queda guardado.'), findsOneWidget);
    await t.tap(find.text('Seguir grabando'));
    await t.pumpAndSettle();
    expect(dvr.isRecording, isTrue);
    expect(stopped, isEmpty);

    await t.tap(mark);
    await t.pumpAndSettle();
    await t.tap(find.text('Parar'));
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    await t.pumpAndSettle();
    expect(stopped, hasLength(1));
    expect(dvr.isRecording, isFalse);
    expect(mark, findsNothing);
    expect(find.textContaining('Grabación guardada'), findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });
}
