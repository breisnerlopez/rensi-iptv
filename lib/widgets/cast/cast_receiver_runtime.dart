// Receptor de casting de la TV, único por proceso.
//
// Vive fuera del árbol de widgets a propósito: cambiar de lista reemplaza la
// ruta raíz, y cuando el receptor colgaba de ella dejaba de escuchar. Dibuja el
// código de emparejamiento, los avisos y las preguntas sobre el navegador raíz.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../database/database.dart' show AppDatabase;
import '../../design/design.dart';
import '../../models/api_configuration_model.dart';
import '../../models/playlist_model.dart';
import '../../models/watch_history.dart';
import '../../repositories/iptv_repository.dart';
import '../../repositories/user_preferences.dart';
import '../../screens/app_initializer_screen.dart';
import '../../services/app_lock.dart';
import '../../services/app_state.dart';
import '../../services/app_navigator.dart';
import '../../services/backup_service.dart';
import '../../services/cast/cast_device_name.dart';
import '../../services/cast/cast_events.dart';
import '../../services/cast/cast_handoff.dart';
import '../../services/commands/app_commands.dart';
import '../../services/commands/provider_gate.dart';
import '../../services/commands/areas/event_commands.dart';
import '../../services/local_hub/hub_events.dart';
import '../../services/local_hub/hub_pages.dart';
import '../../services/local_hub/hub_sessions.dart';
import '../../services/local_hub/local_hub.dart';
import '../../services/commands/areas/handoff_commands.dart';
import '../../services/cast/cast_history_link.dart';
import '../../l10n/app_localizations.dart';
import '../../services/cast/cast_lan_address.dart';
import '../../services/cast/cast_load_gate.dart';
import '../../services/live/live_connections.dart';
import '../../services/live/live_rules.dart';
import '../../services/parental_service.dart';
import '../../services/cast/cast_privacy.dart';
import '../../services/cast/cast_receiver_background.dart';
import '../../services/cast/cast_protocol.dart';
import '../../services/cast/cast_protocol_v2.dart';
import '../../services/cast/cast_receiver_session.dart';
import '../../services/cast/cast_tls.dart';
import '../../services/cast/tv_receiver_service.dart';
import '../../services/cast/tv_standalone_creds_service.dart';
import '../../services/event_bus.dart';
import '../../services/player_state.dart';
import '../../services/playlist_service.dart';
import '../../services/service_locator.dart';
import '../../services/watch_history_service.dart';
import 'cast_remote_input.dart';
import 'cast_settings_section.dart';
import 'cast_tv_overlays.dart';
import 'handoff_host.dart';
import 'player_widget_cast_port.dart';
import '../parental_pin_dialog.dart';
import '../../services/trakt/trakt_service.dart';
import '../../models/content_type.dart';
import '../../models/playlist_content_model.dart';

/// Live state of the LAN receiver, surfaced to the TV UI so a silent mDNS
/// failure stops being invisible.
enum ReceiverStatus {
  /// Server up, advertising via mDNS — a phone on the same Wi-Fi can find it.
  discoverable,

  /// A phone is mid-handshake; the PIN is showing.
  pairing,

  /// Either the server never started, or it started WITHOUT mDNS advertising —
  /// either way a phone cannot discover this TV automatically.
  error,
}

/// Decide si al arrancar hay que borrar las credenciales autónomas guardadas:
/// solo cuando la lectura de tokens fue EXITOSA y no quedó ningún dispositivo de
/// confianza. Un fallo de lectura (almacén bloqueado) nunca dispara un borrado.
bool shouldWipeStandaloneOnBoot({
  required bool tokensLoadedOk,
  required bool tokensEmpty,
}) =>
    tokensLoadedOk && tokensEmpty;

/// Guarda en la TV, cifradas en reposo, las credenciales de un LOAD que el móvil
/// marcó `standalone` (permiso maestro + consentimiento). En cualquier otro caso
/// —archivo local, directo, credenciales incompletas— no hace nada.
Future<void> maybePersistStandaloneCreds(CastLoadRequest req) async {
  if (!(req.standalone &&
      req.providerId.isNotEmpty &&
      (req.contentType == 'vod' || req.contentType == 'series') &&
      req.url.isNotEmpty &&
      req.username.isNotEmpty &&
      req.password.isNotEmpty)) {
    return;
  }
  await TvStandaloneCredsService.save(
    req.providerId,
    url: req.url,
    user: req.username,
    pass: req.password,
  );
}

/// Un aparato con pase en esta TV (teléfono, otra TV, navegador).
typedef TrustedPhone = HubSession;

class CastReceiverRuntime extends ChangeNotifier {
  CastReceiverRuntime({
    NavigatorState? Function()? navigator,
    CastPlayerBuilder? playerBuilder,
    this.advertise = true,
    this.useTls = true,
    this.preferredPort = kCastDefaultPort,
    Future<List<InternetAddress>> Function()? lanAddresses,
    Stream<Object?>? networkChanges,
    this.background = const CastReceiverBackground(),
    HandoffHost? handoffHost,
    AppCommands? commands,
  })  : _handoffHostOverride = handoffHost,
        _commands = commands ?? AppCommands.instance,
        _lanAddresses = lanAddresses ??
            (advertise
                ? castLanAddresses
                : () async => [InternetAddress.loopbackIPv4]),
        _networkChanges = networkChanges,
        _navigator = navigator ?? (() => appNavigatorKey.currentState),
        _playerBuilder = playerBuilder;

  static final CastReceiverRuntime instance = CastReceiverRuntime();

  final NavigatorState? Function() _navigator;
  final CastPlayerBuilder? _playerBuilder;

  final AppCommands _commands;

  /// Avisos en tiempo real a quien se suscribe, por la puerta que sea.
  HubEvents get _events => _commands.events;
  HubEvents get events => _events;
  PlayerFeed? _feed;
  Timer? _pruner;

  /// Lo que se ve ahora, contado para [c]: lo mismo que `player.now` más el
  /// estado del motor. Vacío si no hay nada que contar.
  Future<Map<String, dynamic>?> _playerSnapshot(CommandContext c) async {
    if (!handoffOn) return null;
    final now = await _handoffHost.nowPlaying(c.urlKey ?? (_) => '');
    if (now == null) return null;
    final state = PlayerState.activePlayer?.state;
    return {
      ...now.toJson(),
      if (state != null) ...{
        'playing': state.playing,
        'buffering': state.buffering,
        // De lo que no se cuenta, tampoco la duración ni el ritmo: bastan
        // para adivinar el título.
        if (!now.untold) ...{
          'dur': state.duration.inMilliseconds,
          'rate': state.rate,
        },
      },
    };
  }

  /// Qué hace este aparato con un relevo de otro (handoff_host.dart).
  final HandoffHost? _handoffHostOverride;
  late final HandoffHost _handoffHost = _handoffHostOverride ??
      AppHandoffHost(
        navigator: _navigator,
        castSessionActive: () => _session?.isActive ?? false,
      );

  /// Id con el que este aparato se anuncia ('' si no recibe): quien busca
  /// aparatos para enviar lo usa para no ofrecerse a sí mismo.
  String get tvId => _tvId;
  String _tvId = '';

  /// El id con el que este aparato se presenta cuando es él quien envía.
  String senderId = '';

  /// «Enviar y traer entre aparatos», leído en cada uso: se apaga en Ajustes
  /// sin reiniciar nada.
  SharedPreferences? _prefs;
  bool get handoffOn => _prefs?.getBool('cast_handoff') ?? false;

  /// «Conectar el móvil»: la app del teléfono maneja esta TV. Nace apagado.
  bool get companionOn => _prefs?.getBool('companion_control') ?? false;

  /// Áreas de órdenes que se apuntan al arrancar el receptor, además de las de
  /// la base. Cada cara añade la suya antes de `ensureStarted`:
  /// `CastReceiverRuntime.areas.add(CommandArea(names, () => [...]))`.
  static final List<CommandArea> areas = [];
  final CastReceiverBackground background;

  /// Direcciones de la red local en las que escuchar; vacío = no hay red. Sin
  /// anuncio (pruebas), la del propio aparato.
  final Future<List<InternetAddress>> Function() _lanAddresses;
  final Stream<Object?>? _networkChanges;
  StreamSubscription<Object?>? _networkSub;
  AppLifecycleListener? _lifecycle;
  Timer? _networkTimer;

  final bool advertise;
  final bool useTls;
  final int preferredPort;

  static const _store = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  /// Margen antes de enseñar el código: un teléfono ya emparejado se identifica
  /// solo en unas décimas y el código no debe ni parpadear.
  static const pinDelay = Duration(milliseconds: 900);

  TvReceiverService? _service;
  PlayerWidgetCastPort? _port;
  CastReceiverSession? _session;
  final List<StreamSubscription<Object?>> _subs = [];
  /// Los pases de este aparato: una sola lista para todas las caras.
  late final HubSessions _sessions = HubSessions(
    onChanged: () {
      _saveTrusted();
      unawaited(_hub.sync());
    },
    onRevoked: (token) {
      _service?.revokeToken(token);
      _hub.gate.dropToken(token);
    },
  );

  /// La puerta de los navegadores y de las páginas de un solo uso. Solo
  /// escucha mientras hace falta (local_hub.dart).
  late final LocalHub _hub = LocalHub(
    commands: _commands,
    sessions: _sessions,
    webEnabled: () => webOn,
    addresses: hubAddressesForTests,
    port: hubAddressesForTests == null ? LocalHub.defaultPort : 0,
  );

  /// SOLO para pruebas: dónde escucha la puerta de los navegadores
  /// (`[InternetAddress.loopbackIPv4]`, con puerto libre), para probar el QR de
  /// extremo a extremo. En la app es null: las direcciones privadas del
  /// aparato y el puerto de siempre.
  @visibleForTesting
  static List<InternetAddress>? hubAddressesForTests;
  LocalHub get hub => _hub;

  /// «Abrir en el navegador»: la página del QR puede manejar esta TV. Nace
  /// apagado.
  bool get webOn => _prefs?.getBool('companion_web') ?? false;
  HubSessions get sessions => _sessions;
  List<Playlist> _playlists = const [];

  ReceiverStatus _status = ReceiverStatus.error;
  bool _starting = false;
  bool _advertised = false;
  String _name = '';
  String _address = '';

  Timer? _pinTimer;
  CastPinPresenter? _pin;
  CastToastPresenter? _toast;

  ReceiverStatus get status => _status;
  bool get starting => _starting;
  String get deviceName => _name;

  /// «192.168.1.50», para «Introducir dirección». Lleva el puerto solo si no es
  /// el habitual.
  String get address => _address;
  String get pin => _service?.pin ?? '';
  int get port => _service?.port ?? 0;
  CastReceiverSession? get session => _session;
  List<TrustedPhone> get trustedPhones => _sessions.all;

  void _setStatus(ReceiverStatus s) {
    _status = s;
    notifyListeners();
  }

  ReceiverStatus get _idleStatus =>
      _advertised ? ReceiverStatus.discoverable : ReceiverStatus.error;

  /// «Recibir desde el teléfono», en Ajustes. Apagado no hay nada a la escucha.
  bool get enabled => _enabled;
  bool _enabled = true;

  Future<void> _loadEnabled() async {
    try {
      _enabled = await UserPreferences.getCastReceive();
    } catch (_) {/* sin preferencias: encendido, como de fábrica */}
  }

  Future<void> setEnabled(bool on) async {
    _enabled = on;
    notifyListeners();
    await UserPreferences.setCastReceive(on);
    // Se pudo apagar a mitad del arranque: que termine antes de recogerlo.
    while (_starting) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    if (_enabled != on) return;
    on ? await start() : await stop();
  }

  /// Arranca el receptor si no está ya en marcha.
  /// Lo que otras partes de la app quieren hacer justo antes de arrancar el
  /// receptor (apuntar su área de órdenes, declarar sus temas de avisos).
  /// Cada una se ejecuta en cada arranque: que sean idempotentes.
  static final List<void Function(CastReceiverRuntime runtime)> beforeStart =
      [];

  /// Usuario, clave y servidor de TODAS las listas guardadas: no salen por
  /// ninguna puerta (AppCommands.secrets). Se releen cada poco, sin frenar
  /// las órdenes.
  static Set<String> _secretCache = {};

  /// Las listas Xtream de este aparato: con ellas se atiende un LOAD que
  /// llega sin credenciales y PRUEBA tener una de ellas. No se anuncian.
  static List<Playlist> _sources = const [];

  static Future<({String url, String username, String password})?>
      _resolveSource(
          bool Function(String url, String username, String password)
              matches) async {
    await refreshSecrets();
    for (final list in _sources) {
      final url = list.url ?? '';
      final user = list.username ?? '', pass = list.password ?? '';
      if (url.isEmpty || user.isEmpty) continue;
      if (matches(url, user, pass)) {
        return (url: url, username: user, password: pass);
      }
    }
    return null;
  }

  static DateTime _secretsAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<void>? _secretsLoading;

  static final _credentialParam = RegExp(
      r'user|login|pass|pwd|token|key|auth|secret|sid|session',
      caseSensitive: false);

  static Iterable<String> _of(Playlist? list) sync* {
    if (list == null) return;
    yield list.username ?? '';
    yield list.password ?? '';
    final uri = Uri.tryParse(list.url ?? '');
    yield uri?.host ?? '';
    // Una lista M3U lleva a veces las credenciales en la propia dirección:
    // solo esos parámetros (un `type=m3u_plus` o `output=ts` no es secreto).
    for (final MapEntry(key: k, value: v)
        in (uri?.queryParameters ?? const <String, String>{}).entries) {
      if (_credentialParam.hasMatch(k)) yield v;
    }
    yield uri?.userInfo.split(':').first ?? '';
    yield uri?.userInfo.split(':').last ?? '';
  }

  static Future<void> refreshSecrets() => _secretsLoading ??= () async {
        try {
          final all = await PlaylistService.getPlaylists();
          _secretCache = {
            for (final p in all) ..._of(p),
          }..remove('');
          _sources = [
            for (final p in all)
              if (p.type == PlaylistType.xtream) p
          ];
          _secretsAt = DateTime.now();
        } catch (_) {
          // Sin lista de listas: vale la activa y la regla de direcciones.
        } finally {
          _secretsLoading = null;
        }
      }();

  static Iterable<String> _secrets() {
    if (DateTime.now().difference(_secretsAt) > const Duration(seconds: 30)) {
      unawaited(refreshSecrets());
    }
    return {..._secretCache, ..._of(AppState.currentPlaylist)}..remove('');
  }

  /// ¿App cerrada con PIN? Lo que la app ya sabe cerrado vale al momento; si
  /// se cerró en segundo plano puede tardar hasta 2 s en notarse, porque
  /// «abierta» solo se vuelve a comprobar cada dos segundos (se pregunta en cada orden y en
  /// cada aviso).
  static DateTime _lockAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<bool> _locked() async {
    if (AppLock.locked.value) return true;
    final now = DateTime.now();
    if (now.difference(_lockAt) < const Duration(seconds: 2)) return false;
    _lockAt = now;
    return AppLock.blocksPlayback();
  }

  /// Carga los archivos de la página del navegador que trae la app
  /// (`assets/companion/manifest.json`). Lo llama la cara web desde su
  /// enganche de [beforeStart]; sin llamarlo, la puerta contesta 404.
  Future<void> loadCompanionPages() async {
    if (_hub.gate.pages != null) return;
    try {
      final manifest = jsonDecode(
          await rootBundle.loadString('assets/companion/manifest.json')) as Map;
      final files = <String, HubPage>{};
      for (final MapEntry(key: path, value: type)
          in (manifest['files'] as Map).entries) {
        if (path is! String || type is! String || !path.startsWith('/')) {
          continue;
        }
        final data = await rootBundle.load('assets/companion$path');
        files[path] = HubPage(type, data.buffer.asUint8List());
      }
      if (files.isNotEmpty) _hub.gate.pages = HubPages(files).call;
    } catch (_) {
      // Esta versión no trae página: la puerta contesta 404.
    }
  }

  Future<void> ensureStarted({String fallbackName = 'Rensi TV'}) async {
    for (final hook in beforeStart.toList()) {
      try {
        hook(this);
      } catch (_) {}
    }
    await _loadEnabled();
    if (!_enabled && _service != null) await stop(); // lo cambió una copia
    if (_service != null) return;
    if (!_enabled) {
      // Apagado, Ajustes sigue enseñando los emparejados para poder olvidarlos.
      try {
        await _loadTrusted();
        notifyListeners();
      } catch (_) {/* sin almacén no hay lista que enseñar */}
      return;
    }
    await start(fallbackName: fallbackName);
  }

  /// (Re)arranca. Una segunda llamada mientras hay otra en curso no hace nada:
  /// dos servidores anunciándose a la vez dejaban uno huérfano.
  Future<void> start({String fallbackName = 'Rensi TV'}) async {
    if (_starting || !_enabled) return;
    _starting = true;
    _setStatus(ReceiverStatus.error);
    _watchNetwork();
    try {
      await _tearDown();
      _name = await _resolveName(fallbackName);
      final tls = useTls ? await _loadOrCreateCert() : null;
      try {
        senderId = await UserPreferences.getCastDeviceId();
      } catch (_) {/* sin preferencias: no se sabrá deshacer un cruce */}
      var tvId = '';
      var tokensLoadedOk = false;
      try {
        tvId = _tvId = await _loadTvId();
        await _loadTrusted();
        tokensLoadedOk = true;
      } catch (_) {/* sin confianza guardada: se pedirá el código */}
      if (shouldWipeStandaloneOnBoot(
          tokensLoadedOk: tokensLoadedOk, tokensEmpty: _sessions.isEmpty)) {
        unawaited(_wipeStandaloneCreds());
      }
      await _reloadPlaylists();
      try {
        _prefs = await SharedPreferences.getInstance();
      } catch (_) {/* sin preferencias: como de fábrica */}

      final port = PlayerWidgetCastPort(
        navigator: _navigator,
        resolveSource: _sourceOf,
        playerBuilder: _playerBuilder ?? defaultCastPlayer,
        background: background,
      );
      late final CastReceiverSession session;
      final service = TvReceiverService(
        deviceName: _name,
        tls: tls,
        tvId: tvId,
        // Por el canal cifrado solo valen los pases dados por él: el de un
        // navegador viajó en claro y no sirve para hacerse pasar por aparato.
        knownTokens: [
          for (final s in _sessions.all)
            if (s.role == CommandRole.device) s.token
        ],
        onIssueToken: (token) {
          _sessions.add(token);
          _syncBackground();
        },
        onPeerIdentified: _onIdentified,
        sourceResolver: _resolveSource,
        deferControl: true,
        onPinChanged: () => _pin?.update(pin),
        helloBuilder: () => CastHello(
          name: _name,
          deviceId: tvId,
          senderId: senderId,
          // Apagado no se anuncia: el otro aparato ni lo intenta.
          caps: {
            ...port.caps,
            if (handoffOn || companionOn) CastCap.commands,
            CastCap.loadProof,
            CastCap.passRetire,
          },
          trakt: CastTrakt.connected,
          session: session.info,
        ),
      );
      session = CastReceiverSession(
        server: service,
        port: port,
        resolveStart: _resolveStart,
        admit: (load, {current}) =>
            (loadGate ?? _loadGate).admit(load, current: current),
        admitMore: (load, items) =>
            (loadGate ?? _loadGate).admitMore(load, items),
        // De un envío que no pasa la puerta no se guarda nada.
        onAdmitted: (load) {
          unawaited(maybePersistStandaloneCreds(load));
          unawaited(_unifyHistory(load));
        },
        // Solo la pregunta que puso ese envío: las demás no son suyas.
        onAdmitDropped: () => AppHandoffHost.box.cancel(_loadPending),
        // Vacío si la TV no tiene esa lista: así no se declara capaz de
        // registrar un título que no puede identificar.
        playlistIdFor: (load) => _sourceOf(load)?.id ?? '',
        hides: _hides,
        isPrivate: (load, item, playlistId) =>
            TraktService.instance.library.isPrivate(
          playlistId: playlistId,
          streamId: item.historyKey,
          type: load.contentType == 'series'
              ? ContentType.series
              : ContentType.vod,
          seriesId: load.seriesId,
          title: item.title,
        ),
        isIncognito: () => PlayerState.incognito.value,
        moreAfter: _episodesAfter,
        askStillThere: () async =>
            (await SharedPreferences.getInstance()).getBool(_stillThereKey) ??
            true,
      );
      _commands
        ..unregister([...HandoffCommands.names, ...EventCommands.names])
        ..registerAll(handoffCommands(_handoffHost,
            enabled: () => handoffOn,
            unknownDevice: _unknownDevice,
            selfId: () => senderId))
        ..registerAll(eventCommands(_events));
      areas.forEach(_commands.install);
      _feed?.dispose();
      // Con la app cerrada con PIN nadie de fuera pide ni escucha nada; y
      // nada que lleve las credenciales de la lista sale, lo pida quien lo pida.
      _commands
        ..locked = _locked
        ..secrets = _secrets;
      // Lo que se ve: quien puede traérselo (con «Enviar a otro aparato»
      // encendido) o manejarlo (con «Conectar el móvil» encendido).
      _events.define(
          HubTopic.player,
          (c) =>
              (handoffOn && c.can(HubPermission.bring)) ||
              (companionOn && c.can(HubPermission.control)));
      _hub.gate.deviceName = () => _name;
      await refreshSecrets();
      // Lo caducado sale de la lista aunque el puerto de la web no escuche.
      _pruner?.cancel();
      _pruner = Timer.periodic(
          const Duration(minutes: 10), (_) => _sessions.prune());
      _feed = PlayerFeed(_events, _playerSnapshot);
      LocalHub.current = _hub;
      unawaited(_hub.sync());
      _port = port;
      _session = session;
      PlayerState.incognito.addListener(session.incognitoChanged);

      if (!await _listenOn(service, await _lanAddresses())) {
        await _tearDown();
        return; // sin red utilizable: arranca cuando la haya
      }
      _service = service;
      _listen(service, session);
      _syncBackground();
      if (const bool.fromEnvironment('RENSI_QA') ||
          const String.fromEnvironment('RENSI_QA') == '1') {
        // Solo en la app de pruebas: el guion lee de aquí puerto y código.
        debugPrint('RENSI_QA ${jsonEncode({
              'ev': 'CAST',
              'port': service.port,
              'pin': service.pin,
              'name': _name,
            })}');
      }
      _setStatus(_idleStatus);
    } finally {
      _starting = false;
      notifyListeners();
    }
  }

  /// El mismo ajuste que usa el reproductor para lo que se ve sin casting.
  static const _stillThereKey = 'still_there_enabled';
  final _stillThere = CastStillThereDialog();

  bool _onKey(KeyEvent _) {
    _session?.userPresent();
    return false;
  }

  /// Escucha en [addresses] y se anuncia. false = no se pudo.
  ///
  /// Sin anuncio mDNS el servidor sigue valiendo por dirección, pero un teléfono
  /// no la encuentra solo: se cuenta como error a la vista.
  Future<bool> _listenOn(
      TvReceiverService service, List<InternetAddress> addresses) async {
    _advertised = false;
    _address = '';
    if (addresses.isEmpty) return false;
    try {
      await service.start(
          advertise: advertise,
          preferredPort: preferredPort,
          addresses: addresses);
      _advertised = advertise;
    } catch (_) {
      try {
        await service.start(
            advertise: false,
            preferredPort: preferredPort,
            addresses: addresses);
      } catch (_) {
        return false;
      }
    }
    final port = service.port == kCastDefaultPort ? '' : ':${service.port}';
    _address =
        [for (final a in service.addresses) '${a.address}$port'].join(' · ');
    return true;
  }

  void _watchNetwork() {
    if (_networkSub != null) return;
    final changes = _networkChanges ??
        (advertise ? Connectivity().onConnectivityChanged : null);
    if (changes == null) return;
    // Agrupa la ráfaga de avisos y da tiempo a que la red asigne dirección.
    void soon([Object? _]) {
      _networkTimer?.cancel();
      _networkTimer =
          Timer(const Duration(seconds: 2), () => unawaited(checkNetwork()));
    }

    _networkSub = changes.listen(soon, onError: (_) {});
    _lifecycle = AppLifecycleListener(
      onResume: () {
        soon();
        _syncBackground();
      },
      onPause: () => _port?.pauseHidden(),
    );
  }

  /// El servicio solo sirve a los teléfonos ya emparejados: sin ninguno, o con
  /// la recepción apagada, no lo hay. Para emparejar se abre Rensi en la TV.
  void _syncBackground() => unawaited(
      _service != null && _hasDevices ? _keepAlive() : background.release());

  /// Hay algún aparato con la app emparejado (los navegadores no cuentan: no
  /// usan el canal cifrado ni lo que se guarda para él).
  bool get _hasDevices =>
      _sessions.all.any((s) => s.role == CommandRole.device);

  /// Con otra app delante, Android congela las que no tienen un servicio así, y
  /// la TV dejaría de aparecer en los teléfonos.
  Future<void> _keepAlive() async {
    final context = _navigator()?.context;
    final loc = context != null && context.mounted
        ? AppLocalizations.of(context)!
        : lookupAppLocalizations(const Locale('en'));
    await background.keepAlive(
      title: _name.isEmpty ? 'Rensi' : _name,
      text: loc.cst_ready_note,
      channel: loc.cst_channel_receive,
      channelDescription: loc.cst_channel_receive_desc,
    );
  }

  bool _rebinding = false;

  /// Si las direcciones locales cambiaron, pasa a escuchar en las nuevas. Lo que
  /// se esté reproduciendo sigue; el teléfono que pierda la suya se reengancha.
  Future<void> checkNetwork() async {
    if (_starting || _rebinding) return;
    _rebinding = true;
    try {
      final service = _service;
      final now = await _lanAddresses();
      if (service == null) {
        if (now.isNotEmpty) await start();
        return;
      }
      if (setEquals({...now}, {...service.addresses})) return;
      if (now.isEmpty) await service.stop();
      if (!identical(service, _service)) return;
      await _listenOn(service, now);
      _setStatus(_idleStatus);
    } finally {
      _rebinding = false;
    }
  }

  void _listen(TvReceiverService service, CastReceiverSession session) {
    HardwareKeyboard.instance.addHandler(_onKey);
    _subs.addAll([
      // Lo que se envíe de una lista recién añadida es de esa lista.
      EventBus()
          .on<Object?>('playlists_changed')
          .listen((_) => _reloadPlaylists()),
      service.onPendingPairing.listen(_onPendingPairing),
      service.onLoad.listen((_) => _hidePin()),
      service.onCommand.listen(_onCommand),
      service.onHistorySync.listen(_onHistorySync),
      service.onConfig.listen(_onConfig),
      service.onCall.listen(_onCall),
      service.onPeerGone.listen(_events.unsubscribe),
      session.onAsking.listen((asking) {
        final nav = _navigator();
        asking && nav != null
            ? _stillThere.show(nav, session.answerStillThere)
            : _stillThere.hide();
      }),
      session.notices.listen((n) {
        final overlay = _navigator()?.overlay;
        if (overlay == null) return;
        (_toast ??= CastToastPresenter()).show(overlay, n);
      }),
    ]);
  }

  Future<void> _tearDown() async {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _stillThere.hide();
    _pinTimer?.cancel();
    _pin?.hide();
    _pin = null;
    _toast?.dispose();
    _toast = null;
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    _feed?.dispose();
    _feed = null;
    _pruner?.cancel();
    _pruner = null;
    if (identical(LocalHub.current, _hub)) LocalHub.current = null;
    unawaited(_hub.stop());
    final session = _session, service = _service, port = _port;
    _session = null;
    _service = null;
    _port = null;
    _advertised = false;
    port?.close();
    if (session != null) {
      PlayerState.incognito.removeListener(session.incognitoChanged);
    }
    await session?.dispose();
    await service?.stop();
    service?.dispose();
    port?.dispose();
  }

  /// Para el receptor (tests y cierre explícito).
  Future<void> stop() async {
    _networkTimer?.cancel();
    unawaited(_networkSub?.cancel());
    _networkSub = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    unawaited(background.release());
    await _tearDown();
    _setStatus(ReceiverStatus.error);
  }

  // ── Identidad y confianza ─────────────────────────────────────────────────

  Future<String> _resolveName(String fallback) async {
    try {
      final custom = (await UserPreferences.getCastTvName()).trim();
      if (custom.isNotEmpty) return custom;
      final model = await CastDeviceName.model();
      if (model.isNotEmpty) return model;
    } catch (_) {/* sin preferencias */}
    return fallback;
  }

  /// Cambia el nombre con el que se anuncia y vuelve a anunciarse. '' = modelo.
  Future<void> rename(String name) async {
    await UserPreferences.setCastTvName(name.trim());
    await start();
  }

  Future<CastTls?> _loadOrCreateCert() async {
    try {
      final cert = await _store.read(key: 'cast.tls.cert');
      final key = await _store.read(key: 'cast.tls.key');
      if (cert != null && key != null) {
        return CastTls.fromStorage({'cert': cert, 'key': key});
      }
      final tls = await compute((_) => CastTls.generate(), null);
      await _store.write(key: 'cast.tls.cert', value: tls.certPem);
      await _store.write(key: 'cast.tls.key', value: tls.keyPem);
      return tls;
    } catch (_) {
      return null; // si falla, se sirve ws:// (degradado)
    }
  }

  Future<String> _loadTvId() async {
    var id = await _store.read(key: 'cast.tv.id');
    if (id == null) {
      id = const Uuid().v4();
      await _store.write(key: 'cast.tv.id', value: id);
    }
    return id;
  }

  /// La confianza dura hasta que se olvida el teléfono en Ajustes.
  Future<void> _loadTrusted() async {
    final raw = await _store.read(key: 'cast.tv.tokens');
    final list = raw == null ? const [] : jsonDecode(raw) as List;
    final saved = [
      for (final e in list.whereType<Map>())
        if (HubSession.fromJson(Map<String, dynamic>.from(e))
            case final HubSession p)
          // Un pase sin lista lo emitió la versión publicada, donde el móvil
          // ya hacía de mando: lo conserva. Se guarda ya con su lista, así
          // que solo pasa una vez; después manda lo que decida el dueño.
          e['can'] == null && p.role == CommandRole.device
              ? p.copyWith(allowed: HubPermission.all)
              : p
    ];
    // Versiones anteriores daban siete días de confianza. Lo que ya había
    // caducado no debe revivir ahora que dura hasta «Olvidar».
    final inherited = list
        .whereType<Map>()
        .any((e) => e['can'] == null && wireString(e['t']).isNotEmpty);
    if (await _store.read(key: _trustVersionKey) != null) {
      _sessions.load(saved);
      if (inherited) _saveTrusted();
      return;
    }
    final limit = DateTime.now().subtract(const Duration(days: 7));
    _sessions.load(saved.where((p) => !p.pairedAt.isBefore(limit)));
    await _store.write(key: _trustVersionKey, value: '2');
    _saveTrusted();
  }

  static const _trustVersionKey = 'cast.tv.tokens.version';

  void _saveTrusted() {
    unawaited(_store
        .write(
            key: 'cast.tv.tokens',
            value: jsonEncode([for (final p in _sessions.all) p.toJson()]))
        .catchError((_) {}));
    notifyListeners();
  }

  void _onIdentified(String token, CastHello hello) {
    _sessions.identify(token, name: hello.name, deviceId: hello.deviceId);
    final s = _sessions.find(token);
    if (s != null) {
      _sessions.notify(HubNotice(HubNotice.connected, id: s.id, name: s.name));
    }
  }

  /// Ese pase tiene ahora una conexión abierta.
  bool isConnected(HubSession session) =>
      (_service?.isTokenConnected(session.token) ?? false) ||
      _hub.gate.hasSocket(session.token);

  Future<void> forget(TrustedPhone phone) async {
    _sessions.revoke(phone.token);
    _syncBackground();
    if (!_hasDevices) await _wipeStandaloneCreds();
  }

  Future<void> forgetAll() async {
    for (final p in trustedPhones) {
      await forget(p);
    }
  }

  Future<void> _wipeStandaloneCreds() async {
    try {
      for (final pid in await TvStandaloneCredsService.listProviderIds()) {
        await TvStandaloneCredsService.delete(pid);
      }
    } catch (_) {/* mejor esfuerzo: no impide arrancar el receptor */}
  }

  // ── Emparejamiento ────────────────────────────────────────────────────────

  int _waitingBefore = 0;

  void _onPendingPairing(int waiting) {
    // Alguien más está delante del código de esta pantalla: se avisa a quien
    // pinte la lista de aparatos («Escribiendo el código…»). Aún no se sabe
    // quién es: el nombre llega al emparejar.
    if (waiting > _waitingBefore) {
      _sessions.notify(const HubNotice(HubNotice.typing));
    }
    _waitingBefore = waiting;
    _pinTimer?.cancel();
    if (waiting == 0) {
      _hidePin();
      return;
    }
    if (_pin?.visible ?? false) {
      _pin!.update(pin);
      return;
    }
    _pinTimer = Timer(pinDelay, () {
      final nav = _navigator();
      final code = pin;
      if (nav == null || code.isEmpty) return;
      _setStatus(ReceiverStatus.pairing);
      unawaited(background.bringToFront()); // el código hay que verlo
      // Con cualquier vídeo en marcha, o si acaban de cerrarlo: una tarjeta que
      // no tapa ni quita el foco.
      final closed = _pinClosedAt;
      final compact = (_session?.isActive ?? false) ||
          PlayerState.isPlayerActive ||
          (closed != null &&
              DateTime.now().difference(closed) < const Duration(minutes: 2));
      _pin = CastPinPresenter()
        ..show(nav, code,
            compact: compact,
            onManage: _sessions.isEmpty
                ? null
                : () => openCastReceiverScreen(nav, this),
            onClosed: () {
          _pinClosedAt = DateTime.now();
          _setStatus(_idleStatus);
        });
    });
  }

  DateTime? _pinClosedAt;

  void _hidePin() {
    _pinTimer?.cancel();
    final pin = _pin;
    _pin = null;
    if (pin == null) return;
    pin.hide();
    _setStatus(_idleStatus);
  }

  // ── Órdenes que no son de reproducción ────────────────────────────────────

  void _onCommand(Map<String, dynamic> m) {
    switch (m['c']) {
      case CmdType.wipeStandalone:
        final pid = wireString(m['pid']);
        if (pid.isNotEmpty) unawaited(TvStandaloneCredsService.delete(pid));
      case MsgType.remoteKey:
        // De una en una, y cada una cuando la anterior ya movió el foco: así
        // la segunda de una ráfaga se juzga con lo que la primera dejó en
        // pantalla, no con lo que había antes.
        if (_keysWaiting >= _maxKeysWaiting) return;
        _keysWaiting++;
        _keyTail = _keyTail
            .then((_) => _onRemoteKey(m))
            .catchError((_) {})
            .whenComplete(() => _keysWaiting--);
    }
  }

  Future<void> _keyTail = Future.value();
  int _keysWaiting = 0;
  static const _maxKeysWaiting = 32;

  /// El mando del móvil, como se publicó, no tenía interruptor: mientras el
  /// dueño no apague «Conectar el móvil» a propósito, sigue encendido.
  bool get remoteKeysOn => _prefs?.getBool('companion_control') ?? true;

  /// ¿Puede este aparato manejar la pantalla con teclas? Tiene que tener un
  /// pase vivo de aparato con permiso de manejar, con el mando del móvil sin
  /// apagar y con la app abierta: cerrada con PIN, ninguna tecla de fuera.
  Future<bool> _mayPressKeys(Object? from) async {
    if (from is! CastPeer || !remoteKeysOn) return false;
    final session = _sessions.find(from.token);
    if (session == null || session.role != CommandRole.device) return false;
    if (!(session.allowed?.contains(HubPermission.control) ?? true)) {
      return false;
    }
    return !await _locked();
  }

  Future<void> _onRemoteKey(Map<String, dynamic> m) async {
    final from = m[kCastFrom];
    void busy({required bool refused}) {
      if (from is! CastPeer ||
          !CastRemoteInput.owesBusyNotice(refused: refused)) {
        return;
      }
      _service?.sendMessageTo(from.socket, MsgType.remoteBusy, const {});
      // En la TV, solo cuando hay algo que confirmar con su mando: ni sobre
      // la pantalla de bloqueo ni por un pase sin permiso.
      if (!refused) _sayUseTvRemote();
    }

    if (!await _mayPressKeys(from)) return busy(refused: true);
    // Una pregunta solo-TV (la configuración, las del asistente, borrar, el
    // PIN) se contesta delante de la TV: la tecla no se aplica y al móvil se
    // le dice, en vez de callar.
    final applied = !_askingConfig &&
        CastRemoteInput.handle(wireString(m['k']),
            text: m['text'] is String ? m['text'] as String : null);
    if (!applied) return busy(refused: false);
    // El foco que mueve una tecla se aplica al acabar esta vuelta.
    await Future<void>.delayed(Duration.zero);
  }

  void _sayUseTvRemote() {
    final overlay = _navigator()?.overlay;
    final loc = overlay == null ? null : AppLocalizations.of(overlay.context);
    if (overlay == null || loc == null || !overlay.mounted) return;
    RensiToast.show(overlay.context, loc.seg_confirm_with_tv_remote,
        icon: RensiIcons.remote);
  }

  Future<void> _onConfig(CastConfigTransfer transfer) async {
    final service = _service, nav = _navigator();
    if (service == null || nav == null || _askingConfig) return;
    if (!await AppLock.opened() || !nav.mounted || _askingConfig) return;
    void reply(bool ok) => service.sendMessageTo(
        transfer.peer.socket, MsgType.configResult, {'ok': ok});
    _askingConfig = true;
    final bool accepted;
    try {
      accepted = await askReceiveConfig(nav, transfer.peer.name);
    } finally {
      _askingConfig = false;
    }
    if (!accepted) return reply(false);
    // Una configuración ajena puede traer otro PIN: antes, el de aquí.
    if (!nav.mounted || !await parentalAllowsRestore(nav.context)) {
      return reply(false);
    }
    var videoAdjusted = false;
    try {
      final report = await BackupService.importBytes(
          Uint8List.fromList(transfer.bytes),
          strategy: BackupMergeStrategy.overwrite);
      videoAdjusted = report.adjustedForDevice.isNotEmpty;
      await _reloadPlaylists();
      reply(true);
    } catch (_) {
      reply(false);
      if (nav.mounted) showCastTvMessage(nav, ok: false);
      return;
    }
    if (!nav.mounted) return;
    showCastTvMessage(nav, ok: true, videoAdjusted: videoAdjusted);
    // Vuelve a entrar por el arranque para que listas, tema e idioma recién
    // llegados se apliquen en toda la app.
    unawaited(nav.pushAndRemoveUntil(
        MaterialPageRoute<void>(builder: (_) => AppInitializerScreen()),
        (_) => false));
  }

  bool _askingConfig = false;

  // ── Relevo entre aparatos ─────────────────────────────────────────────────

  /// Las órdenes que esta app atiende. Las del relevo se apuntan al arrancar
  /// el receptor; las demás áreas apuntan las suyas en el mismo registro.
  AppCommands get commands => _commands;

  bool _opening = false;

  /// Un aparato emparejado pide una orden por el canal cifrado. Ya viene
  /// autenticada (cast_receiver_server.dart); aquí se decide con qué papel.
  Future<void> _onCall(CastCallEvent e) async {
    // El papel lo da el pase con el que entró, no lo que diga el mensaje.
    // Y por esta puerta solo valen los pases de aparatos con la app.
    CommandContext? context() {
      final session = _sessions.find(e.peer.token);
      if (session == null || session.role != CommandRole.device) return null;
      return CommandContext(
        allowed: session.allowed,
        role: session.role,
        face: (e.peer.hello?.caps.contains(CastCap.isTv) ?? false)
            ? CommandFace.tv
            : session.face,
        deviceId: e.peer.hello?.deviceId ?? '',
        deviceName: e.peer.name,
        urlKey: e.urlKey,
        connection: e.peer.socket,
        send: (event, data) async =>
            _service?.sendEvent(e.peer.socket, event, data),
        refresh: context,
      );
    }

    final current = context();
    if (current == null || !_sessions.touch(e.peer.token)) {
      return e.reply(const CommandResult.error(CommandError.forbidden).toJson());
    }
    // Retirar su pase anterior no es una orden de la app: es del propio
    // emparejado, y necesita el pase con el que entró. Contesta siempre lo
    // mismo: no dice si la prueba valía.
    if (e.name == kPassRetireOrder) {
      final proof = e.args['p'];
      if (proof is String) _sessions.retireOld(e.peer.token, proof);
      return e.reply(const CommandResult.ok().toJson());
    }
    // De una en una las que abren: dos a la vez dejarían dos reproductores.
    final opens = e.name == HandoffCommands.open;
    if (opens && (_opening || _askingConfig)) {
      return e.reply(const CommandResult.error(HandoffCode.busy).toJson());
    }
    if (opens) {
      _opening = true;
      _hidePin();
    }
    try {
      final result = await _commands.dispatch(
        current,
        e.name,
        e.args,
      );
      await e.reply(result.toJson());
    } finally {
      if (opens) _opening = false;
    }
  }

  String _unknownDevice() {
    final context = _navigator()?.context;
    final loc = context != null && context.mounted
        ? AppLocalizations.of(context)
        : null;
    return (loc ?? lookupAppLocalizations(const Locale('en')))
        .env_unknown_device;
  }

  // ── Continuar una serie sin el móvil ──────────────────────────────────────

  /// Los episodios que siguen a [last] en la lista de la TV: de su base de datos
  /// o, si no los tiene, del proveedor.
  Future<List<CastQueueItem>> _episodesAfter(
      CastLoadRequest load, CastQueueItem last) async {
    final source = _sourceOf(load);
    if (source == null || source.type != PlaylistType.xtream) return const [];
    // Los títulos de la cola llegan al teléfono.
    if (await _hides(load, last)) return const [];
    final db = getIt<AppDatabase>();
    Future<List<CastQueueItem>> read() async {
      final all = await db.getEpisodesBySeriesId(load.seriesId, source.id);
      final at = all.indexWhere((e) => e.episodeId == last.id);
      return [
        if (at >= 0)
          for (final e in all.skip(at + 1).take(kCastMaxQueue))
            CastQueueItem(
              id: e.episodeId,
              title: e.title,
              seriesTitle: last.seriesTitle,
              ext: e.containerExtension ?? '',
              season: e.season,
              episode: e.episodeNum,
              durationMs: (e.durationSecs ?? 0) * 1000,
              image: e.movieImage ?? '',
            )
      ];
    }

    final known = await read();
    if (known.isNotEmpty) return known;
    await IptvRepository(
      ApiConfig(
        baseUrl: source.url ?? '',
        username: source.username ?? '',
        password: source.password ?? '',
      ),
      source.id,
    )
        .getSeriesInfo(load.seriesId, forceRefresh: true)
        .timeout(const Duration(seconds: 20));
    return read();
  }

  // ── Historial ─────────────────────────────────────────────────────────────

  Future<void> _reloadPlaylists() async {
    try {
      _playlists = await PlaylistService.getPlaylists();
    } catch (_) {
      _playlists = const []; // sin BD: todo va a la partición de casting
    }
  }

  Playlist? _sourceOf(CastLoadRequest load) {
    // Un móvil v1 sincroniza contra su partición: se le mantiene.
    if (!load.isV2 || load.contentType == 'file') return null;
    return matchCastSource(_playlists,
        source: castLoadSource(load), providerId: load.providerId);
  }

  Future<void> _unifyHistory(CastLoadRequest load) async {
    final source = _sourceOf(load);
    if (source == null) return;
    try {
      await migrateCastPartition(
          WatchHistoryService(), load.deviceId, source.id);
    } catch (_) {/* se reintenta en el próximo envío */}
  }

  // ── La puerta de los envíos del teléfono ───────────────────────────────────

  /// Solo pruebas: otra puerta (hechos y pregunta de mentira).
  @visibleForTesting
  CastLoadGate? loadGate;

  late final CastLoadGate _loadGate = CastLoadGate(
    facts: _loadFacts,
    askPin: _askLoadPin,
    // Quien envió sabe que la TV está preguntando, y cuánto va a esperar.
    onAsking: (load) {
      final socket = load.peer?.socket;
      if (socket == null) return;
      _service?.sendMessageTo(socket, MsgType.error, {
        'e': 'load',
        'code': CastErrorCode.parental,
        'ttl': AppHandoffHost.box.life.inSeconds,
      });
    },
  );

  /// Lo que esta TV sabe de [items]: con SUS reglas, no con las del teléfono.
  /// Cada elemento se busca por su propio id en la lista de la TV; lo que no
  /// encuentra (o trae su propia dirección) queda sin clasificar.
  Future<LoadFacts> _loadFacts(
      CastLoadRequest load, List<CastQueueItem> items) async {
    final appLocked = await AppLock.blocksPlayback();
    final pinSet = await ParentalService.instance.hasPin();
    final unlocked = ParentalService.instance.isUnlocked;
    final source = load.contentType == 'file'
        ? null
        : matchCastSource(_playlists,
            source: castLoadSource(load), providerId: load.providerId);
    int? max;
    var inUse = 0;
    if (source != null) {
      max = await LiveConnections.max(source);
      final player = PlayerState.isPlayerActive || PlayerState.replacing;
      inUse = await LiveConnections.inUse() - (player ? 1 : 0);
    }
    var classified = source != null && items.length <= kCastMaxQueueTotal;
    var protected = false;
    if (source != null && pinSet && !unlocked) {
      final hidden = (await UserPreferences.getHiddenCategories()).toSet();
      final locked = (await UserPreferences.getLockedCategories()).toSet();
      bool closed(String? category) =>
          hidden.contains(category) || locked.contains(category);
      final db = getIt<AppDatabase>();
      // Una serie, una consulta.
      final series = <String, String?>{};
      for (final item in items) {
        if (protected || !classified) break;
        if (item.url.isNotEmpty) {
          classified = false;
        } else if (load.contentType == 'series') {
          var episode = await db.findEpisodesById(item.id, source.id);
          // La TV no guarda los episodios de una serie que nunca abrió. Se
          // los pide a SU proveedor (una vez por serie, con tope) y vuelve a
          // mirar: así el episodio se clasifica por la serie a la que de
          // verdad pertenece, no por la que diga quien envía.
          if (episode == null &&
              load.seriesId.isNotEmpty &&
              await db.findSeriesById(load.seriesId, source.id) != null &&
              await _episodesOf(source, load.seriesId,
                  session: load.peer?.token ?? load.deviceId)) {
            episode = await db.findEpisodesById(item.id, source.id);
          }
          if (episode == null) {
            classified = false;
            continue;
          }
          final id = episode.seriesId;
          if (!series.containsKey(id)) {
            final row = await db.findSeriesById(id, source.id);
            if (row == null) {
              classified = false;
              continue;
            }
            series[id] = row.categoryId;
          }
          protected = closed(series[id]);
        } else if (load.contentType == 'live') {
          final l = await db.findLiveStreamById(item.id, source.id);
          if (l == null) {
            classified = false;
          } else {
            protected = closed(l.categoryId) ||
                await LiveRules.asksPinForKey(
                    source.id,
                    LiveRules.keyOf(ContentItem(
                        l.streamId, l.name, l.streamIcon, ContentType.liveStream,
                        liveStream: l)));
          }
        } else {
          final v = await db.findMovieById(item.id, source.id);
          if (v == null) {
            classified = false;
          } else {
            protected = closed(v.categoryId);
          }
        }
      }
    }
    return LoadFacts(
      appLocked: appLocked,
      pinSet: pinSet,
      unlocked: unlocked,
      classified: classified,
      protected: protected,
      maxConnections: max,
      connectionsInUse: inUse,
    );
  }

  /// Solo pruebas: cómo se piden al proveedor los episodios de una serie.
  @visibleForTesting
  Future<bool> Function(Playlist source, String seriesId)? fetchEpisodes;

  /// Los episodios de [seriesId] están (ya, o tras pedirlos) en la base. Por
  /// el paso común de la TV: el mismo tope que el relevo y la búsqueda.
  Future<bool> _episodesOf(Playlist source, String seriesId,
      {required String session}) {
    final gate = ProviderGate.series ??=
        ProviderGate(const HandoffCatalog().fetchSeries);
    return gate.ask('${source.id}|$seriesId', session: session,
        fetch: () async {
      final custom = fetchEpisodes;
      if (custom != null) return custom(source, seriesId);
      final info = await IptvRepository(
        ApiConfig(
          baseUrl: source.url ?? '',
          username: source.username ?? '',
          password: source.password ?? '',
        ),
        source.id,
      ).getSeriesInfo(seriesId).timeout(const Duration(seconds: 8));
      return info != null;
    });
  }

  /// La pregunta de PIN que puso el último envío (para retirar SOLO esa).
  String _loadPending = '';

  /// La pregunta del PIN, en la TV, diciendo desde qué aparato y qué. Caduca
  /// sola (75 s) y se retira si quien envió dice «parar» o llega otro envío;
  /// entonces no arranca nada.
  Future<bool> _askLoadPin(CastLoadRequest load, LoadFacts facts) async {
    final nav = _navigator();
    if (nav == null || !nav.mounted) return false;
    // La pregunta sale en el navegador de arriba del todo: de ahí se quita.
    final root = Navigator.of(nav.context, rootNavigator: true);
    final under = AppHandoffHost.topOf(root);
    final box = AppHandoffHost.box;
    final from = load.peer?.name ?? load.sender?.name ?? '';
    // Lo que la TV protege no se nombra en su pantalla. Lo que no conoce lo
    // nombra con el título que dice el teléfono.
    final queue = load.effectiveQueue;
    final title = facts.protected || queue.isEmpty
        ? ''
        : queue[load.queueIndex.clamp(0, queue.length - 1)].title;
    final waiting = box.start(
        from: from,
        title: title,
        asksPin: true,
        withdraw: () {
          if (under != null && under.isActive && root.mounted) {
            root.popUntil((route) => identical(route, under));
          }
        });
    _loadPending = waiting.id;
    final overlay = root.overlay;
    if (overlay != null) {
      (_toast ??= CastToastPresenter()).show(
          overlay,
          CastNotice(CastNoticeKind.pinAsked, peerName: from, detail: title),
          until: waiting.deadline);
    }
    final ok = await showParentalPinDialog(nav.context);
    _toast?.hide();
    if (!box.alive(waiting.id)) return false; // caducó o la retiraron
    box.settle(waiting.id);
    return ok;
  }

  Future<bool> _hides(CastLoadRequest load, CastQueueItem item) =>
      CastPrivacy.hides(
        playlistId: _sourceOf(load)?.id ?? '',
        contentType: load.contentType,
        streamId: item.id,
        seriesId: load.seriesId,
        title: '${item.seriesTitle} ${item.title}',
      );

  Future<int> _resolveStart(CastLoadRequest load) async {
    final item = load.effectiveQueue[load.queueIndex];
    // Dónde se quedó en la TV también es historial.
    if (await _hides(load, item)) return load.startPositionMs;
    final pid = _sourceOf(load)?.id ?? castHistoryPlaylistId(load.deviceId);
    final WatchHistory? row = await WatchHistoryService()
        .getWatchHistory(pid, item.historyKey)
        .timeout(const Duration(seconds: 2), onTimeout: () => null);
    return chooseCastStart(
      phoneMs: load.startPositionMs,
      phoneAgeMs: load.positionAgeMs,
      tv: row,
      now: DateTime.now(),
    );
  }

  /// Responde por el MISMO socket que preguntó: otro móvil pudo tomar el control
  /// mientras se mezclaba, y su historial no es asunto suyo.
  Future<void> _onHistorySync(HistorySyncEvent event) async {
    final (socket, deviceId, items) = event;
    try {
      final hello = _service?.peerFor(socket)?.hello;
      final source = hello == null || hello.source.isEmpty
          ? null
          : matchCastSource(_playlists, source: hello.source);
      final r = await mergeAndReplyHistorySync(
          WatchHistoryService(), deviceId, items,
          playlistId: source?.id);
      if (r.written > 0) {
        EventBus().emit('tv_history_changed', null);
        if (source != null) EventBus().emit('history_changed', null);
      }
      _service?.sendMessageTo(
          socket, MsgType.historySync, encodeHistorySyncBody(r.reply));
    } catch (_) {/* un sync de historial nunca rompe el receptor */}
  }

  @override
  void dispose() {
    _networkTimer?.cancel();
    unawaited(_networkSub?.cancel());
    _lifecycle?.dispose();
    unawaited(_tearDown());
    super.dispose();
  }
}
