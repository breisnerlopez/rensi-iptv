// La puerta de la TV para todo envío del teléfono: decide con las reglas de
// la TV, no con las de quien envía.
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
            facts: (_) async => f,
            askPin: (_) async {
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
                  facts: (_) async => throw StateError('sin base de datos'),
                  askPin: (_) async => true)
              .admit(_load),
          CastErrorCode.rejected);
      expect(
          await CastLoadGate(
                  facts: (_) async => const LoadFacts(pinSet: true),
                  askPin: (_) async => throw StateError('sin pantalla'))
              .admit(_load),
          CastErrorCode.parental);
    });
  });
}
