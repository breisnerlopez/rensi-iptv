// La puerta de la TV para todo envío del teléfono: decide con las reglas de
// la TV, no con las de quien envía.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_load_gate.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/cast_receiver_server.dart';

final _load = CastLoadRequest(
    channelId: '7',
    contentType: 'vod',
    url: 'http://h',
    username: 'u',
    password: 'p',
    title: 'Peli');

void main() {
  test('sin PIN parental en la TV se reproduce como siempre, la tenga o no',
      () {
    expect(decideLoad(const LoadFacts()), LoadDecision.play);
    expect(decideLoad(const LoadFacts(classified: true, protected: true)),
        LoadDecision.play,
        reason: 'sin PIN, ocultos y candados no cierran nada');
  });

  test('con PIN: lo protegido y lo que la TV no sabe clasificar piden el PIN; '
      'lo que la TV conoce y no protege, no', () {
    expect(
        decideLoad(
            const LoadFacts(pinSet: true, classified: true, protected: true)),
        LoadDecision.askPin);
    expect(decideLoad(const LoadFacts(pinSet: true)), LoadDecision.askPin,
        reason: 'la TV no tiene esa lista');
    expect(decideLoad(const LoadFacts(pinSet: true, classified: true)),
        LoadDecision.play);
    expect(
        decideLoad(const LoadFacts(
            pinSet: true, unlocked: true, classified: true, protected: true)),
        LoadDecision.play,
        reason: 'el PIN se acaba de dar en la TV');
  });

  test('con la app cerrada con PIN no suena nada, ni con el parental dado', () {
    expect(decideLoad(const LoadFacts(appLocked: true)),
        LoadDecision.refuseLocked);
    expect(
        decideLoad(
            const LoadFacts(appLocked: true, pinSet: true, unlocked: true)),
        LoadDecision.refuseLocked);
  });

  test('tope de conexiones: si la TV ya ocupa las de la cuenta, no cabe', () {
    expect(
        decideLoad(const LoadFacts(maxConnections: 1, connectionsInUse: 1)),
        LoadDecision.refuseBusy);
    expect(
        decideLoad(const LoadFacts(maxConnections: 2, connectionsInUse: 1)),
        LoadDecision.play);
    expect(decideLoad(const LoadFacts(connectionsInUse: 9)), LoadDecision.play,
        reason: 'el proveedor no dice el tope');
  });

  group('admit', () {
    CastLoadGate gate(LoadFacts f, {bool pin = false, List<String>? log}) =>
        CastLoadGate(
            facts: (_, __) async => f,
            askPin: (_, __) async {
              log?.add('pregunta');
              return pin;
            },
            onAsking: (_) => log?.add('aviso'));

    test('protegido: se pregunta en la TV; PIN bueno → adelante', () async {
      final log = <String>[];
      expect(
          await gate(
                  const LoadFacts(
                      pinSet: true, classified: true, protected: true),
                  pin: true,
                  log: log)
              .admit(_load),
          isNull);
      expect(log, ['aviso', 'pregunta']);
    });

    test('PIN mal las veces que sea, dicho que no o caducado: rechazado',
        () async {
      expect(
          await gate(const LoadFacts(pinSet: true, protected: true))
              .admit(_load),
          CastErrorCode.parental);
    });

    test('sin protección no se pregunta nada', () async {
      final log = <String>[];
      expect(await gate(const LoadFacts(), log: log).admit(_load), isNull);
      expect(log, isEmpty);
    });

    test('códigos de rechazo', () async {
      expect(await gate(const LoadFacts(appLocked: true)).admit(_load),
          CastErrorCode.locked);
      expect(
          await gate(const LoadFacts(maxConnections: 1, connectionsInUse: 1))
              .admit(_load),
          CastErrorCode.busy);
    });

    test('si no se puede mirar o la pregunta falla, no se reproduce', () async {
      expect(
          await CastLoadGate(
                  facts: (_, __) async => throw StateError('sin base de datos'),
                  askPin: (_, __) async => true)
              .admit(_load),
          CastErrorCode.rejected);
      expect(
          await CastLoadGate(
                  facts: (_, __) async => const LoadFacts(pinSet: true),
                  askPin: (_, __) async => throw StateError('sin pantalla'))
              .admit(_load),
          CastErrorCode.parental);
    });
  });

  group('frenos de la pregunta', () {
    const asks = LoadFacts(pinSet: true);
    CastLoadRequest load(String id, {String device = 'movil'}) =>
        CastLoadRequest(
            channelId: id,
            contentType: 'vod',
            url: 'http://h',
            username: 'u',
            password: 'p',
            title: 'Peli',
            deviceId: device);

    test('un envío que ya no es el último no llega a preguntar: dos LOAD '
        'cuyas comprobaciones acaban en orden inverso → solo pregunta el '
        'segundo', () async {
      final first = Completer<LoadFacts>(), second = Completer<LoadFacts>();
      final asked = <String>[];
      final gate = CastLoadGate(
          facts: (l, _) => l.channelId == 'a' ? first.future : second.future,
          askPin: (l, _) async {
            asked.add(l.channelId);
            return true;
          });
      var latest = 'a';
      final a = gate.admit(load('a'), current: () => latest == 'a');
      latest = 'b';
      final b = gate.admit(load('b'), current: () => latest == 'b');
      second.complete(asks);
      expect(await b, isNull);
      first.complete(asks); // el primero termina de mirar DESPUÉS
      expect(await a, isNotNull);
      expect(asked, ['b']);
    });

    test('tras un «no», el mismo envío del mismo aparato se rechaza sin '
        'volver a preguntar durante 30 s (un emisor que reenvía solo no pone '
        'la pregunta en bucle)', () async {
      var now = DateTime(2027);
      var asked = 0;
      final gate = CastLoadGate(
          facts: (_, __) async => asks,
          askPin: (_, __) async {
            asked++;
            return false;
          },
          now: () => now);
      expect(await gate.admit(load('a')), CastErrorCode.parental);
      expect(asked, 1);
      now = now.add(const Duration(seconds: 7)); // el reenvío de la 2.24.1
      expect(await gate.admit(load('a')), CastErrorCode.parental);
      expect(asked, 1, reason: 'sin diálogo');
      now = now.add(const Duration(seconds: 31));
      expect(await gate.admit(load('a')), CastErrorCode.parental);
      expect(asked, 2, reason: 'pasado el plazo se puede volver a intentar');
    });

    test('tope de preguntas por aparato y minuto: la cuarta se rechaza sin '
        'salir en pantalla; otro aparato no lo paga', () async {
      var now = DateTime(2027);
      var asked = 0;
      final gate = CastLoadGate(
          facts: (_, __) async => asks,
          askPin: (_, __) async {
            asked++;
            return false;
          },
          now: () => now);
      for (final id in ['a', 'b', 'c', 'd', 'e']) {
        expect(await gate.admit(load(id)), CastErrorCode.parental);
      }
      expect(asked, 3);
      expect(await gate.admit(load('z', device: 'otro')),
          CastErrorCode.parental);
      expect(asked, 4);
      now = now.add(const Duration(seconds: 61));
      await gate.admit(load('f'));
      expect(asked, 5);
    });

    test('si la pregunta se retiró (un «parar» u otro envío), reenviar a los '
        'pocos segundos vuelve a preguntar', () async {
      var asked = 0;
      var current = true;
      final gate = CastLoadGate(
          facts: (_, __) async => asks,
          askPin: (_, __) async {
            asked++;
            current = false; // la retiran mientras está en pantalla
            return false;
          });
      expect(await gate.admit(load('a'), current: () => current),
          CastErrorCode.parental);
      current = true;
      await gate.admit(load('a'), current: () => current);
      expect(asked, 2);
    });

    test('añadir a la cola pasa por la misma clasificación, elemento a '
        'elemento, y nunca pregunta: entra lo limpio, lo demás no', () async {
      var asked = 0;
      const pin = LoadFacts(pinSet: true, classified: true);
      final gate = CastLoadGate(
          facts: (_, items) async => LoadFacts(
              pinSet: true,
              classified: !items.any((i) => i.id == 'desconocido'),
              protected: items.any((i) => i.id.startsWith('x'))),
          askPin: (_, __) async {
            asked++;
            return true;
          });
      List<String> ids(List<CastQueueItem> l) => [for (final i in l) i.id];
      CastQueueItem it(String id) => CastQueueItem(id: id, title: id);
      expect(ids(await gate.admitMore(load('a'), [it('a'), it('b')])),
          ['a', 'b']);
      expect(
          ids(await gate.admitMore(load('a'),
              [it('a'), it('x1'), it('b'), it('desconocido'), it('c')])),
          ['a', 'b', 'c'],
          reason: 'uno con candado no descarta la tanda entera');
      expect(await gate.admitMore(load('a'), [it('x1')]), isEmpty);
      expect(asked, 0);
      expect(pin.pinSet, isTrue);

      final locked = CastLoadGate(
          facts: (_, __) async => const LoadFacts(appLocked: true),
          askPin: (_, __) async => true);
      expect(await locked.admitMore(load('a'), [it('a'), it('b')]), isEmpty);
    });
  });
}
