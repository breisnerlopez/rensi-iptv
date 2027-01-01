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

  Future<HandoffReply> push(HandoffRef ref, {int posMs = 0}) async {
    if (!ref.isValid) return const HandoffReply(HandoffCode.rejected);
    return HandoffReply.fromResult(await call(HandoffCommands.open, {
      'ref': ref.toJson(),
      if (posMs > 0) 'pos': posMs,
    }));
  }

  Future<HandoffReply> pull() async =>
      HandoffReply.fromResult(await call(HandoffCommands.now));

  Future<HandoffReply> release() async =>
      HandoffReply.fromResult(await call(HandoffCommands.release));
}
