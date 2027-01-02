// Sesión de reproducción del receptor (TV): dueña de la cola, de la posición y
// del avance automático. El móvil es un mando que refleja lo que ella dice; si
// se duerme, pierde la red o se cierra, la TV sigue sola.
//
// Dart puro: habla con el móvil por CastReceiverServer y con el reproductor por
// CastPlaybackPort.
import 'dart:async';

import 'package:uuid/uuid.dart';

import 'cast_events.dart';
import 'cast_playback_port.dart';
import 'cast_protocol.dart';
import 'cast_protocol_v2.dart';
import 'cast_receiver_server.dart';

/// Aviso para la interfaz de la TV: qué acaba de ordenar el móvil.
enum CastNoticeKind {
  sentFrom,
  next,
  previous,
  jumped,
  audio,
  subtitle,
  rate,
  subtitleDelay,
  audioDelay,
  stopped,

  /// Un envío espera el PIN de esta TV: `peerName` lo envía, `detail` es su
  /// título ('' = contenido protegido aquí, no se nombra).
  pinAsked,
}

class CastNotice {
  final CastNoticeKind kind;
  final String peerName;
  final String detail;
  const CastNotice(this.kind, {this.peerName = '', this.detail = ''});
}

class CastReceiverSession {
  CastReceiverSession({
    required CastReceiverServer server,
    required CastPlaybackPort port,
    this.resolveStart,
    this.admit,
    this.admitMore,
    this.onAdmitted,
    this.onAdmitDropped,
    this.playlistIdFor,
    this.hides,
    this.isPrivate,
    this.isIncognito,
    this.moreAfter,
    this.askStillThere,
    this.stillThereEpisodes = 3,
    this.stillThereAfter = const Duration(hours: 4),
    this.retryDelay = const Duration(seconds: 3),
    this.stallTimeout = const Duration(seconds: 12),
    this.now = DateTime.now,
    this.confirmTimeout = const Duration(seconds: 8),
    this.heartbeat = const Duration(seconds: 5),
    this.startTimeout = const Duration(seconds: 60),
    this.finishedGrace = const Duration(seconds: 15),
    this.errorGrace = const Duration(seconds: 30),
  })  : _server = server,
        _port = port {
    _subs.add(server.onLoad.listen(_onLoad));
    _subs.add(server.onCommand.listen(_onCommand));
    _subs.add(server.onPeerReady.listen(_onPeerReady));
    _subs.add(port.events.listen(_onPort));
  }

  final CastReceiverServer _server;
  final CastPlaybackPort _port;
  final List<StreamSubscription<Object?>> _subs = [];

  /// Decide desde dónde arrancar un LOAD (compara el progreso del móvil con el
  /// de la TV). null = la posición que trae el LOAD.
  final Future<int> Function(CastLoadRequest load)? resolveStart;

  /// Lista local de la TV para un LOAD ('' si no la tiene).
  final String Function(CastLoadRequest load)? playlistIdFor;

  /// ¿Es algo que la TV no debe contar a un teléfono que no lo envió?
  final Future<bool> Function(CastLoadRequest load, CastQueueItem item)? hides;

  /// ¿El título es de una categoría que en la TV está oculta, bloqueada o es de
  /// adultos? null = no se sabe mirar.
  final Future<bool> Function(
      CastLoadRequest load, CastQueueItem item, String playlistId)? isPrivate;

  /// ¿El reproductor está en incógnito? Al cambiar, [incognitoChanged].
  final bool Function()? isIncognito;

  /// Lo que sigue a [last] según el catálogo de la TV: así una serie de más de
  /// [kCastMaxQueue] episodios continúa sin el móvil. Vacío = no lo sabe.
  final Future<List<CastQueueItem>> Function(
      CastLoadRequest load, CastQueueItem last)? moreAfter;

  /// ¿Preguntar «¿Sigues ahí?»? (ajuste de la TV). null = nunca.
  final Future<bool> Function()? askStillThere;
  final int stillThereEpisodes;
  final Duration stillThereAfter;

  /// Espera antes de reintentar un elemento que falló, o de pasar al siguiente.
  final Duration retryDelay;

  /// Sin avanzar este tiempo mientras dice reproducir = se cortó.
  final Duration stallTimeout;

  /// Hora que llevan los avisos de reproducción.
  final DateTime Function() now;

  /// Margen para que el reproductor confirme un salto.
  final Duration confirmTimeout;

  /// Elementos seguidos que pueden fallar antes de rendirse.
  static const _maxFailures = 3;

  /// Avance que da por bueno un elemento tras un fallo.
  static const _healthyMs = 30000;

  final Duration heartbeat;
  final Duration startTimeout;

  /// Al terminar la cola la TV vuelve a donde estaba pasado este margen, que
  /// deja tiempo al móvil para añadir más episodios.
  final Duration finishedGrace;
  final Duration errorGrace;

  final _notices = StreamController<CastNotice>.broadcast();
  Stream<CastNotice> get notices => _notices.stream;

  final _askings = StreamController<bool>.broadcast();

  /// true al preguntar «¿Sigues ahí?»; false cuando deja de hacer falta.
  Stream<bool> get onAsking => _askings.stream;

  void _setAsking(bool value) {
    if (_asking == value) return;
    _asking = value;
    if (!_askings.isClosed) _askings.add(value);
  }

  CastLoadRequest? _load;
  String _sessionId = '';
  List<CastQueueItem> _queue = const [];
  int _index = 0;
  bool _autoNext = true;

  /// Ids que el reproductor tiene cargados. Puede ir por detrás de [_queue] si
  /// el reproductor no sabe editar su cola en caliente.
  List<String> _portIds = const [];

  /// Elemento al que alguien pidió ir y aún no confirmó el reproductor.
  String? _requestedId;
  String? _portItem; // último que anunció el reproductor

  bool _playing = false;
  bool _buffering = false;
  int _pos = 0;
  int _dur = 0;
  int _buffered = 0;
  double _volume = 100;
  double _rate = 1;
  int _subDelay = 0;
  int _audioDelay = 0;
  String? _error;
  bool _started = false; // el elemento actual llegó a reproducir
  bool _finished = false; // la cola se agotó
  bool _accounted = false; // este visionado ya se cerró ([_endCurrent])
  bool _engineRuns = false; // lo último que dijo el motor desde que se abrió
  bool _holdAtStart = false; // pausar en cuanto arranque
  int _playCounter = 0;
  int _loadGen = 0;

  Timer? _heartbeatTimer;
  Timer? _startTimer;
  Timer? _closeTimer;
  Timer? _advanceTimer;
  Timer? _volumeTimer;
  Timer? _tracksTimer;
  Timer? _confirmTimer;
  Timer? _retryTimer;
  DateTime? _lastState;
  Duration? _lastProgress;

  /// Quién registra en Trakt: se decide al recibir el envío y no cambia.
  bool _reports = false;

  /// El visionado actual no se registra en ningún aparato. Mientras se averigua
  /// se da por privado; una vez en incógnito, lo es hasta el siguiente título.
  bool _private = false;
  bool get _incognito => isIncognito?.call() ?? false;
  String _playlistId = '';

  final _clock = Stopwatch()..start();
  Duration _lastAdvance = Duration.zero;
  int _failures = 0; // elementos fallidos seguidos
  bool _retried = false; // el actual ya se reintentó
  int _cuts = 0; // cortes del actual sin un tramo bueno entre medias
  int _openedAt = 0; // posición desde la que se abrió por última vez
  int _endsOfPlay = 0; // cierres ya emitidos de este visionado
  bool _seen = false; // este visionado ya se contó como visto
  bool _startedEmitted = false;
  int? _healthyFrom;

  int _autoAdvances = 0; // episodios encadenados sin que nadie toque nada
  Duration _lastPresence = Duration.zero;
  bool _asking = false;
  bool _askEnabled = false;
  int _fetchingGen = -1; // envío para el que se está preguntando

  /// Cierres de elemento que el móvil dueño aún no ha confirmado.
  final List<(DateTime, CastItemEnd)> _unacked = [];
  String _unackedOwner = '';
  static const _maxUnacked = 200;

  /// Posición del elemento anterior y momento del cambio: el reproductor aún
  /// puede emitir algún tic suyo, que no debe apuntarse al nuevo.
  int _previousPos = 0;
  DateTime? _changedAt;

  bool get isActive => _load != null;
  CastLoadRequest? get load => _load;
  List<CastQueueItem> get queue => List.unmodifiable(_queue);
  int get index => _index;
  CastQueueItem? get current =>
      _index >= 0 && _index < _queue.length ? _queue[_index] : null;
  bool get isLive => _load?.contentType == 'live';
  bool get _senderIsV2 => _load?.isV2 ?? false;

  bool get isAsking => _asking;
  String get _playId => '$_sessionId-$_playCounter';

  CastSessionInfo? get info {
    final load = _load;
    if (load == null) return null;
    return CastSessionInfo(
      id: _sessionId,
      ownerDeviceId: load.deviceId,
      contentType: load.contentType,
      itemId: current?.id ?? '',
    );
  }

  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _cancelTimers();
    _heartbeatTimer?.cancel();
    if (isActive) CastEvents.sessionActive = false;
    await _notices.close();
    await _askings.close();
  }

  void _cancelTimers() {
    _startTimer?.cancel();
    _closeTimer?.cancel();
    _advanceTimer?.cancel();
    _volumeTimer?.cancel();
    _tracksTimer?.cancel();
    _confirmTimer?.cancel();
    _retryTimer?.cancel();
  }

  // ── LOAD ──────────────────────────────────────────────────────────────────

  /// La puerta de la TV para todo envío: null = adelante; si no, el código
  /// con el que se rechaza (`CastLoadGate.admit`). Mientras decide (puede
  /// estar pidiendo el PIN en la TV) lo que sonaba sigue sonando.
  final Future<String?> Function(CastLoadRequest load,
      {bool Function()? current})? admit;

  /// Lo mismo para lo que se quiere AÑADIR a la cola de un envío admitido
  /// (`CastLoadGate.admitMore`): false = no se añade.
  final Future<List<CastQueueItem>> Function(
      CastLoadRequest load, List<CastQueueItem> items)? admitMore;

  /// El envío pasó la puerta (justo antes de abrirlo): guardar lo que haya
  /// que guardar de él. De uno rechazado no se guarda nada.
  final void Function(CastLoadRequest load)? onAdmitted;

  /// A qué pases se les acaba de mandar «se acabó» por un envío rechazado,
  /// y cuánto dura el momento en que su «parar» de respuesta no cuenta.
  final _refusedEnded = <String, DateTime>{};
  Duration refusedStopWindow = const Duration(seconds: 30);

  /// Lo que pasó la puerta en este envío. Con puerta, a nada más se salta.
  final _cleared = <String>{};

  /// A quien lo envió, tenga o no el control.
  void _tellSender(
      CastLoadRequest load, String type, Map<String, dynamic> body) {
    final peer = load.peer;
    peer != null
        ? _server.sendMessageTo(peer.socket, type, body)
        : _sendTo(load, type, body);
  }

  /// Llegó un «parar» u otro envío mientras [admit] decidía: lo que estuviera
  /// preguntando ya no hace falta.
  final void Function()? onAdmitDropped;

  int _admitGen = 0;
  int _admitting = 0;

  /// El envío que la puerta está mirando (quizá con su pregunta en pantalla).
  CastLoadRequest? _pendingLoad;

  /// Esperas a cuyo dueño no hay nada que contarle: las retiró su propio
  /// «parar», o las sustituyó otro envío SUYO (contarle «se acabó» haría que
  /// contestase «parar» y se llevara por delante el envío nuevo).
  final _quietGens = <int>{};

  void _dropAdmission({bool quiet = false}) {
    if (quiet && _admitting > 0) _quietGens.add(_admitGen);
    _admitGen++;
    if (_admitting > 0) onAdmitDropped?.call();
  }

  /// No se reproduce: se le dice por qué, y algo que entienda también un
  /// teléfono anterior. Quien controlaba lo que suena sigue controlándolo.
  void _refuse(CastLoadRequest load, String code) {
    _tellSender(load, MsgType.error, {'e': 'load', 'code': code});
    final token = load.peer?.token ?? '';
    final ownsCurrent =
        isActive && token.isNotEmpty && _load?.peer?.token == token;
    if (ownsCurrent) {
      // Lo suyo sigue: que vea lo que de verdad suena, no «cargando».
      _tellSender(load, MsgType.state, state.toJson());
    } else {
      // «Se acabó»: deja de esperar. La 2.24.1 contesta con «parar»; ese
      // «parar» no es una orden de nadie (ver _onCommand).
      if (token.isNotEmpty) _refusedEnded[token] = now();
      _tellSender(load, MsgType.ended, const {});
    }
  }

  Future<void> _onLoad(CastLoadRequest load) async {
    final gate = admit;
    if (gate != null) {
      final waiting = _pendingLoad?.peer?.token ?? '';
      _dropAdmission(
          quiet: waiting.isNotEmpty && waiting == (load.peer?.token ?? ''));
      final mine = _admitGen;
      _admitting++;
      _pendingLoad = load;
      String? refused;
      try {
        refused = await gate(load, current: () => mine == _admitGen);
      } catch (_) {
        refused = CastErrorCode.rejected;
      } finally {
        _admitting--;
        if (identical(_pendingLoad, load)) _pendingLoad = null;
      }
      if (mine != _admitGen) {
        // Lo retiró su propio «parar» u otro envío suyo: nada que contarle.
        // Si lo sustituyó el envío de otro, que no se quede esperando.
        if (!_quietGens.remove(mine)) _refuse(load, CastErrorCode.rejected);
        return;
      }
      if (refused != null) {
        _refuse(load, refused);
        return;
      }
      // Admitido: ahora sí pasa a mandar él, y se guarda lo suyo.
      load.takeControl?.call();
      _cleared
        ..clear()
        ..addAll([for (final it in load.effectiveQueue) it.id]);
      onAdmitted?.call(load);
    }
    final gen = ++_loadGen;
    if (isActive) _endCurrent(CastEndReason.replaced, notify: false);
    _cancelTimers();
    _load = load;
    _commandPeer = null;
    _sessionId = const Uuid().v4();
    _queue = load.effectiveQueue;
    _index = load.queueIndex.clamp(0, _queue.length - 1);
    _autoNext = load.autoNext;
    CastEvents.sessionActive = true;
    _playlistId = playlistIdFor?.call(load) ?? '';
    _reports = CastTrakt.connected && _playlistId.isNotEmpty;
    _failures = 0;
    _retried = false;
    _present();
    _resetItem();
    unawaited(_loadAskSetting(gen));
    _notice(CastNoticeKind.sentFrom, detail: current?.title ?? '');
    var start = load.startPositionMs;
    if (load.isV2 && load.contentType != 'live') {
      try {
        start = await (resolveStart?.call(load) ?? Future.value(start));
      } catch (_) {/* sin historial de la TV: manda el del móvil */}
      if (gen != _loadGen || !isActive) return; // llegó otro LOAD o un stop
    }
    await _openCurrent(startMs: start);
    if (gen != _loadGen || !isActive) return;
    _heartbeatTimer ??= Timer.periodic(heartbeat, (_) {
      if (!isActive) return;
      _watchStall();
      _sendState();
    });
    unawaited(_fetchMore());
    _sendItem();
    _sendState();
  }

  Future<void> _loadAskSetting(int gen) async {
    var on = false;
    try {
      on = await (askStillThere?.call() ?? Future.value(false));
    } catch (_) {/* sin preferencias: no se pregunta */}
    if (gen == _loadGen) _askEnabled = on;
  }

  Future<void> _openCurrent({int? startMs}) {
    _portIds = [for (final it in _queue) it.id];
    _requestedId = null;
    _engineRuns = false;
    _confirmTimer?.cancel();
    _armStartTimer();
    return _port.open(_load!, _queue, _index, startMs: startMs);
  }

  void _armStartTimer() {
    _startTimer?.cancel();
    _startTimer = Timer(startTimeout, () {
      if (isActive && !_started && _error == null) {
        _setError(CastErrorCode.timeout);
      }
    });
  }

  /// Lo que ya se llevaba visto tampoco cuenta.
  void incognitoChanged() {
    if (!isActive || _private || !_incognito) return;
    _private = true;
    _emit(CastEventType.progress);
    _sendState();
  }

  Future<void> _checkPrivate() async {
    _private = _incognito;
    final load = _load, item = current, check = isPrivate;
    if (_private || load == null || item == null || check == null || isLive) {
      return;
    }
    _private = true;
    final play = _playId;
    try {
      final private = await check(load, item, _playlistId);
      if (play != _playId || !isActive || private) return;
    } catch (_) {
      return; // sin saberlo, no se registra
    }
    if (_incognito) return;
    _private = false;
    _sendState();
  }

  /// [samePlay]: es un reintento, no otro visionado.
  void _resetItem({bool samePlay = false}) {
    if (!samePlay) {
      _playCounter++;
      unawaited(_checkPrivate());
      _endsOfPlay = 0;
      _seen = false;
      _startedEmitted = false;
      _cuts = 0;
    }
    _openedAt = 0;
    _previousPos = _pos;
    _changedAt = DateTime.now();
    _playing = true;
    _buffering = true;
    _pos = 0;
    _dur = 0;
    _buffered = 0;
    _error = null;
    _started = false;
    _finished = false;
    _accounted = _seen;
    _setAsking(false);
    _healthyFrom = null;
    _lastProgress = null;
    _lastAdvance = _clock.elapsed;
    _retryTimer?.cancel();
    _holdAtStart = false;
    _subDelay = 0;
    _audioDelay = 0;
  }

  // ── Navegación por la cola ────────────────────────────────────────────────

  bool get _hasNext => _index + 1 < _queue.length;

  void _goTo(int i, {String reason = CastEndReason.skipped}) {
    if (!isActive || i < 0 || i >= _queue.length || i == _index) return;
    _closeTimer?.cancel();
    _advanceTimer?.cancel();
    _endCurrent(reason);
    _index = i;
    _retried = false;
    _resetItem();
    unawaited(_fetchMore());
    final id = _queue[i].id;
    final at = _portIds.indexOf(id);
    if (at >= 0 && _portMatchesFrom(at, i)) {
      _requestedId = id;
      _armStartTimer();
      _confirmTimer?.cancel();
      _confirmTimer = Timer(confirmTimeout, _onUnconfirmed);
      _port.jump(at);
    } else {
      unawaited(_openCurrent());
    }
    _sendItem();
    _sendState();
  }

  /// El reproductor no llegó a anunciar el salto: o ya estaba en ese elemento, o
  /// la orden se perdió y se abre de nuevo.
  void _onUnconfirmed() {
    final want = _requestedId;
    if (!isActive || want == null) return;
    _requestedId = null;
    if (_portItem != want) unawaited(_openCurrent());
  }

  /// El reproductor tiene, desde [at], lo mismo que la cola desde [i] (o un
  /// tramo inicial de ello): saltar dentro de su cola deja el orden correcto.
  bool _portMatchesFrom(int at, int i) {
    for (var k = 0; at + k < _portIds.length; k++) {
      if (i + k >= _queue.length || _portIds[at + k] != _queue[i + k].id) {
        return false;
      }
    }
    return true;
  }

  void _editQueue(List<CastQueueItem> next, int index) {
    _queue = next;
    _index = index;
    if (_port.replaceQueue(_load!, _queue, _index)) {
      _portIds = [for (final it in _queue) it.id];
    }
    // La cola se había agotado y ahora hay más: seguir.
    if (_finished && _hasNext && _autoNext) {
      _goTo(_index + 1);
    }
    _sendQueue();
    _sendState();
  }

  // ── Eventos del reproductor ───────────────────────────────────────────────

  void _onPort(CastPortEvent e) {
    if (!isActive) return;
    switch (e) {
      case CastPortPosition():
        _onPosition(e);
      case CastPortPlaying(:final playing):
        _engineRuns = playing;
        if (playing && _holdNow()) return;
        if (playing) _markStarted();
        if (playing == _playing) return;
        _playing = playing;
        _emit(playing ? CastEventType.resumed : CastEventType.paused);
        _sendState();
      case CastPortBuffering(:final buffering):
        if (buffering == _buffering) return;
        _buffering = buffering;
        _sendState();
      case CastPortItemChanged(:final itemId):
        _onPortItem(itemId);
      case CastPortCompleted():
        _onCompleted();
      case CastPortTracksChanged():
        // Llegan en ráfaga mientras el reproductor aplica preferencias.
        _tracksTimer?.cancel();
        _tracksTimer = Timer(const Duration(milliseconds: 120), sendTracks);
      case CastPortVolume(:final volume):
        _volume = volume;
        // Un arrastre en el móvil genera decenas de ecos: se agrupan.
        _volumeTimer?.cancel();
        _volumeTimer = Timer(const Duration(milliseconds: 250), _sendState);
      case CastPortRate(:final rate):
        if (rate == _rate) return;
        _rate = rate;
        _sendState();
      case CastPortError(:final code):
        _setError(code);
      case CastPortClosed():
        _finish();
    }
  }

  /// Si el elemento debía quedarse en pausa al arrancar, la pone. Al encadenar,
  /// el motor no vuelve a avisar de que reproduce: también vale que avance.
  bool _holdNow() {
    if (!_holdAtStart) return false;
    _holdAtStart = false;
    _startTimer?.cancel(); // arrancó: queda en pausa a propósito
    _port.togglePlay();
    return true;
  }

  void _markStarted() {
    _startTimer?.cancel();
    if (_error != null) {
      // El motor se recuperó solo.
      _error = null;
      _accounted = _seen;
      _closeTimer?.cancel();
      _sendState();
    }
    if (_started) return;
    _started = true;
    _emit(_startedEmitted ? CastEventType.resumed : CastEventType.started);
    _startedEmitted = true;
  }

  void _onPosition(CastPortPosition e) {
    if (e.posMs <= 0) return;
    // Con un salto pedido, el tiempo aún es del elemento que se deja.
    if (_requestedId != null) return;
    if (_previousPos > 3000 &&
        (e.posMs - _previousPos).abs() < 3000 &&
        DateTime.now().difference(_changedAt!) < const Duration(seconds: 1)) {
      return;
    }
    if (_engineRuns) _holdNow();
    // La posición avanza: el vídeo sale aunque nadie avisara del búfer.
    final advanced = e.posMs > _pos;
    if (e.posMs != _pos) _lastAdvance = _clock.elapsed;
    _pos = e.posMs;
    if (e.durMs > 0) _dur = e.durMs;
    _buffered = e.bufferedMs;
    if (advanced) {
      _markStarted();
      if (_buffering && e.bufferedMs == 0) _buffering = false;
      final from = _healthyFrom ??= e.posMs;
      if (e.posMs - from >= _healthyMs) {
        _failures = 0;
        _retried = false;
        _cuts = 0;
      }
    }
    final sent = _lastState;
    if (sent == null || DateTime.now().difference(sent) >= heartbeat) {
      _sendState();
    }
    // Cuenta aparte: el latido manda estados y dejaría sin avisos al registro.
    final told = _lastProgress;
    if (told == null || _clock.elapsed - told >= heartbeat) {
      _lastProgress = _clock.elapsed;
      _emit(CastEventType.progress);
    }
  }

  void _onPortItem(String id) {
    _portItem = id;
    final want = _requestedId;
    if (want != null) {
      // Al saltar pueden anunciarse elementos de paso: no los eligió nadie.
      if (id != want) return;
      _requestedId = null;
      _confirmTimer?.cancel();
      _lastAdvance = _clock.elapsed;
      final at = _queue.indexWhere((it) => it.id == want);
      if (at >= 0 && at != _index) {
        _index = at;
        _sendItem();
        _sendState();
      }
      return;
    }
    if (id == current?.id) return;
    final wasEnd = _dur > 0 && _pos >= _dur - 5000;
    final i = _queue.indexWhere((it) => it.id == id);
    if (wasEnd) {
      // Avance automático del reproductor.
      if (!_hasNext) {
        // El reproductor siguió con algo que ya se quitó de la cola.
        _complete();
        _port.close();
        return;
      }
      final expected = _index + 1;
      _endCurrent(CastEndReason.eof);
      _index = expected;
      _retried = false;
      _resetItem();
      unawaited(_fetchMore());
      _countAutoAdvance();
      if (_queue[expected].id != id) {
        // Su cola iba por detrás de la nuestra (se insertó o quitó algo).
        unawaited(_openCurrent());
      } else {
        _armStartTimer();
        // «Siguiente automático» apagado: queda listo y en pausa.
        if (!_autoNext) _holdAtStart = true;
      }
    } else {
      // Alguien cambió de elemento con el mando de la TV.
      if (i < 0) {
        // Un elemento que ya se quitó de la cola.
        if (_hasNext) {
          _goTo(_index + 1);
        }
        return;
      }
      _endCurrent(CastEndReason.skipped);
      _index = i;
      _retried = false;
      _present();
      _resetItem();
      unawaited(_fetchMore());
      _armStartTimer();
    }
    _sendItem();
    _sendState();
  }

  /// «Terminado» solo vale cerca del final: un servidor que corta a mitad se
  /// anuncia igual, y contarlo como visto falsearía el historial.
  static bool _nearEnd(int pos, int dur) =>
      dur <= 0 || pos >= dur - (dur * 0.05).clamp(5000, 60000);

  void _onCompleted() {
    if (_finished || _load!.contentType == 'live') return;
    if (_requestedId != null) return; // es el elemento que se deja
    if (_error != null) return;
    if (!_nearEnd(_pos, _dur)) {
      _setError(CastErrorCode.network);
      return;
    }
    _complete();
  }

  void _complete() {
    if (_finished) return;
    if (_dur > 0) _pos = _dur;
    if (_hasNext && _autoNext) {
      final id = current!.id;
      final portHasNext = _portIds.isNotEmpty && _portIds.last != id;
      if (!portHasNext) {
        _goTo(_index + 1, reason: CastEndReason.eof);
        _countAutoAdvance();
        return;
      }
      // El reproductor debería encadenar solo; si no lo hace, se le empuja.
      _advanceTimer?.cancel();
      _advanceTimer = Timer(const Duration(seconds: 2), () {
        if (isActive && current?.id == id && _hasNext) {
          _goTo(_index + 1, reason: CastEndReason.eof);
          _countAutoAdvance();
        }
      });
      return;
    }
    _endCurrent(CastEndReason.eof);
    _finished = true;
    _playing = false;
    _sendState();
    // Un móvil v1 responde a esto reenviando el LOAD del siguiente.
    _send(MsgType.completed, {'id': current?.id ?? ''});
    if (_senderIsV2 && !_hasNext) _armClose(finishedGrace);
  }

  void _armClose(Duration after) {
    _closeTimer?.cancel();
    _closeTimer = Timer(after, () {
      if (isActive) stop(keepPending: true);
    });
  }

  void _setError(String code) {
    // El motor avisa varias veces del mismo fallo.
    final repeated = _error != null;
    _error = code;
    _playing = false;
    _buffering = false;
    _startTimer?.cancel();
    if (repeated) return _sendState();
    final again = _senderIsV2 && _worthRetrying(code);
    // Lo visto hasta aquí se apunta ya: quizá no haya otra ocasión.
    _endCurrent(CastEndReason.error, partial: again);
    _sendState();
    if (_senderIsV2) _recover(again);
  }

  /// Lo que falla al abrir se reintenta una vez. Un corte a mitad, mientras cada
  /// intento avance algo: es la red, no el vídeo.
  bool _worthRetrying(String code) {
    if (code == CastErrorCode.tvClosed) return false;
    if (!_retried) return isLive || code != CastErrorCode.timeout;
    return !isLive && _pos - _openedAt > 1000 && ++_cuts < _maxCuts;
  }

  static const _maxCuts = 5;

  /// Reintenta donde se quedó o pasa al siguiente de la cola; tras varios fallos
  /// seguidos la TV vuelve a donde estaba. En directo nadie pidió otro canal: el
  /// error se queda a la vista y el móvil decide.
  void _recover(bool again) {
    _retryTimer?.cancel();
    final id = current?.id;
    if (!again) {
      if (_error == CastErrorCode.tvClosed) return _armClose(errorGrace);
      if (isLive) return;
      _failures++;
      if (!_hasNext || !_autoNext || _failures >= _maxFailures) {
        _armClose(errorGrace);
        return;
      }
    }
    _retryTimer = Timer(retryDelay, () {
      if (!isActive || _error == null || current?.id != id) return;
      if (again) {
        _retried = true;
        _reopen(_pos);
      } else {
        _goTo(_index + 1, reason: CastEndReason.error);
      }
    });
  }

  void _reopen(int at) {
    _closeTimer?.cancel();
    _resetItem(samePlay: !_finished);
    // Hasta que el motor diga otra cosa: si vuelve a fallar no se pierde el sitio.
    if (_load!.contentType != 'live') _pos = _openedAt = at;
    unawaited(_openCurrent(startMs: at));
    _sendState();
  }

  /// Un servidor que corta a mitad deja la imagen quieta sin avisar de nada.
  void _watchStall() {
    if (!_playing ||
        !_started ||
        _finished ||
        _asking ||
        _error != null ||
        _requestedId != null ||
        isLive) {
      return;
    }
    // Cargando, o sin saber si carga, se tolera más: red lenta no es un corte.
    final limit = _buffering || !_port.reportsBuffering
        ? stallTimeout * 3
        : stallTimeout;
    if (_clock.elapsed - _lastAdvance < limit) return;
    _dur > 0 && _nearEnd(_pos, _dur)
        ? _complete()
        : _setError(CastErrorCode.network);
  }

  // ── Continuar sin el móvil ────────────────────────────────────────────────

  /// En el último elemento, pregunta al catálogo de la TV qué viene después.
  Future<void> _fetchMore() async {
    final load = _load, last = current, more = moreAfter;
    if (load == null ||
        last == null ||
        more == null ||
        _hasNext ||
        _fetchingGen == _loadGen ||
        !load.isV2 ||
        load.contentType != 'series' ||
        load.seriesId.isEmpty) {
      return;
    }
    final gen = _fetchingGen = _loadGen;
    var items = const <CastQueueItem>[];
    try {
      items = await more(load, last);
    } catch (_) {/* sin catálogo: la serie acaba aquí o la sigue el móvil */}
    if (gen != _loadGen || !isActive) return;
    _fetchingGen = -1;
    _queueInsert(null, items);
  }

  // ── «¿Sigues ahí?» ────────────────────────────────────────────────────────

  /// Alguien usa el mando de la TV o el móvil.
  void userPresent() {
    if (!_asking) _present();
  }

  void _present() {
    _autoAdvances = 0;
    _lastPresence = _clock.elapsed;
  }

  void _countAutoAdvance() {
    if (_load?.contentType != 'series') return;
    _autoAdvances++;
    if (!_askEnabled || !_senderIsV2) return;
    if (_autoAdvances < stillThereEpisodes &&
        _clock.elapsed - _lastPresence < stillThereAfter) {
      return;
    }
    _setAsking(true);
    _holdAtStart = true; // en pausa en cuanto arranque
    _sendState();
  }

  /// Respuesta desde la TV o desde el móvil: la primera vale.
  void answerStillThere(bool goOn) {
    if (!isActive || !_asking) return;
    _setAsking(false);
    _present();
    if (!goOn) return stop();
    if (_holdAtStart) {
      _holdAtStart = false; // aún no había arrancado
    } else if (!_playing) {
      _port.togglePlay();
    }
    _sendState();
  }

  /// Para lo que suena. Un envío que esperaba en la puerta se retira, y a su dueño se le dice
  /// (no lo paró él). Con [keepPending] sigue esperando.
  void stop({bool keepPending = false}) {
    if (!keepPending) _dropAdmission();
    _port.close();
    // Puede no haber nada abierto aún: la sesión acaba igual, y con ella
    // cualquier apertura en curso.
    _finish();
  }

  /// El reproductor se cerró: fin de la sesión.
  void _finish() {
    final load = _load;
    if (load == null) return;
    if (!_finished) {
      _endCurrent(
          _error != null ? CastEndReason.error : CastEndReason.stopped);
    }
    _cancelTimers();
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _load = null;
    _queue = const [];
    _portIds = const [];
    _index = 0;
    _setAsking(false);
    _requestedId = null;
    _loadGen++;
    CastEvents.sessionActive = false;
    _sendTo(load, MsgType.ended, const {});
  }

  /// Cierra la contabilidad del elemento actual: un evento y un `item_end`.
  void _endCurrent(String reason, {bool notify = true, bool partial = false}) {
    final load = _load, item = current;
    if (load == null || item == null || _accounted) return;
    if (_pos <= 0 || _dur <= 0) return;
    // Si se va a reintentar aún falta el cierre: puede que alguien salga antes.
    _accounted = !partial;
    final end = CastItemEnd(
      // El móvil descarta claves repetidas: cada cierre lleva la suya.
      key: _endsOfPlay == 0 ? _playId : '$_playId~$_endsOfPlay',
      item: item,
      contentType: load.contentType,
      seriesId: load.seriesId,
      posMs: _pos,
      durMs: _dur,
      reason: reason,
      tvReports: _reports,
      private: _private,
      partial: partial,
    );
    _endsOfPlay++;
    _seen = _seen || end.completed;
    _emit(partial
        ? CastEventType.paused
        : end.completed
            ? CastEventType.completed
            : CastEventType.stopped);
    if (!load.isV2 || load.contentType == 'live') return;
    if (_unackedOwner != load.deviceId) _unacked.clear();
    _unackedOwner = load.deviceId;
    _unacked.add((DateTime.now(), end));
    if (_unacked.length > _maxUnacked) _unacked.removeAt(0);
    if (notify) _send(MsgType.itemEnd, end.toJson());
  }

  void _emit(CastEventType type) {
    final load = _load, item = current;
    if (load == null || item == null) return;
    CastEvents.emit(CastPlaybackEvent(
      type: type,
      playId: _playId,
      role: CastRole.tv,
      reportsToTrakt: _reports,
      private: _private,
      item: item,
      contentType: load.contentType,
      seriesId: load.seriesId,
      playlistId: _playlistId,
      tmdbId: load.meta?.tmdbId,
      year: load.meta?.year,
      posMs: _pos,
      durMs: _dur,
      watchedAt: now(),
    ));
  }

  // ── Órdenes del móvil ─────────────────────────────────────────────────────

  static const _queries = {CmdType.getState, CmdType.getTracks, CmdType.getQueue};

  void _onCommand(Map<String, dynamic> m) {
    final from = m[kCastFrom] is CastPeer ? m[kCastFrom] as CastPeer : null;
    if (m['c'] == MsgType.remoteKey) return userPresent();
    if (m['c'] == MsgType.ack) {
      final k = wireString(m['k']);
      _unacked.removeWhere((e) => e.$2.key == k);
      return;
    }
    // «Parar» de quien tiene un envío esperando en la puerta (quizá con la
    // pregunta del PIN en pantalla): cancela ESE envío, no lo que suena.
    final pending = _pendingLoad?.peer?.token ?? '';
    if (m['c'] == CmdType.stop &&
        from != null &&
        pending.isNotEmpty &&
        from.token == pending) {
      _dropAdmission(quiet: true);
      return;
    }
    if (!isActive) {
      // «Parar» mientras la TV aún pregunta su PIN: se retira la pregunta.
      // El de OTRO pase no: cada uno cancela solo lo suyo. (Sin pase que
      // comparar —canal antiguo— vale como antes.)
      if (m['c'] == CmdType.stop && (from == null || pending.isEmpty)) {
        _dropAdmission(quiet: true);
      }
      // Un móvil que cree que seguimos: que salga del modo casting.
      if (m['c'] == CmdType.getState) _reply(from, MsgType.ended, const {});
      return;
    }
    // Una consulta la hace la app sola: no significa que haya nadie, y se
    // contesta a quien pregunta.
    if (_queries.contains(m['c'])) {
      unawaited(_answer(from, m['c'] as String));
      return;
    }
    // Cualquier emparejado maneja lo que suena, como un mando más. Con una
    // excepción: el «parar» con el que un teléfono contesta al «se acabó» de
    // su envío rechazado (así lo hace la 2.24.1) no es una orden de nadie, y
    // no corta lo que envió otro. Solo ese, y solo en ese momento.
    if (m['c'] == CmdType.stop && from != null && from.token.isNotEmpty) {
      final at = _refusedEnded.remove(from.token);
      if (at != null && now().difference(at) < refusedStopWindow) return;
    }
    _commandPeer = from;
    if (_asking && m['c'] != CmdType.stop && m['c'] != CmdType.stillThere) {
      // Reproducir u otra orden también contesta que sí.
      const answers = {CmdType.playPause, CmdType.play, CmdType.next, CmdType.jump};
      if (answers.contains(m['c'])) {
        answerStillThere(true);
        if (m['c'] == CmdType.play || m['c'] == CmdType.playPause) return;
      }
    } else {
      _present();
    }
    _apply(m);
    // Tras el final, la orden da más tiempo pero la TV acaba volviendo igual.
    if (isActive && _finished && _senderIsV2 && !_hasNext) {
      _armClose(finishedGrace);
    }
  }

  Future<void> _answer(CastPeer? from, String query) async {
    final load = _load, item = current;
    if (from != null &&
        load != null &&
        item != null &&
        !_server.owns(from, load.deviceId)) {
      // Sin quien lo envió, a otro no se le cuenta nada. Con él conectado, lo
      // que no haya que callar; sin poder saberlo, se calla.
      var hidden = !_server.ownerConnected(load.deviceId);
      if (!hidden && hides != null) {
        try {
          hidden = await hides!(load, item);
        } catch (_) {
          hidden = true;
        }
      }
      if (!isActive || !identical(load, _load)) return;
      if (hidden || !identical(item, current)) {
        if (query == CmdType.getState) _reply(from, MsgType.ended, const {});
        return;
      }
    }
    switch (query) {
      case CmdType.getTracks:
        sendTracks(to: from);
      case CmdType.getState:
        _reply(from, MsgType.state, state.toJson());
      case CmdType.getQueue:
        _sendQueue(to: from);
    }
  }

  void _apply(Map<String, dynamic> m) {
    switch (m['c']) {
      case CmdType.stillThere:
        answerStillThere(wireBool(m['on'], true));
      case CmdType.playPause:
        _togglePlay();
      case CmdType.play:
        if (!_playing) _togglePlay();
      case CmdType.pause:
        if (_playing) _port.togglePlay();
      case CmdType.stop:
        _notice(CastNoticeKind.stopped);
        // Para lo que suena; el envío de otro que espera en la puerta sigue
        // esperando (el suyo propio ya se trató arriba).
        stop(keepPending: _commandPeer != null && _pendingLoad != null);
      case CmdType.selectAudio:
        final id = wireString(m['id']);
        _port.selectAudio(id);
        _notice(CastNoticeKind.audio, detail: _label(_port.audioTracks, id));
        _scheduleTracks();
      case CmdType.selectSubtitle:
        final id = wireString(m['id']);
        _port.selectSubtitle(id == 'no' ? '' : id);
        _notice(CastNoticeKind.subtitle,
            detail: _label(_port.subtitleTracks, id));
        _scheduleTracks();
      case CmdType.setVolume:
        if (m['v'] is num) {
          _port.setVolume((m['v'] as num).toDouble().clamp(0, 100));
        }
      case CmdType.seek:
        if (m['ms'] is num) _seek(wireInt(m['ms']));
      case CmdType.next:
        if (_hasNext) {
          _goTo(_index + 1,
              reason: castIsCompleted(_pos, _dur)
                  ? CastEndReason.eof
                  : CastEndReason.skipped);
          _notice(CastNoticeKind.next, detail: current?.title ?? '');
        }
      case CmdType.prev:
        if (_index > 0) {
          _goTo(_index - 1);
          _notice(CastNoticeKind.previous, detail: current?.title ?? '');
        } else {
          _seek(0);
        }
      case CmdType.jump:
        var i = _queue.indexWhere((it) => it.id == m['id']);
        if (i < 0 && m['id'] == null) i = wireInt(m['qi'], -1);
        // Red de seguridad: a lo que no pasó la puerta no se salta.
        if (i >= 0 &&
            i < _queue.length &&
            i != _index &&
            (admit == null || _cleared.contains(_queue[i].id))) {
          _goTo(i);
          _notice(CastNoticeKind.jumped, detail: current?.title ?? '');
        }
      case CmdType.queueAppend:
        _queueInsert(null, m['items']);
      case CmdType.queueInsert:
        _queueInsert(wireInt(m['at'], _index + 1), m['items']);
      case CmdType.queueRemove:
        final i = _queue.indexWhere((it) => it.id == m['id']);
        // Lo que está sonando no se quita de la cola: se salta o se detiene.
        if (i >= 0 && i != _index) {
          _editQueue([..._queue]..removeAt(i), i < _index ? _index - 1 : _index);
        }
      case CmdType.autoNext:
        _autoNext = wireBool(m['on'], true);
        _sendState();
      case CmdType.rate:
        if (m['x'] is num) {
          _rate = (m['x'] as num).toDouble().clamp(0.25, 4.0);
          _port.setRate(_rate);
          _notice(CastNoticeKind.rate, detail: '$_rate');
          _sendState();
        }
      case CmdType.subDelay:
        _subDelay = wireInt(m['ms']).clamp(-60000, 60000);
        _port.setSubtitleDelay(_subDelay);
        _notice(CastNoticeKind.subtitleDelay, detail: '$_subDelay');
        _sendState();
      case CmdType.audioDelay:
        _audioDelay = wireInt(m['ms']).clamp(-60000, 60000);
        _port.setAudioDelay(_audioDelay);
        _notice(CastNoticeKind.audioDelay, detail: '$_audioDelay');
        _sendState();
      case CmdType.subExt:
        final url = wireString(m['url']);
        if (url.startsWith('http://') || url.startsWith('https://')) {
          final title = wireString(m['title']);
          _port.loadSubtitle(url, title);
          _notice(CastNoticeKind.subtitle, detail: title);
          _scheduleTracks();
        }
    }
  }

  void _togglePlay() {
    // Reproducir tras el final (o tras un error) vuelve a abrir el elemento.
    if (_error != null || _finished) {
      _retried = false;
      _reopen(_finished ? 0 : _pos);
      return;
    }
    _port.togglePlay();
  }

  void _seek(int ms) {
    if (_load!.contentType == 'live') return;
    if (_finished) {
      // Volver atrás tras el final es otro visionado: cuenta aparte.
      _finished = false;
      _accounted = _seen = _startedEmitted = false;
      _endsOfPlay = 0;
      _playCounter++;
    }
    _lastAdvance = _clock.elapsed;
    _healthyFrom = null;
    _pos = ms < 0 ? 0 : ms;
    _port.seek(_pos);
    _sendState();
  }

  /// Las inserciones se aplican de una en una y en el orden en que llegan:
  /// clasificar tarda, y dos tandas seguidas no pueden adelantarse.
  Future<void> _inserting = Future.value();

  void _queueInsert(int? at, dynamic raw) {
    _inserting = _inserting.then((_) => _insert(at, raw)).catchError((_) {});
  }

  /// [at] null = al final. Lo añadido pasa por la misma puerta que el envío,
  /// elemento a elemento: entra lo limpio.
  Future<void> _insert(int? at, dynamic raw) async {
    if (raw is! List<CastQueueItem> || raw.isEmpty) return;
    final gate = admitMore, load = _load;
    if (admit != null && load != null) {
      final gen = _loadGen;
      final wanted = raw.take(kCastMaxQueueTotal).toList();
      var clean = const <CastQueueItem>[];
      try {
        if (gate != null) clean = await gate(load, wanted);
      } catch (_) {}
      // Mientras se miraba llegó otro envío o se paró: ya no es de esta cola.
      if (gen != _loadGen || !isActive || !identical(load, _load)) return;
      if (clean.length < wanted.length) {
        _send(MsgType.error, {'e': 'queue', 'code': CastErrorCode.parental});
        // Y la cola que de verdad queda, para que quien envía no cuente con
        // lo que no entró.
        if (clean.isEmpty) return _sendQueue();
      }
      _cleared.addAll([for (final it in clean) it.id]);
      raw = clean;
    }
    at ??= _queue.length;
    final known = {for (final it in _queue) it.id};
    final add = [
      for (final it in raw)
        if (known.add(it.id)) it
    ];
    final room = kCastMaxQueueTotal - _queue.length;
    if (add.isEmpty || room <= 0) return;
    final pos = at.clamp(0, _queue.length);
    final items = add.take(room).toList();
    _editQueue([..._queue]..insertAll(pos, items),
        pos <= _index ? _index + items.length : _index);
  }

  String _label(List<CastTrackInfo> tracks, String id) {
    for (final t in tracks) {
      if (t.id == id) return t.label.isNotEmpty ? t.label : t.lang;
    }
    return '';
  }

  /// Quién dio la última orden, para nombrarlo en los avisos.
  CastPeer? _commandPeer;

  void _notice(CastNoticeKind kind, {String detail = ''}) {
    final name = _commandPeer?.name ?? '';
    if (!_notices.isClosed) {
      _notices.add(CastNotice(kind,
          peerName: name.isNotEmpty ? name : (_load?.sender?.name ?? ''),
          detail: detail));
    }
  }

  // ── Hacia el móvil ────────────────────────────────────────────────────────

  /// Al dueño de la sesión, esté quien esté conectado además.
  void _send(String type, Map<String, dynamic> body) =>
      _sendTo(_load, type, body);

  void _sendTo(CastLoadRequest? load, String type, Map<String, dynamic> body) {
    if (load == null) return;
    // Un móvil v1 no se identifica al reconectar.
    load.isV2 && load.deviceId.isNotEmpty
        ? _server.sendToDevice(load.deviceId, type, body)
        : _server.sendMessage(type, body);
  }

  void _reply(CastPeer? to, String type, Map<String, dynamic> body) =>
      to == null ? _send(type, body) : _server.sendMessageTo(to.socket, type, body);

  /// Un móvil v2 se (re)enganchó. Si es el dueño, se le pone al día de golpe:
  /// estado, elemento, pistas y los cierres que se perdió.
  void _onPeerReady(CastPeer peer) {
    final load = _load;
    final mine = peer.hello?.deviceId ?? '';
    if (mine.isEmpty) return;
    if (load != null && load.deviceId == mine) {
      _sendItem();
      _sendState();
      sendTracks();
    }
    if (_unackedOwner != mine) return;
    final now = DateTime.now();
    for (final (at, end) in _unacked) {
      _server.sendMessageTo(peer.socket, MsgType.itemEnd, {
        ...end.toJson(),
        'ago': now.difference(at).inMilliseconds,
      });
    }
  }

  CastReceiverState get state => CastReceiverState(
        itemId: current?.id ?? '',
        index: _index,
        count: _queue.length,
        playing: _playing,
        buffering: _buffering,
        posMs: _pos,
        durMs: _dur,
        bufferedMs: _buffered,
        rate: _rate,
        volume: _volume,
        subDelayMs: _subDelay,
        audioDelayMs: _audioDelay,
        autoNext: _autoNext,
        errorCode: _error,
        caps: _port.caps,
        playId: _playId,
        tvReports: _reports,
        private: _private,
        asking: _asking,
      );

  void _sendState() {
    if (!isActive) return;
    _lastState = DateTime.now();
    _send(MsgType.state, state.toJson());
  }

  void _sendItem() {
    final it = current;
    if (it == null || !_senderIsV2) return;
    _send(MsgType.item, {
      ...it.toJson(withUrl: false),
      'qi': _index,
      'qn': _queue.length,
      'ct': _load!.contentType,
      if (_load!.seriesId.isNotEmpty) 'sid': _load!.seriesId,
    });
  }

  void _sendQueue({CastPeer? to}) {
    if (!_senderIsV2) return;
    // Sin URLs: el móvil no las necesita y en M3U llevan credenciales.
    _reply(to, MsgType.queue, {
      'qi': _index,
      'items': [for (final it in _queue) it.toJson(withUrl: false)],
    });
  }

  void _scheduleTracks() {
    _tracksTimer?.cancel();
    _tracksTimer = Timer(const Duration(milliseconds: 60), sendTracks);
  }

  void sendTracks({CastPeer? to}) {
    if (!isActive) return;
    _reply(to, MsgType.tracks, {
      'id': current?.id ?? '',
      'audio': [for (final t in _port.audioTracks) t.toJson()],
      'sub': [for (final t in _port.subtitleTracks) t.toJson()],
    });
  }
}
