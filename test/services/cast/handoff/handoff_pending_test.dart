// Un traspaso que espera (PIN, o abierto sin sonar) caduca solo y se puede
// retirar; resuelto, no se toca la pantalla.
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rensi_iptv/services/cast/cast_handoff.dart';
import 'package:rensi_iptv/services/cast/cast_protocol_v2.dart';
import 'package:rensi_iptv/services/cast/handoff_pending.dart';
import 'package:rensi_iptv/services/commands/app_commands.dart';
import 'package:rensi_iptv/services/commands/areas/handoff_commands.dart';

class _Host implements HandoffHost, HandoffPendingHost {
  final box = HandoffPendingBox();
  int withdrawn = 0, released = 0;
  @override
  PendingHandoff? get pendingHandoff => box.current;
  @override
  Future<bool> cancelPending(String id) async => box.cancel(id);
  @override
  Future<String> open(HandoffRef ref,
      {required int posMs,
      required String Function(String url) urlKey,
      String from = ''}) async {
    box.start(
        from: from, title: 'Peli', asksPin: true, withdraw: () => withdrawn++);
    return HandoffCode.parental;
  }

  @override
  Future<String> canOpen(HandoffRef ref, String Function(String) urlKey) async =>
      HandoffCode.opened;
  @override
  Future<HandoffReply?> nowPlaying(String Function(String) urlKey) async => null;
  @override
  Future<void> release({String to = ''}) async => released++;
  @override
  void pauseLocal() {}
  @override
  void resumeLocal() {}
}

void main() {
  test('caduca sola a los 75 s y retira lo que puso; después ya no está viva',
      () {
    fakeAsync((async) {
      var withdrawn = 0, changes = 0;
      final box = HandoffPendingBox(onChanged: () => changes++);
      final p = box.start(
          from: 'Salón', title: 'Peli', asksPin: true, withdraw: () => withdrawn++);
      expect(box.alive(p.id), isTrue);
      expect(p.deadline.difference(DateTime.now()).inSeconds, inInclusiveRange(74, 75));
      async.elapse(const Duration(seconds: 74));
      expect(box.alive(p.id), isTrue);
      async.elapse(const Duration(seconds: 2));
      expect(box.alive(p.id), isFalse, reason: 'un PIN puesto ahora no arranca nada');
      expect(withdrawn, 1);
      expect(box.current, isNull);
      expect(changes, 2);
    });
  });

  test('retirarla por su id la quita; con otro id, no', () {
    var withdrawn = 0;
    final box = HandoffPendingBox();
    final p = box.start(
        from: 'a', title: 't', asksPin: true, withdraw: () => withdrawn++);
    expect(box.cancel('otro'), isFalse);
    expect(box.alive(p.id), isTrue);
    expect(box.cancel(p.id), isTrue);
    expect(box.cancel(p.id), isFalse);
    expect(withdrawn, 1);
    box.dispose();
  });

  test('resuelta (ya suena, o dijeron que no): no se toca la pantalla ni '
      'caduca después', () {
    fakeAsync((async) {
      var withdrawn = 0;
      final box = HandoffPendingBox();
      final p = box.start(
          from: 'a', title: 't', asksPin: false, withdraw: () => withdrawn++);
      box.settle(p.id);
      async.elapse(const Duration(minutes: 5));
      expect(withdrawn, 0);
      expect(box.current, isNull);
    });
  });

  test('tras el PIN sigue con el mismo id mientras no suena, con plazo nuevo; '
      'otro traspaso retira el anterior', () {
    fakeAsync((async) {
      final log = <String>[];
      final box = HandoffPendingBox();
      final pin = box.start(
          from: 'a', title: 't', asksPin: true, withdraw: () => log.add('pin'));
      async.elapse(const Duration(seconds: 60));
      final route = box.start(
          from: 'a',
          title: 't',
          asksPin: false,
          id: pin.id,
          withdraw: () => log.add('ruta'));
      expect(route.id, pin.id);
      expect(log, isEmpty, reason: 'continuar no retira la pregunta ya contestada');
      async.elapse(const Duration(seconds: 60));
      expect(box.alive(pin.id), isTrue, reason: 'plazo nuevo');
      final other = box.start(
          from: 'b', title: 'u', asksPin: true, withdraw: () => log.add('otro'));
      expect(log, ['ruta']);
      expect(other.id, isNot(pin.id));
      box.dispose();
    });
  });

  group('órdenes', () {
    final source = castSourceKey(url: 'http://h', username: 'u');
    final ref = HandoffRef(contentType: 'vod', id: '7', source: source).toJson();
    const who = CommandContext(role: CommandRole.device, deviceName: 'Salón');

    test('item.open que pide PIN contesta «parental» con el id y lo que queda; '
        'handoff.cancel la retira sin soltar lo que se ve aquí', () async {
      final host = _Host();
      final c = AppCommands()..registerAll(handoffCommands(host));
      final r = await c.dispatch(who, HandoffCommands.open, {'ref': ref});
      expect(r.error, HandoffCode.parental);
      final reply = HandoffReply.fromResult(r.toJson());
      expect(reply.code, HandoffCode.parental);
      expect(reply.pendingId, host.box.current!.id);
      expect(reply.pendingSeconds, inInclusiveRange(70, 75));

      expect(
          (await c.dispatch(who, HandoffCommands.cancel, {'id': 'inventado'}))
              .error,
          HandoffCode.nothing);
      expect(host.withdrawn, 0);
      expect(
          (await c.dispatch(
                  who, HandoffCommands.cancel, {'id': reply.pendingId}))
              .ok,
          isTrue);
      expect(host.withdrawn, 1);
      expect(host.released, 0, reason: 'no es player.release');
      expect(host.box.current, isNull);
      host.box.dispose();
    });

    test('handoff.cancel necesita el permiso de enviar y su argumento',
        () async {
      final host = _Host();
      final c = AppCommands()..registerAll(handoffCommands(host));
      expect((await c.dispatch(who, HandoffCommands.cancel)).error,
          CommandError.bad);
      expect(
          (await c.dispatch(
                  const CommandContext(
                      role: CommandRole.device, allowed: {'bring'}),
                  HandoffCommands.cancel,
                  {'id': 'x'}))
              .error,
          CommandError.forbidden);
    });
  });
}
