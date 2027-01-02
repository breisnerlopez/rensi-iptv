// Controlador de casting del lado móvil (arquitectura D). Orquesta el ciclo
// completo que consume la UI: descubrir TVs → conectar → emparejar por PIN →
// enviar el canal (LOAD) → controlar (zap/pausa/stop). Envuelve
// PhoneSenderService y expone un estado observable (ChangeNotifier).
//
// Las credenciales del proveedor salen de la playlist activa (hidratada con
// secretos) y viajan cifradas por el canal de control; nunca a un backend.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../database/database.dart';
import '../l10n/app_localizations.dart';
import '../services/app_navigator.dart';
import '../services/call_state_service.dart';
import '../services/hardware_volume_service.dart';
import '../models/content_type.dart';
import '../models/m3u_item.dart';
import '../models/playlist_model.dart';
import '../models/watch_history.dart';
import '../repositories/user_preferences.dart';
import '../utils/connectivity_helper.dart';
import '../utils/credential_scrubber.dart';
import 'package:rensi_iptv/utils/resume_position.dart';
import '../services/app_state.dart';
import '../services/service_locator.dart';
import '../services/event_bus.dart';
import '../services/player_state.dart';
import '../services/backup_service.dart';
import '../services/cast/cast_device_name.dart';
import '../services/cast/cast_events.dart';
import '../services/cast/cast_history_link.dart';
import '../services/cast/cast_lan_address.dart';
import '../services/cast/cast_protocol.dart';
import '../services/cast/cast_protocol_v2.dart';
import '../services/cast/cast_trust_store.dart';
import '../services/cast/cast_versions.dart';
import '../services/cast/local_file_server.dart';
import '../services/cast/phone_sender_service.dart';
import '../services/cast/standalone_consent_store.dart';
import '../services/drive/drive_playback.dart';
import '../services/watch_history_service.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';

/// Datos para pedir consentimiento contextual de persistencia standalone
/// (feature H): la UI (cast_flow) los usa para armar el diálogo la primera vez
/// que se castea VOD/serie Xtream a una (TV, proveedor) con el permiso maestro
/// activo y sin consentimiento previo. Ver [CastSenderController.pendingStandaloneConsent].
class StandaloneConsentPrompt {
  final String tvId;
  final String providerId;
  final String deviceName;
  final String providerName;
  const StandaloneConsentPrompt({
    required this.tvId,
    required this.providerId,
    required this.deviceName,
    required this.providerName,
  });
}

/// Id de la playlist sintética del casting en la TV (feature H). Debe coincidir
/// con `_castPlaylistId` de tv_receiver_host.dart. El móvil NUNCA la usa como
/// playlist activa; se comprueba solo para excluirla del sync de historial.
const String _kCastPlaylistId = '__cast__';

enum CastPhase {
  idle, // sin castear
  discovering, // buscando TVs en la red
  devicesFound, // hay TVs; el usuario elige
  connecting, // abriendo el canal con la TV elegida
  pairing, // esperando/validando el PIN
  connected, // emparejado sin nada en reproducción (modo Mando)
  casting, // reproduciendo en la TV; el móvil es control
  error,
}

/// Descripción de un contenido a castear (independiente de los modelos de UI).
class CastMedia {
  final String channelId;
  final String contentType; // 'live' | 'vod' | 'series' | 'file'
  final String title;
  final String ext; // container_extension para VOD/series (vacío en vivo)

  // Contexto para reconstruir un WatchHistory en el móvil desde la posición que
  // reporta la TV (así el cast alimenta "continuar viendo"). Todos opcionales:
  // un cast de archivo local no tiene playlist (playlistId '').
  final String imagePath;
  final String playlistId;
  final String? seriesId;

  // streamId con el que ESCRIBIR el historial. DEBE coincidir con la clave que
  // usa el reproductor normal (Xtream: contentItem.id; M3U: m3uItem.id), NO con
  // channelId (que en M3U es la URL) — si no, se duplican filas de "continuar
  // viendo". Vacío → se cae a channelId.
  final String historyId;

  // Posición (ms) desde la que la TV debe REANUDAR al recibir este LOAD. Lleva la
  // última posición conocida del móvil (su "continuar viendo") para que castear
  // un título a medias NO empiece en 0 en la TV. 0 → sin resume (arranca desde el
  // principio, comportamiento de siempre). Compat. hacia atrás: un LOAD sin `pos`
  // se decodifica a 0. Para vivo se ignora (no es buscable).
  final int startPositionMs;

  // Metadatos TMDb OPCIONALES (sinopsis + reparto) que el móvil resolvió para
  // este contenido. Viajan con el LOAD para que el panel de pausa de la TV los
  // muestre sin que la TV necesite clave TMDb. Null → LOAD sin `meta` (idéntico
  // a antes). Para series todos los episodios de la cola comparten el mismo meta
  // (el de la SERIE), así el auto-avance sigue mostrando la ficha correcta.
  final CastMeta? meta;

  // Ruta LOCAL del archivo descargado que respalda este item (null salvo cast
  // de descarga offline). La usa el auto-avance de una SERIE descargada: al
  // terminar un episodio, el móvil re-sirve por LAN el archivo del SIGUIENTE
  // (cada uno con su propia URL) antes del LOAD. En un cast normal (stream) es
  // null y no aplica.
  final String? localFilePath;

  // true SOLO para episodios de una serie DESCARGADA encolados para auto-avanzar.
  // El LOAD sigue viajando con contentType 'file' (la TV lo reproduce como VOD
  // local, igual que un cast de archivo suelto); este flag es lo que permite
  // que `_onCompleted` avance al siguiente episodio descargado sin confundir el
  // caso de stream (contentType 'series') ni el de una PELÍCULA descargada
  // (queue null → no avanza). Un archivo suelto lo deja en false.
  final bool isDownloadedSeries;

  // Datos para la cola: «T1 E3», la serie y la duración si se conoce.
  final int? season;
  final int? episode;
  final String seriesTitle;
  final int durationMs;

  /// URL completa, para listas M3U. Vacía = se resuelve al enviar.
  final String url;
  const CastMedia({
    required this.channelId,
    required this.contentType,
    required this.title,
    this.ext = '',
    this.imagePath = '',
    this.playlistId = '',
    this.seriesId,
    this.historyId = '',
    this.meta,
    this.startPositionMs = 0,
    this.localFilePath,
    this.isDownloadedSeries = false,
    this.season,
    this.episode,
    this.seriesTitle = '',
    this.durationMs = 0,
    this.url = '',
  });

  bool get isSeries => contentType == 'series' || isDownloadedSeries;

  /// Un elemento de la cola que cuenta la TV.
  factory CastMedia.fromQueueItem(CastQueueItem it,
          {required String contentType, String? seriesId, CastMeta? meta}) =>
      CastMedia(
        channelId: it.id,
        contentType: contentType,
        title: it.title,
        ext: it.ext,
        imagePath: it.image,
        seriesId: seriesId,
        historyId: it.historyKey,
        season: it.season,
        episode: it.episode,
        seriesTitle: it.seriesTitle,
        durationMs: it.durationMs,
        meta: meta,
      );
}

/// Mensajes puntuales para el usuario del móvil.
enum CastMessageKind {
  superseded,
  configAccepted,
  configRejected,

  /// El mando del móvil no hace nada ahora: la TV pregunta algo que solo se
  /// contesta con su mando.
  answerOnTv,

  /// No hay red local con la que servirle el vídeo a la TV.
  needsWifi,
  notSent,

  /// La TV no lo reproduce: no se dio su PIN, su app está cerrada con PIN, o
  /// la cuenta no tiene conexiones libres allí.
  refusedParental,
  refusedLocked,
  refusedBusy,
}

/// Un vídeo de Drive para el que no hay dirección que la TV pueda abrir.
class _NoTvAddress implements Exception {
  const _NoTvAddress({required this.noNetwork});
  final bool noNetwork;
}

class CastMessage {
  final CastMessageKind kind;
  final String device;
  final String by;
  const CastMessage(this.kind, {this.device = '', this.by = ''});
}

/// Lo necesario para seguir en el teléfono lo que sonaba en la TV.
class CastHandback {
  final List<CastMedia> queue;
  final int index;
  final int positionMs;
  const CastHandback(this.queue, this.index, this.positionMs);
}

/// Una pista (audio o subtítulo) que la TV reporta, para el selector del móvil.
class CastTrack {
  final String id;
  final String label;
  final bool selected;
  final String lang;
  final String codec;
  final int channels;
  final bool forced;
  const CastTrack({
    required this.id,
    required this.label,
    required this.selected,
    this.lang = '',
    this.codec = '',
    this.channels = 0,
    this.forced = false,
  });

  factory CastTrack.fromJson(Map<String, dynamic> j) {
    final t = CastTrackInfo.fromJson(j);
    return CastTrack(
      id: t.id,
      label: t.label,
      selected: t.selected,
      lang: t.lang,
      codec: t.codec,
      channels: t.channels,
      forced: t.forced,
    );
  }
}

class CastSenderController extends ChangeNotifier with WidgetsBindingObserver {
  CastSenderController({
    PhoneSenderService Function()? senderFactory,
    CastTrustStore trustStore = const CastTrustStore(),
    HardwareVolumeService? hwVolume,
    CallStateService? callState,
    this.lostExpiry = const Duration(minutes: 5),
    this.reconnectBase = const Duration(seconds: 1),
  })  : _senderFactory = senderFactory ?? PhoneSenderService.new,
        _trust = trustStore,
        _hwVolume = hwVolume ?? HardwareVolumeService.instance,
        _callState = callState ?? const CallStateService() {
    // Route hardware VOLUME_UP/DOWN presses (forwarded by the native layer only
    // while casting) to [nudgeVolume]. The service's channel calls are try/caught
    // no-ops without a native peer, so this stays inert in `flutter test`.
    _hwVolume.onStep = nudgeVolume;
    // Observa el ciclo de vida para revalidar la sesión de casting al volver del
    // fondo (ver [didChangeAppLifecycleState]/[_verifyLivenessOnResume]). Inerte
    // hasta que el sistema emita eventos: no hace nada fuera de una sesión viva.
    WidgetsBinding.instance.addObserver(this);
  }

  /// Sin poder alcanzar la TV, cuánto se sigue ofreciendo «Reintentar».
  final Duration lostExpiry;

  /// Primera espera al reconectar; cada intento la dobla (5 intentos).
  final Duration reconnectBase;

  final PhoneSenderService Function() _senderFactory;
  final CastTrustStore _trust;
  final HardwareVolumeService _hwVolume;
  final CallStateService _callState;
  PhoneSenderService? _sender;

  // Pausa-al-recibir-llamada mientras se castea. Solo se activa cuando el
  // casting empieza Y el toggle (UserPreferences.getPauseCastOnCall) está ON; se
  // pide el permiso READ_PHONE_STATE como mucho UNA vez por sesión de casting.
  // [_callSub] es la suscripción al stream de estado de llamada (null = inactivo,
  // suscribir registra el listener nativo; cancelar lo libera). [_pausedForCall]
  // recuerda que fuimos NOSOTROS quienes pausamos por una llamada (para reanudar
  // solo en ese caso). [_tvPlaying] es el estado de reproducción INTENCIONADO de
  // la TV (playPause es un toggle: sin rastrearlo, una llamada podría dar el
  // toggle equivocado). [_callWatchRequested] evita re-pedir el permiso.
  StreamSubscription<String>? _callSub;
  bool _pausedForCall = false;
  // F2: intent DIFERIDO de reanudar-tras-llamada cuando la llamada terminó
  // MIENTRAS reconectábamos (socket muerto). Flag SEPARADO de `_pausedForCall`
  // a propósito: `_pausedForCall` significa "nosotros pausamos por la llamada"
  // (sigue true durante la reconexión); este flag significa "la llamada YA
  // terminó, reanuda en cuanto vuelva el socket". Sin separarlos, una
  // reconexión-éxito con la llamada AÚN activa reanudaría la TV en mitad de la
  // llamada.
  bool _resumePendingAfterReconnect = false;
  // FIX-2: LATCH — la TV mandó su estado play/pausa REAL (campo 'playing' del
  // protocolo nuevo). Al recibirlo una vez, la inferencia por avance de posición
  // se apaga PERMANENTEMENTE para esta sesión, para que un eco de posición
  // rezagado no sobrescriba un 'playing:false' autoritativo. False = TV vieja que
  // no manda el campo → se sigue infiriendo (compat).
  bool _tvAuthoritative = false;
  bool _callWatchRequested = false;
  bool _tvPlaying = false;
  // Tras un playPause manual, saltar la inferencia-de-avance del PRIMER heartbeat:
  // ese heartbeat reporta la posición alcanzada al pausar (> la del último tick en
  // reproducción), que se leería como "avanzó" y revertiría el icono ~5s.
  bool _suppressAdvanceInferenceOnce = false;

  // Streaming de un archivo LOCAL (descarga offline) del móvil a la TV por la
  // LAN. Cuando [_localUrl] != null, el LOAD envía esta URL (sin credenciales)
  // en vez de armar la URL Xtream desde la playlist activa.
  LocalFileServer? _fileServer;
  String? _localUrl;
  String? _localFilePath; // recordado para reintentar un cast de archivo local

  CastPhase _phase = CastPhase.idle;
  List<CastDevice> _devices = const [];
  CastDevice? _device;
  CastMedia? _media;
  String? _error;
  bool _wrongPin = false;
  String? _pin; // cacheado tras emparejar, para reconexión transparente
  bool _reconnecting = false;
  // true tras que OTRO dispositivo tomara el control de la TV (mensaje
  // `superseded`): la sesión se cedió en silencio y NO debe reconectar. Se
  // rearma en cada beginCast (un cast nuevo puede volver a reconectar).
  bool _superseded = false;
  List<CastMedia>? _queue; // catálogo para el zapping (lo tiene el móvil)
  int _index = 0;
  List<CastTrack> _audioTracks = const [];
  List<CastTrack> _subtitleTracks = const [];

  // Historial desde la posición que reporta la TV (para "continuar viendo").
  // Se construye perezosamente al escribir: WatchHistoryService resuelve
  // AppDatabase de GetIt, que no existe en tests que solo montan el controlador.
  DateTime? _lastHistoryWrite; // throttle de escrituras a la BD (~10s)
  int _lastPos = 0; // última posición conocida (ms) reportada por la TV
  int _lastDur = 0; // última duración conocida (ms) reportada por la TV

  // Reattach tras una caída de socket (típicamente al backgroundear el móvil):
  // la TV NO deja de reproducir cuando el socket del móvil se cae (su ruta de
  // player sigue abierta). Reenviar un LOAD al reconectar REINICIABA la TV desde
  // una posición vieja y borraba el progreso hecho mientras el móvil no estaba
  // (además de perder el `completed`/`state`/volumen durante el backoff). Ahora
  // el reconnect solo restablece el canal de control y espera a que un `state`
  // de la TV confirme que la sesión sigue viva; solo si NINGUNO llega en esta
  // ventana se recupera con un re-LOAD en la última posición viva (cubre una TV
  // que sí se reinició/paró). Ver [_reconnect]/[_armResyncFallback]/[_onState].
  bool _awaitingResync = false;
  Timer? _resyncTimer;
  // > que el throttle de `state` de la TV (~5s), para que incluso una TV en una
  // build vieja (que no eco un `state` inmediato al reconectar) confirme con su
  // tick periódico ANTES de que el fallback dispare un re-LOAD innecesario.
  static const _resyncTimeout = Duration(seconds: 7);

  // ── Revalidación de la sesión al volver del fondo (foreground liveness) ─────
  // El pingInterval del socket (ver PhoneSenderService) mantiene vivo y vigila el
  // canal MIENTRAS la app corre. Pero al backgroundear el móvil, los timers del
  // isolate se congelan: un socket que murió (NAT/Wi-Fi power-save) durante esos
  // minutos puede tardar en detectarse al volver, y hasta entonces el móvil
  // mandaría `stop`/comandos a un socket muerto (la queja del usuario: "el stop
  // no hace nada en la TV"). Por eso, al RESUMIR con un casting en curso, en vez
  // de confiar en un socket posiblemente muerto se SONDEA: se pide `getTracks`
  // (la TV siempre responde) y se espera CUALQUIER mensaje entrante; si ninguno
  // llega en la ventana, el socket está muerto → se fuerza la MISMA reconexión
  // no destructiva de siempre (no reinicia la TV desde 0).
  DateTime? _lastTvInboundAt; // último mensaje recibido de la TV (liveness)
  bool _awaitingLivenessPong = false; // sonda de resume en vuelo
  Timer? _livenessTimer;
  // > _livenessFreshWindow, con holgura para un Android TV real que despierta de
  // standby bajo carga y tarda unos segundos en responder al `getTracks`: un
  // margen apretado daría un falso-positivo de socket muerto y una reconexión
  // innecesaria. La TV responde a getTracks en ms cuando está despierta; 9s cubre
  // el peor caso de wake sin arriesgar el falso-positivo.
  static const _livenessProbeTimeout = Duration(seconds: 9);
  // Si oímos a la TV hace menos que esto, el socket está vivo: no hace falta
  // sondear (un resume breve, o los `state` bufferizados que llegan al reanudar).
  static const _livenessFreshWindow = Duration(seconds: 6);
  // Token MONOTÓNICO de sesión/socket. Se incrementa en beginCast (sesión nueva),
  // en cada reconexión EXITOSA (socket nuevo) y al terminar (stop/teardown). La
  // sonda de liveness captura el token al armarse y NO actúa si cambió mientras
  // esperaba — así una sonda de la sesión/socket A jamás fuerza una reconexión
  // sobre una sesión B ya reconectada/reiniciada (races que el gate detectó:
  // reconexión-fantasma tras un ping-kill, y cruce entre stop+nuevo-cast dentro
  // de la ventana de sonda). Es el guardián REAL; los cancel/clear son refuerzo.
  int _sessionGen = 0;

  // Volumen de reproducción en la TV (escala 0-100, igual que UserPreferences/
  // media_kit). Optimista: se actualiza local al mover el slider y se
  // corrige con lo que la TV reporta de vuelta en MsgType.state (`vol`).
  double _volume = 100;
  double get volume => _volume;
  // true MIENTRAS el usuario arrastra el slider del sheet de casting. Mientras
  // dura, [_onState] IGNORA el eco `vol` de la TV: sin esto, un eco en tránsito
  // de un tick anterior al arrastre llega A MITAD del gesto y hace SALTAR el
  // slider bajo el dedo (el eco “pelea” con la posición que el usuario está
  // arrastrando). Al soltar (endVolumeDrag) se apaga y el próximo eco vuelve a
  // sincronizar con lo que la TV realmente aplicó.
  bool _draggingVolume = false;
  // Debounce del comando `set_volume`: onChanged del Slider dispara por FRAME
  // durante el arrastre; sin esto se mandarían decenas de comandos por gesto.
  // El valor optimista/notifyListeners SÍ es inmediato (el slider se ve fluido);
  // solo el envío por la red se coalesce a como mucho 1 cada ~180ms.
  Timer? _volumeDebounce;
  static const _volumeDebounceDelay = Duration(milliseconds: 180);

  List<CastTrack> get audioTracks => List.unmodifiable(_audioTracks);
  List<CastTrack> get subtitleTracks => List.unmodifiable(_subtitleTracks);

  // --- Scrub de posición (seek móvil→TV) para VOD/serie en streaming ---
  // Última posición/duración (ms) que la TV reportó en su `state` — alimentan el
  // slider de scrub de la hoja de casting. El `state` de la TV llega throttled
  // (~5s), así que el thumb avanza a saltos salvo durante un arrastre (optimista).
  int get castPositionMs => _lastPos;
  int get castDurationMs => _lastDur;
  // ¿Se puede hacer scrub? Solo VOD/serie (no en vivo — un seek en vivo lanza el
  // error "--force-seekable=yes") y solo cuando ya conocemos la duración (la TV la
  // manda con dur:0 en vivo y aún no la tenemos hasta el primer `state`).
  bool get canScrub => !isLive && _lastDur > 0;
  // true MIENTRAS el usuario arrastra el slider de scrub: [_onState] IGNORA el eco
  // de posición de la TV durante el gesto (igual que [_draggingVolume] con `vol`),
  // para que un eco en tránsito no haga saltar el thumb bajo el dedo.
  bool _draggingPosition = false;

  /// El contenido casteado es en vivo (zap ± aplica).
  bool get isLive => _media?.contentType == 'live';

  /// Hay más de un canal en el catálogo para hacer zapping.
  bool get canZap => isLive && _queue != null && _queue!.length > 1;

  /// El contenido casteado es una serie (por stream o descargada) — el mismo
  /// criterio que usa el auto-avance [_onCompleted] para decidir si saltar al
  /// siguiente episodio.
  bool get _isSeriesCast {
    final m = _media;
    return m != null && (m.contentType == 'series' || m.isDownloadedSeries);
  }

  /// Hay un episodio siguiente al que saltar MANUALMENTE mientras se castea una
  /// serie (el "Siguiente episodio" al estilo Netflix, pero enviado a la TV).
  /// Mismo criterio de "hay siguiente" que el auto-avance, más el blindaje de no
  /// tocar la sesión durante la reconexión (socket muerto en backoff).
  bool get canCastNextEpisode =>
      _phase == CastPhase.casting &&
      !_reconnecting &&
      !_connectionLost &&
      (_isSeriesCast || _v2) &&
      !isLive &&
      _queue != null &&
      _index >= 0 &&
      _index + 1 < _queue!.length;

  CastPhase get phase => _phase;
  List<CastDevice> get devices => List.unmodifiable(_devices);
  CastDevice? get device => _device;
  CastMedia? get media => _media;
  String? get error => _error;

  /// true tras un intento de PIN fallido (para que la UI marque el campo).
  bool get wrongPin => _wrongPin;

  /// Se está enviando y la TV responde. Con la conexión perdida es false: el
  /// teléfono vuelve a poder reproducir y nadie retiene servicio ni teclas.
  bool get isCasting => _phase == CastPhase.casting && !_connectionLost;

  /// Hay un envío, aunque ahora no se alcance la TV.
  bool get hasSession => _phase == CastPhase.casting;

  /// Intended playback state of the TV, so the mini-controller / casting screen
  /// can show pause vs play. Optimistically flipped by [playPause] and corrected
  /// by the TV's own `state` messages.
  bool get isTvPlaying => _tvPlaying;

  /// Se deja de insistir, pero la TV puede seguir: conservar la marca con la que
  /// [reattach] se vuelve a enganchar.
  bool _keepMark = false;
  Timer? _lostTimer;

  void _setConnectionLost(bool lost) {
    _lostTimer?.cancel();
    if (lost) {
      _lostTimer = Timer(lostExpiry, () async {
        if (!_connectionLost) return;
        _keepMark = true;
        await _teardownSilently();
        _keepMark = false;
      });
    }
    if (lost == _connectionLost) return;
    _connectionLost = lost;
    // Sin TV que las reciba, las teclas de volumen vuelven a ser del teléfono.
    _hwVolume.setCastingActive(!lost && hasSession && _volumeKeys);
    if (lost) _stopCallWatch();
    if (!lost && hasSession) unawaited(_maybeStartCallWatch());
  }

  void _set(CastPhase p, {String? error}) {
    final wasCasting = _phase == CastPhase.casting;
    _phase = p;
    _error = error;
    // Tell the native layer to intercept (or release) the phone's hardware
    // volume keys exactly when casting starts/stops. Best-effort no-op off-device.
    final nowCasting = p == CastPhase.casting;
    if (nowCasting != wasCasting) {
      _hwVolume.setCastingActive(nowCasting && _volumeKeys);
      if (!nowCasting && !_keepMark) unawaited(_markSession(false));
      if (nowCasting) {
        // La TV arranca reproduciendo tras el LOAD; empieza a vigilar llamadas.
        _tvPlaying = true;
        unawaited(_maybeStartCallWatch());
      } else {
        _stopCallWatch();
      }
    }
    notifyListeners();
  }

  /// Comienza a descubrir TVs. El contenido a castear se recuerda para enviarlo
  /// en cuanto el emparejamiento termine.
  Future<void> beginCast(CastMedia media,
      {List<CastMedia>? queue, int index = 0, String? localUrl}) async {
    // Un cast normal (sin localUrl) suelta cualquier archivo local previo para
    // que _sendLoad no reutilice una URL de archivo caduca.
    if (localUrl == null) {
      await _fileServer?.stop();
      _localFilePath = null;
    }
    _localUrl = localUrl;
    _media = media;
    _queue = queue;
    _index = index;
    _wrongPin = false;
    _superseded = false; // un cast nuevo puede volver a reconectar
    _triedVersions.clear();
    _pausedForCall = false; // F2: cast nuevo arranca sin estado de llamada
    _resumePendingAfterReconnect = false;
    _tvAuthoritative = false; // FIX-2: latch por-sesión (posible TV distinta)
    _resetV2();
    await _loadPrefs();
    _cancelResync(); // un cast nuevo no debe arrastrar un reenganche pendiente
    // Sesión nueva: invalida cualquier sonda de liveness de una sesión anterior
    // (una que aún no venció NO debe forzar una reconexión sobre ESTE cast).
    _sessionGen++;
    _cancelLivenessProbe();
    _lastTvInboundAt = null;
    // En datos móviles no hay LAN alcanzable: cortar YA con un mensaje claro
    // ("conéctate al Wi‑Fi de la TV") en vez de girar 4s en discover y caer en
    // 'no_devices'. Cubre tanto el cast de stream como el de archivo local.
    if (await ConnectivityHelper.isCellularOnly()) {
      _set(CastPhase.error, error: 'no_wifi');
      return;
    }
    await _findAndConnect();
  }

  /// Busca TVs y conecta. Sin preguntar cuando la elección es evidente: la única
  /// emparejada (primero directamente a su última dirección, sin buscar) o la
  /// única encontrada. [ask] obliga a elegir («Cambiar de TV»).
  Future<void> _findAndConnect({bool ask = false}) async {
    _set(CastPhase.discovering);
    try {
      final last = await _lastTv();
      // Sin una TV anterior no hay nada que atajar: el almacén seguro ni se toca.
      final known = last == null ? const <TrustedTv>[] : await _trustedTvs();
      _trustedIds = {for (final t in known) t.tvId};
      final onlyTrusted = known.length == 1 && last?.tvId == known.single.tvId;
      if (!ask && onlyTrusted && await _connectKnown(last!)) return;

      final finder = _senderFactory();
      _devices = await finder.discover(timeout: const Duration(seconds: 4));
      await finder.close();
      if (_phase != CastPhase.discovering) return; // cancelado mientras tanto
      if (_devices.isEmpty) {
        _set(CastPhase.error, error: 'no_devices');
        return;
      }
      _devices = [..._devices]..sort((a, b) =>
          _deviceRank(a, last).compareTo(_deviceRank(b, last)));
      final trusted = _devices.where(isTrusted).toList();
      if (!ask && _devices.length == 1) {
        await connectTo(_devices.first);
      } else if (!ask && trusted.length == 1) {
        await connectTo(trusted.single);
      } else {
        _set(CastPhase.devicesFound);
      }
    } catch (e) {
      _set(CastPhase.error, error: scrubCredentials(e));
    }
  }

  /// La última usada primero, luego las emparejadas y luego el resto.
  int _deviceRank(CastDevice d, CastDevice? last) =>
      d.tvId.isNotEmpty && d.tvId == last?.tvId
          ? 0
          : isTrusted(d)
              ? 1
              : 2;

  /// Conecta a la última TV sin buscarla. false = no contestó en su sitio.
  Future<bool> _connectKnown(CastDevice tv) async {
    final gen = _sessionGen;
    final token = await _trust.tokenFor(tv.tvId);
    if (token == null) return false;
    final sender = _wire(_senderFactory());
    final CastDevice at;
    try {
      sender.localHello = await _hello();
      at = await _open(sender, tv, const Duration(milliseconds: 1500));
      if (sender.tvId != tv.tvId || !await sender.resume(token)) {
        await sender.close();
        return false;
      }
    } catch (_) {
      unawaited(sender.close().catchError((_) {}));
      return false;
    }
    if (gen != _sessionGen || _phase != CastPhase.discovering) {
      await sender.close();
      return true; // se canceló o empezó otra cosa: no seguir buscando
    }
    _device = at;
    _sender = sender;
    _pin = token;
    await _startPlayback();
    return true;
  }

  /// Abre el canal en la primera dirección de [tv] que conteste.
  Future<CastDevice> _open(PhoneSenderService sender, CastDevice tv,
      [Duration limit = const Duration(seconds: 10)]) async {
    final host = await castReachableHost(
        await castNumericHosts(tv.hosts), tv.port,
        timeout: limit < const Duration(seconds: 3)
            ? limit
            : const Duration(seconds: 3));
    await sender.connect(host, tv.port, secure: tv.secure).timeout(limit);
    return tv.reachedAt(host).named(sender.peerHello?.name ?? '');
  }

  /// Busca en la red la TV [tvId], esté en la dirección que esté.
  Future<CastDevice?> _locate(String tvId) async {
    if (tvId.isEmpty) return null;
    final finder = _senderFactory();
    try {
      final found = await finder
          .discover(timeout: const Duration(seconds: 4))
          .timeout(const Duration(seconds: 6));
      for (final d in found) {
        if (d.tvId == tvId) return d;
      }
    } catch (_) {/* sin búsqueda: queda la dirección de siempre */} finally {
      unawaited(finder.close().catchError((_) {}));
    }
    return null;
  }

  /// Abre el canal con la TV elegida y pasa a pedir el PIN.
  Future<void> connectTo(CastDevice device) async {
    _device = device;
    _set(CastPhase.connecting);
    try {
      _sender = _wire(_senderFactory());
      _sender!.localHello = await _hello();
      _device = await _open(_sender!, device);
      // ¿TV de confianza (emparejada en los últimos 7 días)? Reanudar SIN PIN.
      final tvId = _sender!.tvId;
      if (tvId != null && tvId.isNotEmpty) {
        final token = await _trust.tokenFor(tvId);
        if (token != null && await _sender!.resume(token)) {
          _pin = token; // reconexión futura reautentica con el token
          await _startPlayback();
          return;
        }
      }
      _set(CastPhase.pairing);
    } catch (e) {
      _set(CastPhase.error, error: scrubCredentials(e));
    }
  }

  /// Valida el PIN que el usuario leyó en la TV. Si es correcto, castea de una.
  Future<void> submitPin(String pin) async {
    if (_sender == null) return;
    _wrongPin = false;
    try {
      final ok = await _sender!.pair(pin);
      _device = _device?.named(_sender!.peerHello?.name ?? '');
      if (!ok) {
        _wrongPin = true;
        notifyListeners();
        return;
      }
      _pin = pin; // para reconexión transparente
      // Recordar la confianza 7 días: la TV emitió un token para no pedir PIN.
      final tvId = _sender!.tvId;
      final token = _sender!.issuedToken;
      if (tvId != null && tvId.isNotEmpty && token != null) {
        // El pase que ya tenía con esa TV: que lo retire de su lista.
        try {
          unawaited(_sender!.retireOldPass(await _trust.tokenFor(tvId)));
        } catch (_) {}
        await _trust.save(tvId, token, name: _device?.name ?? '');
        _pin = token; // futuras reconexiones/sesiones reautentican con el token
      }
      await _startPlayback();
    } catch (e) {
      _set(CastPhase.error, error: scrubCredentials(e));
    }
  }

  Future<void> _startPlayback() async {
    _v2 = _sender?.isV2 ?? false;
    _caps = _sender?.peerHello?.caps ?? const {};
    unawaited(_rememberTv());
    if (_media == null) {
      // Solo se quería el mando (o la configuración). Si la TV ya reproducía
      // algo nuestro, se retoma.
      if (!_adoptSession()) _set(CastPhase.connected);
      return;
    }
    // Feature H — emparejados con esta TV: descargar cualquier borrado de
    // credenciales pendiente (revocado mientras estábamos desconectados) ANTES
    // del LOAD. Best-effort y no bloqueante: nunca debe impedir castear.
    unawaited(_flushPendingStandaloneWipes());
    if (!await _sendLoad()) {
      _set(CastPhase.error, error: _loadError);
      return;
    }
    _set(CastPhase.casting);
    unawaited(_markSession(true));
    // Feature H (fase 5) — tras emparejar/reanudar, sincronizar "continuar
    // viendo" con la TV (una sola vez por conexión). Best-effort y no bloqueante.
    unawaited(_syncHistory());
  }

  /// [resumeOverrideMs] fuerza la posición de resume del LOAD (gana sobre el
  /// CastMedia y el historial). Lo usa la recuperación del reconnect para
  /// reanudar EXACTAMENTE donde la TV estaba (su última posición viva), en vez
  /// de una posición vieja del CastMedia. 0/null → resolución normal.
  ///
  /// Devuelve false, sin mandar nada, si no hay qué o con qué dirección enviarlo.
  Future<bool> _sendLoad({int? resumeOverrideMs}) async {
    _loadError = 'no_context';
    try {
      return await _buildAndSendLoad(resumeOverrideMs: resumeOverrideMs);
    } on _NoTvAddress catch (e) {
      _loadError = e.noNetwork ? 'no_wifi' : 'no_address';
      // Al empezar lo cuenta la hoja de envío; con la TV en marcha, un aviso.
      if (_phase == CastPhase.casting) _sayNoAddress(e);
      return false;
    }
  }

  String _loadError = 'no_context';

  void _sayNoAddress(_NoTvAddress e) =>
      _say(e.noNetwork ? CastMessageKind.needsWifi : CastMessageKind.notSent);

  Future<bool> _buildAndSendLoad({int? resumeOverrideMs}) async {
    final media = _media;
    if (_sender == null || media == null) return false;
    // Cualquier LOAD intencionado (inicial, zap, castNext, auto-avance o la
    // propia recuperación) ESTABLECE la reproducción → desarma cualquier
    // reenganche pendiente para que su fallback no dispare un re-LOAD duplicado
    // más tarde sobre un contenido que ya cambió.
    _cancelResync();
    if (_v2) return _sendQueueLoad(media, resumeOverrideMs: resumeOverrideMs);
    final local = _localUrl;
    var contentType = media.contentType;
    final String url, user, pass;
    if (local != null) {
      // Archivo local servido por LAN: la URL ES el media, sin credenciales.
      url = local;
      user = '';
      pass = '';
    } else {
      final playlist = AppState.currentPlaylist;
      if (playlist == null) return false;
      final direct = playlist.type == PlaylistType.m3u
          ? await _directUrl(media, playlist.id)
          : '';
      if (direct.isNotEmpty) {
        // Una TV v1 solo sabe armar URL de Xtream; como 'file' reproduce la URL
        // tal cual.
        url = direct;
        user = pass = '';
        contentType = 'file';
      } else {
        url = DriveLink.isSource(playlist) ? '' : playlist.url ?? '';
        user = playlist.username ?? '';
        pass = playlist.password ?? '';
      }
    }
    // Feature H — ¿debe este LOAD pedir a la TV que persista las credenciales
    // para reproducción standalone? Solo si (permiso maestro) ∧ (consentimiento
    // por-(TV,proveedor)) ∧ (VOD/serie Xtream, nunca vivo/archivo/M3U). Devuelve
    // el `pid` a enviar, o null si no aplica.
    final standalonePid = await _resolveStandalonePid(media, isLocal: local != null);
    // Feature H (fase 5) — id ESTABLE de este móvil, para que la TV particione su
    // historial de casting por-dispositivo (`__cast__:<deviceId>`) y sincronice
    // el progreso SOLO a este móvil. Best-effort: sin SharedPreferences (tests) o
    // ante cualquier fallo → '' (la TV cae al `__cast__` plano; nunca rompe el LOAD).
    String deviceId = '';
    try {
      deviceId = await UserPreferences.getCastDeviceId();
    } catch (_) {/* sin prefs → sin partición (compat. hacia atrás) */}
    await _sender!.sendLoad(
      channelId: media.channelId,
      contentType: contentType,
      url: url,
      username: user,
      password: pass,
      title: media.title,
      ext: media.ext,
      meta: media.meta,
      startPositionMs:
          await _resolveStartPosition(media, override: resumeOverrideMs),
      standalone: standalonePid != null,
      pid: standalonePid ?? '',
      deviceId: deviceId,
      // Feature H (mejora) — seriesId (si el contenido es un episodio de serie)
      // para que la TV pueda auto-avanzar por toda la serie al reanudar sola.
      seriesId: media.seriesId,
    );
    return true;
  }

  /// ÚNICA fuente de verdad de la elegibilidad standalone, para que
  /// [_resolveStandalonePid] (envío del flag) y [pendingStandaloneConsent]
  /// (diálogo) NO puedan divergir. Devuelve (tvId, pid, providerName) cuando el
  /// contexto habilita persistencia standalone, o null si no aplica. Condiciones:
  ///   - NO es un cast de archivo local ([isLocal] false) — sin credenciales.
  ///   - El contenido es VOD o serie (nunca vivo ni archivo).
  ///   - Hay un tvId conocido (emparejado) para el consentimiento por-TV.
  ///   - La playlist activa es Xtream (el rebuild bare-M3U está fuera de alcance).
  ///   - El `pid` (id de playlist) y las credenciales que viajan en el LOAD son
  ///     de la MISMA playlist: el LOAD manda SIEMPRE las creds de
  ///     `currentPlaylist` (ver [_sendLoad]), así que el `pid` DEBE ser
  ///     `currentPlaylist.id`. Si el CastMedia trae un `playlistId` DISTINTO
  ///     (coexistencia/multi-playlist), se rechaza: persistir las creds de una
  ///     playlist bajo el id de OTRA corrompería el replay standalone.
  ///   - El permiso MAESTRO está activo (UserPreferences.getTvStandaloneAllowed).
  /// NO comprueba el consentimiento por-(tvId,pid): eso lo decide cada llamador
  /// (enviar exige granted; el diálogo exige NO-granted).
  Future<({String tvId, String pid, String providerName})?>
      _standaloneEligibility(CastMedia media, {required bool isLocal}) async {
    if (isLocal) return null;
    final ct = media.contentType;
    if (ct != 'vod' && ct != 'series') return null;
    final tvId = _sender?.tvId;
    if (tvId == null || tvId.isEmpty) return null;
    final playlist = AppState.currentPlaylist;
    if (playlist == null || playlist.type != PlaylistType.xtream) return null;
    // El pid ancla las credenciales de currentPlaylist (las que se envían):
    // debe ser su id, y no puede diverger del playlistId del CastMedia.
    final pid = playlist.id;
    if (pid.isEmpty) return null;
    if (media.playlistId.isNotEmpty && media.playlistId != pid) return null;
    if (!await UserPreferences.getTvStandaloneAllowed()) return null;
    return (tvId: tvId, pid: pid, providerName: playlist.name);
  }

  /// El `pid` a enviar en el LOAD para pedir persistencia standalone, o null si
  /// NO debe persistirse. Elegible ([_standaloneEligibility]) Y con
  /// consentimiento explícito para (tvId, pid).
  Future<String?> _resolveStandalonePid(CastMedia media,
      {required bool isLocal}) async {
    final e = await _standaloneEligibility(media, isLocal: isLocal);
    if (e == null) return null;
    if (!await StandaloneConsentStore.isGranted(e.tvId, e.pid)) return null;
    return e.pid;
  }

  /// Si la sesión actual AMERITA pedir consentimiento contextual de persistencia
  /// standalone (feature H): la UI lo consulta tras empezar a castear para
  /// mostrar el diálogo la PRIMERA vez que se castea VOD/serie Xtream a una
  /// (TV, proveedor) con el permiso maestro activo y SIN consentimiento previo.
  /// Devuelve null si no aplica (no bloquea nada; el casting ya está en curso).
  Future<StandaloneConsentPrompt?> pendingStandaloneConsent() async {
    if (_phase != CastPhase.casting) return null;
    final media = _media;
    if (media == null) return null;
    final e = await _standaloneEligibility(media, isLocal: _localUrl != null);
    if (e == null) return null;
    if (await StandaloneConsentStore.isGranted(e.tvId, e.pid)) return null;
    return StandaloneConsentPrompt(
      tvId: e.tvId,
      providerId: e.pid,
      deviceName: _device?.name ?? '',
      providerName: e.providerName,
    );
  }

  /// Feature H — al reengancharse a una TV, ENVÍA los borrados pendientes (el
  /// usuario revocó el consentimiento estando desconectado): por cada `pid`
  /// pendiente para este tvId manda CmdType.wipeStandalone y lo desencola. Así
  /// "Olvidar credenciales en esta TV" borra DE VERDAD las creds en la TV la
  /// próxima vez que el móvil la ve (no solo el consentimiento del móvil).
  /// Best-effort: no bloquea el casting; el auto-wipe al desemparejar es el
  /// respaldo último si el comando no llega.
  Future<void> _flushPendingStandaloneWipes() async {
    final sender = _sender;
    final tvId = sender?.tvId;
    if (sender == null || tvId == null || tvId.isEmpty) return;
    final pids = await StandaloneConsentStore.pendingWipesFor(tvId);
    for (final pid in pids) {
      sender.sendCommand(CmdType.wipeStandalone, {'pid': pid});
      await StandaloneConsentStore.clearPendingWipe(tvId, pid);
    }
  }

  /// El usuario ACEPTÓ el diálogo de consentimiento: registra el permiso para
  /// (tvId, providerId) y, si seguimos casteando ese contenido, reenvía el LOAD
  /// (en la última posición viva) para que la TV persista las credenciales YA en
  /// esta sesión (no solo en el próximo LOAD). Un breve re-arranque en la TV es
  /// el precio de opt-in inmediato; el casting no se interrumpe.
  Future<void> grantStandaloneConsent(String tvId, String providerId) async {
    await StandaloneConsentStore.grant(tvId, providerId);
    if (_phase == CastPhase.casting && _sender != null && !_reconnecting) {
      try {
        await _sendLoad(resumeOverrideMs: _lastPos > 0 ? _lastPos : null);
      } catch (_) {/* el socket cayó al reenviar: _reconnect reenviará _media */}
    }
  }

  /// Posición (ms) de resume a incluir en el LOAD. Prefiere la que trae el
  /// CastMedia (ya resuelta por el móvil); si es 0, la busca best-effort en el
  /// historial local ("continuar viendo") para que castear un título a medias
  /// arranque donde el usuario lo dejó, no en 0. Nunca lanza (sin BD → 0). No
  /// aplica a vivo (no buscable) ni a archivo local.
  Future<int> _resolveStartPosition(CastMedia media, {int? override}) async {
    // La posición viva que reporta la TV (recuperación del reconnect) manda
    // sobre todo lo demás: es dónde está la reproducción AHORA MISMO.
    if (override != null && override > 0) return override;
    if (media.startPositionMs > 0) return media.startPositionMs;
    if (media.contentType == 'live' || media.contentType == 'file') return 0;
    final playlistId = media.playlistId.isNotEmpty
        ? media.playlistId
        : (AppState.currentPlaylist?.id ?? '');
    final streamId =
        media.historyId.isNotEmpty ? media.historyId : media.channelId;
    if (playlistId.isEmpty || streamId.isEmpty) return 0;
    try {
      // Timeout: un read de BD colgado NUNCA debe bloquear el sendLoad (el LOAD
      // debe salir; sin posición se arranca desde el principio).
      final h = await WatchHistoryService()
          .getWatchHistory(playlistId, streamId)
          .timeout(const Duration(seconds: 4), onTimeout: () => null);
      return _resumable(h);
    } catch (_) {
      return 0; // sin BD (p. ej. tests que solo montan el controlador) → 0
    }
  }

  /// Envía a la TV un archivo LOCAL ya descargado: lo sirve por HTTP en la LAN
  /// (con Range para permitir seek) y manda un LOAD con la URL local. El vídeo
  /// viaja móvil→TV por Wi-Fi, sin gastar Internet. Requiere estar en la misma
  /// red que la TV (si no hay IP LAN, aborta con error 'no_wifi').
  ///
  /// [queue]/[index] OPCIONALES: para una SERIE descargada, el llamador arma la
  /// cola ordenada de episodios descargados hermanos (cada `CastMedia` con su
  /// `localFilePath` y `isDownloadedSeries: true`) para que la TV auto-avance al
  /// terminar cada episodio (mismo mecanismo que el stream, pero re-sirviendo el
  /// archivo local siguiente). Para una película descargada se omiten (cast
  /// único que se detiene al final, como siempre).
  Future<void> castLocalFile({
    required String filePath,
    required String contentId,
    required String title,
    String ext = '',
    String imagePath = '',
    List<CastMedia>? queue,
    int index = 0,
  }) async {
    _localFilePath = filePath;
    // En datos móviles no hay LAN alcanzable: cortar ANTES de arrancar el
    // servidor HTTP local (no tiene sentido levantarlo para descartarlo).
    if (await ConnectivityHelper.isCellularOnly()) {
      _set(CastPhase.error, error: 'no_wifi');
      return;
    }
    final server = _fileServer ??= LocalFileServer();
    final String lanUrl;
    try {
      lanUrl = await server.serve(filePath);
    } catch (e) {
      _set(CastPhase.error, error: scrubCredentials(e));
      return;
    }
    // El caso celular ya se cortó arriba; lanIp() cubre el resto (modo avión /
    // sin red): sin IP de LAN la TV no puede alcanzar la URL servida.
    if (await server.lanIp() == null) {
      await server.stop();
      _set(CastPhase.error, error: 'no_wifi');
      return;
    }
    // El item "actual" es el de la cola en [index] (ya trae localFilePath y el
    // tag de serie descargada); sin cola, se arma uno suelto como hasta ahora.
    final media = (queue != null && index >= 0 && index < queue.length)
        ? queue[index]
        : CastMedia(
            channelId: contentId,
            contentType: 'file',
            title: title,
            ext: ext,
            imagePath: imagePath,
          );
    await beginCast(
      media,
      queue: queue,
      index: index,
      localUrl: lanUrl,
    );
    // Descubrimiento/conexión fallidos: soltar el servidor de archivos.
    if (_phase == CastPhase.error) {
      await _fileServer?.stop();
      _localUrl = null;
    }
  }

  /// Coexistencia móvil↔TV — política "el casting manda". Reemplaza EN CALIENTE
  /// lo que reproduce la TV por [media], reutilizando la sesión de casting YA
  /// abierta (sin redescubrir ni volver a emparejar). Lo usa el móvil cuando el
  /// usuario abre un título MIENTRAS castea: en vez de reproducirlo en el
  /// teléfono (doble reproducción + controles desincronizados), se reenvía a la
  /// TV como un re-LOAD sobre la sesión viva. No-op si no hay sesión activa.
  /// Devuelve true si el re-LOAD se envió; false si no había sesión utilizable
  /// (idle, o reconectándose con el socket muerto) o si el envío falló.
  Future<bool> castNext(CastMedia media,
      {List<CastMedia>? queue, int index = 0}) async {
    // No tocar durante _reconnect: `_phase` sigue `casting` pero `_sender`
    // apunta a un socket muerto en pleno backoff → un `_sendLoad` ahora
    // lanzaría. No-op seguro; el usuario reintenta cuando la sesión estabilice.
    if (_phase != CastPhase.casting ||
        _sender == null ||
        _reconnecting ||
        _connectionLost) {
      return false;
    }
    // Antes de tocar nada: si no se puede enviar, la TV sigue con lo suyo y
    // aquí se sigue viendo lo que de verdad suena.
    final playlist = AppState.currentPlaylist;
    if (DriveLink.isSource(playlist) || DrivePlayback.isPrivate(media.url)) {
      try {
        await _directUrl(media, playlist?.id ?? '');
      } on _NoTvAddress catch (e) {
        _sayNoAddress(e);
        return false;
      }
    }
    // Un re-LOAD de stream normal suelta cualquier archivo local previo: el
    // nuevo título arma su URL con las credenciales de la playlist activa, no
    // con una URL de archivo caduca (misma limpieza que hace beginCast).
    await _fileServer?.stop();
    _fileServer = null;
    _localUrl = null;
    _localFilePath = null;
    _media = media;
    _queue = queue;
    _index = index;
    _startedEmitted = false;
    _audioTracks = const [];
    _subtitleTracks = const [];
    // Cortar el arrastre de posición del título anterior (la TV arranca el nuevo
    // en 0); si no, un 'state' rezagado escribiría su posición sobre el entrante.
    _lastPos = 0;
    _lastDur = 0;
    _lastHistoryWrite = null;
    notifyListeners();
    try {
      await _sendLoad();
      return true;
    } catch (_) {
      // El socket se cayó justo al enviar: no romper la sesión. Si esto disparó
      // onDisconnected, _reconnect reenviará este `_media` (ya actualizado).
      return false;
    }
  }

  /// Igual que [castNext] pero para una descarga OFFLINE: sirve el archivo por
  /// la LAN (con Range para seek) y hace un re-LOAD con la URL local sobre la
  /// sesión de casting ya abierta (sin re-emparejar). No-op si no hay sesión o
  /// si el archivo no se puede servir / no hay IP LAN (deja la TV como estaba).
  /// Devuelve true si el re-LOAD del archivo se envió; false si no había sesión
  /// utilizable (idle/reconectando), no hay Wi-Fi, o el servido/envío falló.
  ///
  /// [queue]/[index] OPCIONALES, con el mismo significado que en [castLocalFile]:
  /// una serie descargada abierta MIENTRAS se castea también auto-avanza.
  Future<bool> castNextLocalFile({
    required String filePath,
    required String contentId,
    required String title,
    String ext = '',
    String imagePath = '',
    List<CastMedia>? queue,
    int index = 0,
  }) async {
    // Mismo blindaje que castNext: no re-LOAD sobre un socket muerto en backoff.
    if (_phase != CastPhase.casting || _sender == null || _reconnecting) {
      return false;
    }
    final server = _fileServer ??= LocalFileServer();
    final String lanUrl;
    try {
      lanUrl = await server.serve(filePath);
    } catch (_) {
      return false; // no se pudo servir: no romper la sesión en curso
    }
    if (await server.lanIp() == null) return false; // sin Wi-Fi utilizable
    _localFilePath = filePath;
    _localUrl = lanUrl;
    _media = (queue != null && index >= 0 && index < queue.length)
        ? queue[index]
        : CastMedia(
            channelId: contentId,
            contentType: 'file',
            title: title,
            ext: ext,
            imagePath: imagePath,
          );
    // Solo se conserva cola si hay más de un episodio (auto-avance); una cola de
    // un solo item equivale a no tener cola (cast único que se detiene al final).
    _queue = (queue != null && queue.length > 1) ? queue : null;
    _index = _queue != null ? index : 0;
    _audioTracks = const [];
    _subtitleTracks = const [];
    _lastPos = 0;
    _lastDur = 0;
    _lastHistoryWrite = null;
    notifyListeners();
    try {
      await _sendLoad();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Reintenta el último cast tras un error, eligiendo el camino correcto:
  /// re-sirve el archivo local si era un cast de archivo, o redescubre TVs si
  /// era un cast normal de la playlist.
  void retry() {
    final media = _media;
    if (media == null) return;
    final path = _localFilePath;
    if (media.contentType == 'file' && path != null) {
      castLocalFile(
        filePath: path,
        contentId: media.channelId,
        title: media.title,
        ext: media.ext,
        imagePath: media.imagePath,
        // Preserva el auto-avance de una serie descargada al reintentar: la cola
        // (episodios hermanos) y el índice actual se re-envían tal cual.
        queue: _queue,
        index: _index,
      );
    } else {
      beginCast(media, queue: _queue, index: _index);
    }
  }

  /// El socket se cayó: si estábamos transmitiendo, reconecta y reanuda el
  /// control sin volver a pedir el PIN (lo tenemos cacheado).
  void _onDisconnected() {
    // Si nos cedieron el control (superseded), el cierre es esperado: NO pelear
    // por recuperar la TV (la controla ahora otro dispositivo).
    if (_superseded) return;
    if (_phase == CastPhase.casting && !_reconnecting) _reconnect();
  }

  /// OTRO dispositivo tomó el control de la TV. Cesión SILENCIOSA: ni error, ni
  /// reconexión, ni comando `stop` (eso mataría la reproducción del nuevo
  /// dueño). Solo soltamos nuestros recursos y vamos a idle; el mini-control y
  /// la UI de cast desaparecen solos al no estar ya en `casting`.
  void _onSuperseded() {
    if (_phase == CastPhase.idle) return;
    _say(CastMessageKind.superseded, by: _sender?.supersededBy ?? '');
    _superseded = true;
    // Bloquea SÍNCRONAMENTE que el cierre de socket que sigue dispare _reconnect
    // (mismo patrón que _onEnded; el teardown es async y aún no puso idle).
    _reconnecting = true;
    unawaited(_teardownSilently());
  }

  /// Teardown sin efectos hacia la TV (a diferencia de [stopCasting], NO envía
  /// `stop`): la TV ya la controla otro dispositivo.
  Future<void> _teardownSilently() async {
    DrivePlayback.endCast();
    final sender = _sender;
    _sender = null;
    _localUrl = null;
    _localFilePath = null;
    _device = null;
    _media = null;
    _devices = const [];
    _wrongPin = false;
    _pin = null;
    _reconnecting = false;
    _queue = null;
    _index = 0;
    _audioTracks = const [];
    _subtitleTracks = const [];
    _lastHistoryWrite = null;
    _lastPos = 0;
    _lastDur = 0;
    _cancelResync();
    _resetV2();
    // Fin de sesión (cesión a otro dispositivo): invalida cualquier sonda viva.
    _sessionGen++;
    _cancelLivenessProbe();
    _lastTvInboundAt = null;
    _set(CastPhase.idle); // SIN error → la UI de cast/mini-control se retira sola
    await _fileServer?.stop();
    _fileServer = null;
    await sender?.close();
  }

  /// La TV avisó que dejó de reproducir (BACK en la TV, fin del contenido o
  /// stop en su lado): salir de "casting" hacia idle SIN reconectar.
  void _onEnded() {
    _tvPinUntil = null;
    if (_phase == CastPhase.idle) return;
    // Bloquea SÍNCRONAMENTE que el cierre de socket que sigue dispare
    // _reconnect (stopCasting es async y aún no ha puesto phase=idle).
    _reconnecting = true;
    unawaited(stopCasting());
  }

  /// La TV avisó que el título TERMINÓ (fin de archivo, no un stop del usuario).
  /// Si estábamos casteando una SERIE y quedan episodios en la cola, avanzamos
  /// automáticamente reenviando un LOAD del siguiente (el móvil tiene el
  /// catálogo; la TV reemplaza la reproducción en el mismo sitio). Para VOD o
  /// para el último episodio no hacemos nada: la TV se queda en el fotograma
  /// final y el usuario sale con BACK (que dispara `ended` → idle).
  void _onCompleted() {
    if (_phase != CastPhase.casting) return;
    final media = _media;
    if (media == null) return;
    // La TV v2 encadena sola: esto solo dice que se agotó su cola.
    if (_v2) {
      _tvPlaying = false;
      notifyListeners();
      return;
    }
    _emitEvent(CastEventType.completed);
    // Avanza en dos casos: una serie por STREAM (contentType 'series') o una
    // serie DESCARGADA (contentType 'file' + isDownloadedSeries). NO avanza en
    // VOD por stream ni en una película descargada (esos llegan con queue null o
    // contentType 'vod'/'file' sin el tag → este check).
    final isSeries = media.contentType == 'series' || media.isDownloadedSeries;
    if (!isSeries) return;
    final q = _queue;
    // 1) Camino preferente: la cola en memoria armada al iniciar el cast (rápida,
    //    sin tocar la BD). Cubre el caso normal (se casteó desde el reproductor de
    //    episodios, que pasa la cola completa ordenada).
    if (q != null && _index + 1 < q.length) {
      final nextIndex = _index + 1;
      final next = q[nextIndex];
      if (next.isDownloadedSeries && next.localFilePath != null) {
        // Serie descargada: el siguiente episodio es un ARCHIVO local que hay que
        // re-servir por la LAN (con su propia URL). Servimos ANTES de comprometer
        // el avance, para no dejar el estado a medias si el re-servido falla.
        unawaited(_advanceLocalSeries(nextIndex, next));
      } else {
        // Serie por stream: la TV re-arma la URL con las credenciales de la
        // playlist; basta comprometer el avance y reenviar el LOAD.
        _commitAdvance(nextIndex, next);
        unawaited(_sendLoad());
      }
      return;
    }
    // 2) Respaldo para una serie por STREAM cuando la cola en memoria NO da un
    //    siguiente: cola null (se casteó sin cola), reconexión, temporada parcial
    //    o índice desviado. Resuelve el SIGUIENTE episodio directo de la BD por la
    //    serie + orden (temporada, episodio) del episodio ACTUAL, de modo que las
    //    series por stream auto-avancen independientemente de cómo se inició el
    //    cast (raíz del bug "la serie no continúa en la TV" con la cola frágil).
    //    Una serie DESCARGADA NO entra aquí: su siguiente episodio es un archivo
    //    local (no una fila de BD) y solo el camino de cola sabe servirlo.
    if (media.contentType == 'series' &&
        media.localFilePath == null &&
        _localUrl == null) {
      unawaited(_advanceStreamedSeriesFromDb(media));
    }
  }

  /// Respaldo de auto-avance para una serie por STREAM: cuando la cola en memoria
  /// no ofrece un siguiente episodio, resuelve el siguiente desde la BD a partir
  /// del episodio [media] que acaba de terminar. Busca la fila del episodio actual
  /// (por su id + playlist), toma su `seriesId` y pide todos los episodios de la
  /// serie ordenados (temporada, episodio); el inmediatamente posterior es el
  /// siguiente. Reconstruye además `_queue`/`_index` con esa lista para que los
  /// próximos finales usen ya el camino de cola (auto-reparación). Si no hay BD
  /// (tests que solo montan el controlador), no hay serie/fila, o el actual ya es
  /// el ÚLTIMO episodio, no hace nada: la TV se queda en el fin (BACK sale).
  Future<void> _advanceStreamedSeriesFromDb(CastMedia media) async {
    if (_phase != CastPhase.casting) return;
    final playlistId = media.playlistId.isNotEmpty
        ? media.playlistId
        : (AppState.currentPlaylist?.id ?? '');
    if (playlistId.isEmpty) return;
    final currentId = media.channelId;
    final AppDatabase db;
    try {
      db = getIt<AppDatabase>();
    } catch (_) {
      return; // sin BD registrada (p. ej. un test unitario mínimo) → sin respaldo
    }
    // seriesId: el que traiga el media (si se pobló) o el de la fila del episodio.
    var seriesId = media.seriesId;
    final List<EpisodesData> eps;
    try {
      // Un read de BD colgado/erróneo NUNCA debe dejar la TV congelada en el fin
      // del episodio sin recurso: acotar con timeout + atrapar, igual que
      // _resolveStartPosition. Ante timeout/error → no avanzar (best-effort).
      final currentRow = await db
          .findEpisodesById(currentId, playlistId)
          .timeout(const Duration(seconds: 4));
      seriesId ??= currentRow?.seriesId;
      if (seriesId == null) return;
      eps = await db
          .getEpisodesBySeriesId(seriesId, playlistId)
          .timeout(const Duration(seconds: 4));
    } catch (_) {
      return;
    }
    if (eps.length <= 1) return;
    final idx = eps.indexWhere((e) => e.episodeId == currentId);
    // No se encontró el actual, o es el último episodio de la serie → no avanzar.
    if (idx < 0 || idx + 1 >= eps.length) return;
    // Reengancharse pudo cambiar el estado mientras leíamos la BD.
    if (_phase != CastPhase.casting || _media?.channelId != currentId) return;
    final meta = media.meta;
    final queue = [
      for (final e in eps)
        CastMedia(
          channelId: e.episodeId,
          contentType: 'series',
          title: e.title,
          ext: e.containerExtension ?? '',
          imagePath: e.movieImage ?? '',
          playlistId: playlistId,
          seriesId: seriesId,
          historyId: e.episodeId,
          meta: meta,
        )
    ];
    _queue = queue;
    _commitAdvance(idx + 1, queue[idx + 1]);
    await _sendLoad();
  }

  /// Comete el avance al episodio [next] (índice [i] en la cola): actualiza
  /// `_media`/`_index`, limpia las pistas y corta el arrastre de posición del
  /// episodio anterior (la TV arranca el siguiente en 0). Solo debe llamarse
  /// cuando el siguiente episodio está listo para reproducirse, para no dejar el
  /// mini-control mostrando un episodio que la TV no llegó a cargar.
  void _commitAdvance(int i, CastMedia next) {
    _index = i;
    _media = next;
    _startedEmitted = false;
    _audioTracks = const [];
    _subtitleTracks = const [];
    _lastPos = 0;
    _lastDur = 0;
    _lastHistoryWrite = null;
    notifyListeners();
  }

  /// Re-sirve por la LAN el archivo local del siguiente episodio descargado
  /// (cada uno en su propio puerto/URL) y, SOLO si el re-servido tuvo éxito,
  /// comete el avance y envía un LOAD sobre la sesión viva. Si el archivo no se
  /// puede servir (borrado / IO) o no hay Wi‑Fi, NO avanza: `_media`/`_index`
  /// siguen en el episodio anterior y la TV queda en su último fotograma, igual
  /// que al llegar al final de la cola (BACK sale). Así no queda un estado a
  /// medias (mini-control adelantado con la TV congelada).
  Future<void> _advanceLocalSeries(int i, CastMedia next) async {
    final server = _fileServer ??= LocalFileServer();
    final String lanUrl;
    try {
      lanUrl = await server.serve(next.localFilePath!);
    } catch (_) {
      return;
    }
    if (await server.lanIp() == null) return;
    _localFilePath = next.localFilePath;
    _localUrl = lanUrl;
    _commitAdvance(i, next);
    try {
      await _sendLoad();
    } catch (_) {
      // El socket cayó justo al enviar: _reconnect reenviará este `_media` ya
      // actualizado (su localFilePath quedó servido arriba).
    }
  }

  /// Ciclo de vida de la app: al VOLVER a primer plano, revalida la sesión de
  /// casting (ver [_verifyLivenessOnResume]). No hace nada fuera de una sesión.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    // Con algo reproduciéndose aquí, volver a la TV lo cortaría.
    if (PlayerState.isPlayerActive && !isCasting) return;
    if (_connectionLost) {
      retryConnection();
    } else if (_phase == CastPhase.idle) {
      unawaited(reattach());
    } else {
      _verifyLivenessOnResume();
    }
  }

  /// Registra que llegó CUALQUIER mensaje de la TV (state/tracks/historySync):
  /// prueba de que el socket sigue vivo. Si había una sonda de liveness en vuelo
  /// (resume), la resuelve como "vivo" y desarma su timeout.
  void _markTvInbound() {
    _lastTvInboundAt = DateTime.now();
    if (_awaitingLivenessPong) {
      _awaitingLivenessPong = false;
      _livenessTimer?.cancel();
      _livenessTimer = null;
    }
  }

  /// Desarma incondicionalmente cualquier sonda de liveness pendiente. Se llama
  /// en los bordes de sesión (beginCast/stop/teardown) para que una sonda armada
  /// en la sesión anterior no sobreviva a la siguiente. El token de sesión es la
  /// garantía última (una sonda vieja no actúa aunque su timer llegara a correr);
  /// esto es el refuerzo que evita siquiera dispararlo.
  void _cancelLivenessProbe() {
    _awaitingLivenessPong = false;
    _livenessTimer?.cancel();
    _livenessTimer = null;
  }

  /// Al reanudar la app con un casting en curso: si no hemos oído a la TV hace
  /// poco, sondea la sesión (getTracks) y espera respuesta; si no llega, el
  /// socket está muerto → fuerza la reconexión no destructiva. No-op si no hay
  /// sesión viva, ya se está reconectando/cediendo, o ya hay una sonda en vuelo.
  void _verifyLivenessOnResume() {
    if (_phase != CastPhase.casting ||
        _reconnecting ||
        _superseded ||
        _connectionLost ||
        _sender == null ||
        _awaitingLivenessPong) {
      return;
    }
    // ¿Oímos a la TV hace muy poco? Socket vivo (incluye los `state` que se
    // bufferizan y se entregan de golpe al reanudar) → nada que sondear.
    final last = _lastTvInboundAt;
    if (last != null && DateTime.now().difference(last) < _livenessFreshWindow) {
      return;
    }
    // Token de la sesión/socket ACTUAL: si cambia mientras esperamos (una
    // reconexión por ping-kill completa antes, o un stop+nuevo-cast entra en la
    // ventana), la respuesta tardía de este timer queda invalidada y NO fuerza
    // una reconexión sobre una sesión que ya no es la que sondeamos.
    final gen = _sessionGen;
    _awaitingLivenessPong = true;
    // Sonda: la TV SIEMPRE responde a getTracks. `add` sobre un socket ya cerrado
    // no siempre lanza (puede bufferizar en silencio): el timeout lo cubre igual.
    try {
      _sender!.sendCommand(CmdType.getTracks);
    } catch (_) {/* socket ya cerrado: el timeout dispara la reconexión */}
    _livenessTimer?.cancel();
    _livenessTimer = Timer(_livenessProbeTimeout, () {
      // El token cambió → sesión/socket distinto al que sondeamos: sonda obsoleta.
      if (gen != _sessionGen) return;
      if (!_awaitingLivenessPong) return; // la TV respondió → sesión viva
      _awaitingLivenessPong = false;
      // Nada de la TV en la ventana: socket muerto. Guardas por si la sesión
      // cambió mientras esperábamos (stop/superseded/reconexión ya en marcha).
      if (_phase != CastPhase.casting || _reconnecting || _superseded) return;
      _forceReconnectStaleSocket(gen);
    });
  }

  /// Fuerza la reconexión de un socket que el sondeo de resume dio por muerto.
  /// Suelta el sender muerto y arranca [_reconnect] — la MISMA reconexión no
  /// destructiva de onDisconnected (la TV siguió reproduciendo; no reinicia
  /// desde 0). No pasa por onDone del socket (close() cancela su suscripción, así
  /// que ese onDone no dispararía), por eso invoca _reconnect directamente.
  /// [gen] es el token capturado al armar la sonda: si ya no es el actual, otra
  /// reconexión/sesión ganó la carrera y esta llamada NO debe cerrar su socket.
  void _forceReconnectStaleSocket(int gen) {
    if (gen != _sessionGen) return;
    if (_reconnecting || _superseded || _phase != CastPhase.casting) return;
    final dead = _sender;
    unawaited(dead?.close()); // suelta el socket muerto (sin esperar su cierre)
    _reconnect();
  }

  Future<void> _reconnect() async {
    if (_superseded) return; // cedido a otro dispositivo: no reconectar
    final device = _device, pin = _pin, media = _media;
    final playlist = AppState.currentPlaylist;
    if (device == null || pin == null || media == null) return;
    if (playlist == null && !_v2) return;
    final tvId =
        device.tvId.isNotEmpty ? device.tvId : _sender?.tvId ?? '';
    var tv = device;
    _reconnecting = true;
    notifyListeners();
    // La TV siguió reproduciendo mientras el socket estuvo caído: cualquier
    // `state` que llegue tras reengancharnos lo confirma y cancela la
    // recuperación por re-LOAD. Se arma ANTES de conectar para no perder un
    // `state` que la TV eco de inmediato al reconectar (evita la carrera).
    _awaitingResync = true;
    final gen = _sessionGen;
    for (var attempt = 0; attempt < 5 && _phase == CastPhase.casting; attempt++) {
      final wait =
          Future<void>.delayed(reconnectBase * (1 << attempt)); // 1,2,4,8,16s
      // Si no está donde estaba, quizá cambió de dirección: es la misma TV por
      // su identidad, y se la busca mientras se espera.
      if (attempt > 0) tv = await _locate(tvId) ?? tv;
      await wait;
      // Mientras esperaba terminó la sesión, y quizá ya hay otra.
      if (gen != _sessionGen) return;
      try {
        _sender = _wire(_senderFactory());
        _sender!.localHello = await _hello();
        final at = await _open(_sender!, tv);
        final other = _sender!.tvId ?? '';
        if (tvId.isNotEmpty && other.isNotEmpty && other != tvId) {
          // Otra TV heredó la dirección.
          await _sender!.close();
          continue;
        }
        // El pase pudo cambiar mientras tanto: «Enviar a…» comparte almacén
        // y, si volvió a emparejarse con código, el de antes ya está retirado.
        var pass = pin;
        if (tvId.isNotEmpty) {
          try {
            pass = await _trust.tokenFor(tvId) ?? pin;
          } catch (_) {}
        }
        if (await _sender!.pair(pass)) {
          _pin = pass;
          _device = at;
          unawaited(_rememberTv());
          _reconnecting = false;
          _setConnectionLost(false);
          // Socket NUEVO recién pareado: bump del token de sesión (invalida una
          // sonda de liveness vieja que aún esperara — evita la reconexión
          // fantasma en que el pingInterval reconecta ANTES de que venza la sonda)
          // y márcalo como recién oído (un canal fresco nunca es "stale").
          _sessionGen++;
          _markTvInbound();
          // Se detuvo el casting mientras reconectábamos (stop/superseded en
          // pleno backoff): no re-enganchar ni armar el fallback.
          if (_phase != CastPhase.casting) {
            _cancelResync();
            return;
          }
          if (_v2) {
            unawaited(_resumeV2());
            return;
          }
          // Canal de control recuperado. NO reenviar LOAD a ciegas: eso reinicia
          // la TV desde una posición vieja y borra el progreso que hizo mientras
          // no estábamos. En su lugar, reenganche SILENCIOSO: la TV sigue
          // reproduciendo y su `state` periódico resincroniza posición/volumen.
          // Solo si NINGÚN `state` confirma la sesión viva dentro de la ventana
          // se recupera con un re-LOAD en la última posición viva (cubre una TV
          // que sí se reinició/paró de verdad).
          _armResyncFallback();
          // F2: una llamada terminó mientras reconectábamos → ahora que el canal
          // volvió, honrar la reanudación diferida (con `_reconnecting` ya false,
          // resumeAfterCall reanuda de verdad). Si la llamada SIGUE activa, el
          // flag es false y no se reanuda.
          if (_resumePendingAfterReconnect) {
            _resumePendingAfterReconnect = false;
            resumeAfterCall();
          }
          // Feature H (fase 5) — reengancharse es otra oportunidad de reconciliar
          // "continuar viendo" con la TV (una sola vez por reconexión).
          unawaited(_syncHistory());
          return;
        }
      } catch (_) {/* reintentar con backoff */}
    }
    _reconnecting = false;
    _cancelResync();
    // Agotados los reintentos sin recuperar el control: la TV se fue de verdad.
    // No dejar el móvil colgado en "casting" (mini-control fantasma / círculo de
    // carga infinito): terminar limpio.
    if (_v2 && _phase == CastPhase.casting) {
      // Una TV v2 sigue con su cola: se dice, y se ofrece reintentar.
      _setConnectionLost(true);
      notifyListeners();
      return;
    }
    if (_phase == CastPhase.casting) await stopCasting();
  }

  /// Arma el fallback de recuperación tras un reenganche: si en [_resyncTimeout]
  /// la TV no ha ecoado ningún `state` (señal de que YA no reproduce nuestro
  /// contenido — se reinició o paró), se re-LOADea en la última posición viva
  /// conocida. Si llega un `state` antes, [_onState] cancela esto y el
  /// reenganche queda silencioso (sin reiniciar la reproducción).
  void _armResyncFallback() {
    _resyncTimer?.cancel();
    _resyncTimer = Timer(_resyncTimeout, () {
      if (!_awaitingResync || _phase != CastPhase.casting) return;
      _awaitingResync = false;
      unawaited(_sendLoad(resumeOverrideMs: _lastPos));
    });
  }

  /// Desarma el reenganche pendiente (sesión confirmada viva, o terminada).
  void _cancelResync() {
    _awaitingResync = false;
    _resyncTimer?.cancel();
    _resyncTimer = null;
  }

  void playPause() {
    if (_sender == null) return;
    // FIX-4: durante la reconexión `_sender` apunta a un socket muerto en backoff
    // (mismo hazard que zap/seek/castNext). No voltear el icono ni mandar: el
    // toggle óptimista mentiría (el icono cambia pero la TV no reacciona) hasta el
    // próximo `state`. No-op seguro; al re-sincronizar el botón vuelve a funcionar.
    if (_reconnecting || _connectionLost) return;
    // Con una TV v2 la orden es explícita: si los dos lados discrepan, un
    // conmutador haría lo contrario de lo que enseña el botón.
    _sender!.sendCommand(!_v2
        ? CmdType.playPause
        : _tvPlaying
            ? CmdType.pause
            : CmdType.play);
    // Rastrear el estado INTENCIONADO de la TV: playPause es un toggle, así que
    // pauseForCall/resumeAfterCall necesitan saber si estaba reproduciendo para
    // no dar el toggle equivocado. Un `state` posterior lo corrige si drifta.
    _tvPlaying = !_tvPlaying;
    _suppressAdvanceInferenceOnce = true; // ignora el 1er heartbeat post-toggle
    // Si el usuario togglea a mano MIENTRAS estamos pausados-por-llamada, su
    // acción manual toma el control: soltamos el flag para que, al colgar,
    // resumeAfterCall() NO dispare un toggle automático que revierta lo que el
    // usuario acaba de decidir (sería un toggle "fantasma" no pedido por nadie).
    _pausedForCall = false;
    _resumePendingAfterReconnect = false; // F2: acción manual cancela el resume diferido
    // Flip the play/pause icon immediately (optimistic); a later `state` message
    // from the TV corrects it if it drifts.
    notifyListeners();
  }

  // ── Pausa-al-recibir-llamada (solo mientras se castea) ────────────────────

  /// Arranca la vigilancia de llamadas si el toggle está ON y se concede el
  /// permiso. Idempotente (no re-suscribe si ya está activa) y best-effort: sin
  /// permiso o sin peer nativo (tests/desktop) es un no-op silencioso, y el
  /// permiso se pide como mucho una vez por sesión de casting.
  Future<void> _maybeStartCallWatch() async {
    if (_callSub != null || _callWatchRequested) return;
    bool enabled;
    try {
      enabled = await UserPreferences.getPauseCastOnCall();
    } catch (_) {
      enabled = false; // sin prefs (tests) → no vigilar
    }
    if (!enabled || _phase != CastPhase.casting) return;
    _callWatchRequested = true; // pedir el permiso como mucho una vez por sesión
    final granted = await _callState.ensurePermission();
    // El casting pudo terminar mientras se resolvía el permiso, o el permiso fue
    // denegado: no suscribir (ni reintentar/molestar más en esta sesión).
    if (!granted || _phase != CastPhase.casting || _callSub != null) return;
    _callSub = _callState.callStates().listen(_onCallState);
  }

  void _onCallState(String state) {
    switch (state) {
      case 'ringing':
      case 'offhook':
        pauseForCall();
      case 'idle':
        resumeAfterCall();
    }
  }

  /// Libera la vigilancia de llamadas (fin de casting / dispose). Idempotente.
  void _stopCallWatch() {
    _callSub?.cancel();
    _callSub = null;
    _callWatchRequested = false;
    _pausedForCall = false;
    // F2 (corrección del retador): sellar el resume diferido en TODA transición
    // fase→idle (incluye superseded/_teardownSilently), no solo en beginCast.
    _resumePendingAfterReconnect = false;
  }

  /// Pausa la TV por una llamada entrante, SOLO si está reproduciendo (evita un
  /// toggle equivocado). Idempotente: un segundo evento (ringing→offhook) no
  /// vuelve a togglear. Recuerda que fuimos nosotros para reanudar luego.
  void pauseForCall() {
    if (_phase != CastPhase.casting || _sender == null) return;
    // FIX-4: no tocar un socket muerto en reconexión (no dejar `_pausedForCall`
    // colgado sobre una sesión que aún no estabiliza).
    if (_reconnecting) return;
    if (_pausedForCall || !_tvPlaying) return;
    _sender!.sendCommand(_v2 ? CmdType.pause : CmdType.playPause);
    _tvPlaying = false;
    _pausedForCall = true;
  }

  /// Reanuda la TV al terminar la llamada, SOLO si fuimos nosotros quienes
  /// pausamos (si el usuario ya la había pausado a mano, no la reanudamos).
  void resumeAfterCall() {
    if (!_pausedForCall) return;
    // F2: si la llamada termina MIENTRAS reconectamos, no podemos alcanzar la TV
    // ahora. Recordar el intent en un flag SEPARADO (no tocar `_pausedForCall`,
    // que sigue significando "la pausamos") y salir; la reconexión exitosa lo
    // honra. Una reconexión con la llamada aún activa nunca llega aquí, así que
    // no reanuda por error.
    if (_reconnecting) {
      _resumePendingAfterReconnect = true;
      return;
    }
    _pausedForCall = false;
    if (_phase != CastPhase.casting || _sender == null) return;
    _sender!.sendCommand(_v2 ? CmdType.play : CmdType.playPause);
    _tvPlaying = true;
  }

  /// Zap: el móvil (que tiene el catálogo) reenvía un LOAD del canal
  /// siguiente/anterior; la TV cambia de canal sin round-trip de comando.
  Future<void> channelUp() => _zap(1);
  Future<void> channelDown() => _zap(-1);
  Future<void> _zap(int dir) async {
    final q = _queue;
    if (q == null || !isLive) return;
    // No zapear durante la reconexión: `_phase` sigue `casting` pero `_sender`
    // apunta a un socket muerto en pleno backoff → un `_sendLoad` ahora lanzaría
    // (mismo hazard que endurecimos en `castNext`). No-op seguro; el usuario
    // reintenta cuando la sesión estabilice.
    if (_phase != CastPhase.casting || _sender == null || _reconnecting) return;
    final next = _index + dir;
    if (next < 0 || next >= q.length) return;
    if (_v2) return playAt(next);
    _index = next;
    _media = q[next];
    _audioTracks = const [];
    _subtitleTracks = const [];
    notifyListeners();
    try {
      await _sendLoad();
    } catch (_) {
      // El socket cayó justo al enviar: la reconexión reenviará `_media` ya fijado.
    }
  }

  /// Salta MANUALMENTE al siguiente episodio en la TV durante el casting de una
  /// serie (el usuario pulsa "Siguiente episodio" en el móvil, sin esperar a los
  /// créditos). Reutiliza EXACTAMENTE el mismo camino que el auto-avance de fin
  /// de archivo [_onCompleted]: re-servido por LAN para una serie DESCARGADA,
  /// re-LOAD directo para una serie por STREAM. No-op seguro si no hay siguiente,
  /// no se está casteando, o la sesión se está reconectando (socket en backoff).
  Future<void> castNextEpisode() async {
    if (_phase != CastPhase.casting || _sender == null || _reconnecting) return;
    final q = _queue;
    final media = _media;
    if (media == null || q == null || _index + 1 >= q.length) return;
    if (_v2) return playAt(_index + 1);
    final isSeries = media.contentType == 'series' || media.isDownloadedSeries;
    if (!isSeries) return;
    final nextIndex = _index + 1;
    final next = q[nextIndex];
    if (next.isDownloadedSeries && next.localFilePath != null) {
      // Serie descargada: el siguiente episodio es un ARCHIVO local; se re-sirve
      // por la LAN antes de comprometer el avance (igual que el auto-avance).
      await _advanceLocalSeries(nextIndex, next);
    } else {
      // Serie por stream: comprometer el avance y reenviar el LOAD.
      _commitAdvance(nextIndex, next);
      try {
        await _sendLoad();
      } catch (_) {
        // El socket cayó justo al enviar: _reconnect reenviará este `_media` ya
        // actualizado (mismo comportamiento que el zap/auto-avance).
      }
    }
  }

  /// Pide a la TV su lista de pistas actuales (audio/subtítulo).
  void requestTracks() => _sender?.sendCommand(CmdType.getTracks);

  void selectAudio(String id) =>
      _sender?.sendCommand(CmdType.selectAudio, {'id': id});
  void selectSubtitle(String id) =>
      _sender?.sendCommand(CmdType.selectSubtitle, {'id': id});

  /// Salta la reproducción de la TV a [pos] (posición ABSOLUTA). Espeja el patrón
  /// de [setVolume]/[selectAudio]. La TV excluye vivo en su lado (el guard real
  /// vive en el listener 'cast_seek' del PlayerWidget). Compat: un receptor viejo
  /// sin este `case` simplemente lo ignora.
  void seekTo(Duration pos) {
    // No mandar contra un socket muerto en pleno backoff (igual que castNext/
    // castNextEpisode): el comando se perdería en silencio. Tras reconectar, el
    // usuario puede volver a arrastrar.
    if (_reconnecting) return;
    _sender?.sendCommand(CmdType.seek, {'ms': pos.inMilliseconds});
  }

  /// El usuario EMPIEZA a arrastrar el slider de scrub: silencia el eco de
  /// posición de la TV hasta soltar (ver [_draggingPosition]).
  void beginSeekDrag() => _draggingPosition = true;

  /// El usuario ARRASTRA el slider a [pos]: actualización local OPTIMISTA (el
  /// thumb sigue al dedo sin esperar la vuelta de la TV). No manda comando aún.
  void updateSeekDrag(Duration pos) {
    _lastPos = pos.inMilliseconds;
    notifyListeners();
  }

  /// El usuario SUELTA el slider en [pos]: fija la posición local y MANDA el
  /// comando de seek a la TV, reactivando el eco.
  void endSeekDrag(Duration pos) {
    _draggingPosition = false;
    _lastPos = pos.inMilliseconds;
    notifyListeners();
    seekTo(pos);
  }

  /// Fija el volumen de reproducción en la TV (0-100). Actualización local
  /// optimista (el slider reacciona sin esperar la vuelta) inmediata; el
  /// COMANDO a la TV se debounce (ver [_volumeDebounce]) para no inundar la
  /// red durante un arrastre continuo. La TV eco su volumen real en cada
  /// `state` (ver [_onState]).
  void setVolume(double v) {
    _volume = v.clamp(0, 100);
    notifyListeners();
    _volumeDebounce?.cancel();
    _volumeDebounce = Timer(_volumeDebounceDelay, () {
      _sender?.sendCommand(CmdType.setVolume, {'v': _volume.round()});
    });
  }

  /// El usuario EMPIEZA a arrastrar el slider de volumen: silencia el eco de
  /// la TV hasta soltar (ver el doc de [_draggingVolume]).
  void beginVolumeDrag() => _draggingVolume = true;

  /// El usuario SUELTA el slider en [v] (0-100): fija el volumen final YA
  /// (cancela cualquier debounce pendiente y manda el comando de inmediato,
  /// sin esperar los ~180ms) y reactiva el eco de la TV.
  void endVolumeDrag(double v) {
    _draggingVolume = false;
    _volume = v.clamp(0, 100);
    notifyListeners();
    _volumeDebounce?.cancel();
    _sender?.sendCommand(CmdType.setVolume, {'v': _volume.round()});
  }

  /// Nudges the TV's cast volume by [delta] (a hardware VOLUME_UP/DOWN press
  /// while casting maps to +5 / -5). Unlike [setVolume], this sends the command
  /// IMMEDIATELY (cancels the debounce) so each physical press lands crisply,
  /// and pops a brief on-screen indicator of the new TV volume so the user gets
  /// feedback even when the cast control sheet isn't open.
  void nudgeVolume(int delta) {
    _volume = (_volume + delta).clamp(0, 100);
    notifyListeners();
    _volumeDebounce?.cancel();
    _sender?.sendCommand(CmdType.setVolume, {'v': _volume.round()});
    _showVolumeToast(_volume.round());
  }

  // Transient "Volumen TV  N%" indicator shown on a hardware volume nudge.
  // Mounted into the root navigator's Overlay (via appNavigatorKey), so it works
  // even when no cast sheet is open. Single instance: a new nudge refreshes the
  // existing entry instead of stacking. Auto-dismisses after [_toastDuration].
  OverlayEntry? _volumeToast;
  Timer? _volumeToastTimer;
  final ValueNotifier<int> _volumeToastValue = ValueNotifier<int>(0);
  static const _toastDuration = Duration(milliseconds: 1100);

  void _showVolumeToast(int volume) {
    // No navigator (unit tests / not yet mounted) → skip silently.
    final overlay = appNavigatorKey.currentState?.overlay;
    if (overlay == null) return;
    _volumeToastValue.value = volume;
    if (_volumeToast == null) {
      _volumeToast = OverlayEntry(
        builder: (context) => _VolumeToast(value: _volumeToastValue),
      );
      overlay.insert(_volumeToast!);
    }
    _volumeToastTimer?.cancel();
    _volumeToastTimer = Timer(_toastDuration, _removeVolumeToast);
  }

  void _removeVolumeToast() {
    _volumeToastTimer?.cancel();
    _volumeToastTimer = null;
    _volumeToast?.remove();
    _volumeToast = null;
  }

  void _onTracks(Map<String, dynamic> msg) {
    _markTvInbound(); // prueba de socket vivo (resuelve la sonda de resume)
    List<CastTrack> parse(String key) => ((msg[key] as List?) ?? const [])
        .map((e) => CastTrack.fromJson(e as Map<String, dynamic>))
        .toList();
    _audioTracks = parse('audio');
    _subtitleTracks = parse('sub');
    notifyListeners();
  }

  /// La TV reporta su posición de reproducción (MsgType.state). La usamos para
  /// escribir un WatchHistory en el móvil, de modo que lo casteado aparezca en
  /// "continuar viendo". Throttle a ~1 escritura cada 10s.
  void _onState(Map<String, dynamic> msg) {
    _markTvInbound(); // prueba de socket vivo (resuelve la sonda de resume)
    // Ignorar ticks rezagados de OTRO contenido: al auto-avanzar de episodio, un
    // 'state' final del episodio saliente (pos≈dur) podía llegar tras el swap de
    // _media y escribirse bajo el streamId del ENTRANTE (marcándolo ~100% visto).
    final id = msg['id'] as String?;
    if (id != null && _media != null && id != _media!.channelId) {
      if (!_v2 || !_followTo(id)) return;
    }
    if (_v2) _applyV2State(msg);
    // Reenganche confirmado: un `state` de la TV para el contenido actual prueba
    // que la sesión sobrevivió a la caída de socket y la TV SIGUE reproduciéndolo
    // → cancelar la recuperación por re-LOAD (ver [_reconnect]). Debe correr para
    // CUALQUIER `state` (incluso pos<=0), por eso va antes del guard de pos/dur.
    if (_awaitingResync) _cancelResync();
    // FIX-2: estado play/pausa AUTORITATIVO. Cuando la TV manda 'playing' (bool,
    // protocolo nuevo) es la verdad; se procesa ANTES del guard pos/dur porque una
    // pausa puede llegar con la posición congelada. Y LATCH: a partir de aquí se
    // apaga la inferencia por posición para esta sesión (una TV vieja sin el campo
    // sigue infiriendo). No se pisa un pausado-por-llamada (estado interno).
    final authPlaying = msg['playing'];
    if (authPlaying is bool && !_pausedForCall) {
      _tvAuthoritative = true;
      if (_tvPlaying != authPlaying) {
        _tvPlaying = authPlaying;
        if (_lastPos > 0) {
          _emitEvent(
              authPlaying ? CastEventType.resumed : CastEventType.paused);
        }
        notifyListeners();
      }
    }
    // Eco de volumen: la TV manda su volumen real en cada `state`. Campo
    // OPCIONAL (compat. hacia atrás con una TV vieja que no lo envía aún):
    // solo se actualiza si viene y difiere, para no notificar de más. Mientras
    // el usuario ARRASTRA el slider, el eco se IGNORA por completo (ni
    // _volume= ni notifyListeners): un eco en tránsito de un valor anterior no
    // debe pelear con el dedo del usuario. Al soltar, endVolumeDrag ya fijó el
    // valor final y el próximo eco vuelve a sincronizar con normalidad.
    if (!_draggingVolume) {
      final vol = (msg['vol'] as num?)?.toDouble();
      if (vol != null && vol != _volume) {
        _volume = vol.clamp(0, 100);
        notifyListeners();
      }
    }
    final pos = (msg['pos'] as num?)?.toInt() ?? 0;
    final dur = (msg['dur'] as num?)?.toInt() ?? 0;
    if (pos <= 0 || dur <= 0) return;
    // Inferir reproducción/pausa por si la posición AVANZÓ desde el último
    // `state` (`_lastPos` aún tiene el valor previo aquí; se actualiza más abajo).
    // Una posición CONGELADA significa que la TV está pausada: NO forzar
    // _tvPlaying de vuelta a true, o el icono play/pausa volvería a "reproduciendo"
    // ~5s después de que el usuario pausa. Solo una posición que avanza de verdad
    // prueba reproducción. Se omite en pausado-por-llamada para que un eco rezagado
    // no dispare un resume espurio.
    // (Fix autoritativo pleno = que el receptor mande su estado real de
    //  reproducción; hoy manda 'status':'playing' hardcodeado, por eso se infiere.)
    if (!_pausedForCall && !_tvAuthoritative) {
      if (_suppressAdvanceInferenceOnce) {
        // Saltar el primer heartbeat tras un playPause manual (ver campo).
        _suppressAdvanceInferenceOnce = false;
      } else if (pos > _lastPos) {
        // Avance REAL de posición ⇒ reproduciendo. Deliberadamente NO se fuerza a
        // false en posición congelada: un buffering transitorio la congela y eso
        // haría parpadear el icono a "pausa". El estado óptimista de playPause se
        // mantiene entre heartbeats; solo un avance real lo confirma a true.
        _tvPlaying = true;
      }
    }
    // La duración siempre se toma (habilita el slider de scrub). La posición se
    // ignora mientras el usuario arrastra el slider (igual que el eco de volumen):
    // un eco en tránsito no debe pelear con el dedo. Notifica para que el slider
    // de scrub refleje el avance de la TV (barato: el `state` llega ~cada 5s).
    _lastDur = dur;
    if (!_startedEmitted) {
      _startedEmitted = true;
      if (!_v2) _playId = 'v1-${DateTime.now().microsecondsSinceEpoch}';
      _emitEvent(CastEventType.started, posMs: pos);
    }
    if (!_draggingPosition) {
      _lastPos = pos;
      notifyListeners();
    }
    final now = DateTime.now();
    final last = _lastHistoryWrite;
    if (last != null && now.difference(last) < const Duration(seconds: 10)) {
      return;
    }
    _lastHistoryWrite = now;
    // Del historial pasaría a Trakt en la siguiente sincronización.
    if (!_tvPrivate) _writeHistory(pos, dur);
    _emitEvent(CastEventType.progress);
  }

  /// Persiste un WatchHistory con la posición/duración conocidas del cast.
  /// Nunca deja que un fallo de BD rompa el casting.
  Future<void> _writeHistory(int posMs, int durMs,
      {CastMedia? of, DateTime? at}) async {
    final media = of ?? _media;
    if (media == null) return;
    // Un archivo local no tiene ancla de catálogo (playlistId '') y su id puede
    // colisionar con la PK {playlist, streamId} del historial real de OTRO
    // contenido (insertOnConflictUpdate lo pisaría, degradando serie→vod). No
    // registramos historial para casts de archivo local.
    if (media.contentType == 'file') return;
    final contentType = switch (media.contentType) {
      'series' => ContentType.series,
      'vod' => ContentType.vod,
      _ => ContentType.liveStream,
    };
    final playlistId = media.playlistId.isNotEmpty
        ? media.playlistId
        : (AppState.currentPlaylist?.id ?? '');
    // streamId = la MISMA clave que usa el reproductor normal (evita duplicar
    // filas de "continuar viendo", sobre todo en M3U donde channelId es la URL).
    final streamId = media.historyId.isNotEmpty ? media.historyId : media.channelId;
    if (playlistId.isEmpty || streamId.isEmpty) return;
    try {
      final service = WatchHistoryService();
      // Avance-solo: la TV arranca en la posición de resume que le envió el móvil
      // en el LOAD (o 0 si no había), así que el reporte refleja el progreso real.
      // Si ya había una posición MAYOR para este título, NO la reducimos — casear
      // un título a medias no debe resetear su "continuar viendo".
      final existing = await service.getWatchHistory(playlistId, streamId);
      final existingMs = existing?.watchDuration?.inMilliseconds ?? 0;
      if (existingMs > posMs) return;
      await service.saveWatchHistory(
        WatchHistory(
          playlistId: playlistId,
          contentType: contentType,
          streamId: streamId,
          seriesId: media.seriesId,
          watchDuration: Duration(milliseconds: posMs),
          totalDuration: Duration(milliseconds: durMs),
          lastWatched: at ?? DateTime.now(),
          imagePath: media.imagePath,
          title: media.title,
        ),
      );
      // "Continuar viendo" del móvil se refresca con lo casteado a la TV.
      EventBus().emit('history_changed', null);
    } catch (_) {/* una escritura de historial nunca rompe el casting */}
  }

  /// El id de la playlist REAL activa del móvil para el sync de historial, o ''
  /// si no hay una utilizable. Nunca la sintética `__cast__` (esa es de la TV).
  String get _activeSyncPlaylistId {
    final id = AppState.currentPlaylist?.id ?? '';
    // Nunca la sintética `__cast__` ni sus particiones `__cast__:<deviceId>`
    // (esas son de la TV): el móvil sincroniza SIEMPRE su playlist REAL activa.
    return (id.isEmpty || id.startsWith(_kCastPlaylistId)) ? '' : id;
  }

  /// Feature H (fase 5) — envía a la TV los deltas de "continuar viendo" de la
  /// playlist activa (una vez por conexión/reconexión). La TV los mezcla en
  /// `__cast__` y responde con los suyos (ver [_onHistorySync]). Best-effort:
  /// un fallo de BD o de red NUNCA debe romper el casting. Con el mismo filtro
  /// que la TV: lo oculto, bloqueado o de adultos no sale (ver [historyToShare]).
  Future<void> _syncHistory() async {
    final sender = _sender;
    final playlistId = _activeSyncPlaylistId;
    if (sender == null || playlistId.isEmpty) return;
    try {
      final items = await historyToShare(WatchHistoryService(), playlistId)
          .timeout(const Duration(seconds: 4), onTimeout: () => const []);
      sender.sendHistorySync(items);
    } catch (_) {/* sin BD (tests) o socket caído: no romper el casting */}
  }

  /// Feature H (fase 5) — la TV respondió con sus deltas de `__cast__`. Los
  /// mezclamos en la playlist REAL activa del móvil (misma regla que la TV, por
  /// `streamId`) para que el progreso hecho en la TV (incl. standalone) aparezca
  /// en "continuar viendo" del teléfono. NO respondemos (evita el ping-pong).
  Future<void> _onHistorySync(List<HistorySyncItem> items) async {
    _markTvInbound(); // prueba de socket vivo (resuelve la sonda de resume)
    if (items.isEmpty) return;
    final playlistId = _activeSyncPlaylistId;
    if (playlistId.isEmpty) return;
    try {
      final n = await receiveHistory(WatchHistoryService(), playlistId, items);
      if (n > 0) EventBus().emit('history_changed', null);
    } catch (_) {/* una escritura de historial nunca rompe el casting */}
  }

  /// Termina el casting y vuelve a idle (la TV libera el stream).
  Future<void> stopCasting() async {
    // Escritura final: si tenemos una última posición conocida, persistirla
    // (así un título casi terminado se registra con su progreso real).
    if (_lastPos > 0 && _lastDur > 0) {
      if (!_tvPrivate) await _writeHistory(_lastPos, _lastDur);
      if (!_v2 && _media != null) _emitEvent(CastEventType.stopped);
    }
    DrivePlayback.endCast();
    final sender = _sender;
    // Sin sesión de reproducción (modo Mando) no hay nada que detener en la TV.
    if (_phase != CastPhase.connected) sender?.sendCommand(CmdType.stop);
    // Pasar a idle YA: la UI (mini-control) refleja el stop al instante, sin
    // esperar al teardown del socket. El _sender se conserva en una local para
    // cerrarlo en segundo plano tras dejar salir el frame 'stop'.
    _sender = null;
    _localUrl = null;
    _localFilePath = null;
    _device = null;
    _media = null;
    _devices = const [];
    _wrongPin = false;
    _pin = null;
    _reconnecting = false;
    _queue = null;
    _index = 0;
    _audioTracks = const [];
    _subtitleTracks = const [];
    _lastHistoryWrite = null;
    _lastPos = 0;
    _lastDur = 0;
    // F2: fin de sesión → descartar pausa-por-llamada y el resume diferido (caso
    // c: la reconexión se agotó y terminamos; no hay TV que reanudar).
    _pausedForCall = false;
    _resumePendingAfterReconnect = false;
    _cancelResync();
    _resetV2();
    // Fin de sesión: invalida cualquier sonda de liveness en vuelo, para que un
    // stop seguido de un nuevo cast dentro de la ventana no herede la sonda vieja.
    _sessionGen++;
    _cancelLivenessProbe();
    _lastTvInboundAt = null;
    _set(CastPhase.idle);
    await _fileServer?.stop();
    // Teardown del socket en segundo plano: dar un instante a que el frame
    // 'stop' salga ANTES de cerrar (cerrar de inmediato podía descartarlo y
    // dejar la TV reproduciendo mientras el móvil ya está en idle).
    if (sender != null) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      await sender.close();
    }
  }

  // ── Protocolo v2: la TV es la dueña de la cola ────────────────────────────
  // Todo lo de aquí solo actúa contra una TV que se anunció v2; con una v1 el
  // controlador se comporta como siempre.

  /// La TV de esta sesión habla v2. Se conserva durante la reconexión, cuando
  /// aún no hay saludo nuevo.
  bool _v2 = false;
  bool get isV2 => _v2;
  Set<String> _caps = const {};
  bool can(String cap) => _v2 && _caps.contains(cap);

  /// La cola completa vive en [_queue]; la TV tiene el tramo que empieza en
  /// [_winStart] y mide [_winLength]. El resto se le añade al acercarse al final.
  int _winStart = 0;
  int _winLength = 0;

  /// Último LOAD enviado que la TV aún no confirmó: mientras tanto se ignora el
  /// estado del contenido anterior.
  String? _loadingId;

  bool _connectionLost = false;

  /// Se agotaron los reintentos; la TV sigue por su cuenta.
  bool get connectionLost => _connectionLost;
  bool get isReconnecting => _reconnecting;

  bool _buffering = false;
  bool get isBuffering => _buffering;
  int _bufferedMs = 0;
  int get bufferedMs => _bufferedMs;
  double _rate = 1;
  double get rate => _rate;
  int _subDelayMs = 0;
  int get subtitleDelayMs => _subDelayMs;
  int _audioDelayMs = 0;
  int get audioDelayMs => _audioDelayMs;
  bool _autoNext = true;
  bool get autoNext => _autoNext;

  /// Código [CastErrorCode] si la TV no puede reproducir lo actual.
  String? _tvError;
  String? get tvError => _tvError;

  /// Visionado en curso y si lo registra la TV en Trakt (lo decide ella).
  String _playId = '';
  bool _tvReports = false;

  /// La TV pide que lo que suena no se registre.
  bool _tvPrivate = false;

  bool _asking = false;

  /// La TV está en pausa preguntando «¿Sigues ahí?».
  bool get isAsking => _asking && isCasting;

  /// Contesta por la TV. false = detener.
  void answerStillThere(bool goOn) {
    if (!isAsking) return;
    _asking = false;
    notifyListeners();
    _sender?.sendCommand(CmdType.stillThere, {'on': goOn});
  }

  CastMedia? _otherVersion;
  final Set<String> _triedVersions = {};

  /// El mismo título con otro enlace, si lo actual falló y lo hay.
  CastMedia? get otherVersion => _tvError == null ? null : _otherVersion;

  Future<void> _lookForVersion() async {
    final media = _media;
    if (media == null || _localUrl != null) return;
    CastMedia? found;
    try {
      found = await findOtherVersion(
        getIt<AppDatabase>(),
        media,
        playlistId: _playlistIdOf(media),
        tried: _triedVersions,
        startPositionMs: _lastPos,
      ).timeout(const Duration(seconds: 4), onTimeout: () => null);
    } catch (_) {/* sin BD: no se ofrece */}
    if (_media?.channelId != media.channelId || found == null) return;
    _otherVersion = found;
    notifyListeners();
  }

  Future<void> tryOtherVersion() async {
    final next = otherVersion, media = _media;
    if (next == null || media == null) return;
    _triedVersions.add(media.channelId);
    _otherVersion = null;
    // Un episodio llega con la cola de SU serie: la arma el envío.
    await castNext(next);
  }

  bool _volumeKeys = true;
  bool _startedEmitted = false;
  final Set<String> _seenEnds = {};
  Set<String> _trustedIds = const {};

  final _messages = StreamController<CastMessage>.broadcast();
  Stream<CastMessage> get messages => _messages.stream;

  List<CastMedia> get queue => List.unmodifiable(_queue ?? const []);
  int get queueIndex => _index;
  bool get hasQueue => (_queue?.length ?? 0) > 1;

  /// Hay anterior. Con una TV v2 «anterior» en el primero reinicia el elemento.
  bool get canCastPrevious =>
      _phase == CastPhase.casting &&
      !_reconnecting &&
      !_connectionLost &&
      !isLive &&
      (_v2 || (_isSeriesCast && _index > 0 && hasQueue));

  /// Lo que suena sale de este teléfono: si se apaga, se corta.
  bool get isSendingLocalFile => _localUrl != null;

  bool isTrusted(CastDevice d) =>
      d.tvId.isNotEmpty && _trustedIds.contains(d.tvId);

  void _resetV2() {
    _v2 = false;
    _caps = const {};
    _winStart = 0;
    _winLength = 0;
    _resumeAtMs = 0;
    _loadingId = null;
    _lostTimer?.cancel();
    _connectionLost = false;
    _playId = '';
    _tvReports = false;
    _tvPrivate = false;
    _asking = false;
    _otherVersion = null;
    _buffering = false;
    _bufferedMs = 0;
    _rate = 1;
    _subDelayMs = 0;
    _audioDelayMs = 0;
    _tvError = null;
    _startedEmitted = false;
  }

  /// La TV está pidiendo su PIN para lo enviado, y espera hasta entonces.
  DateTime? get tvPinUntil => _tvPinUntil;
  DateTime? _tvPinUntil;

  void _onLoadRefusal(({String code, int ttl}) r) {
    if (r.ttl > 0 && r.code == CastErrorCode.parental) {
      _tvPinUntil = DateTime.now().add(Duration(seconds: r.ttl));
      notifyListeners();
      return;
    }
    _tvPinUntil = null;
    // Lo que se intentaba ya no va a llegar: se vuelve a seguir lo que la TV
    // diga que suena (si sonaba algo nuestro, sigue sonando).
    _loadingId = null;
    _say(switch (r.code) {
      CastErrorCode.parental => CastMessageKind.refusedParental,
      CastErrorCode.locked => CastMessageKind.refusedLocked,
      CastErrorCode.busy => CastMessageKind.refusedBusy,
      _ => CastMessageKind.notSent,
    });
    notifyListeners();
  }

  void _say(CastMessageKind kind, {String by = ''}) {
    if (!_messages.isClosed) {
      _messages.add(CastMessage(kind, device: _device?.name ?? '', by: by));
    }
  }

  Future<void> _loadPrefs() async {
    try {
      _volumeKeys = await UserPreferences.getCastVolumeKeys();
      _autoNext = await UserPreferences.getCastAutoNext();
    } catch (_) {/* sin preferencias: los valores por defecto */}
  }

  PhoneSenderService _wire(PhoneSenderService s) {
    s
      ..onDisconnected = _onDisconnected
      ..onEnded = _onEnded
      ..onCompleted = _onCompleted
      ..onSuperseded = _onSuperseded;
    s.onTracks.listen(_onTracks);
    s.onState.listen(_onState);
    s.onLoadRefusal.listen(_onLoadRefusal);
    s.onHistorySync.listen(_onHistorySync);
    s.onItem.listen(_onItem);
    s.onQueue.listen(_onQueue);
    s.onItemEnd.listen((e) => _onItemEnd(s, e));
    s.onConfigResult.listen((m) => _say(wireBool(m['ok'])
        ? CastMessageKind.configAccepted
        : CastMessageKind.configRejected));
    s.onRemoteBusy.listen((_) => _say(CastMessageKind.answerOnTv));
    return s;
  }

  Future<CastHello?> _hello() async {
    try {
      final playlist = AppState.currentPlaylist;
      return CastHello(
        name: await CastDeviceName.model(),
        deviceId: await UserPreferences.getCastDeviceId(),
        trakt: CastTrakt.connected,
        source: castSourceKey(url: playlist?.url, username: playlist?.username),
      );
    } catch (_) {
      return null; // sin identidad no hay v2: la sesión será v1
    }
  }

  // ── TV conocidas ──────────────────────────────────────────────────────────

  Future<List<TrustedTv>> _trustedTvs() async {
    try {
      return await _trust.all();
    } catch (_) {
      return const [];
    }
  }

  Future<CastDevice?> _lastTv() async {
    try {
      final raw = await UserPreferences.getCastLastTv();
      if (raw == null) return null;
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return CastDevice(
        name: wireString(j['name']),
        host: wireString(j['host']),
        port: wireInt(j['port']),
        secure: wireBool(j['secure'], true),
        tvId: wireString(j['id']),
        otherHosts: [
          if (j['hosts'] case final List<dynamic> hosts)
            for (final h in hosts.whereType<String>()) h
        ],
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _rememberTv() async {
    final d = _device, id = _sender?.tvId ?? '';
    if (d == null || id.isEmpty) return;
    try {
      await UserPreferences.setCastLastTv(jsonEncode({
        'id': id,
        'name': d.name,
        'host': d.host,
        'hosts': d.otherHosts,
        'port': d.port,
        'secure': d.secure,
      }));
    } catch (_) {/* solo es un atajo */}
  }

  Future<void> _markSession(bool active) async {
    try {
      await UserPreferences.setCastActiveSince(
          active ? DateTime.now().millisecondsSinceEpoch : null);
    } catch (_) {/* sin preferencias: no se podrá retomar tras un cierre */}
  }

  /// Conecta a la dirección que muestra la TV en Ajustes («192.168.1.50» o
  /// «192.168.1.50:41000»). false si no es una dirección.
  bool connectToAddress(String text) {
    final uri = Uri.tryParse('tcp://${text.trim()}');
    if (uri == null || uri.host.isEmpty || uri.path.isNotEmpty) return false;
    if (!RegExp(r'^[\w.-]+$').hasMatch(uri.host)) return false;
    unawaited(connectTo(CastDevice(
      name: uri.host,
      host: uri.host,
      port: uri.hasPort ? uri.port : kCastDefaultPort,
    )));
    return true;
  }

  /// Vuelve a la lista de TVs para enviar lo mismo a otra.
  Future<void> chooseAnotherTv() async {
    final media = _media, queue = _queue, index = _index;
    final pos = _lastPos, local = _localUrl, path = _localFilePath;
    if (media == null) return;
    if (local == null) {
      await stopCasting();
    } else {
      // El servidor de archivos se vuelve a levantar para la nueva TV.
      await stopCasting();
      await castLocalFile(
          filePath: path!,
          contentId: media.channelId,
          title: media.title,
          ext: media.ext,
          imagePath: media.imagePath,
          queue: queue,
          index: index);
      return;
    }
    _media = media;
    _queue = queue;
    _index = index;
    _resumeAtMs = pos;
    _superseded = false;
    await _loadPrefs();
    await _findAndConnect(ask: true);
  }

  int _resumeAtMs = 0;

  /// Empareja sin enviar nada, para el modo Mando o la configuración.
  Future<void> connectOnly() async {
    if (_phase == CastPhase.connected || _phase == CastPhase.casting) return;
    _media = null;
    _queue = null;
    _index = 0;
    _superseded = false;
    _wrongPin = false;
    _sessionGen++;
    _resetV2();
    if (await ConnectivityHelper.isCellularOnly()) {
      _set(CastPhase.error, error: 'no_wifi');
      return;
    }
    await _findAndConnect();
  }

  // ── LOAD con cola ─────────────────────────────────────────────────────────

  Future<bool> _sendQueueLoad(CastMedia media, {int? resumeOverrideMs}) async {
    final sender = _sender;
    if (sender == null) return false;
    final local = _localUrl != null;
    final playlist = AppState.currentPlaylist;
    if (playlist == null && !local) return false;
    if (!local) await _completeSeriesQueue(media);

    final all = _queue ?? [media];
    final at = all.indexWhere((m) => m.channelId == media.channelId);
    final index = at < 0 ? 0 : at;
    final source = at < 0 ? [media] : all;
    // Algo por detrás para «anterior» y el resto por delante.
    final start = source.length <= kCastMaxQueue
        ? 0
        : (index - 40).clamp(0, source.length - 1);
    final window = source.skip(start).take(kCastMaxQueue).toList();
    final items = await _queueItems(window, playlist);
    if (!identical(sender, _sender)) return false; // se detuvo mientras tanto

    final forced = resumeOverrideMs ?? (_resumeAtMs > 0 ? _resumeAtMs : null);
    _resumeAtMs = 0;
    final (pos, age) = await _startPoint(media, forced);
    final standalonePid = await _resolveStandalonePid(media, isLocal: local);
    var deviceId = '', audio = '', sub = '';
    try {
      deviceId = await UserPreferences.getCastDeviceId();
      audio = await UserPreferences.getAudioTrack();
      sub = await UserPreferences.getSubtitleTrack();
    } catch (_) {/* sin preferencias: decide la TV */}
    String lang(String v) => v == 'auto' ? '' : v;

    final m3u = playlist?.type == PlaylistType.m3u;
    if (_queue != null) _index = index;
    _winStart = start;
    _winLength = window.length;
    _loadingId = media.channelId;
    _buffering = true;
    _tvError = null;
    _startedEmitted = false;
    await sender.sendQueueLoad(CastLoadSpec(
      contentType: media.contentType,
      url: local || m3u ? '' : (playlist?.url ?? ''),
      username: local || m3u ? '' : (playlist?.username ?? ''),
      password: local || m3u ? '' : (playlist?.password ?? ''),
      queue: items,
      index: index - start,
      title: media.title,
      meta: media.meta,
      startPositionMs: pos,
      positionAgeMs: age,
      autoNext: _autoNext,
      audioLang: lang(audio),
      subtitleLang: lang(sub),
      standalone: standalonePid != null,
      providerId: standalonePid ?? '',
      deviceId: deviceId,
      seriesId: media.seriesId ?? '',
      source: local
          ? ''
          : castSourceKey(url: playlist?.url, username: playlist?.username),
    ));
    notifyListeners();
    return true;
  }

  Future<List<CastQueueItem>> _queueItems(
      List<CastMedia> medias, Playlist? playlist) async {
    final m3u = playlist?.type == PlaylistType.m3u;
    final out = <CastQueueItem>[];
    for (final m in medias) {
      var url = m.url;
      final path = m.localFilePath;
      if (path != null) {
        try {
          url = await (_fileServer ??= LocalFileServer()).addFile(path);
        } catch (_) {
          continue; // borrado entretanto: se queda fuera de la cola
        }
      } else if (_localUrl != null) {
        url = _localUrl!;
      } else if (m3u) {
        url = await _directUrl(m, playlist!.id);
      }
      out.add(CastQueueItem(
        id: m.channelId,
        historyId: m.historyId,
        title: m.title,
        seriesTitle: m.seriesTitle,
        ext: m.ext,
        season: m.season,
        episode: m.episode,
        durationMs: m.durationMs,
        image: m.imagePath,
        url: url,
      ));
    }
    return out;
  }

  /// URL de un elemento M3U: la que traiga, su id si ya es una URL, o la de la
  /// base de datos.
  Future<String> _directUrl(CastMedia m, String playlistId) async {
    final url = await _catalogueUrl(m, playlistId);
    // Un vídeo de Drive suena aquí en 127.0.0.1, o es solo su nombre en el
    // catálogo: la TV necesita otra dirección.
    final shared = await DrivePlayback.castUrlFor(url);
    if (shared != null) return shared;
    // Vacía o de 127.0.0.1 no le sirve a la TV: mejor decirlo que enviarla.
    if (DrivePlayback.isPrivate(url) ||
        (playlistId == DriveLink.playlistId &&
            (url.isEmpty || Uri.tryParse(url)?.host == '127.0.0.1'))) {
      throw _NoTvAddress(noNetwork: await DrivePlayback.lanIp() == null);
    }
    return url;
  }

  Future<String> _catalogueUrl(CastMedia m, String playlistId) async {
    final own = m.url.isNotEmpty
        ? m.url
        : (m.channelId.startsWith('http') ? m.channelId : '');
    if (own.isNotEmpty) return own;
    for (final it in AppState.m3uItems ?? const <M3uItem>[]) {
      if (it.id == m.channelId) return it.url;
    }
    try {
      final row = await getIt<AppDatabase>()
          .getM3uItemsByIdAndPlaylist(playlistId, m.channelId)
          .timeout(const Duration(seconds: 4));
      return row?.url ?? '';
    } catch (_) {
      return '';
    }
  }

  /// Desde dónde y con qué antigüedad (ms) arrancar.
  Future<(int, int)> _startPoint(CastMedia media, int? forced) async {
    if (media.contentType == 'live') return (0, -1);
    if (forced != null && forced > 0) return (forced, 0);
    if (media.startPositionMs > 0) return (media.startPositionMs, 0);
    if (media.contentType == 'file') return (0, -1);
    final h = await _historyOf(media);
    if (h == null) return (0, -1);
    final age = DateTime.now().difference(h.lastWatched).inMilliseconds;
    return (_resumable(h), age < 0 ? 0 : age);
  }

  Future<WatchHistory?> _historyOf(CastMedia media) async {
    final playlistId = _playlistIdOf(media);
    final streamId =
        media.historyId.isNotEmpty ? media.historyId : media.channelId;
    if (playlistId.isEmpty || streamId.isEmpty) return null;
    try {
      return await WatchHistoryService()
          .getWatchHistory(playlistId, streamId)
          .timeout(const Duration(seconds: 4), onTimeout: () => null);
    } catch (_) {
      return null;
    }
  }

  static String _playlistIdOf(CastMedia media) => media.playlistId.isNotEmpty
      ? media.playlistId
      : (AppState.currentPlaylist?.id ?? '');

  /// Posición para reanudar. Algo ya visto entero vuelve a empezar: arrancar a
  /// segundos del final lo daría por terminado al instante.
  static int _resumable(WatchHistory? h) => resumeStartMs(
        h?.watchDuration?.inMilliseconds ?? 0,
        h?.totalDuration?.inMilliseconds ?? 0,
      );

  /// Un episodio viaja siempre con su serie: el resto de la temporada y las
  /// siguientes, aunque quien lo envió no pasara la cola o pasara una parte.
  Future<void> _completeSeriesQueue(CastMedia media) async {
    if (media.contentType != 'series' || media.localFilePath != null) return;
    final playlistId = _playlistIdOf(media);
    if (playlistId.isEmpty) return;
    try {
      final db = getIt<AppDatabase>();
      const limit = Duration(seconds: 4);
      final seriesId = media.seriesId ??
          (await db.findEpisodesById(media.channelId, playlistId).timeout(limit))
              ?.seriesId;
      if (seriesId == null) return;
      final eps =
          await db.getEpisodesBySeriesId(seriesId, playlistId).timeout(limit);
      final at = eps.indexWhere((e) => e.episodeId == media.channelId);
      final q = _queue;
      if (at < 0) return;
      // Una cola con cosas ajenas a la serie la armó el usuario: se respeta.
      final ids = {for (final e in eps) e.episodeId};
      if (q != null && q.any((m) => !ids.contains(m.channelId))) return;
      final previous = {for (final m in q ?? const <CastMedia>[]) m.channelId: m};
      _queue = [
        for (final e in eps)
          CastMedia(
            channelId: e.episodeId,
            contentType: 'series',
            title: previous[e.episodeId]?.title ?? e.title,
            ext: e.containerExtension ?? '',
            imagePath: (e.movieImage ?? '').isNotEmpty
                ? e.movieImage!
                : media.imagePath,
            playlistId: playlistId,
            seriesId: seriesId,
            historyId: e.episodeId,
            meta: media.meta,
            season: e.season,
            episode: e.episodeNum,
            seriesTitle: media.seriesTitle.isNotEmpty
                ? media.seriesTitle
                : (media.meta?.title ?? ''),
            durationMs: (e.durationSecs ?? 0) * 1000,
          )
      ];
      _index = at;
      _media = _queue![at];
    } catch (_) {/* sin BD: se envía lo que haya */}
  }

  // ── Lo que cuenta la TV ───────────────────────────────────────────────────

  void _applyV2State(Map<String, dynamic> msg) {
    final s = CastReceiverState.fromJson(msg);
    if (s.itemId == _loadingId) {
      _loadingId = null;
      _tvPinUntil = null; // ya suena: el PIN se dio
    }
    if (s.caps != null) _caps = s.caps!;
    final changed = s.buffering != _buffering ||
        s.rate != _rate ||
        s.subDelayMs != _subDelayMs ||
        s.audioDelayMs != _audioDelayMs ||
        s.autoNext != _autoNext ||
        s.asking != _asking ||
        s.errorCode != _tvError;
    final failed = s.errorCode != null && _tvError == null;
    _buffering = s.buffering;
    _bufferedMs = s.bufferedMs;
    _rate = s.rate;
    _subDelayMs = s.subDelayMs;
    _audioDelayMs = s.audioDelayMs;
    _autoNext = s.autoNext;
    _tvError = s.errorCode;
    _playId = s.playId;
    _tvReports = s.tvReports;
    _tvPrivate = s.private;
    _asking = s.asking;
    if (failed) {
      _otherVersion = null;
      unawaited(_lookForVersion());
    }
    if (changed) notifyListeners();
  }

  /// La TV está en otro elemento de la cola: seguirla. false si es un tic del
  /// contenido anterior a un LOAD nuestro, o algo que no conocemos.
  bool _followTo(String id) {
    if (_loadingId != null) return false;
    final i = _queue?.indexWhere((m) => m.channelId == id) ?? -1;
    if (i < 0) {
      _sender?.sendCommand(CmdType.getQueue);
      return false;
    }
    _enterItem(i, _queue![i]);
    return true;
  }

  void _enterItem(int i, CastMedia media) {
    _index = i;
    _media = media;
    _audioTracks = const [];
    _subtitleTracks = const [];
    _lastPos = 0;
    _lastDur = 0;
    _lastHistoryWrite = null;
    _tvError = null;
    _startedEmitted = false;
    notifyListeners();
    unawaited(_appendTail());
  }

  void _onItem(Map<String, dynamic> msg) {
    _markTvInbound();
    if (!_v2 || _phase != CastPhase.casting) return;
    final it = CastQueueItem.fromJson(msg);
    if (_loadingId != null && it.id != _loadingId) return;
    _loadingId = null;
    if (it.id == _media?.channelId && (_media?.title.isNotEmpty ?? false)) {
      unawaited(_appendTail());
      return;
    }
    final i = _queue?.indexWhere((m) => m.channelId == it.id) ?? -1;
    if (i >= 0) {
      _enterItem(i, _queue![i]);
      return;
    }
    final sid = wireString(msg['sid']);
    _enterItem(
        0,
        CastMedia.fromQueueItem(it,
            contentType: wireString(msg['ct']),
            seriesId: sid.isEmpty ? null : sid));
    _sender?.sendCommand(CmdType.getQueue);
  }

  /// La cola de la TV cambió (o la pedimos al retomar una sesión).
  void _onQueue(Map<String, dynamic> msg) {
    _markTvInbound();
    if (!_v2 || _phase != CastPhase.casting) return;
    final items = parseCastQueue(msg['items'], max: kCastMaxQueueTotal);
    if (items.isEmpty) return;
    final old = _queue ?? const <CastMedia>[];
    final known = {for (final m in old) m.channelId: m};
    final window = [
      for (final it in items)
        known[it.id] ??
            CastMedia.fromQueueItem(it,
                contentType: _media?.contentType ?? 'vod',
                seriesId: _media?.seriesId,
                meta: _media?.meta)
    ];
    // Lo que aún no se le había enviado va detrás.
    final sent = _winStart + _winLength;
    final tail = sent < old.length ? old.sublist(sent) : const <CastMedia>[];
    final head = old.take(_winStart).toList();
    final ids = {for (final m in window) m.channelId};
    _queue = [
      ...head,
      ...window,
      ...tail.where((m) => !ids.contains(m.channelId)),
    ];
    _winLength = window.length;
    final i = _queue!.indexWhere((m) => m.channelId == _media?.channelId);
    if (i >= 0) {
      _index = i;
      // Al retomar una sesión solo se conocía el id de lo que suena.
      if (_media!.title.isEmpty) _media = _queue![i];
    }
    notifyListeners();
  }

  /// Cerca del final de lo que tiene la TV, se le añade el tramo siguiente.
  Future<void> _appendTail() async {
    final q = _queue, sender = _sender;
    if (!_v2 || q == null || sender == null || _reconnecting) return;
    final sent = _winStart + _winLength;
    if (sent >= q.length || _index < sent - 2) return;
    final part = q.skip(sent).take(kCastMaxQueue).toList();
    _winLength += part.length;
    try {
      await sender.sendQueueItems(CmdType.queueAppend,
          await _queueItems(part, AppState.currentPlaylist));
    } catch (_) {
      _winLength -= part.length; // socket caído: se reintenta en el siguiente
    }
  }

  /// Cierre de un elemento en la TV, quizá de hace rato: escribe el historial
  /// que este móvil no pudo ver y lo cuenta una sola vez.
  void _onItemEnd(PhoneSenderService from, CastItemEnd e) {
    _markTvInbound();
    from.ackItemEnd(e.key);
    if (e.key.isEmpty || !_seenEnds.add(e.key)) return;
    final at = DateTime.now().subtract(Duration(milliseconds: e.agoMs));
    CastMedia? media;
    for (final m in _queue ?? const <CastMedia>[]) {
      if (m.channelId == e.item.id) media = m;
    }
    media ??= CastMedia.fromQueueItem(e.item,
        contentType: e.contentType,
        seriesId: e.seriesId.isEmpty ? null : e.seriesId);
    if (!e.private) {
      unawaited(_writeHistory(e.posMs, e.durMs, of: media, at: at));
    }
    CastEvents.emit(CastPlaybackEvent(
      type: e.partial
          ? CastEventType.paused
          : e.completed
              ? CastEventType.completed
              : CastEventType.stopped,
      playId: e.playId,
      role: CastRole.phone,
      reportsToTrakt: !e.tvReports,
      private: e.private,
      item: e.item,
      contentType: e.contentType,
      seriesId: e.seriesId,
      playlistId: _playlistIdOf(media),
      tmdbId: media.meta?.tmdbId,
      year: media.meta?.year,
      posMs: e.posMs,
      durMs: e.durMs,
      watchedAt: at,
    ));
  }

  /// Evento de lo que se está viendo, desde el lado del teléfono.
  void _emitEvent(CastEventType type, {int? posMs}) {
    final m = _media;
    if (m == null) return;
    CastEvents.emit(CastPlaybackEvent(
      type: type,
      playId: _playId,
      role: CastRole.phone,
      reportsToTrakt: !_tvReports,
      private: _tvPrivate,
      item: CastQueueItem(
        id: m.channelId,
        historyId: m.historyId,
        title: m.title,
        seriesTitle: m.seriesTitle,
        season: m.season,
        episode: m.episode,
        image: m.imagePath,
      ),
      contentType: m.contentType,
      seriesId: m.seriesId ?? '',
      playlistId: _playlistIdOf(m),
      tmdbId: m.meta?.tmdbId,
      year: m.meta?.year,
      posMs: posMs ?? _lastPos,
      durMs: _lastDur,
      watchedAt: DateTime.now(),
    ));
  }

  // ── Reconexión y retomar ──────────────────────────────────────────────────

  /// El canal volvió: si la TV sigue con nuestra sesión ya nos está mandando el
  /// estado; si no, se terminó sin nosotros y hay que salir del modo casting.
  Future<void> _resumeV2() async {
    final sender = _sender, gen = _sessionGen;
    if (_resumePendingAfterReconnect) {
      _resumePendingAfterReconnect = false;
      resumeAfterCall();
    }
    notifyListeners();
    final ours = sender?.peerHello?.session != null &&
        sender!.peerHello!.session!.ownerDeviceId ==
            sender.localHello?.deviceId;
    if (ours) {
      _cancelResync();
      unawaited(_syncHistory());
      return;
    }
    await _syncHistory();
    // Margen para recibir los cierres pendientes antes de colgar.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (gen != _sessionGen || !identical(sender, _sender)) return;
    await _teardownSilently();
  }

  void retryConnection() {
    if (!_connectionLost || _reconnecting) return;
    unawaited(_reconnect());
  }

  /// Deja el control sin parar la TV.
  Future<void> disconnect() => _teardownSilently();

  /// Si al conectar resulta que la TV reproduce algo que envió este móvil, pasa
  /// a controlarlo.
  bool _adoptSession() {
    final s = _sender, session = s?.peerHello?.session;
    if (s == null || session == null) return false;
    if (session.ownerDeviceId.isEmpty ||
        session.ownerDeviceId != s.localHello?.deviceId) {
      return false;
    }
    _media = CastMedia(
        channelId: session.itemId, contentType: session.contentType, title: '');
    _queue = null;
    _index = 0;
    _loadingId = null;
    _set(CastPhase.casting);
    s
      ..sendCommand(CmdType.getQueue)
      ..sendCommand(CmdType.getState)
      ..sendCommand(CmdType.getTracks);
    unawaited(_syncHistory());
    return true;
  }

  /// Al abrir la app: si quedó una sesión sin cerrar (el sistema mató el
  /// proceso), vuelve a engancharse a la TV en silencio.
  Future<void> reattach() async {
    if (_phase != CastPhase.idle) return;
    try {
      final since = await UserPreferences.getCastActiveSince();
      if (since == null) return;
      final age = DateTime.now().millisecondsSinceEpoch - since;
      final tv = await _lastTv();
      final token = tv == null ? null : await _trust.tokenFor(tv.tvId);
      if (tv == null || token == null || age > 12 * 3600 * 1000) {
        await _markSession(false);
        return;
      }
      final gen = _sessionGen;
      final hello = await _hello();
      Future<(PhoneSenderService, CastDevice, bool)?> reach(
          CastDevice? tv) async {
        if (tv == null) return null;
        final sender = _wire(_senderFactory())..localHello = hello;
        try {
          final at = await _open(sender, tv, const Duration(seconds: 3));
          if (sender.tvId == tv.tvId) {
            return (sender, at, await sender.resume(token));
          }
        } catch (_) {/* no está ahí */}
        unawaited(sender.close().catchError((_) {}));
        return null;
      }

      // Si no contesta donde estaba, puede haber cambiado de dirección.
      final reached = await reach(tv) ?? await reach(await _locate(tv.tvId));
      // Apagada: se conserva la marca y se prueba en la próxima apertura.
      if (reached == null) return;
      final (sender, at, ok) = reached;
      if (!ok || gen != _sessionGen || _phase != CastPhase.idle) {
        await sender.close();
        return;
      }
      _device = at;
      _sender = sender;
      _pin = token;
      _superseded = false;
      _resetV2();
      _v2 = sender.isV2;
      _caps = sender.peerHello?.caps ?? const {};
      await _loadPrefs();
      if (_adoptSession()) {
        unawaited(_markSession(true));
        return;
      }
      // Ya terminó: basta con recoger lo que se vio.
      await _syncHistory();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (gen == _sessionGen && _phase == CastPhase.idle) {
        await _teardownSilently();
      }
      await _markSession(false);
    } catch (_) {/* retomar es una comodidad: nunca estorba al arranque */}
  }

  // ── Mando ─────────────────────────────────────────────────────────────────

  /// Salta al elemento [i] de la cola.
  Future<void> playAt(int i) async {
    final q = _queue, sender = _sender;
    if (q == null || i < 0 || i >= q.length || sender == null) return;
    if (_phase != CastPhase.casting || _reconnecting || _connectionLost) return;
    final target = q[i];
    if (_v2 && i >= _winStart && i < _winStart + _winLength) {
      // No se adelanta nada en pantalla: lo hará el `item` de la TV.
      sender.sendCommand(CmdType.jump, {'id': target.channelId});
      return;
    }
    if (!_v2 && target.isDownloadedSeries && target.localFilePath != null) {
      return _advanceLocalSeries(i, target);
    }
    _commitAdvance(i, target);
    try {
      await _sendLoad();
    } catch (_) {/* el socket cayó: la reconexión reenvía este elemento */}
  }

  Future<void> castPrevious() async {
    if (!canCastPrevious) return;
    if (_index > 0 && hasQueue) return playAt(_index - 1);
    _sender?.sendCommand(CmdType.prev);
  }

  /// Salta [seconds] respecto a la posición actual.
  void seekBy(int seconds) {
    if (!canScrub || _reconnecting || _connectionLost) return;
    final to = (_lastPos + seconds * 1000).clamp(0, _lastDur);
    _lastPos = to;
    notifyListeners();
    seekTo(Duration(milliseconds: to));
  }

  void setRate(double x) => _sender?.sendCommand(CmdType.rate, {'x': x});
  void setSubtitleDelay(int ms) =>
      _sender?.sendCommand(CmdType.subDelay, {'ms': ms});
  void setAudioDelay(int ms) =>
      _sender?.sendCommand(CmdType.audioDelay, {'ms': ms});

  Future<void> setAutoNext(bool on) async {
    _autoNext = on;
    notifyListeners();
    if (_v2) _sender?.sendCommand(CmdType.autoNext, {'on': on});
    try {
      await UserPreferences.setCastAutoNext(on);
    } catch (_) {/* vale para esta sesión */}
  }

  /// Reintenta lo que la TV no pudo reproducir.
  void retryPlayback() {
    if (_tvError == null) return;
    _tvError = null;
    _buffering = true;
    notifyListeners();
    _sender?.sendCommand(CmdType.play);
  }

  /// Añade al final de la cola (o justo después de lo actual con [next]).
  Future<bool> addToQueue(List<CastMedia> medias, {bool next = false}) async {
    final sender = _sender;
    if (!_v2 || sender == null || _phase != CastPhase.casting) return false;
    if (_reconnecting || _connectionLost || _localUrl != null) return false;
    final q = _queue ??= [_media!];
    final known = {for (final m in q) m.channelId};
    final add = [
      for (final m in medias)
        if (known.add(m.channelId)) m
    ];
    if (add.isEmpty) return true;
    if (_winLength == 0) _winLength = 1;
    final at = next ? _index + 1 : _winStart + _winLength;
    _queue = [...q]..insertAll(at, add);
    _winLength += add.length;
    notifyListeners();
    try {
      await sender.sendQueueItems(CmdType.queueInsert,
          await _queueItems(add, AppState.currentPlaylist),
          at: at - _winStart);
      return true;
    } on _NoTvAddress catch (e) {
      _queue = q;
      _winLength -= add.length;
      notifyListeners();
      _sayNoAddress(e);
      return false;
    } catch (_) {
      return false;
    }
  }

  void removeFromQueue(int i) {
    final q = _queue;
    if (!_v2 || q == null || i < 0 || i >= q.length || i == _index) return;
    final media = q[i];
    final inWindow = i >= _winStart && i < _winStart + _winLength;
    _queue = [...q]..removeAt(i);
    if (i < _index) _index--;
    if (i < _winStart) _winStart--;
    if (inWindow) {
      _winLength--;
      _sender?.sendCommand(CmdType.queueRemove, {'id': media.channelId});
    }
    notifyListeners();
  }

  /// Envía a la TV un subtítulo guardado en el teléfono.
  Future<bool> loadSubtitleFile(String path) async {
    if (!can(CastCap.subExt)) return false;
    try {
      final server = _fileServer ??= LocalFileServer();
      final url = await server.addFile(path);
      if (await server.lanIp() == null) return false;
      _sender!.sendCommand(CmdType.subExt,
          {'url': url, 'title': path.split(RegExp(r'[/\\]')).last});
      return true;
    } catch (_) {
      return false;
    }
  }

  void sendRemoteKey(String key, {String? text}) =>
      _sender?.sendRemoteKey(key, text: text);

  /// Envía una copia entera, con cuentas, claves y PIN: lo que se añada aquí se
  /// dice en `cst_send_config_body` y `cst_config_body`. La TV pregunta antes de
  /// aceptarlo; el resultado llega por [messages].
  Future<bool> sendConfiguration() async {
    final sender = _sender;
    if (sender == null || !(_caps.contains(CastCap.config))) return false;
    try {
      await sender.sendConfig(await BackupService.exportBytes());
      return true;
    } catch (_) {
      return false;
    }
  }

  /// «Seguir viendo aquí»: detiene la TV y devuelve lo que hay que abrir en el
  /// teléfono, en la misma posición.
  Future<CastHandback?> takeBack() async {
    final media = _media;
    if (media == null) return null;
    final back =
        CastHandback(_queue ?? [media], _queue == null ? 0 : _index, _lastPos);
    await stopCasting();
    return back;
  }

  /// Cancela un flujo a medias (descubrimiento/pairing) sin dejar sockets abiertos.
  Future<void> cancel() => stopCasting();

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _livenessTimer?.cancel();
    _lostTimer?.cancel();
    _volumeDebounce?.cancel();
    _resyncTimer?.cancel();
    _callSub?.cancel();
    _messages.close();
    _removeVolumeToast();
    _volumeToastValue.dispose();
    // Release the hardware-key hook if we owned it (avoid a dangling closure to
    // a disposed controller). Only clear if it still points at us. Also drop the
    // native casting flag as defense-in-depth so volume keys can never stay
    // hijacked if this controller is torn down mid-cast (the singleton normally
    // only dies with the process, but don't rely on that).
    if (_hwVolume.onStep == nudgeVolume) _hwVolume.onStep = null;
    _hwVolume.setCastingActive(false);
    _sender?.close();
    _fileServer?.stop();
    super.dispose();
  }
}

/// The small centered pill that shows the TV's new volume on a hardware nudge.
/// Rebuilds only when [value] changes (a rapid press just refreshes the number).
class _VolumeToast extends StatelessWidget {
  const _VolumeToast({required this.value});

  final ValueNotifier<int> value;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Center(
          child: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.82),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.volume_up, color: Colors.white, size: 22),
                  const SizedBox(width: 10),
                  ValueListenableBuilder<int>(
                    valueListenable: value,
                    builder: (context, v, _) {
                      // Este OverlayEntry vive bajo el Overlay raíz de la
                      // MaterialApp, así que AppLocalizations.of(context)
                      // normalmente resuelve. Por si acaso (contexto huérfano,
                      // localización aún no lista, etc.) se cae al literal en
                      // español SIN lanzar: el toast de volumen nunca debe
                      // crashear la app.
                      String text;
                      try {
                        text = AppLocalizations.of(context)
                                ?.cast_tv_volume(v) ??
                            'Volumen TV  $v%';
                      } catch (_) {
                        text = 'Volumen TV  $v%';
                      }
                      return Text(
                        text,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
