import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/dvr/recording_card.dart';
import 'package:rensi_iptv/services/dvr/recording_switch.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

class _DosCanales extends Proveedor {
  _DosCanales(super.tester) : super(corte: 120, rafaga: 6);

  @override
  ContentItem contenido(String base) => liveItem('$base/u/p/1', 'Uno');

  @override
  List<ContentItem> cola(ContentItem item, String base) =>
      [item, liveItem('$base/u/p/2', 'Dos')];
}

Future<Directory> _prepara(WidgetTester t, String name) async {
  final dvr = DvrService.instance;
  final dir =
      (await t.runAsync(() async => Directory.systemTemp.createTempSync(name)))!;
  DvrService.canMuxOverride = false;
  dvr
    ..internalDirectory = (() async => dir)
    ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
  final realMax = RecordingSwitchPlan.maxOf;
  addTearDown(() {
    RecordingSwitchPlan.maxOf = realMax;
    DvrService.canMuxOverride = null;
    dvr.internalDirectory = null;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

// Zapear mientras se graba: el canal nuevo sería una SEGUNDA conexión con el
// proveedor. No se abre nunca sin preguntar; y si la lista no dice cuántas
// conexiones hay, «Seguir grabando» ni se ofrece.
void main() {
  preparaCortes();

  testWidgets('zapear grabando pregunta antes de abrir nada; «Quedarme aquí» '
      'no toca nada; «Parar y cambiar» guarda y abre el otro canal',
      (t) async {
    final dvr = DvrService.instance;
    await _prepara(t, 'grabar_zap');
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final first = dvr.activePath!;
    expect(first, contains('/Uno-'));
    await d.hasta(() => false, 3);

    // Primer intento: se pregunta, y mientras tanto no se abre nada.
    final question = find.text('Estás grabando Uno.');
    EventBus().emit('player_content_item_index_changed', 1);
    await d.hasta(() => question.evaluate().isNotEmpty, 10);
    expect(question, findsOneWidget);
    // Lista sin dato de conexiones: no se ofrece seguir, y se dice por qué.
    expect(find.textContaining('Seguir grabando'), findsNothing);
    expect(
        find.text('Tu lista no dice cuántas conexiones tienes: para cambiar '
            'hay que parar la grabación.'),
        findsOneWidget);
    await d.hasta(() => false, 2);
    expect(d.peticiones, 1, reason: 'preguntando, ni una conexión más');
    expect(dvr.isRecording, isTrue);
    await t.tap(find.text('Quedarme aquí'));
    await d.hasta(() => question.evaluate().isEmpty, 5);
    final before = File(first).lengthSync();
    await d.hasta(() => false, 3);
    expect(dvr.isRecording, isTrue, reason: 'quedarse no para nada');
    expect(File(first).lengthSync(), greaterThan(before));
    expect(d.peticiones, 1);
    expect(d.maxALaVez, 1);

    // Segundo intento: «Parar y cambiar».
    EventBus().emit('player_content_item_index_changed', 1);
    await d.hasta(() => question.evaluate().isNotEmpty, 10);
    await t.tap(find.text('Parar y cambiar'));
    await d.hasta(() => !dvr.isRecording && !dvr.saving.value, 20);
    expect(dvr.isRecording, isFalse);
    final notice = find.textContaining('Grabación guardada');
    await d.hasta(() => notice.evaluate().isNotEmpty, 10);
    expect(notice, findsOneWidget);
    expect(File(first).lengthSync(), greaterThan(20 * 1024));
    expect(File(first).lengthSync() % 188, 0);
    expect(RecordingCard.read(first)!.end, RecordingEnd.stopped);
    final size = File(first).lengthSync();

    // El canal nuevo: abre, y se graba en su archivo.
    await d.hasta(() => d.peticiones >= 2 && d.posicion.inSeconds >= 1, 20);
    expect(d.maxALaVez, 1, reason: 'nunca dos conexiones a la vez');
    expect(state().debugCanRecord, isTrue);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final second = dvr.activePath!;
    expect(second, contains('/Dos-'));
    await d.hasta(() => false, 3);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await d.hasta(() => !dvr.saving.value, 20);
    await t.pump();
    expect(File(first).lengthSync(), size, reason: 'no se mezcla con el otro');
    expect(File(second).lengthSync(), greaterThan(20 * 1024));
    expect((await t.runAsync(dvr.list))!.map((r) => r.title),
        unorderedEquals(['Uno', 'Dos']));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 150)));
}
