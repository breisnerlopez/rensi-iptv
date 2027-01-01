// «Enviar a…» y «Traer aquí» sobre el cliente del servicio de control: las
// tres órdenes del relevo, con sus tipos.
import '../commands/areas/handoff_commands.dart';
import '../local_hub/hub_client.dart';
import 'cast_handoff.dart';

export '../local_hub/hub_client.dart';

typedef HandoffClient = HubClient;
typedef HandoffTrust = HubTrust;
typedef HandoffIdentity = HubIdentity;
typedef HandoffLink = HubLink;

extension HandoffCalls on HubClient {
  /// La referencia lista para viajar: con la huella de su dirección si la
  /// lista es M3U.
  Future<HandoffRef> seal(HandoffDraft draft) async {
    if (!draft.needsUrlKey) return draft.ref;
    return draft.ref.withUrlKey(await urlKey(draft.url));
  }

  /// «Abre esto ahí». Contesta `opened` solo cuando el otro aparato YA
  /// reproduce (`player.now` con `st: playing`): quien envía no debe soltar lo
  /// suyo antes. Si en [confirmWithin] no llega a verse, se le pide que lo
  /// suelte y se contesta `timeout`. Un aparato que no dice `st` (anterior) o
  /// que no deja preguntar se da por bueno al abrir, como antes.
  Future<HandoffReply> push(
    HandoffRef ref, {
    int posMs = 0,
    Duration confirmWithin = const Duration(seconds: 20),
    Duration every = const Duration(milliseconds: 500),
  }) async {
    if (!ref.isValid) return const HandoffReply(HandoffCode.rejected);
    final opened = HandoffReply.fromResult(await call(HandoffCommands.open, {
      'ref': ref.toJson(),
      if (posMs > 0) 'pos': posMs,
    }));
    if (opened.code != HandoffCode.opened) return opened;
    final limit = DateTime.now().add(confirmWithin);
    while (true) {
      final now = await pull();
      if (now.code == HandoffCode.playing) {
        if (now.state.isEmpty || now.reallyPlaying) return opened;
      } else if (now.code != HandoffCode.nothing) {
        // No deja preguntar (sin permiso de «traer») o se fue: no se puede
        // saber más; vale lo que dijo al abrir.
        return now.code == HandoffCode.unreachable ||
                now.code == HandoffCode.timeout
            ? now
            : opened;
      }
      if (!DateTime.now().isBefore(limit)) break;
      await Future<void>.delayed(every);
    }
    await release();
    return const HandoffReply(HandoffCode.timeout);
  }

  Future<HandoffReply> pull() async =>
      HandoffReply.fromResult(await call(HandoffCommands.now));

  Future<HandoffReply> release() async =>
      HandoffReply.fromResult(await call(HandoffCommands.release));
}
