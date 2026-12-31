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
    this.playlistIdFor,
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

  final Duration heartbeat;
  final Duration startTimeout;

  /// Al terminar la cola la TV vuelve a donde estaba pasado este margen, que
  /// deja tiempo al móvil para añadir más episodios.
  final Duration finishedGrace;
  final Duration errorGrace;

  final _notices = StreamController<CastNotice>.broadcast();
  Stream<CastNotice> get notices => _notices.stream;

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
  bool _holdAtStart = false; // pausar en cuanto arranque
  int _playCounter = 0;
  int _loadGen = 0;

  Timer? _heartbeatTimer;
  Timer? _startTimer;
  Timer? _closeTimer;
  Timer? _advanceTimer;
  Timer? _volumeTimer;
  Timer? _tracksTimer;
  DateTime? _lastState;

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
  bool get _senderIsV2 => _load?.isV2 ?? false;

  /// Registra la TV si tiene Trakt; si no, lo hará el móvil.
  bool get _reports => CastTrakt.connected;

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
  }

  void _cancelTimers() {
    _startTimer?.cancel();
    _closeTimer?.cancel();
    _advanceTimer?.cancel();
    _volumeTimer?.cancel();
    _tracksTimer?.cancel();
  }

  // ── LOAD ──────────────────────────────────────────────────────────────────

  Future<void> _onLoad(CastLoadRequest load) async {
    final gen = ++_loadGen;
    if (isActive) _endCurrent(CastEndReason.replaced, notify: false);
    _cancelTimers();
    _load = load;
    _sessionId = const Uuid().v4();
    _queue = load.effectiveQueue;
    _index = load.queueIndex.clamp(0, _queue.length - 1);
    _autoNext = load.autoNext;
    CastEvents.sessionActive = true;
    _resetItem();
    _notice(CastNoticeKind.sentFrom, detail: current?.title ?? '');
    var start = load.startPositionMs;
    if (load.isV2 && load.contentType != 'live') {
      try {
        start = await (resolveStart?.call(load) ?? Future.value(start));
      } catch (_) {/* sin historial de la TV: manda el del móvil */}
      if (gen != _loadGen || !isActive) return; // llegó otro LOAD o un stop
    }
    await _openCurrent(startMs: start);
    _heartbeatTimer ??= Timer.periodic(heartbeat, (_) {
      if (isActive) _sendState();
    });
    _sendItem();
    _sendState();
  }

  Future<void> _openCurrent({int? startMs}) {
    _portIds = [for (final it in _queue) it.id];
    _requestedId = null;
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

  void _resetItem() {
    _playCounter++;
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
    _resetItem();
    final id = _queue[i].id;
    final at = _portIds.indexOf(id);
    if (at >= 0 && _portMatchesFrom(at, i)) {
      _requestedId = id;
      _armStartTimer();
      _port.jump(at);
    } else {
      unawaited(_openCurrent());
    }
    _sendItem();
    _sendState();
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
        if (playing && _holdAtStart) {
          _holdAtStart = false;
          _port.togglePlay();
          return;
        }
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

  void _markStarted() {
    _startTimer?.cancel();
    if (_error != null) {
      _error = null;
      _closeTimer?.cancel();
      _sendState();
    }
    if (_started) return;
    _started = true;
    _emit(CastEventType.started);
  }

  void _onPosition(CastPortPosition e) {
    if (e.posMs <= 0) return;
    if (_previousPos > 3000 &&
        (e.posMs - _previousPos).abs() < 3000 &&
        DateTime.now().difference(_changedAt!) < const Duration(seconds: 1)) {
      return;
    }
    // La posición avanza: el vídeo sale aunque nadie avisara del búfer.
    final advanced = e.posMs > _pos;
    _pos = e.posMs;
    if (e.durMs > 0) _dur = e.durMs;
    _buffered = e.bufferedMs;
    if (advanced) {
      _markStarted();
      if (_buffering && e.bufferedMs == 0) _buffering = false;
    }
    final last = _lastState;
    if (last == null || DateTime.now().difference(last) >= heartbeat) {
      _sendState();
      _emit(CastEventType.progress);
    }
  }

  void _onPortItem(String id) {
    if (id == _requestedId) {
      _requestedId = null;
      return;
    }
    if (id == current?.id) return;
    final wasEnd = _dur > 0 && _pos >= _dur - 5000;
    final i = _queue.indexWhere((it) => it.id == id);
    if (wasEnd) {
      // Avance automático del reproductor.
      if (!_hasNext) {
        // El reproductor siguió con algo que ya se quitó de la cola.
        _onCompleted();
        _port.close();
        return;
      }
      final expected = _index + 1;
      _endCurrent(CastEndReason.eof);
      _index = expected;
      _resetItem();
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
      _resetItem();
      _armStartTimer();
    }
    _sendItem();
    _sendState();
  }

  void _onCompleted() {
    if (_finished || _load!.contentType == 'live') return;
    if (_dur > 0) _pos = _dur;
    if (_hasNext && _autoNext) {
      final id = current!.id;
      final portHasNext = _portIds.isNotEmpty && _portIds.last != id;
      if (!portHasNext) {
        _goTo(_index + 1, reason: CastEndReason.eof);
        return;
      }
      // El reproductor debería encadenar solo; si no lo hace, se le empuja.
      _advanceTimer?.cancel();
      _advanceTimer = Timer(const Duration(seconds: 2), () {
        if (isActive && current?.id == id && _hasNext) {
          _goTo(_index + 1, reason: CastEndReason.eof);
        }
      });
      return;
    }
    _endCurrent(CastEndReason.eof);
    _finished = true;
    _playing = false;
    _sendState();
    // Un móvil v1 responde a esto reenviando el LOAD del siguiente.
    _server.sendMessage(MsgType.completed, {'id': current?.id ?? ''});
    if (_senderIsV2 && !_hasNext) _armClose(finishedGrace);
  }

  void _armClose(Duration after) {
    _closeTimer?.cancel();
    _closeTimer = Timer(after, () {
      if (isActive) _port.close();
    });
  }

  void _setError(String code) {
    _error = code;
    _playing = false;
    _buffering = false;
    _startTimer?.cancel();
    _sendState();
    // La TV no se queda en una pantalla de error: vuelve a donde estaba.
    if (_senderIsV2) _armClose(errorGrace);
  }

  /// El reproductor se cerró: fin de la sesión.
  void _finish() {
    if (!isActive) return;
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
    _loadGen++;
    CastEvents.sessionActive = false;
    _server.sendMessage(MsgType.ended, const {});
  }

  /// Cierra la contabilidad del elemento actual: un evento y un `item_end`.
  void _endCurrent(String reason, {bool notify = true}) {
    final load = _load, item = current;
    // Agotada la cola, su final ya se contó en [_onCompleted].
    if (load == null || item == null || _finished) return;
    if (_pos <= 0 || _dur <= 0) return;
    final end = CastItemEnd(
      key: '$_sessionId-$_playCounter',
      item: item,
      contentType: load.contentType,
      seriesId: load.seriesId,
      posMs: _pos,
      durMs: _dur,
      reason: reason,
    );
    _emit(end.completed ? CastEventType.completed : CastEventType.stopped);
    if (!load.isV2 || load.contentType == 'live') return;
    if (_unackedOwner != load.deviceId) _unacked.clear();
    _unackedOwner = load.deviceId;
    _unacked.add((DateTime.now(), end));
    if (_unacked.length > _maxUnacked) _unacked.removeAt(0);
    if (notify) _server.sendMessage(MsgType.itemEnd, end.toJson());
  }

  void _emit(CastEventType type) {
    final load = _load, item = current;
    if (load == null || item == null) return;
    CastEvents.emit(CastPlaybackEvent(
      type: type,
      role: CastRole.tv,
      reportsToTrakt: _reports,
      item: item,
      contentType: load.contentType,
      seriesId: load.seriesId,
      playlistId: playlistIdFor?.call(load) ?? '',
      posMs: _pos,
      durMs: _dur,
      watchedAt: DateTime.now(),
    ));
  }

  // ── Órdenes del móvil ─────────────────────────────────────────────────────

  void _onCommand(Map<String, dynamic> m) {
    if (m['c'] == MsgType.ack) {
      final k = wireString(m['k']);
      _unacked.removeWhere((e) => e.$2.key == k);
      return;
    }
    if (!isActive) {
      // Un móvil que cree que seguimos: que salga del modo casting.
      if (m['c'] == CmdType.getState) {
        _server.sendMessage(MsgType.ended, const {});
      }
      return;
    }
    // Cualquier orden significa que hay alguien al mando.
    if (_finished) _closeTimer?.cancel();
    switch (m['c']) {
      case CmdType.playPause:
        _togglePlay();
      case CmdType.play:
        if (!_playing) _togglePlay();
      case CmdType.pause:
        if (_playing) _port.togglePlay();
      case CmdType.stop:
        _notice(CastNoticeKind.stopped);
        _port.close();
      case CmdType.getTracks:
        sendTracks();
      case CmdType.getState:
        _sendState();
      case CmdType.getQueue:
        _sendQueue();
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
        if (i >= 0 && i < _queue.length && i != _index) {
          _goTo(i);
          _notice(CastNoticeKind.jumped, detail: current?.title ?? '');
        }
      case CmdType.queueAppend:
        _insert(_queue.length, m['items']);
      case CmdType.queueInsert:
        _insert(wireInt(m['at'], _index + 1), m['items']);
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
      final at = _finished ? 0 : _pos;
      _closeTimer?.cancel();
      _resetItem();
      unawaited(_openCurrent(startMs: at));
      _sendState();
      return;
    }
    _port.togglePlay();
  }

  void _seek(int ms) {
    if (_load!.contentType == 'live') return;
    if (_finished) {
      // Volver atrás tras el final es otro visionado: cuenta aparte.
      _finished = false;
      _playCounter++;
    }
    _pos = ms < 0 ? 0 : ms;
    _port.seek(_pos);
    _sendState();
  }

  void _insert(int at, dynamic raw) {
    if (raw is! List<CastQueueItem> || raw.isEmpty) return;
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

  void _notice(CastNoticeKind kind, {String detail = ''}) {
    final name = _server.activePeer?.name ?? '';
    if (!_notices.isClosed) {
      _notices.add(CastNotice(kind,
          peerName: name.isNotEmpty ? name : (_load?.sender?.name ?? ''),
          detail: detail));
    }
  }

  // ── Hacia el móvil ────────────────────────────────────────────────────────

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
      );

  void _sendState() {
    if (!isActive) return;
    _lastState = DateTime.now();
    _server.sendMessage(MsgType.state, state.toJson());
  }

  void _sendItem() {
    final it = current;
    if (it == null || !_senderIsV2) return;
    _server.sendMessage(MsgType.item, {
      ...it.toJson(withUrl: false),
      'qi': _index,
      'qn': _queue.length,
      'ct': _load!.contentType,
      if (_load!.seriesId.isNotEmpty) 'sid': _load!.seriesId,
    });
  }

  void _sendQueue() {
    if (!_senderIsV2) return;
    // Sin URLs: el móvil no las necesita y en M3U llevan credenciales.
    _server.sendMessage(MsgType.queue, {
      'qi': _index,
      'items': [for (final it in _queue) it.toJson(withUrl: false)],
    });
  }

  void _scheduleTracks() {
    _tracksTimer?.cancel();
    _tracksTimer = Timer(const Duration(milliseconds: 60), sendTracks);
  }

  void sendTracks() {
    if (!isActive) return;
    _server.sendMessage(MsgType.tracks, {
      'id': current?.id ?? '',
      'audio': [for (final t in _port.audioTracks) t.toJson()],
      'sub': [for (final t in _port.subtitleTracks) t.toJson()],
    });
  }
}
