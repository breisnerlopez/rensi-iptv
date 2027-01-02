// El paso único hacia el proveedor para lo que se pide desde fuera.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/commands/provider_gate.dart';

void main() {
  late DateTime now;
  late List<String> asked;
  late bool answer;
  late ProviderGate gate;

  setUp(() {
    now = DateTime(2027, 1, 1, 12);
    asked = [];
    answer = true;
    gate = ProviderGate((k) async {
      asked.add(k);
      return answer;
    }, now: () => now);
  });

  test('lo contestado vale 10 minutos, también «no hay»; un fallo, 45 s',
      () async {
    expect(await gate.tryAsk('S1'), GateAnswer.yes);
    expect(await gate.tryAsk('S1'), GateAnswer.yes);
    answer = false;
    expect(await gate.tryAsk('S2'), GateAnswer.no);
    answer = true;
    expect(await gate.tryAsk('S2'), GateAnswer.no, reason: 'no se repite');
    final boom = ProviderGate((_) => throw StateError('x'), now: () => now);
    expect(await boom.tryAsk('S'), GateAnswer.no);
    expect(await boom.tryAsk('S'), GateAnswer.no);
    expect(boom.fetched, 1);
    // Un fallo suele ser pasajero: se recuerda 45 s, no 10 minutos.
    now = now.add(const Duration(seconds: 46));
    expect(await boom.tryAsk('S'), GateAnswer.no);
    expect(boom.fetched, 2);
    now = now.subtract(const Duration(seconds: 46));
    expect(asked, ['S1', 'S2']);
    now = now.add(const Duration(minutes: 11));
    expect(await gate.tryAsk('S2'), GateAnswer.yes);
    expect(asked, ['S1', 'S2', 'S2']);
  });

  test('una sola consulta en vuelo por serie', () async {
    final go = Completer<bool>();
    final slow = ProviderGate((_) => go.future, now: () => now);
    final a = slow.tryAsk('S', session: 'a');
    final b = slow.tryAsk('S', session: 'b');
    go.complete(true);
    expect(await a, GateAnswer.yes);
    expect(await b, GateAnswer.yes);
    expect(slow.fetched, 1);
  });

  test('2 por minuto por quien pregunta y 6 entre todos: pasado el tope no se '
      'consulta, y se dice', () async {
    expect(await gate.tryAsk('a1', session: 'a'), GateAnswer.yes);
    expect(await gate.tryAsk('a2', session: 'a'), GateAnswer.yes);
    expect(await gate.tryAsk('a3', session: 'a'), GateAnswer.limited);
    expect(await gate.ask('a3', session: 'a'), isFalse);
    for (final s in ['b', 'c']) {
      await gate.tryAsk('${s}1', session: s);
      await gate.tryAsk('${s}2', session: s);
    }
    expect(await gate.tryAsk('d1', session: 'd'), GateAnswer.limited,
        reason: 'seis entre todos');
    expect(gate.fetched, 6);
    // Lo ya sabido no gasta.
    expect(await gate.tryAsk('a1', session: 'd'), GateAnswer.yes);
    now = now.add(const Duration(minutes: 1));
    expect(await gate.tryAsk('a3', session: 'a'), GateAnswer.yes);
  });

  test('otra forma de pedir (otra lista) gasta del mismo tope y guarda con '
      'su clave', () async {
    var now = DateTime(2027);
    var own = 0, other = 0;
    final gate = ProviderGate((_) async {
      own++;
      return true;
    }, now: () => now, perMinute: 2);
    Future<bool> fetch() async {
      other++;
      return true;
    }

    expect(await gate.tryAsk('lista|S', fetch: fetch), GateAnswer.yes);
    expect(await gate.tryAsk('lista|S', fetch: fetch), GateAnswer.yes);
    expect((own, other), (0, 1), reason: 'guardado con su clave');
    expect(await gate.tryAsk('S'), GateAnswer.yes);
    expect(await gate.tryAsk('otra|T', fetch: fetch), GateAnswer.limited,
        reason: 'un solo tope para todos');
  });
}
