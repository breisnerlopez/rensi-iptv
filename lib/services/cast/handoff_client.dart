// «Enviar a…» y «Traer aquí» sobre el cliente del servicio de control: las
// tres órdenes del relevo, con sus tipos.
import '../commands/app_commands.dart';
import '../commands/areas/handoff_commands.dart';
import '../local_hub/hub_client.dart';
import 'cast_handoff.dart';
import 'handoff_pending.dart';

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
  /// que no deja preguntar se da por bueno al abrir, como antes. Si el otro
  /// reproduce algo que no cuenta (lo tiene oculto), `player.now` contesta
  /// `playing` con `st` y sin `ref`: vale igual para saber que ya se ve.
  Future<HandoffReply> push(
    HandoffRef ref, {
    int posMs = 0,
    Duration confirmWithin = const Duration(seconds: 20),
    Duration every = const Duration(milliseconds: 500),
  }) async {
    if (!ref.isValid) return const HandoffReply(HandoffCode.rejected);
    // Mientras dura, este aparato «está enviando a ese»: si ese le envía a la
    // vez, se decide cuál de los dos envíos sigue (HandoffOutgoing).
    final target = peerSenderId;
    HandoffOutgoing.begin(target);
    try {
      return await _push(ref, posMs, confirmWithin, every);
    } finally {
      HandoffOutgoing.end(target);
    }
  }

  Future<HandoffReply> _push(
      HandoffRef ref, int posMs, Duration confirmWithin, Duration every) async {
    final opened = HandoffReply.fromResult(await call(HandoffCommands.open, {
      'ref': ref.toJson(),
      if (posMs > 0) 'pos': posMs,
    }));
    if (opened.code != HandoffCode.opened) return opened;
    final limit = DateTime.now().add(confirmWithin);
    while (true) {
      final now = await playingNow();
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
    // Que lo suelte de verdad: si el otro frena por ir muy seguidas (`rate`),
    // se insiste un poco; dejarlo reproduciendo son dos conexiones a la vez.
    for (var i = 0; i < 4; i++) {
      final released = await release();
      if (released.code != CommandError.rate) break;
      await Future<void>.delayed(Duration(milliseconds: 400 * (i + 1)));
    }
    return const HandoffReply(HandoffCode.timeout);
  }

  /// Retira lo enviado que aún espera allí (su pregunta de PIN): el id viene
  /// en la respuesta `parental` de [push] ([HandoffReply.pendingId]).
  Future<bool> cancel(String pendingId) async =>
      pendingId.isNotEmpty &&
      (await call(HandoffCommands.cancel, {'id': pendingId}))['ok'] == true;

  /// «¿Qué ves?», para traérselo: `playing` siempre trae `ref`. Si el otro
  /// reproduce algo que no cuenta, aquí es `nothing`.
  Future<HandoffReply> pull() async {
    final now = await playingNow();
    return now.untold ? const HandoffReply(HandoffCode.nothing) : now;
  }

  /// Lo mismo sin adaptar: `playing` puede venir SIN `ref` (reproduce algo
  /// que no cuenta) y con `state`. Para saber si lo enviado ya se ve.
  Future<HandoffReply> playingNow() async =>
      HandoffReply.fromResult(await call(HandoffCommands.now));

  Future<HandoffReply> release() async =>
      HandoffReply.fromResult(await call(HandoffCommands.release));
}
