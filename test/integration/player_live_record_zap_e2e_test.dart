import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/services/dvr_service.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

class _DosCanales extends Proveedor {
  _DosCanales(super.tester) : super(corte: 60, rafaga: 6);

  @override
  ContentItem contenido(String base) => liveItem('$base/u/p/1', 'Uno');

  @override
  List<ContentItem> cola(ContentItem item, String base) =>
      [item, liveItem('$base/u/p/2', 'Dos')];
}

// Zapear mientras se graba: la grabación es del canal que se deja; se cierra,
// se guarda y se dice. El canal nuevo se puede grabar aparte.
void main() {
  preparaCortes();

  testWidgets('zapear grabando cierra la grabación con aviso; el canal nuevo '
      'se graba en otro archivo', (t) async {
    final dvr = DvrService.instance;
    final dir = (await t.runAsync(
        () async => Directory.systemTemp.createTempSync('grabar_zap')))!;
    DvrService.canMuxOverride = false;
    dvr
      ..internalDirectory = (() async => dir)
      ..freeSpace = ((_) async => 20 * 1024 * 1024 * 1024);
    addTearDown(() {
      DvrService.canMuxOverride = null;
      dvr.internalDirectory = null;
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 2, 20);
    dynamic state() => t.state(find.byType(PlayerWidget)) as dynamic;

    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final first = dvr.activePath!;
    expect(first, contains('/Uno-'));
    await d.hasta(() => false, 4);

    EventBus().emit('player_content_item_index_changed', 1);
    await d.hasta(() => !dvr.isRecording, 10);
    expect(dvr.isRecording, isFalse, reason: 'zapear cierra la grabación');
    // El aviso sale cuando el archivo ya está cerrado y ordenado.
    final notice = find.textContaining('se cerró al cambiar de canal');
    await d.hasta(() => notice.evaluate().isNotEmpty, 10);
    expect(notice, findsOneWidget);
    expect(File(first).lengthSync(), greaterThan(20 * 1024));
    expect(File(first).lengthSync() % 188, 0);
    final size = File(first).lengthSync();

    // El canal nuevo: abre, y se graba en su archivo.
    await d.hasta(() => d.peticiones >= 2 && d.posicion.inSeconds >= 1, 20);
    expect(state().debugCanRecord, isTrue);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(dvr.isRecording, isTrue);
    final second = dvr.activePath!;
    expect(second, contains('/Dos-'));
    await d.hasta(() => false, 3);
    await t.runAsync(() => state().debugToggleRecording() as Future<void>);
    await t.pump();
    expect(File(first).lengthSync(), size, reason: 'no se mezcla con el otro');
    expect(File(second).lengthSync(), greaterThan(20 * 1024));
    expect((await t.runAsync(dvr.list))!.map((r) => r.title),
        unorderedEquals(['Uno', 'Dos']));
    expect(d.error(), isFalse);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 120)));
}
