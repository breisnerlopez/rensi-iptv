import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/diagnostics/live_events.dart';
import 'package:rensi_iptv/diagnostics/live_open_trace.dart';
import 'package:rensi_iptv/models/epg_entry.dart';
import 'package:rensi_iptv/services/epg_service.dart';
import 'package:rensi_iptv/services/provider_gate.dart';

Map<String, String> _fields(String line) => {
      for (final part in line.split(' ').where((p) => p.contains('=')))
        part.substring(0, part.indexOf('=')): part.substring(part.indexOf('=') + 1),
    };

void main() {
  final trace = LiveOpenTrace.instance;
  final log = LiveEvents.instance;
  var now = 0;

  setUp(() {
    trace.debugReset();
    now = 0;
    trace.debugNow = () => now;
    log
      ..clear()
      ..active = true;
  });
  tearDown(() {
    trace.debugReset();
    log
      ..active = false
      ..clear();
  });

  List<String> lines() =>
      log.lines.where((l) => l.contains('apertura fases')).toList();

  test('una línea por apertura, con cada fase y el desglose del proveedor', () {
    trace.begin('inicio');
    now = 120;
    trace.mark('ajustes');
    now = 300;
    trace.mark('abrir');
    now = 420;
    trace.relay('pide', const {});
    now = 4050;
    trace.relay('abre', const {
      'estado': 200,
      'ms': 3630,
      'conexiones': 2,
      'conexion_ms': '12+3015',
      'espera_ms': 602,
    });
    now = 4060;
    trace.relay('activo', const {});
    now = 4500;
    trace.video();
    trace.position(const Duration(milliseconds: 40));
    expect(lines(), isEmpty, reason: 'la misma posición no es imagen');
    now = 4700;
    trace.position(const Duration(milliseconds: 240));
    final f = _fields(lines().single);
    expect(f, {
      'n': '1',
      'frio': '1',
      'motivo': 'inicio',
      'fin': 'imagen',
      'total_ms': '4700',
      't_ajustes': '120',
      't_abrir': '300',
      't_pedido': '420',
      't_respuesta': '4050',
      't_dato': '4060',
      't_video': '4500',
      't_imagen': '4700',
      'estado': '200',
      'conexion_ms': '12+3015',
      'espera_ms': '602',
      'conexiones': '2',
      'hilo_max_ms': '0',
      'panel_antes': '0',
      'panel_durante': '0',
    });
    expect(lines().single, isNot(contains('http')));
    expect(trace.busy, isFalse);
  });

  test('solo la primera del proceso es «frio»; la segunda cuenta n=2', () {
    trace
      ..begin('inicio')
      ..video()
      ..position(const Duration(milliseconds: 1))
      ..position(const Duration(milliseconds: 2));
    trace
      ..begin('zapeo')
      ..video()
      ..position(const Duration(milliseconds: 1))
      ..position(const Duration(milliseconds: 2));
    final all = lines().map(_fields).toList();
    expect(all.map((f) => f['frio']), ['1', '0']);
    expect(all.map((f) => f['n']), ['1', '2']);
    expect(all.last['motivo'], 'zapeo');
  });

  test('otro canal antes de la imagen cierra la anterior como «otra»', () {
    trace.begin('zapeo');
    now = 900;
    trace.begin('zapeo');
    expect(_fields(lines().single)['fin'], 'otra');
    expect(_fields(lines().single)['total_ms'], '900');
    expect(trace.busy, isTrue);
  });

  test('la posición del canal anterior no cuenta: hace falta su vídeo', () {
    trace.begin('zapeo');
    trace.position(const Duration(seconds: 50));
    trace.position(const Duration(seconds: 51));
    expect(lines(), isEmpty);
    expect(trace.busy, isTrue);
  });

  test('una radio (suena y no hay vídeo) no retiene la puerta 15 s', () {
    trace.begin('zapeo');
    trace.position(const Duration(milliseconds: 100));
    trace.position(const Duration(milliseconds: 2200));
    expect(lines(), isEmpty);
    trace.position(const Duration(milliseconds: 4200));
    expect(_fields(lines().single)['fin'], 'sin_video');
    expect(ProviderGate.instance.busy, isFalse);
  });

  test('sin imagen, a los 15 s se apunta lo que haya y se suelta', () {
    fakeAsync((async) {
      trace.debugNow = () => async.elapsed.inMilliseconds;
      trace.begin('zapeo');
      async.elapse(const Duration(seconds: 14));
      expect(lines(), isEmpty);
      expect(ProviderGate.instance.busy, isTrue);
      async.elapse(const Duration(seconds: 2));
      expect(_fields(lines().single)['fin'], 'plazo');
      expect(ProviderGate.instance.busy, isFalse);
    });
  });

  test('el hilo principal ocupado durante la apertura queda medido', () {
    fakeAsync((async) {
      var extra = 0;
      trace.debugNow = () => async.elapsed.inMilliseconds + extra;
      trace.begin('inicio');
      async.elapse(const Duration(milliseconds: 200));
      // 700 ms en los que el hilo no atendió nada.
      extra = 700;
      async.elapse(const Duration(milliseconds: 100));
      trace.end('cierre');
      expect(int.parse(_fields(lines().single)['hilo_max_ms']!),
          inInclusiveRange(650, 750));
    });
  });

  test('una reapertura (canal caído que se reabre solo) no retiene', () {
    trace.begin('reapertura', hold: false);
    expect(trace.busy, isTrue);
    expect(ProviderGate.instance.busy, isFalse);
    trace.end('plazo');
    expect(_fields(lines().single)['motivo'], 'reapertura');
  });

  test('zapeando sin parar, la retención tiene un tope global de 20 s', () {
    fakeAsync((async) {
      trace.debugNow = () => async.elapsed.inMilliseconds;
      final gate = ProviderGate.instance;
      var passed = false;
      trace.begin('zapeo');
      gate.turn().then((next) {
        passed = true;
        next();
      });
      // Un canal cada 2 s, ninguno llega a dar imagen.
      for (var i = 0; i < 9; i++) {
        trace.begin('zapeo');
        async.elapse(const Duration(seconds: 2));
        expect(gate.busy, isTrue, reason: 'a los ${2 * (i + 1)} s');
        expect(passed, isFalse);
      }
      trace.begin('zapeo');
      async.elapse(const Duration(seconds: 3));
      expect(gate.busy, isFalse, reason: 'pasó el tope');
      expect(passed, isTrue);
      // Y mientras siga zapeando no vuelve a retener…
      trace.begin('zapeo');
      expect(gate.busy, isFalse);
      // …hasta que un canal acabe de abrirse.
      trace
        ..video()
        ..position(const Duration(milliseconds: 1))
        ..position(const Duration(milliseconds: 2));
      trace.begin('zapeo');
      expect(gate.busy, isTrue);
      trace.end('cierre');
    });
  });

  group('la programación no se pide al proveedor con un canal abriéndose:', () {
    final entry = EpgEntry(
      id: '1-1',
      channelId: '1',
      title: 'Ahora',
      description: '',
      start: DateTime(2026),
      end: DateTime(2027),
    );

    test('espera a la imagen; la línea dice cuántas consultas hubo', () async {
      final asked = <String>[];
      final epg = EpgService((id) async {
        asked.add(id);
        return [entry];
      });
      trace.begin('zapeo');
      final answer = epg.entriesFor('1');
      await Future<void>.delayed(Duration.zero);
      expect(asked, isEmpty, reason: 'el canal aún se está abriendo');
      trace
        ..video()
        ..position(const Duration(milliseconds: 1))
        ..position(const Duration(milliseconds: 2));
      expect((await answer).single.title, 'Ahora');
      expect(asked, ['1']);
      expect(_fields(lines().single)['panel_durante'], '0');
    });

    test('si se zapea otra vez mientras espera, sigue esperando', () async {
      final asked = <String>[];
      final epg = EpgService((id) async {
        asked.add(id);
        return [entry];
      });
      trace.begin('zapeo');
      final answer = epg.entriesFor('1');
      await Future<void>.delayed(Duration.zero);
      trace.begin('zapeo'); // suelta y vuelve a retener
      await Future<void>.delayed(Duration.zero);
      expect(asked, isEmpty);
      trace.end('cierre');
      await answer;
      expect(asked, ['1']);
    });

    test('una consulta ya en curso al zapear queda apuntada', () async {
      final epg = EpgService((id) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return [entry];
      });
      final answer = epg.entriesFor('1');
      await Future<void>.delayed(Duration.zero);
      trace.begin('zapeo');
      trace.end('cierre');
      expect(_fields(lines().single)['panel_antes'], '1');
      await answer;
      expect(ProviderGate.instance.running, 0);
    });

    test('las que esperaron salen de una en una, y la que ya no se quiere '
        'no sale', () async {
      final asked = <String>[];
      final answers = <String, Completer<List<EpgEntry>?>>{};
      final epg = EpgService((id) {
        asked.add(id);
        return (answers[id] = Completer()).future;
      });
      trace.begin('zapeo');
      var wantB = true;
      final a = epg.entriesFor('a');
      final b = epg.entriesFor('b', wanted: () => wantB);
      final c = epg.entriesFor('c');
      await Future<void>.delayed(Duration.zero);
      expect(asked, isEmpty);
      trace.end('cierre');
      await Future<void>.delayed(Duration.zero);
      expect(asked, ['a'], reason: 'no las tres a la vez');
      // Mientras contesta la primera se zapea: las demás siguen esperando.
      trace.begin('zapeo');
      wantB = false;
      answers['a']!.complete([entry]);
      await a;
      await Future<void>.delayed(Duration.zero);
      expect(asked, ['a']);
      trace.end('cierre');
      expect(await b, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(asked, ['a', 'c'], reason: 'la de B ya no se quería');
      answers['c']!.complete([entry]);
      await c;
      expect(ProviderGate.instance.running, 0);
    });

    test('sin canal abriéndose no espera a nada', () async {
      var asked = 0;
      final epg = EpgService((id) async {
        asked++;
        return [entry];
      });
      await epg.entriesFor('1');
      expect(asked, 1);
    });
  });
}
