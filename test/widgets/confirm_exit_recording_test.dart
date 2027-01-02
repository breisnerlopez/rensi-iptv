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
    ConfirmExitScope.debugReset();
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

  // --- «Guardando…» con el mando de verdad -------------------------------

  var pressed = <String>[];

  /// La raíz con dos botones (el primero con el foco), ATRÁS y «Parar la
  /// grabación y salir» con el cierre del archivo detenido en [release].
  Future<void> leaveSaving(WidgetTester t, Completer<int> release) async {
    pressed = [];
    ConfirmExitScope.keptAlive = () => true;
    File('${dir.path}/a.ts').writeAsBytesSync(List.filled(18800, 0x47));
    dvr.debugRecording('${dir.path}/a.ts', channel: 'La 1 HD');
    await t.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: ConfirmExitScope(
        always: true,
        child: Scaffold(
          body: Column(children: [
            ElevatedButton(
                autofocus: true,
                onPressed: () => pressed.add('uno'),
                child: const Text('Uno')),
            ElevatedButton(
                onPressed: () => pressed.add('dos'),
                child: const Text('Dos')),
          ]),
        ),
      ),
    ));
    await t.pumpAndSettle();
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    dvr.relayStop = (_) => release.future;
    await t.tap(find.text('Parar la grabación y salir'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Guardando…'), findsOneWidget);
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await t.pump(const Duration(milliseconds: 50));
  }

  testWidgets('mientras guarda para salir, el mando no hace nada: OK y la '
      'cruceta no llegan a lo de debajo, ATRÁS no vuelve a preguntar, y al '
      'acabar se sale UNA vez', (t) async {
    final release = Completer<int>();
    await leaveSaving(t, release);

    // OK (las dos teclas que manda un mando) no pulsa el botón de debajo.
    await key(t, LogicalKeyboardKey.select);
    await key(t, LogicalKeyboardKey.enter);
    expect(pressed, isEmpty, reason: 'OK no llega a lo de debajo');
    // La cruceta no mueve el foco de debajo (y OK sigue sin pulsar nada).
    await key(t, LogicalKeyboardKey.arrowDown);
    await key(t, LogicalKeyboardKey.arrowUp);
    await key(t, LogicalKeyboardKey.arrowLeft);
    await key(t, LogicalKeyboardKey.arrowRight);
    await key(t, LogicalKeyboardKey.select);
    expect(pressed, isEmpty);
    // ATRÁS, como llega en Android (volver) y como tecla.
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 300));
    await key(t, LogicalKeyboardKey.escape);
    expect(find.text('Parar la grabación y salir'), findsNothing,
        reason: 'no se vuelve a preguntar debajo de la capa');
    expect(find.text('Salir'), findsNothing);
    expect(find.text('Guardando…'), findsOneWidget);
    expect(exits, 0, reason: 'no se sale con el archivo cerrándose');
    // Un toque tampoco.
    await t.tap(find.text('Dos'), warnIfMissed: false);
    await t.pump();
    expect(pressed, isEmpty);

    release.complete(18800);
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(dvr.isRecording, isFalse);
    expect(find.text('Guardando…'), findsNothing);
    expect(exits, 1, reason: 'una salida, no dos');
  });

  testWidgets('si la grabación no se cierra a tiempo, no se sale: la capa se '
      'quita, se dice, y el mando vuelve a donde estaba', (t) async {
    final real = ConfirmExitScope.savingPatience;
    ConfirmExitScope.savingPatience = const Duration(seconds: 3);
    addTearDown(() => ConfirmExitScope.savingPatience = real);
    final release = Completer<int>();
    await leaveSaving(t, release);
    await t.pump(const Duration(seconds: 2));
    expect(find.text('Guardando…'), findsOneWidget, reason: 'aún en plazo');
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(find.text('Guardando…'), findsNothing);
    expect(find.textContaining('tarda en cerrarse y no se ha salido'),
        findsOneWidget);
    expect(exits, 0);
    // El mando vuelve a mandar: OK pulsa el botón que tenía el foco.
    await key(t, LogicalKeyboardKey.select);
    expect(pressed, ['uno']);
    // Y ATRÁS vuelve a preguntar.
    await t.binding.handlePopRoute();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Cancelar'), findsOneWidget,
        reason: 'la pregunta de salir, otra vez');
    expect(exits, 0);
    // El cierre acaba después, por su cuenta: no saca de la app.
    release.complete(18800);
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(exits, 0);
    await t.pump(const Duration(seconds: 8));
  });
}
