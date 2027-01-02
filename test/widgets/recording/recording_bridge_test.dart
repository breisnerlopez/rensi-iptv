// La marca «REC» sobre cualquier pantalla mientras se graba sin reproductor
// delante, y el aviso si la grabación se para sola.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/services/app_navigator.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/recording_keep_alive.dart';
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

  late _FakeKeep keep;
  setUp(() => keep = _FakeKeep());

  Future<void> pump(WidgetTester t, DateTime Function() now) => t.pumpWidget(
        MaterialApp(
          navigatorKey: appNavigatorKey,
          locale: const Locale('es'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) =>
              Stack(children: [
            child!,
            RecordingBridge(now: now, keepAlive: keep),
          ]),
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

  testWidgets('a la grabación le falta algo de lo ya visto: se dice en el '
      'momento, una vez, con su texto (sin reproductor delante también)',
      (t) async {
    await pump(t, DateTime.now);
    final path = '${dir.path}/a.ts';
    File(path).writeAsBytesSync(List.filled(188 * 100, 0x47));
    dvr.debugRecording(path, channel: 'La 1 HD');
    await t.pump();
    const gap = 'A esta grabación le falta un trozo de lo ya visto.';
    const partial =
        'No dio tiempo a incluir todo lo ya visto en la grabación.';
    dvr.relayEvent('grabación aviso', {'motivo': 'salto'});
    await t.pump();
    expect(find.text(gap), findsOneWidget);
    expect(dvr.isRecording, isTrue, reason: 'es un aviso: sigue grabando');
    expect(mark, findsOneWidget);
    await t.pump(const Duration(seconds: 12));
    expect(find.text(gap), findsNothing);
    // Repetido: ya está dicho y apuntado.
    dvr.relayEvent('grabación aviso', {'motivo': 'salto'});
    await t.pump();
    expect(find.text(gap), findsNothing);
    dvr.relayEvent('grabación aviso', {'motivo': 'copia_incompleta'});
    await t.pump();
    expect(find.text(partial), findsOneWidget);
    // Un motivo que esta versión no conoce no enseña un texto vacío.
    dvr.relayEvent('grabación aviso', {'motivo': 'otro'});
    await t.pump(const Duration(seconds: 12));
    expect(find.text(partial), findsNothing);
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

  testWidgets('servicio de Android: arranca al empezar a grabar, se refresca '
      'cada 30 s y se suelta al acabar', (t) async {
    final begun = DateTime(2027, 1, 1, 21);
    var now = begun;
    await pump(t, () => now);
    expect(keep.log, isEmpty);
    dvr.debugRecording('${dir.path}/a.ts', channel: 'La 1 HD', begun: begun);
    await t.pump();
    await t.pump();
    expect(keep.log, ['ask', 'start 1']);
    now = begun.add(const Duration(seconds: 30));
    await t.pump(const Duration(seconds: 30));
    expect(keep.log.last, 'update 1 30');
    dvr
      ..relayStop = ((_) async => 0)
      ..relayBusy = (_) => false;
    await t.runAsync(() => dvr.stop(null));
    await t.pump();
    expect(keep.log.last, 'stop');
    final n = keep.log.length;
    await t.pump(const Duration(minutes: 2));
    expect(keep.log, hasLength(n), reason: 'ya no se refresca');
  });

  testWidgets('el servicio NO se suelta hasta que el archivo está cerrado y '
      'su ficha escrita', (t) async {
    await pump(t, DateTime.now);
    final path = '${dir.path}/a.ts';
    File(path).writeAsBytesSync(List.filled(188 * 100, 0x47));
    final release = Completer<int>();
    dvr
      ..relayStop = ((_) => release.future)
      ..relayBusy = (_) => false;
    dvr.debugRecording(path, channel: 'La 1 HD');
    await t.pump();
    await t.pump();
    expect(keep.log, ['ask', 'start 1']);
    late Future<String?> stopping;
    await t.runAsync(() async {
      stopping = dvr.stop(null);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await t.pump();
    expect(dvr.isRecording, isFalse);
    expect(dvr.idle.value, isFalse);
    expect(keep.log, isNot(contains('stop')),
        reason: 'aún se está cerrando el archivo');
    expect(RecordingCard.read(path)?.end, isNull);
    await t.runAsync(() async {
      release.complete(18800);
      await stopping;
    });
    await t.pump();
    expect(RecordingCard.read(path)!.end, RecordingEnd.stopped,
        reason: 'la ficha ya está escrita');
    expect(keep.log.last, 'stop');
  });

  testWidgets('«Parar» en el aviso del sistema para la grabación y lo dice',
      (t) async {
    await pump(t, DateTime.now);
    final path = '${dir.path}/a.ts';
    File(path).writeAsBytesSync(List.filled(188 * 100, 0x47));
    dvr
      ..relayStop = ((_) async => 18800)
      ..relayBusy = (_) => false;
    dvr.debugRecording(path, channel: 'La 1 HD');
    await t.pump();
    await t.pump();
    keep.stops.add(null);
    for (var i = 0; i < 40; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
      await t.pump();
    }
    expect(dvr.isRecording, isFalse);
    expect(keep.log.last, 'stop');
    expect(find.textContaining('Grabación guardada'), findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('el sistema deja de mantenerla (tarea quitada): se dice',
      (t) async {
    await pump(t, DateTime.now);
    dvr.debugRecording('${dir.path}/a.ts', channel: 'La 1 HD');
    await t.pump();
    await t.pump();
    keep.losses.add(null);
    await t.pump();
    await t.pump();
    expect(find.text('La grabación solo sigue mientras Rensi esté en pantalla.'),
        findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });

  testWidgets('Android no deja mantenerla (app detrás): se dice; avisos '
      'desactivados: se dice una vez', (t) async {
    keep.startOk = false;
    await pump(t, DateTime.now);
    dvr.debugRecording('${dir.path}/a.ts', channel: 'La 1 HD');
    await t.pump();
    await t.pump();
    expect(find.text('La grabación solo sigue mientras Rensi esté en pantalla.'),
        findsOneWidget);
    await t.pump(const Duration(seconds: 12));
    dvr
      ..relayStop = ((_) async => 0)
      ..relayBusy = (_) => false;
    await t.runAsync(() => dvr.stop(null));
    await t.pump();

    keep
      ..startOk = true
      ..noticesOk = false;
    dvr.debugRecording('${dir.path}/b.ts', channel: 'La 1 HD');
    await t.pump();
    await t.pump();
    expect(find.textContaining('Las notificaciones están desactivadas'),
        findsOneWidget);
    await t.pump(const Duration(seconds: 12));
  });
}

class _FakeKeep implements RecordingKeepAlive {
  final log = <String>[];
  final stops = StreamController<void>.broadcast();
  bool startOk = true, noticesOk = true;

  @override
  Stream<void> get stopRequested => stops.stream;
  @override
  Future<bool> askNotifications() async {
    log.add('ask');
    return noticesOk;
  }

  final losses = StreamController<void>.broadcast();
  @override
  Stream<void> get lost => losses.stream;
  @override
  Future<bool> start({required int count, int seconds = 0}) async {
    log.add('start $count');
    return startOk;
  }

  @override
  Future<void> update({required int count, required int seconds}) async =>
      log.add('update $count $seconds');
  @override
  Future<void> stop() async => log.add('stop');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
