// Panel «Enviar a {aparato}» / «Traer aquí»: los aparatos con la app que se
// ven ahora en la wifi, el código la primera vez, la espera hasta que el otro
// reproduce y el resultado dicho con todas las letras. Todo se recorre con la
// cruceta; en el teléfono es una hoja. Nada se teclea con el teclado del
// sistema en la TV.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../controllers/handoff_controller.dart';
import '../../controllers/handoff_remote_send.dart';
import '../../l10n/app_localizations.dart';
import '../../screens/companion/companion_marks.dart';
import '../../l10n/localization_extension.dart';
import '../../models/playlist_content_model.dart';
import '../../repositories/user_preferences.dart';
import '../../services/app_lock.dart';
import '../../services/app_state.dart';
import '../../services/cast/cast_device_name.dart';
import '../../services/cast/cast_handoff.dart';
import '../../services/cast/cast_sender_channel.dart' show CastDevice;
import '../../services/cast/cast_trust_store.dart';
import '../../services/cast/handoff_client.dart';
import '../../services/cast/phone_sender_service.dart';
import '../../services/commands/app_commands.dart';
import '../../services/commands/areas/handoff_send_commands.dart';
import '../../services/commands/areas/text_commands.dart' show TvOnlyPrompts;
import '../../services/local_hub/hub_events.dart';
import '../../services/local_hub/hub_sessions.dart' show HubPermission;
import '../../services/player_state.dart';
import '../../utils/responsive_helper.dart';
import '../tv/tv_field_traversal.dart';
import '../tv/tv_pin_pad.dart';
import 'cast_flow.dart' show CastPinField;
import 'cast_receiver_runtime.dart';
import 'handoff_host.dart';
import 'handoff_notice.dart';

/// Los aparatos ya conectados, en el mismo almacén que usa el envío del
/// teléfono.
class AppHandoffTrust implements HandoffTrust {
  const AppHandoffTrust([this._store = const CastTrustStore()]);
  final CastTrustStore _store;

  @override
  Future<Set<String>> ids() async =>
      {for (final t in await _store.all()) t.tvId};

  @override
  Future<String?> tokenFor(String deviceId) => _store.tokenFor(deviceId);

  @override
  Future<void> save(String deviceId, String token, {String name = ''}) async {
    await _store.save(deviceId, token, name: name);
    await HandoffTargets.refresh();
  }
}

/// Un aparato al que ya se ha enviado alguna vez.
typedef HandoffTarget = ({String id, String name});

/// Los aparatos ya conectados, leídos de antemano para poder rotular
/// «Enviar a {aparato}» sin esperar. Antes de la primera lectura no hay
/// ninguno: el botón dice «Enviar a otro aparato…».
abstract final class HandoffTargets {
  static List<HandoffTarget> _known = const [];
  static bool _asked = false;

  /// De dónde se leen; las pruebas ponen los suyos.
  @visibleForTesting
  static Future<List<HandoffTarget>> Function() reader = _read;

  static Future<List<HandoffTarget>> _read() async => [
        for (final t in await const CastTrustStore().all())
          (id: t.tvId, name: t.name),
      ];

  static List<HandoffTarget> get known {
    if (!_asked) unawaited(refresh());
    return _known;
  }

  /// El único aparato conocido, si es solo uno y tiene nombre.
  static HandoffTarget? get only {
    final all = known;
    return all.length == 1 && all.single.name.isNotEmpty ? all.single : null;
  }

  static Future<void> refresh() async {
    _asked = true;
    try {
      _known = List.unmodifiable(await reader());
    } catch (_) {/* sin almacén seguro: como si no hubiera ninguno */}
  }

  @visibleForTesting
  static void reset([List<HandoffTarget> known = const []]) {
    _known = known;
    _asked = known.isNotEmpty;
    reader = _read;
  }
}

/// Olvida el aparato [deviceId] en los dos sentidos: este deja de poder
/// enviarle sin código, y él deja de poder enviar o traer nada aquí (se le
/// corta en el acto). Lo llama también «Mis aparatos» al olvidar uno. No lanza.
Future<void> forgetDeviceTrust(String deviceId,
    {CastReceiverRuntime? runtime}) async {
  if (deviceId.isEmpty) return;
  try {
    await const CastTrustStore().forget(deviceId);
  } catch (_) {/* sin almacén seguro no había nada que olvidar */}
  try {
    final r = runtime ?? CastReceiverRuntime.instance;
    for (final s in r.sessions.all.where((s) => s.deviceId == deviceId)) {
      await r.forget(s);
    }
  } catch (_) {/* sin receptor en marcha no había pase que retirar */}
  await HandoffTargets.refresh();
}

/// Enlaces a pantallas de otros frentes, que se cosen al arrancar.
abstract final class HandoffLinks {
  /// Abre «Mis aparatos». null = esa pantalla no está en esta app.
  static void Function(BuildContext context)? openMyDevices;
}

/// «Enviar a otro aparato y traer aquí» está encendido en Ajustes.
Future<bool> handoffEnabled() async {
  try {
    return await UserPreferences.getCastHandoff();
  } catch (_) {
    return false; // sin preferencias: como de fábrica, apagado
  }
}

/// Cómo se presenta este aparato ante los demás. Fuente única: al unirse con
/// «Mis aparatos» pasa a ser `DriveDevice.current()` (mismo id, mismo nombre).
Future<HandoffIdentity> handoffIdentity() async {
  var name = CastReceiverRuntime.instance.deviceName;
  if (name.isEmpty) {
    try {
      name = await CastDeviceName.model();
    } catch (_) {/* sin nombre: el otro dirá «otro aparato» */}
  }
  return HandoffIdentity(
    name: name,
    deviceId: await UserPreferences.getCastDeviceId(),
    source: handoffSourceOf(AppState.currentPlaylist),
    tv: ResponsiveHelper.isTelevisionDevice,
  );
}

SharedPreferences? _prefs;

/// Lo mismo sin esperar, para decidir si se pinta un botón. Antes de la primera
/// lectura dice que no, que es como viene de fábrica.
bool handoffOnNow() {
  unawaited(SharedPreferences.getInstance()
      .then<void>((p) => _prefs = p)
      .catchError((_) {}));
  final on = _prefs?.getBool('cast_handoff') ?? false;
  if (on) HandoffTargets.known; // que el rótulo ya sepa a quién
  return on;
}

/// Hay «Enviar a…» para [item] en este aparato. También cuando su lista se
/// cargó de un archivo: ahí el botón explica por qué no se puede, en vez de
/// faltar sin más.
bool canHandoff(ContentItem item) =>
    handoffOnNow() && handoffBlockerOf(item) != HandoffBlocker.localOnly;

/// Dice por qué no se puede enviar ni traer con una lista cargada de archivo.
Future<void> _explainListWithoutSource(BuildContext context) {
  final loc = context.loc;
  return showRensiDialog<bool>(
    context,
    title: loc.env_send_title,
    message: loc.env_blocked_list,
    actions: [
      RensiDialogAction(label: loc.env_close, value: true, autofocus: true)
    ],
  );
}

/// El nombre de un aparato dentro de una frase: aislado, para que en árabe un
/// nombre en letras latinas no desordene el resto.
String handoffName(String name) => '\u2068$name\u2069';

/// El rótulo del botón de enviar: «Enviar a {aparato}» si solo hay uno ya
/// conectado; si no, «Enviar a otro aparato…». En directo dice «este canal».
String handoffSendLabel(AppLocalizations loc, {bool live = false}) {
  final only = HandoffTargets.only;
  if (only == null) return live ? loc.env_send_channel_to : loc.env_send_to;
  final name = handoffName(only.name);
  return live ? loc.env_send_channel(name) : loc.env_send_device(name);
}

/// «Enviar a…» desde una ficha: nada se está reproduciendo aquí, así que el
/// otro aparato sigue por donde diga [posMs] (0 = su propio historial).
Future<void> sendFromDetail(
  BuildContext context,
  ContentItem item, {
  int posMs = 0,
  String seriesTitle = '',
  String? seriesId,
  int? episode,
}) async {
  if (handoffBlockerOf(item) == HandoffBlocker.listWithoutSource) {
    return _explainListWithoutSource(context);
  }
  final draft = handoffDraftOf(item,
      seriesTitle: seriesTitle, seriesId: seriesId, episode: episode);
  if (draft == null) return;
  await showHandoffSheet(context,
      draft: draft, positionMs: () => posMs, direct: true);
}

/// «Enviar a…» desde el reproductor. [anchor] es un contexto de dentro de su
/// ruta: cuando el otro ya reproduce, esa ruta se cierra y suelta la conexión
/// con el proveedor.
Future<void> sendFromPlayer(BuildContext anchor) async {
  final route = ModalRoute.of(anchor);
  final navigator = Navigator.of(anchor, rootNavigator: true);
  final playing = PlayerState.currentContent;
  if (playing != null &&
      handoffBlockerOf(playing) == HandoffBlocker.listWithoutSource) {
    return _explainListWithoutSource(navigator.context);
  }
  final draft = await handoffDraftOfPlaying();
  if (draft == null || !navigator.mounted) return;
  final live = draft.ref.contentType == 'live';
  await showHandoffSheet(
    navigator.context,
    draft: draft,
    positionMs: () => live
        ? 0
        : PlayerState.activePlayer?.state.position.inMilliseconds ?? 0,
    stopLocal: () => closePlayerRoute(route),
    overVideo: true,
    direct: true,
  );
}

/// «Traer aquí» desde Inicio, Ajustes o la pausa.
Future<void> bringHere(BuildContext context, {bool overVideo = false}) =>
    showHandoffSheet(context, overVideo: overVideo);

Future<List<CastDevice>> _discover() async {
  final finder = PhoneSenderService();
  try {
    return await finder
        .discover(timeout: const Duration(seconds: 4))
        .timeout(const Duration(seconds: 7));
  } finally {
    unawaited(finder.close().catchError((_) {}));
  }
}

/// Lo abierto aquí ya se ve: el motor reproduce y no está cargando.
Future<bool> _playingHere() async {
  final state = PlayerState.activePlayer?.state;
  return state != null && state.playing && !state.buffering;
}

/// Qué pide el panel al cerrarse.
sealed class HandoffNext {
  const HandoffNext();
}

/// «Traer aquí», elegido desde el panel de enviar.
class HandoffNextBring extends HandoffNext {
  const HandoffNextBring();
}

/// «Seguir aquí»: volver a traer lo recién enviado a [peer].
class HandoffNextBack extends HandoffNext {
  const HandoffNextBack(this.peer);
  final CastDevice peer;
}

/// Abre el panel. Con [draft], «Enviar a…»; sin él, «Traer aquí».
///
/// [positionMs] y [stopLocal] solo cuando se llama desde el reproductor: por
/// dónde va y cómo se cierra cuando el otro ya reproduce. Con [direct] y un
/// solo aparato ya conectado, va a él sin preguntar.
Future<void> showHandoffSheet(
  BuildContext context, {
  HandoffDraft? draft,
  int Function()? positionMs,
  Future<void> Function()? stopLocal,
  bool overVideo = false,
  bool direct = false,
  HandoffTarget? target,
}) async {
  final identity = await handoffIdentity();
  await HandoffTargets.refresh();
  if (!context.mounted) return;
  final mode = draft == null ? HandoffMode.bring : HandoffMode.send;
  final to = target ?? (direct ? HandoffTargets.only : null);
  final made = <HandoffController>[];
  final controller = _appController(
    identity,
    mode: mode,
    draft: draft,
    positionMs: positionMs,
    stopLocal: stopLocal,
    // El otro puso su PIN más tarde y ya se ve allí: aquí se paró; se dice.
    onLateParental: (moved) {
      if (!moved) return;
      final name = made.firstOrNull?.outcome?.device ?? to?.name ?? '';
      if (name.isEmpty) return;
      AppHandoffNotices.instance.info(
          (c) => c.loc.env_moved_to(handoffName(name)),
          showFor: const Duration(seconds: 10));
    },
    discover: _discover,
    preferId: to?.id ?? '',
    preferName: to?.name ?? '',
  );
  made.add(controller);
  final next = await showHandoffPanel(context, controller,
      overVideo: overVideo, offerBring: mode == HandoffMode.send);
  if (!context.mounted) return;
  switch (next) {
    case HandoffNextBring():
      await showHandoffSheet(context, overVideo: overVideo);
    case HandoffNextBack(:final peer):
      await showHandoffSheet(context,
          target: (id: peer.tvId, name: peer.name));
    case null:
      break;
  }
}

/// El controlador de la app: el mismo para el panel y para «Pasar a la otra
/// TV» pedido desde fuera.
HandoffController _appController(
  HandoffIdentity identity, {
  required HandoffMode mode,
  required Future<List<CastDevice>> Function() discover,
  HandoffDraft? draft,
  int Function()? positionMs,
  Future<void> Function()? stopLocal,
  String preferId = '',
  String preferName = '',
  void Function(bool moved)? onLateParental,
}) =>
    HandoffController(
      onLateParental: onLateParental,
      // El reproductor de aquí, no lo que se cuenta fuera (incógnito, oculto).
      localContent: () {
        final item = PlayerState.currentContent;
        return item == null || !PlayerState.isPlayerActive
            ? null
            : '${item.contentType.name}|${item.id}|${item.url}';
      },
      // No consta que el otro lo dejara: se dice aquí, sin tomar el foco.
      onStillThere: (device) => AppHandoffNotices.instance.info(
          (c) => c.loc.env_maybe_there(handoffName(
              device.isEmpty ? c.loc.env_unknown_device : device)),
          showFor: const Duration(seconds: 10)),
      mode: mode,
      draft: draft,
      positionMs: positionMs,
      stopLocal: stopLocal,
      playingHere: _playingHere,
      discover: discover,
      newClient: () => HandoffClient(
        newChannel: PhoneSenderService.new,
        trust: const AppHandoffTrust(),
        identity: identity,
        // Ninguna espera pasa de 12 s: dos intentos de 4 s para dar con el
        // aparato (uno dormido tarda en contestar) y 10 s por respuesta.
        attempts: 2,
        replyTimeout: const Duration(seconds: 10),
      ),
      host: AppHandoffHost.instance,
      ownId: CastReceiverRuntime.instance.tvId,
      preferId: preferId,
      preferName: preferName,
    );

/// Quién escucha cómo acabó un «Pasar a la otra TV» (tema `notice`): los
/// mismos que pueden pedirlo — miembros (la página y la app; la visita no)
/// con permiso de manejar — y solo con los dos interruptores encendidos.
bool handoffNoticeAllows(CommandContext c, {required bool on}) =>
    on &&
    CommandRoles.members.contains(c.role) &&
    c.can(HubPermission.control);

bool _sendAreaAdded = false;
CastReceiverRuntime? _sendRuntime;

/// Apunta en el receptor las órdenes `handoff.targets` y `handoff.send`
/// («Pasar a la otra TV» pedido desde la página o el móvil). Una vez al
/// arrancar; repetirlo no hace nada. Valen solo con «Conectar el móvil» Y
/// «Enviar a otro aparato» encendidos, y nunca con la app cerrada con PIN.
void registerHandoffSendArea() {
  if (_sendAreaAdded) return;
  _sendAreaAdded = true;
  bool on() {
    final r = _sendRuntime ?? CastReceiverRuntime.instance;
    return r.companionOn && r.handoffOn;
  }

  CastReceiverRuntime.beforeStart.add((runtime) {
    _sendRuntime = runtime;
    // Cómo acabó un `parental`: solo a quien puede manejar.
    AppCommands.instance.events
        .define(HubTopic.notice, (c) => handoffNoticeAllows(c, on: on()));
  });
  HandoffIdentity? identity;
  final host = HandoffRemoteSend(
    discover: _discover,
    trustedIds: const AppHandoffTrust().ids,
    ownId: () => (_sendRuntime ?? CastReceiverRuntime.instance).tvId,
    playing: () async {
      final item = PlayerState.currentContent;
      if (item == null || !PlayerState.isPlayerActive) {
        return (draft: null, block: RemoteSendBlock.nothing);
      }
      if (handoffBlockerOf(item) != HandoffBlocker.none) {
        return (draft: null, block: RemoteSendBlock.cannotMove);
      }
      identity = await handoffIdentity();
      final draft = await handoffDraftOfPlaying();
      return (
        draft: draft,
        block: draft == null ? RemoteSendBlock.nothing : RemoteSendBlock.none,
      );
    },
    onLate: (code, name) {
      if (AppLock.locked.value) return;
      unawaited(AppCommands.instance.events.publish(
          HubTopic.notice,
          (_) => {
                'kind': HandoffSendCode.noticeKind,
                'code': code,
                'name': name,
              }));
    },
    newController: (draft, to, onLateParental) => _appController(
      identity!,
      mode: HandoffMode.send,
      draft: draft,
      positionMs: () => draft.ref.contentType == 'live'
          ? 0
          : PlayerState.activePlayer?.state.position.inMilliseconds ?? 0,
      // Cierra el reproductor de aquí y deja dicho «Ahora se ve en…», con
      // «Seguir aquí» a mano.
      stopLocal: () => AppHandoffHost.instance.release(to: to.name),
      discover: () async => [to],
      preferId: to.tvId,
      preferName: to.name,
      onLateParental: onLateParental,
    ),
  );
  CastReceiverRuntime.areas.add(CommandArea(
    HandoffSendCommands.names,
    () => handoffSendCommands(
      host,
      enabled: on,
      locked: () => AppLock.locked.value,
    ),
  ));
}

/// El panel sobre [controller], que se destruye al cerrarlo.
Future<HandoffNext?> showHandoffPanel(
  BuildContext context,
  HandoffController controller, {
  bool overVideo = false,
  bool offerBring = false,
  Duration closeAfter = const Duration(seconds: 10),
}) async {
  final loc = context.loc;
  unawaited(controller.start());
  try {
    // Elegir aparato se puede hacer también con el mando del móvil; el paso
    // del código de otra tele, no (lo marca el propio panel).
    return await remoteNavigable(
        context,
        () => showRensiPanel<HandoffNext>(
              context,
              title: controller.mode == HandoffMode.send
                  ? (controller.live
                      ? loc.env_send_channel_title
                      : loc.env_send_title)
                  : loc.env_bring,
              overVideo: overVideo,
              builder: (_) => HandoffPanel(controller,
                  offerBring: offerBring, closeAfter: closeAfter),
            ));
  } finally {
    controller.dispose();
  }
}

/// Qué decir de cómo acabó: la frase y, debajo, qué pasa ahora o qué hacer.
({String text, String? detail}) handoffMessage(
    AppLocalizations loc, HandoffController c, HandoffOutcome o) {
  final device =
      handoffName(o.device.isEmpty ? loc.env_unknown_device : o.device);
  final bring = c.mode == HandoffMode.bring;
  // Lo que sigue igual tras un fallo: lo de aquí (al enviar desde el
  // reproductor) o lo de allí (al traer).
  final keeps = bring ? loc.env_there_keeps(device) : loc.env_here_keeps;
  final still = bring || c.stopsHere ? keeps : null;
  switch (o.code) {
    case HandoffCode.opened:
      if (bring) return (text: loc.env_brought(device), detail: o.title);
      return (
        text: o.stoppedHere ? loc.env_moved_to(device) : loc.env_sent(device),
        detail: o.live
            ? loc.env_live_note
            : (o.title.isEmpty ? null : o.title),
      );
    case HandoffCode.parental:
      return bring
          ? (text: loc.env_here_parental, detail: keeps)
          : (text: loc.env_res_parental(device), detail: still);
    case HandoffCode.noSource:
      return (
        text: bring
            ? loc.env_here_no_source(device)
            : loc.env_res_no_source(device),
        detail: still
      );
    case HandoffCode.otherSource:
      return (
        text: bring
            ? loc.env_here_other_source(device)
            : loc.env_res_other_source(device),
        detail: still
      );
    case HandoffCode.notFound:
      return (
        text: bring
            ? loc.env_here_not_found(device)
            : loc.env_res_not_found(device),
        detail: still
      );
    case HandoffLocal.noPlayback:
      return (
        text: bring
            ? loc.env_here_no_playback
            : loc.env_res_no_playback(device),
        detail: '${still == null ? '' : '$still '}${loc.env_three_hint}'
      );
    case HandoffCode.off:
      return (text: loc.env_res_off(device), detail: still);
    case HandoffCode.busy:
      return (text: loc.env_res_busy(device), detail: still);
    case HandoffCode.nothing:
      return (text: loc.env_res_nothing(device), detail: null);
    case HandoffCode.unsupported:
    case HandoffCode.version:
      return (text: loc.env_res_unsupported(device), detail: still);
    case HandoffCode.unreachable:
    case HandoffCode.timeout:
      return (text: loc.env_res_unreachable(device), detail: still);
    case HandoffLocal.absent:
      return (text: loc.env_res_absent(device), detail: still);
    case HandoffCode.self:
      return (text: loc.env_res_self, detail: null);
    default:
      return (text: loc.env_res_rejected(device), detail: still);
  }
}

class HandoffPanel extends StatefulWidget {
  const HandoffPanel(
    this.controller, {
    super.key,
    this.offerBring = false,
    this.closeAfter = const Duration(seconds: 10),
  });
  final HandoffController controller;

  /// Añade «Traer aquí» a la lista de aparatos.
  final bool offerBring;

  /// Cuánto se queda el acierto antes de cerrarse solo. Con un lector de
  /// pantalla activo no se cierra solo.
  final Duration closeAfter;

  @override
  State<HandoffPanel> createState() => _HandoffPanelState();
}

class _HandoffPanelState extends State<HandoffPanel> {
  HandoffController get c => widget.controller;

  /// El primer elemento de cada paso: el foco va a él al cambiar de paso, o el
  /// mando se quedaría sin dónde estar.
  final _firsts = <HandoffPhase, FocusNode>{};
  FocusNode get _first =>
      _firsts.putIfAbsent(c.phase, () => FocusNode(debugLabel: 'enviar'));
  final _pinKey = FocusNode(debugLabel: 'enviar:1');
  HandoffPhase? _shown;
  String _pin = '';
  final _pinText = TextEditingController();
  Timer? _closing;

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    _onChange();
  }

  /// El paso del código de otra tele es solo de quien está delante: un móvil
  /// no conecta dos televisores por su cuenta. El resto del panel sí se
  /// recorre desde el móvil.
  Object? _tvOnly;

  void _markTvOnly(bool on) {
    final open = _tvOnly;
    if (on && open == null) {
      _tvOnly = TvOnlyPrompts.enter('codigo-tv');
    } else if (!on && open != null) {
      _tvOnly = null;
      TvOnlyPrompts.leave(open);
    }
  }

  void _onChange() {
    if (!mounted) return;
    _markTvOnly(c.phase == HandoffPhase.pin);
    if (_shown != c.phase) {
      _shown = c.phase;
      _pin = '';
      _pinText.clear();
      _closing?.cancel();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final node = c.phase == HandoffPhase.pin && _isTv ? _pinKey : _first;
        if (node.context != null) node.requestFocus();
        if (c.phase == HandoffPhase.done) _afterDone();
      });
    } else if (c.wrongPin) {
      _pin = '';
      _pinText.clear();
    }
    setState(() {});
  }

  /// Hecho: lo traído ya está delante y el panel sobra; lo enviado se dice
  /// [HandoffPanel.closeAfter] y se cierra solo.
  void _afterDone() {
    final o = c.outcome;
    if (o == null) return;
    final bring = c.mode == HandoffMode.bring;
    if (bring && (o.ok || o.code == HandoffCode.parental)) {
      // Encima ya está el reproductor (o el PIN): se quita sin tocarlos.
      if (o.ok) {
        RensiToast.show(context, handoffMessage(context.loc, c, o).text,
            icon: RensiIcons.castOn);
      }
      return _close();
    }
    if (!o.ok) return;
    // Quien usa un lector de pantalla decide cuándo cerrar.
    if (MediaQuery.accessibleNavigationOf(context)) return;
    _closing = Timer(widget.closeAfter, _close);
  }

  /// Cierra el panel, esté o no encima de todo.
  void _close([HandoffNext? next]) {
    _closing?.cancel();
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      Navigator.of(context).pop(next);
    } else {
      route.navigator?.removeRoute(route);
    }
  }

  bool get _isTv => RensiMetrics.of(context).isTv;

  @override
  void dispose() {
    _markTvOnly(false);
    _closing?.cancel();
    c.removeListener(_onChange);
    for (final node in _firsts.values) {
      node.dispose();
    }
    _pinKey.dispose();
    _pinText.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => KeyedSubtree(
        key: ValueKey(c.phase),
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: _body(context),
        ),
      );

  String get _deviceName {
    final name = c.device?.name ?? '';
    return handoffName(name.isEmpty ? context.loc.env_unknown_device : name);
  }

  List<Widget> _body(BuildContext context) {
    final loc = context.loc;
    final send = c.mode == HandoffMode.send;
    switch (c.phase) {
      case HandoffPhase.searching:
        return [_Waiting(loc.env_searching)];
      case HandoffPhase.connecting:
        return [_Waiting(loc.env_connecting(_deviceName))];
      case HandoffPhase.working:
        return [
          _Waiting(send
              ? loc.env_sending(_deviceName)
              : loc.env_asking(_deviceName))
        ];
      case HandoffPhase.confirming:
        return [
          _Waiting(
            send ? loc.env_waiting_there(_deviceName) : loc.env_waiting_here,
            detail: send
                ? (c.stopsHere ? loc.env_waiting_there_note : null)
                : loc.env_waiting_here_note(_deviceName),
          )
        ];
      case HandoffPhase.devices:
        return _devices(context, loc);
      case HandoffPhase.pin:
        return _pinBody(context, loc);
      case HandoffPhase.done:
        return _done(context, loc);
    }
  }

  List<Widget> _devices(BuildContext context, AppLocalizations loc) {
    final devices = c.devices;
    final myDevices = HandoffLinks.openMyDevices;
    return [
      if (devices.isEmpty)
        _Note(loc.env_none,
            detail: loc.env_none_help,
            key: const ValueKey('enviar:ninguno'))
      else if (c.live)
        _Hint(loc.env_live_note),
      for (final (i, d) in devices.indexed)
        RensiListRow(
          key: ValueKey('f:enviar:aparato:$i'),
          focusNode: i == 0 ? _first : null,
          autofocus: i == 0,
          icon: RensiIcons.cast,
          title: d.name.isEmpty ? loc.env_unknown_device : d.name,
          subtitle: c.isTrusted(d) ? loc.env_trusted : loc.env_needs_code,
          subtitleLines: 2,
          onPressed: () => c.choose(d),
        ),
      RensiListRow(
        key: const ValueKey('f:enviar:buscar'),
        focusNode: devices.isEmpty ? _first : null,
        autofocus: devices.isEmpty,
        icon: RensiIcons.refresh,
        title: loc.env_retry,
        onPressed: c.chooseOther,
      ),
      if (widget.offerBring)
        RensiListRow(
          key: const ValueKey('f:enviar:traer'),
          title: loc.env_bring,
          subtitle: loc.env_bring_help,
          subtitleLines: 2,
          chevron: true,
          onPressed: () => _close(const HandoffNextBring()),
        ),
      // La búsqueda por la red falla en wifis que aíslan los aparatos: queda
      // escribir la dirección que el otro enseña en Ajustes.
      RensiListRow(
        key: const ValueKey('f:enviar:direccion'),
        title: loc.env_address,
        chevron: true,
        onPressed: () => _askAddress(context),
      ),
      if (myDevices != null)
        RensiListRow(
          key: const ValueKey('f:enviar:mis-aparatos'),
          title: loc.env_my_devices,
          chevron: true,
          onPressed: () {
            final nav = Navigator.of(context, rootNavigator: true);
            _close();
            myDevices(nav.context);
          },
        ),
      if (devices.isEmpty)
        RensiListRow(
          key: const ValueKey('f:enviar:cerrar'),
          title: loc.env_close,
          onPressed: _close,
        ),
    ];
  }

  Future<void> _askAddress(BuildContext context) async {
    final loc = context.loc;
    final text = TextEditingController();
    void done(BuildContext dialog, [String? value]) {
      // El teclado del sistema se cierra aquí: si no, se queda abierto
      // encima de las teclas del código que viene después.
      FocusManager.instance.primaryFocus?.unfocus();
      unawaited(SystemChannels.textInput.invokeMethod<void>('TextInput.hide'));
      Navigator.pop(dialog, value);
    }

    final address = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(loc.env_address),
        // En la TV el campo coge el foco al abrirse y OK empieza a escribir
        // (así el teclado no salta solo ni atrapa la cruceta).
        content: TvFieldTraversal(
          child: TextField(
            key: const ValueKey('enviar:direccion'),
            controller: text,
            autofocus: true,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(
              hintText: '192.168.1.50',
              helperText: loc.env_address_help,
              helperMaxLines: 3,
            ),
            onSubmitted: (v) => done(dialog, v),
          ),
        ),
        actions: [
          TextButton(
              key: const ValueKey('f:enviar:direccion-cancelar'),
              onPressed: () => done(dialog),
              child: Text(loc.env_cancel)),
          FilledButton(
              key: const ValueKey('f:enviar:direccion-conectar'),
              onPressed: () => done(dialog, text.text),
              child: Text(loc.cst_connect)),
        ],
      ),
    );
    // El diálogo aún se está cerrando: el controlador se suelta después.
    WidgetsBinding.instance.addPostFrameCallback((_) => text.dispose());
    if (address == null || !context.mounted) return;
    if (!c.chooseAddress(address)) {
      RensiToast.show(context, loc.env_address_invalid, isError: true);
    }
  }

  void _submitPin(String pin) {
    if (pin.length == CastPinField.length) unawaited(c.submitPin(pin));
  }

  List<Widget> _pinBody(BuildContext context, AppLocalizations loc) {
    final colors = RensiColors.of(context);
    final type = RensiType.of(context);
    return [
      Semantics(
        liveRegion: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: RensiSpace.s2, vertical: RensiSpace.s2),
          child: Text(loc.env_pin_body(_deviceName),
              style: type.body.copyWith(color: colors.text2)),
        ),
      ),
      if (c.wrongPin)
        Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: RensiSpace.s2, vertical: RensiSpace.s1),
            child: Text(loc.env_pin_wrong,
                key: const ValueKey('enviar:codigo-mal'),
                style: type.body.copyWith(color: colors.errorText)),
          ),
        ),
      // Las cifras van siempre de izquierda a derecha, también en árabe.
      Directionality(
        textDirection: TextDirection.ltr,
        child: _isTv
            ? Center(
                child: TvPinPad(
                  value: _pin,
                  maxLength: CastPinField.length,
                  firstKey: _pinKey,
                  onChanged: (v) {
                    setState(() => _pin = v);
                    _submitPin(v);
                  },
                  onSubmit: () => _submitPin(_pin),
                ),
              )
            : Padding(
                padding: const EdgeInsets.symmetric(vertical: RensiSpace.s2),
                child:
                    CastPinField(controller: _pinText, onComplete: _submitPin),
              ),
      ),
      RensiListRow(
        key: const ValueKey('f:enviar:otro'),
        title: loc.env_other,
        onPressed: c.chooseOther,
      ),
    ];
  }

  List<Widget> _done(BuildContext context, AppLocalizations loc) {
    final o = c.outcome!;
    final said = handoffMessage(loc, c, o);
    final peer = o.peer;
    final asksPin = o.code == HandoffCode.parental;
    final note = _Note(
      said.text,
      detail: said.detail,
      icon: o.ok ? RensiIcons.castOn : (asksPin ? null : RensiIcons.error),
      error: !o.ok && !asksPin,
      key: ValueKey('enviar:resultado:${o.code}'),
    );
    if (o.ok || asksPin) {
      return [
        note,
        // El foco nace en «Cerrar»: un OK que iba a otra cosa solo cierra.
        RensiListRow(
          key: const ValueKey('f:enviar:cerrar'),
          focusNode: _first,
          autofocus: true,
          title: loc.env_close,
          onPressed: _close,
        ),
        if (o.ok && o.stoppedHere && peer != null)
          RensiListRow(
            key: const ValueKey('f:enviar:seguir-aqui'),
            title: loc.env_stay_here,
            subtitle: loc.env_stay_here_help(handoffName(peer.name)),
            subtitleLines: 2,
            onPressed: () => _close(HandoffNextBack(peer)),
          ),
      ];
    }
    final again = peer != null && o.code != HandoffCode.self;
    return [
      note,
      if (again)
        RensiListRow(
          key: const ValueKey('f:enviar:reintentar'),
          focusNode: _first,
          autofocus: true,
          icon: RensiIcons.refresh,
          title: loc.env_again,
          onPressed: () => c.choose(peer),
        ),
      RensiListRow(
        key: const ValueKey('f:enviar:otro'),
        focusNode: again ? null : _first,
        autofocus: !again,
        title: loc.env_other,
        onPressed: c.chooseOther,
      ),
      RensiListRow(
        key: const ValueKey('f:enviar:cerrar'),
        title: loc.env_close,
        onPressed: _close,
      ),
    ];
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting(this.text, {this.detail});
  final String text;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final colors = RensiColors.of(context);
    final type = RensiType.of(context);
    return Semantics(
      liveRegion: true,
      container: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: RensiSpace.s2, vertical: RensiSpace.s5),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 20,
              child: ExcludeSemantics(
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: colors.accentText),
              ),
            ),
            const SizedBox(width: RensiSpace.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(text, style: type.body.copyWith(color: colors.text)),
                  if (detail != null)
                    Padding(
                      padding: const EdgeInsets.only(top: RensiSpace.s1),
                      child: Text(detail!,
                          style: type.body.copyWith(color: colors.text2)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Una línea de aviso sobre la lista (no recibe el foco).
class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: RensiSpace.s2, vertical: RensiSpace.s2),
        child: Text(text,
            style: RensiType.of(context)
                .body
                .copyWith(color: RensiColors.of(context).text2)),
      );
}

class _Note extends StatelessWidget {
  const _Note(this.text,
      {super.key, this.detail, this.icon, this.error = false});
  final String text;
  final String? detail;
  final IconData? icon;
  final bool error;

  @override
  Widget build(BuildContext context) {
    final colors = RensiColors.of(context);
    final type = RensiType.of(context);
    return Semantics(
      liveRegion: true,
      container: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: RensiSpace.s2, vertical: RensiSpace.s3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (icon != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: RensiSpace.s3),
                child: ExcludeSemantics(
                  child: Icon(icon,
                      color: error ? colors.errorText : colors.accentText),
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text, style: type.bodyStrong.copyWith(color: colors.text)),
                  if (detail != null && detail!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: RensiSpace.s1),
                      child: Text(detail!,
                          style: type.body.copyWith(color: colors.text2)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
