// R1 con el reproductor de verdad: una grabación que sigue sin él, y él
// vuelve al canal sin gastar otra conexión del proveedor.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/models/playlist_content_model.dart';
import 'package:rensi_iptv/playback/live_relay/live_relay.dart';
import 'package:rensi_iptv/services/event_bus.dart';
import 'package:rensi_iptv/widgets/player_widget.dart';

import 'live_cut_support.dart';
import 'player_e2e_support.dart';

class _DosCanales extends Proveedor {
  _DosCanales(super.tester) : super(corte: 300, rafaga: 6);

  late ContentItem uno;
  late List<ContentItem> canales;

  /// Conexiones que ha pedido cada canal.
  final porCanal = <String, int>{};

  @override
  ContentItem contenido(String base) => uno = liveItem('$base/u/p/1', 'Uno');

  @override
  List<ContentItem> cola(ContentItem item, String base) =>
      canales = [item, liveItem('$base/u/p/2', 'Dos')];

  @override
  Future<void> sirve(HttpRequest r, Uint8List clip) {
    porCanal.update(r.uri.pathSegments.last, (n) => n + 1, ifAbsent: () => 1);
    return super.sirve(r, clip);
  }

  /// Otra vez el reproductor, en el mismo canal.
  Future<void> vuelve() => tester.pumpWidget(MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
            body: PlayerWidget(
                key: UniqueKey(), contentItem: uno, queue: canales)),
      ));
}

void main() {
  preparaCortes();
  late Directory carpeta;
  late List<(String, Map<String, Object>)> graba;
  setUp(() {
    carpeta = Directory.systemTemp.createTempSync('grabar');
    graba = [];
    LiveRelay.onRecording = (e, d) => graba.add((e, d));
  });
  tearDown(() {
    LiveRelay.onRecording = null;
    carpeta.deleteSync(recursive: true);
  });
  List<String> avisos() => [
        for (final e in graba)
          '${e.$1.split(' ').last}${e.$2['motivo'] == null ? '' : ':${e.$2['motivo']}'}',
      ];

  testWidgets('grabando A se ve B (dos canales, una conexión cada uno) y se '
      'vuelve a A sin abrir otra conexión: la imagen vuelve y la grabación no '
      'se entera', (t) async {
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 30);
    final archivo = '${carpeta.path}/a.ts';
    expect(
        await t.runAsync(() => LiveRelay.startRecording(d.uno.url, archivo,
            reserveBytes: 0, keepAlive: true)),
        isTrue);

    // A otro canal: la grabación de A sigue, con su conexión.
    EventBus().emit('player_content_item_index_changed', 1);
    await d.hasta(() => d.peticiones >= 2 && d.posicion.inSeconds >= 2, 30);
    await d.hasta(() => false, 3);
    final enB = File(archivo).lengthSync();
    expect(d.error(), isFalse);
    expect(d.porCanal, {'1': 1, '2': 1});
    expect(d.aLaVez, 2, reason: 'A (grabando) y B (viéndose)');
    expect(d.maxALaVez, 2);
    var r = (await t.runAsync<LiveRecording?>(LiveRelay.recording))!;
    expect(r.listening, isFalse);
    expect(enB, greaterThan(188 * 100));

    // De vuelta a A: enganche al canal vivo.
    EventBus().emit('player_content_item_index_changed', 0);
    await d.hasta(() => avisos().contains('enganche'), 20);
    final parada = d.posicion;
    await d.hasta(
        () => d.posicion > parada + const Duration(seconds: 3) || d.error(),
        30);
    // ignore: avoid_print
    print('REENGANCHE por_canal=${d.porCanal} a_la_vez=${d.aLaVez}'
        ' max=${d.maxALaVez} pos=${d.posicion.inMilliseconds}'
        ' avisos=${avisos()}\n${lineas('relevo').join('\n')}');
    expect(d.error(), isFalse);
    expect(d.aviso(), isFalse);
    expect(d.porCanal, {'1': 1, '2': 1}, reason: 'volver a A no abre otra');
    expect(d.aLaVez, 1, reason: 'B se cerró al dejarlo');
    expect(d.maxALaVez, 2);
    r = (await t.runAsync<LiveRecording?>(LiveRelay.recording))!;
    expect(r.listening, isTrue);
    expect(File(archivo).lengthSync(), greaterThan(enB));
    expect(avisos(), containsAllInOrder(['sola:cierre', 'enganche']));
    expect(avisos().where((a) => a.startsWith('fin')), isEmpty);

    final total = await t.runAsync(() => LiveRelay.stopRecording(d.uno.url));
    expect(total, File(archivo).lengthSync());
    // Sin grabación, el reproductor sigue viendo su canal.
    final sigue = d.posicion;
    await d.hasta(() => d.posicion > sigue + const Duration(seconds: 2), 20);
    expect(d.error(), isFalse);
    expect(d.porCanal, {'1': 1, '2': 1});
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 240)));

  testWidgets('se sale del reproductor grabando y se vuelve a entrar: la '
      'grabación sigue sola con su conexión y al volver no se abre otra',
      (t) async {
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 3, 30);
    final archivo = '${carpeta.path}/b.ts';
    expect(
        await t.runAsync(() => LiveRelay.startRecording(d.uno.url, archivo,
            reserveBytes: 0, keepAlive: true)),
        isTrue);

    // Fuera el reproductor (al menú).
    await disposePlayerCleanly(t);
    await d.hasta(() => avisos().contains('sola:cierre'), 15);
    final fuera = File(archivo).lengthSync();
    await d.hasta(() => File(archivo).lengthSync() > fuera + 188 * 100, 20);
    expect(d.aLaVez, 1);
    expect(d.peticiones, 1);
    expect((await t.runAsync<LiveRecording?>(LiveRelay.recording))!.listening, isFalse);

    // Y de vuelta.
    await d.vuelve();
    await d.hasta(() => avisos().contains('enganche'), 30);
    await d.hasta(() => d.posicion.inSeconds >= 3 || d.error(), 30);
    // ignore: avoid_print
    print('VUELVE peticiones=${d.peticiones} max=${d.maxALaVez}'
        ' pos=${d.posicion.inMilliseconds} avisos=${avisos()}');
    expect(d.error(), isFalse);
    expect(d.posicion.inSeconds, greaterThanOrEqualTo(3));
    expect(d.peticiones, 1, reason: 'ni una conexión más');
    expect(d.maxALaVez, 1);
    expect(avisos().where((a) => a.startsWith('fin')), isEmpty);
    await t.runAsync(() => LiveRelay.stopRecording(d.uno.url));
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 240)));

  testWidgets('con lo ya visto guardado el canal se ve igual (una conexión), '
      'y «grabar desde hace un rato» arranca con lo de antes', (t) async {
    final raiz = '${carpeta.path}/anillo';
    LiveRelay.ringChunkBytes = 50000;
    LiveRelay.ringChunkMs = 1000;
    LiveRelay.keepBack(const Duration(minutes: 5),
        directory: raiz, maxBytes: 100 << 20, reserveBytes: 0);
    addTearDown(() {
      LiveRelay.ringChunkBytes = 4 << 20;
      LiveRelay.ringChunkMs = 10000;
      LiveRelay.keepBack(Duration.zero,
          directory: '', maxBytes: 0, reserveBytes: 0);
    });
    final d = _DosCanales(t);
    await d.abre();
    await d.hasta(() => d.posicion.inSeconds >= 8, 40);
    expect(d.error(), isFalse);
    expect(d.maxALaVez, 1);
    final guardado = (await t.runAsync(() => LiveRelay.kept(d.uno.url)))!;
    expect(guardado.inSeconds, greaterThanOrEqualTo(5));

    final archivo = '${carpeta.path}/c.ts';
    expect(
        await t.runAsync(() => LiveRelay.startRecording(d.uno.url, archivo,
            reserveBytes: 0, backlog: const Duration(seconds: 6))),
        isTrue);
    await d.hasta(() => false, 1);
    final conLoDeAntes = File(archivo).lengthSync();
    // Otra, desde ahora, para comparar: en el mismo rato escribe mucho menos.
    await t.runAsync(() => LiveRelay.stopRecording(d.uno.url));
    final archivo2 = '${carpeta.path}/d.ts';
    expect(
        await t.runAsync(() => LiveRelay.startRecording(d.uno.url, archivo2,
            reserveBytes: 0)),
        isTrue);
    await d.hasta(() => false, 1);
    final desdeAhora = File(archivo2).existsSync()
        ? File(archivo2).lengthSync()
        : 0;
    await t.runAsync(() => LiveRelay.stopRecording(d.uno.url));
    // ignore: avoid_print
    print('ANILLO guardado_s=${guardado.inSeconds} con_lo_de_antes='
        '$conLoDeAntes desde_ahora=$desdeAhora max=${d.maxALaVez}'
        ' peticiones=${d.peticiones}');
    expect(conLoDeAntes, greaterThan(desdeAhora * 2));
    expect(d.error(), isFalse);
    expect(d.maxALaVez, 1);
    expect(d.peticiones, 1);
    final sigue = d.posicion;
    await d.hasta(() => d.posicion > sigue + const Duration(seconds: 2), 20);
    await d.para();
    await disposePlayerCleanly(t);
  }, timeout: const Timeout(Duration(seconds: 240)));
}
