// «Enviar a {aparato}» y «Traer aquí» desde este aparato: busca los demás, se
// conecta con el elegido y pasa lo que se ve de uno a otro. La pantalla
// (handoff_sheet.dart) solo pinta lo que hay aquí.
//
// La regla que manda: quien estaba reproduciendo NO suelta hasta que el otro
// ya reproduce. Mientras tanto hay dos flujos abiertos, nunca más; si el otro
// no arranca, se le pide que lo cierre y aquí se sigue.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/cast/cast_handoff.dart';
import '../services/cast/cast_sender_channel.dart'
    show CastDevice, castDeviceAtAddress;
import '../services/cast/handoff_client.dart';
import '../services/commands/areas/handoff_commands.dart';

enum HandoffMode { send, bring }

enum HandoffPhase {
  searching,

  /// Lista de aparatos (vacía = no se encontró ninguno).
  devices,
  connecting,

  /// Esperando el código que enseña el otro aparato.
  pin,

  /// Conectado: pidiendo que lo abra (o preguntando qué se ve).
  working,

  /// Abierto en el destino: esperando a que reproduzca de verdad.
  confirming,
  done,
}

/// Resultados que solo pone este aparato (los demás están en [HandoffCode]).
abstract final class HandoffLocal {
  /// El aparato elegido de antemano no aparece en la red.
  static const absent = 'absent';

  /// El destino lo abrió pero no llegó a reproducir: el origen sigue.
  static const noPlayback = 'no_playback';
}

/// Cómo acabó, para decirlo con todas las letras.
class HandoffOutcome {
  final String code;
  final String device;
  final String title;

  /// Era un canal en directo (no hay minuto que contar).
  final bool live;

  /// Al enviar: aquí se ha dejado de reproducir.
  final bool stoppedHere;

  /// El aparato con el que se hizo, para «Seguir aquí».
  final CastDevice? peer;
  const HandoffOutcome(
    this.code, {
    this.device = '',
    this.title = '',
    this.live = false,
    this.stoppedHere = false,
    this.peer,
  });

  bool get ok => !HandoffCode.isFailure(code);
}

/// Dos referencias al mismo título.
bool sameHandoffRef(HandoffRef a, HandoffRef? b) =>
    b != null &&
    a.contentType == b.contentType &&
    (a.id.isNotEmpty ? a.id == b.id : a.urlKey == b.urlKey);

class HandoffController extends ChangeNotifier {
  HandoffController({
    required this.mode,
    required this.discover,
    required this.newClient,
    required this.host,
    this.draft,
    this.positionMs,
    this.stopLocal,
    this.playingHere,
    this.ownId = '',
    this.preferId = '',
    this.preferName = '',
    this.confirmEvery = const Duration(milliseconds: 700),
    this.confirmFor = const Duration(seconds: 10),
    this.pinFor = const Duration(seconds: 90),
    this.onLateParental,
    this.lateFor = const Duration(minutes: 10),
    this.lateEvery = const Duration(seconds: 5),
    this.undoFor = const Duration(seconds: 30),
    this.undoTries = 5,
    this.undoWatch = const Duration(seconds: 15),
    this.onStillThere,
    this.localContent,
  }) : assert(mode == HandoffMode.bring || draft != null);

  final HandoffMode mode;
  final Future<List<CastDevice>> Function() discover;
  final HandoffClient Function() newClient;
  final HandoffHost host;

  /// Qué se envía (solo en [HandoffMode.send]).
  final HandoffDraft? draft;

  /// Por dónde va lo que se ve aquí. null = no se está viendo (ficha).
  final int Function()? positionMs;

  /// Cierra el reproductor de aquí y suelta su conexión. null = no hay.
  final Future<void> Function()? stopLocal;

  /// Al traer: lo abierto aquí ya reproduce (imagen o sonido de verdad).
  /// null = se pregunta a [host] y se mira si el minuto avanza.
  final Future<bool> Function()? playingHere;

  /// Id con el que este aparato se anuncia, para no ofrecerse a sí mismo.
  final String ownId;

  /// «Enviar a {aparato}» directo: el aparato ya elegido. Vacío = se elige.
  final String preferId;
  final String preferName;

  /// Cada cuánto y hasta cuándo se espera a que el destino reproduzca.
  final Duration confirmEvery;
  final Duration confirmFor;

  /// Cuánto se espera a que escriban el PIN parental aquí, al traer.
  final Duration pinFor;

  /// Cómo acabó la espera tras un `parental` al enviar: true = el otro puso
  /// su PIN, ya se ve allí y aquí se ha soltado; false = venció y aquí sigue.
  final void Function(bool moved)? onLateParental;

  /// Tras [pinFor] se avisa de que venció, pero se sigue mirando (más
  /// despacio, cada [lateEvery]) hasta [lateFor]: un PIN puesto tarde no debe
  /// dejar dos flujos.
  final Duration lateFor;
  final Duration lateEvery;

  /// Deshacer en el otro aparato lo que abrió (o pudo abrir): hasta
  /// [undoTries] intentos en [undoFor], reconectando si no contesta. Si la
  /// respuesta a «abre esto» se perdió, se insiste durante [undoWatch], lo
  /// que tarda en arrancar un reproductor lento.
  final Duration undoFor;
  final int undoTries;
  final Duration undoWatch;

  /// No se ha podido confirmar que el otro aparato dejara de reproducir:
  /// hay que decirlo aquí («Puede que siga viéndose en {aparato}»).
  final void Function(String device)? onStillThere;

  /// Lo que reproduce AHORA el reproductor de aquí (cualquier cosa que lo
  /// identifique; null = nada), mirado en el reproductor y no en lo que se
  /// cuenta a otros aparatos: en incógnito o con el título oculto también
  /// hay que saber si sigue siendo lo que se envió.
  final Object? Function()? localContent;

  HandoffPhase _phase = HandoffPhase.searching;
  HandoffPhase get phase => _phase;

  List<CastDevice> _devices = const [];
  List<CastDevice> get devices => _devices;

  Set<String> _trusted = const {};
  bool isTrusted(CastDevice d) => d.tvId.isNotEmpty && _trusted.contains(d.tvId);

  CastDevice? _device;
  CastDevice? get device => _device;

  bool _wrongPin = false;
  bool get wrongPin => _wrongPin;

  HandoffOutcome? _outcome;
  HandoffOutcome? get outcome => _outcome;

  /// Es un canal en directo lo que se envía.
  bool get live => draft?.ref.contentType == 'live';

  /// Hay algo sonando aquí que el envío parará cuando el otro reproduzca.
  bool get stopsHere => mode == HandoffMode.send && stopLocal != null;

  HandoffClient? _client;
  int _turn = 0;
  bool _disposed = false;

  /// Traer con PIN parental: el panel se cierra y esto sigue hasta que aquí
  /// reproduzca (entonces el otro suelta) o se agote la espera.
  final List<Future<void>> _tails = [];
  int _tailsOpen = 0;

  /// Algo que sigue con el panel ya cerrado. Usa su propio canal y lo cuelga
  /// al acabar.
  void _tail(Future<void> Function() body) {
    _tailsOpen++;
    _tails.add(() async {
      try {
        await body();
      } catch (_) {
      } finally {
        _tailsOpen--;
      }
    }());
  }

  void _set(HandoffPhase p) {
    _phase = p;
    if (!_disposed) notifyListeners();
  }

  /// Busca los aparatos con la app en la red. Con [preferId] va directo a él.
  Future<void> start() async {
    final turn = ++_turn;
    _outcome = null;
    _wrongPin = false;
    _device = null;
    _set(HandoffPhase.searching);
    await _client?.close();
    _client = null;
    var found = const <CastDevice>[];
    try {
      _trusted = await newClient().trust.ids();
    } catch (_) {
      _trusted = const {};
    }
    try {
      found = await discover();
    } catch (_) {/* sin búsqueda: lista vacía, con su explicación */}
    if (turn != _turn || _disposed) return;
    _devices = [
      for (final d in found)
        if (ownId.isEmpty || d.tvId != ownId) d
    ]..sort((a, b) {
        final t = (isTrusted(b) ? 1 : 0) - (isTrusted(a) ? 1 : 0);
        return t != 0 ? t : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
    if (preferId.isNotEmpty && !_choseOther) {
      final wanted = [
        for (final d in _devices)
          if (d.tvId == preferId) d
      ];
      if (wanted.isEmpty) {
        _device = CastDevice(name: preferName, host: '', port: 0);
        return _finish(HandoffLocal.absent);
      }
      return choose(wanted.first);
    }
    // Traer con un solo aparato ya conocido: no hay nada que elegir.
    if (mode == HandoffMode.bring &&
        !_choseOther &&
        _devices.length == 1 &&
        isTrusted(_devices.single)) {
      return choose(_devices.single);
    }
    _set(HandoffPhase.devices);
  }

  bool _choseOther = false;

  /// «Otro aparato…»: vuelve a buscar y enseña la lista, sin ir directo.
  Future<void> chooseOther() {
    _choseOther = true;
    return start();
  }

  /// «192.168.1.50» o «192.168.1.50:41000», como lo enseña el otro en Ajustes,
  /// para cuando la búsqueda por la red no lo encuentra. false si no es una
  /// dirección.
  bool chooseAddress(String text) {
    final device = castDeviceAtAddress(text);
    if (device == null) return false;
    unawaited(choose(device));
    return true;
  }

  Future<void> choose(CastDevice device) async {
    final turn = ++_turn;
    _device = device;
    _wrongPin = false;
    _set(HandoffPhase.connecting);
    final client = _client = newClient();
    final link = await client.connect(device);
    if (turn != _turn || _disposed) return unawaited(client.close());
    _device = client.device ?? device;
    if (ownId.isNotEmpty && client.peerId == ownId) {
      return _finish(HandoffCode.self);
    }
    await _after(link, turn);
  }

  Future<void> submitPin(String pin) async {
    final client = _client;
    if (client == null || _phase != HandoffPhase.pin) return;
    final turn = _turn;
    _wrongPin = false;
    _set(HandoffPhase.connecting);
    final link = await client.pair(pin.trim());
    if (turn != _turn || _disposed) return;
    if (link == null) {
      _wrongPin = true;
      return _set(HandoffPhase.pin);
    }
    _device = client.device ?? _device;
    await _after(link, turn);
  }

  Future<void> _after(HandoffLink link, int turn) async {
    switch (link) {
      case HandoffLink.needsPin:
        _set(HandoffPhase.pin);
      case HandoffLink.unreachable:
        await _finish(HandoffCode.unreachable);
      case HandoffLink.unsupported:
        await _finish(HandoffCode.unsupported);
      case HandoffLink.ready:
        _set(HandoffPhase.working);
        final client = _client;
        final String code;
        try {
          code = mode == HandoffMode.send
              ? await _send(turn)
              : await _bring(turn);
        } catch (_) {
          if (turn == _turn) return _finish(HandoffCode.rejected);
          return unawaited(client?.close());
        }
        if (turn == _turn) return _finish(code);
        // Cerrado a medias: ya se deshizo lo hecho; ahora sí se cuelga (salvo
        // que lo esté usando la espera del PIN).
        if (_tailsOpen == 0) unawaited(client?.close());
    }
  }

  bool _stoppedHere = false;

  Future<String> _send(int turn) async {
    final client = _client!, draft = this.draft!;
    final stop = stopLocal;
    final pos = live ? 0 : (positionMs?.call() ?? 0);
    _stoppedHere = false;
    // Lo que hay en el reproductor de aquí al enviar.
    final sent = localContent?.call();
    // En pausa mientras el otro arranca: el minuto no se mueve y, si no puede,
    // aquí se reanuda donde estaba.
    if (stop != null) host.pauseLocal();
    void resume() {
      if (stop != null) host.resumeLocal();
    }

    final HandoffRef ref;
    final HandoffReply reply;
    try {
      ref = await client.seal(draft);
      // La orden sola, sin la espera de `push` de la base: la confirmación
      // («ya reproduce») es la de abajo, que además se corta con Atrás, y así
      // hay una sola espera y una sola petición de soltar.
      reply = ref.isValid
          ? HandoffReply.fromResult(await client.call(HandoffCommands.open, {
              'ref': ref.toJson(),
              if (pos > 0) 'pos': pos,
            }))
          : const HandoffReply(HandoffCode.rejected);
    } catch (_) {
      resume();
      rethrow;
    }
    if (reply.code != HandoffCode.opened) {
      resume();
      final device = _device;
      // El otro pide su PIN parental: aquí se sigue viendo, pero si allí lo
      // ponen y empieza, habría dos flujos. Se le sigue mirando un rato (con
      // el panel ya cerrado, si hace falta) y entonces se suelta lo de aquí.
      if (reply.code == HandoffCode.parental && stop != null) {
        _tail(() => _afterPinThere(client, ref, stop, sent));
      } else if ((reply.code == HandoffCode.unreachable ||
              reply.code == HandoffCode.timeout) &&
          device != null) {
        // La respuesta se perdió o tardó: puede que SÍ lo esté abriendo.
        // Aquí se sigue viendo y al otro se le insiste en que lo deje.
        _tail(() => _undoThere(client, device, ref, lostReply: true));
      }
      return reply.code;
    }
    if (turn == _turn) _set(HandoffPhase.confirming);
    final bool playing;
    try {
      playing = await _playsThere(client, ref);
    } catch (_) {
      resume();
      rethrow;
    }
    if (!playing || turn != _turn) {
      // Abrió y no reproduce (o se canceló aquí): que cierre lo suyo, para no
      // dejar dos flujos, y aquí se sigue.
      final released = await _releaseThere(client);
      resume();
      final device = _device;
      if (!released && device != null) {
        _tail(() => _undoThere(client, device, ref));
      }
      return HandoffLocal.noPlayback;
    }
    if (stop != null) {
      await stop(); // ahora sí: suelta la conexión con el proveedor
      _stoppedHere = true;
    }
    return HandoffCode.opened;
  }

  /// Pide al otro que cierre lo suyo. Si contesta que vaya más despacio, se
  /// insiste un par de veces: dejarlo abierto son dos flujos.
  /// Pide al otro que suelte. true = lo ha hecho. Ante el freno o una orden a
  /// medias se reintenta enseguida; si no contesta, lo sigue [_undoThere].
  Future<bool> _releaseThere(HandoffClient client) async {
    for (var i = 0; i < 3; i++) {
      final reply = await client.release();
      if (reply.code == HandoffCode.released) return true;
      if (reply.code != 'rate' && reply.code != HandoffCode.busy) return false;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return false;
  }

  /// Insiste en que el otro deje lo que abrió: reconecta si no contesta y
  /// reintenta hasta [undoTries] veces en [undoFor]. Con [lostReply] (no se
  /// supo si llegó a abrir) se le sigue mirando durante [undoWatch], por si
  /// su reproductor arranca después. Antes de pedirle soltar se le pregunta
  /// qué reproduce: solo se suelta si es [ref], o si no dice qué y aún está
  /// abriendo; lo que él haya puesto por su cuenta no se toca. Si no se
  /// consigue saber, se dice aquí ([onStillThere]). Cuelga el canal al acabar.
  Future<void> _undoThere(HandoffClient first, CastDevice device,
      HandoffRef ref,
      {bool lostReply = false}) async {
    var client = first;
    final every = undoFor ~/ undoTries;
    final clock = Stopwatch()..start();
    var sure = false, unknown = false;
    Future<void> reconnect() async {
      unawaited(client.close().catchError((_) {}));
      client = newClient();
      try {
        await client.connect(device);
      } catch (_) {}
    }

    bool gone(HandoffReply r) =>
        r.code == HandoffCode.unreachable || r.code == HandoffCode.timeout;
    for (var i = 0; i < undoTries && !sure; i++) {
      if (i > 0) await Future<void>.delayed(every);
      HandoffReply now;
      try {
        now = await client.playingNow();
      } catch (_) {
        now = const HandoffReply(HandoffCode.unreachable);
      }
      if (gone(now)) {
        await reconnect(); // canal nuevo (con el pase guardado no pide código)
        continue;
      }
      if (now.code == 'rate' || now.code == HandoffCode.busy) continue;
      final there = now.ref;
      final ours = now.code == HandoffCode.playing &&
          (there == null
              ? now.state == HandoffReply.opening
              : sameHandoffRef(ref, there));
      if (!ours) {
        // Reproduce sin decir qué y no se supo si abrió lo enviado: puede
        // ser lo suyo o lo nuestro. No se le cierra, pero se avisa aquí.
        if (lostReply && now.code == HandoffCode.playing && there == null) {
          unknown = true;
        }
        // No reproduce lo enviado (nada, o algo suyo): no hay qué soltar.
        sure = !lostReply || clock.elapsed >= undoWatch;
        continue;
      }
      HandoffReply reply;
      try {
        reply = await client.release();
      } catch (_) {
        reply = const HandoffReply(HandoffCode.unreachable);
      }
      if (reply.code == HandoffCode.released) {
        sure = !lostReply || clock.elapsed >= undoWatch;
      } else if (gone(reply)) {
        await reconnect();
      }
    }
    unawaited(client.close().catchError((_) {}));
    if (!sure || unknown) {
      try {
        onStillThere?.call(device.name);
      } catch (_) {}
    }
  }

  /// Pregunta al destino hasta que diga que [ref] ya reproduce.
  ///
  /// Con `st` en la respuesta (primer fotograma real) basta eso. Sin él (una
  /// app que aún no lo manda): en película y episodio, que el minuto avance
  /// entre dos respuestas; en directo, que lo siga teniendo abierto en tres
  /// respuestas seguidas.
  Future<bool> _playsThere(HandoffClient client, HandoffRef ref) async {
    final clock = Stopwatch()..start();
    int? lastPos;
    var seen = 0;
    while (clock.elapsed < confirmFor && !_disposed) {
      await Future<void>.delayed(confirmEvery);
      final now = await client.playingNow();
      if (now.code == HandoffCode.unreachable) return false;
      if (now.code != HandoffCode.playing) {
        seen = 0;
        lastPos = null;
        continue;
      }
      final there = now.ref;
      if (there == null) {
        // Reproduce sin decir qué (oculto por privacidad allí, incógnito):
        // no se le puede pedir más. Vale en cuanto dice que ya se ve; si
        // tampoco dice eso, a la tercera respuesta seguida.
        if (now.state == HandoffReply.nowPlaying) return true;
        if (now.state.isEmpty && ++seen >= 3) return true;
        continue;
      }
      if (!sameHandoffRef(ref, there)) {
        seen = 0;
        lastPos = null;
        continue;
      }
      if (now.state == HandoffReply.nowPlaying) return true;
      if (now.state.isNotEmpty) continue; // lo dice él: aún abriendo
      seen++;
      final pos = now.posMs;
      if (ref.contentType == 'live') {
        if (seen >= 3) return true;
      } else {
        if (lastPos != null && pos > lastPos) return true;
        lastPos = pos;
      }
    }
    return false;
  }

  String _title = '';
  bool _live = false;

  Future<String> _bring(int turn) async {
    final client = _client!;
    final now = await client.pull();
    final ref = now.ref;
    if (now.code != HandoffCode.playing || ref == null) {
      return now.code == HandoffCode.playing ? HandoffCode.nothing : now.code;
    }
    _live = ref.contentType == 'live';
    _title = ref.seriesTitle.isNotEmpty
        ? '${ref.seriesTitle} · ${ref.title}'
        : ref.title;
    final urlKey = await client.urlKeyer();
    // Antes de tocar nada: si aquí no se puede abrir, allí sigue.
    final can = await host.canOpen(ref, urlKey);
    if (can != HandoffCode.opened) return can;
    final posMs = _live ? 0 : now.posMs;
    final code = await host.open(ref, posMs: posMs, urlKey: urlKey);
    if (code == HandoffCode.parental) {
      // El PIN se escribe aquí; el otro sigue hasta que aquí reproduzca.
      _client = null;
      _tail(() => _afterPinHere(client, ref, urlKey));
      return code;
    }
    if (code != HandoffCode.opened) return code;
    if (turn == _turn) _set(HandoffPhase.confirming);
    if (!await _playsHere(ref, urlKey, confirmFor) || turn != _turn) {
      await host.release(); // lo de aquí no arrancó: se cierra y allí sigue
      return HandoffLocal.noPlayback;
    }
    // Ahora sí suelta el otro; si no contesta, se le insiste aparte.
    final device = _device;
    if (!await _releaseThere(client) && device != null) {
      _client = null;
      _tail(() => _undoThere(client, device, ref));
    }
    return HandoffCode.opened;
  }

  /// Tras un `parental` al enviar: mira si el otro acaba reproduciendo lo
  /// enviado; si sí, suelta lo de aquí (si aquí sigue siendo eso mismo). A
  /// los [pinFor] avisa de que venció ([onLateParental] false) y sigue
  /// mirando, más despacio, hasta [lateFor]; al acabar le pide que lo deje.
  Future<void> _afterPinThere(HandoffClient first, HandoffRef ref,
      Future<void> Function() stop, Object? sent) async {
    var client = first;
    final device = _device;
    String Function(String url) urlKey = (_) => '';
    try {
      urlKey = await client.urlKeyer();
    } catch (_) {}
    var moved = false, toldTimeout = false;
    void tell(bool value) {
      try {
        onLateParental?.call(value);
      } catch (_) {}
    }

    final clock = Stopwatch()..start();
    // Lo que ya reproducía sin contar qué no vale como «lo enviado»: solo si
    // antes se le vio sin reproducir o abriendo.
    var sawIdle = false;
    while (clock.elapsed < lateFor && !moved) {
      final late = clock.elapsed >= pinFor;
      if (late && !toldTimeout) {
        toldTimeout = true;
        tell(false);
      }
      await Future<void>.delayed(late ? lateEvery : confirmEvery);
      HandoffReply now;
      try {
        now = await client.playingNow();
      } catch (_) {
        now = const HandoffReply(HandoffCode.unreachable);
      }
      if (now.code == HandoffCode.unreachable ||
          now.code == HandoffCode.timeout) {
        if (device == null) break;
        unawaited(client.close().catchError((_) {}));
        client = newClient();
        try {
          await client.connect(device);
        } catch (_) {}
        continue;
      }
      if (now.code != HandoffCode.playing) {
        sawIdle = sawIdle || now.code == HandoffCode.nothing;
        continue;
      }
      if (now.state == HandoffReply.opening) {
        sawIdle = true;
        continue;
      }
      final there = now.ref;
      if (there == null) {
        moved = sawIdle && now.state == HandoffReply.nowPlaying;
      } else if (sameHandoffRef(ref, there)) {
        moved = true;
      }
    }
    if (moved) {
      // Solo se cierra lo de aquí si sigue siendo lo que se envió: si
      // entretanto se puso otra cosa, esa no se toca.
      var same = false;
      final local = localContent;
      if (local != null) {
        // El reproductor de aquí, directamente.
        final now = local();
        same = now != null && now == sent;
      } else {
        try {
          same = sameHandoffRef(ref, (await host.nowPlaying(urlKey))?.ref);
        } catch (_) {}
      }
      if (same) {
        try {
          await stop(); // allí ya se ve: un solo flujo
          _stoppedHere = true;
        } catch (_) {}
      }
      unawaited(client.close().catchError((_) {}));
      // «Movido» solo si aquí se paró; si aquí hay ya otra cosa, no se
      // anuncia nada: cada aparato sigue con lo suyo.
      if (same) tell(true);
      return;
    }
    // Venció del todo. No se le manda soltar: cerraría lo que él esté viendo
    // por su cuenta. Retirar su pregunta de PIN pendiente es cosa suya.
    unawaited(client.close().catchError((_) {}));
    if (!toldTimeout) tell(false);
  }

  Future<void> _afterPinHere(HandoffClient client, HandoffRef ref,
      String Function(String url) urlKey) async {
    final device = _device;
    var playing = false;
    try {
      playing = await _playsHere(ref, urlKey, lateFor, evenDisposed: true);
    } catch (_) {}
    if (!playing || device == null) {
      return unawaited(client.close().catchError((_) {}));
    }
    // Aquí ya se ve: el otro suelta, insistiendo si hace falta.
    await _undoThere(client, device, ref);
  }

  Future<bool> _playsHere(
      HandoffRef ref, String Function(String url) urlKey, Duration limit,
      {bool evenDisposed = false}) async {
    final clock = Stopwatch()..start();
    int? lastPos;
    var seen = 0;
    while (clock.elapsed < limit && (evenDisposed || !_disposed)) {
      await Future<void>.delayed(confirmEvery);
      final now = await host.nowPlaying(urlKey);
      if (now == null || !sameHandoffRef(ref, now.ref)) {
        seen = 0;
        lastPos = null;
        continue;
      }
      final check = playingHere;
      if (check != null) {
        if (await check()) return true;
        continue;
      }
      // Sin reproductor al que preguntar: lo que diga el anfitrión.
      if (now.state == HandoffReply.nowPlaying) return true;
      if (now.state.isNotEmpty) continue; // aún abriendo
      seen++;
      if (ref.contentType == 'live') {
        if (seen >= 3) return true;
      } else {
        if (lastPos != null && now.posMs > lastPos) return true;
        lastPos = now.posMs;
      }
    }
    return false;
  }

  Future<void> _finish(String code) async {
    final send = mode == HandoffMode.send;
    _outcome = HandoffOutcome(
      code,
      device: _device?.name ?? '',
      title: send ? (draft?.ref.title ?? '') : _title,
      live: send ? live : _live,
      stoppedHere: send && _stoppedHere,
      peer: (_device?.host ?? '').isEmpty ? null : _device,
    );
    final client = _client;
    _client = null;
    _set(HandoffPhase.done);
    // La espera del PIN sigue usando el canal: lo cuelga ella al acabar.
    if (_tailsOpen == 0) await client?.close();
  }

  /// Pone el panel en un estado concreto, para pintarlo en una prueba sin red.
  @visibleForTesting
  void debugState({
    required HandoffPhase phase,
    List<CastDevice>? devices,
    Set<String>? trusted,
    CastDevice? device,
    HandoffOutcome? outcome,
    bool wrongPin = false,
  }) {
    _turn++;
    if (devices != null) _devices = devices;
    if (trusted != null) _trusted = trusted;
    _device = device ?? _device;
    _outcome = outcome;
    _wrongPin = wrongPin;
    _set(phase);
  }

  /// Lo que quede por hacer con el panel ya cerrado (traer con PIN).
  @visibleForTesting
  Future<void> get settled => Future.wait(List.of(_tails));

  @override
  void dispose() {
    _disposed = true;
    _turn++;
    // A medio pasar, el canal aún hace falta para deshacerlo (que el otro
    // cierre lo que abrió): lo cuelga quien lo está usando, al acabar.
    if (_phase != HandoffPhase.working &&
        _phase != HandoffPhase.confirming &&
        _tailsOpen == 0) {
      unawaited(_client?.close());
    }
    super.dispose();
  }
}
