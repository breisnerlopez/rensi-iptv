// Panel «Enviar a…» / «Traer aquí»: aparatos con la app en la red, código de
// emparejado la primera vez y el resultado dicho con todas las letras. Todo se
// recorre con la cruceta; en el teléfono es una hoja.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

import '../../controllers/handoff_controller.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/localization_extension.dart';
import '../../models/playlist_content_model.dart';
import '../../repositories/user_preferences.dart';
import '../../services/app_state.dart';
import '../../services/cast/cast_device_name.dart';
import '../../services/cast/cast_handoff.dart';
import '../../services/cast/cast_trust_store.dart';
import '../../services/cast/handoff_client.dart';
import '../../services/cast/phone_sender_service.dart';
import '../../services/player_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../utils/responsive_helper.dart';
import '../tv/tv_field_traversal.dart';
import '../tv/tv_pin_pad.dart';
import 'cast_flow.dart' show CastPinField;
import 'cast_receiver_runtime.dart';
import 'handoff_host.dart';

/// Los aparatos emparejados, en el mismo almacén que usa el envío del teléfono.
class AppHandoffTrust implements HandoffTrust {
  const AppHandoffTrust([this._store = const CastTrustStore()]);
  final CastTrustStore _store;

  @override
  Future<Set<String>> ids() async =>
      {for (final t in await _store.all()) t.tvId};

  @override
  Future<String?> tokenFor(String deviceId) => _store.tokenFor(deviceId);

  @override
  Future<void> save(String deviceId, String token, {String name = ''}) =>
      _store.save(deviceId, token, name: name);
}

/// «Enviar y traer entre aparatos» está encendido en Ajustes.
Future<bool> handoffEnabled() async {
  try {
    return await UserPreferences.getCastHandoff();
  } catch (_) {
    return false; // sin preferencias: como de fábrica, apagado
  }
}

/// Cómo se presenta este aparato: el nombre con el que se anuncia si recibe, o
/// su modelo.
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
  return _prefs?.getBool('cast_handoff') ?? false;
}

/// Hay «Enviar a…» para [item] en este aparato.
bool canHandoff(ContentItem item) =>
    handoffOnNow() && handoffDraftOf(item) != null;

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
  final draft = handoffDraftOf(item,
      seriesTitle: seriesTitle, seriesId: seriesId, episode: episode);
  if (draft == null) return;
  await showHandoffSheet(context, draft: draft, positionMs: () => posMs);
}

/// «Enviar a…» desde el reproductor. [anchor] es un contexto de dentro de su
/// ruta: al enviar, esa ruta se cierra y suelta la conexión con el proveedor.
Future<void> sendFromPlayer(BuildContext anchor) async {
  final route = ModalRoute.of(anchor);
  final navigator = Navigator.of(anchor, rootNavigator: true);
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
  );
}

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

/// Abre el panel. Con [draft], «Enviar a…»; sin él, «Traer aquí».
///
/// [positionMs] y [stopLocal] solo cuando se llama desde el reproductor: por
/// dónde va y cómo se cierra al enviarlo.
Future<void> showHandoffSheet(
  BuildContext context, {
  HandoffDraft? draft,
  int Function()? positionMs,
  Future<void> Function()? stopLocal,
  bool overVideo = false,
}) async {
  final identity = await handoffIdentity();
  if (!context.mounted) return;
  final mode = draft == null ? HandoffMode.bring : HandoffMode.send;
  final controller = HandoffController(
    mode: mode,
    draft: draft,
    positionMs: positionMs,
    stopLocal: stopLocal,
    discover: _discover,
    newClient: () => HandoffClient(
      newChannel: PhoneSenderService.new,
      trust: const AppHandoffTrust(),
      identity: identity,
    ),
    host: AppHandoffHost.instance,
    ownId: CastReceiverRuntime.instance.tvId,
  );
  final bring = await showHandoffPanel(context, controller,
      overVideo: overVideo, offerBring: mode == HandoffMode.send);
  if (bring == true && context.mounted) {
    await showHandoffSheet(context, overVideo: overVideo);
  }
}

/// El panel sobre [controller], que se destruye al cerrarlo. Devuelve true si
/// se eligió «Traer aquí» desde el de enviar.
Future<bool?> showHandoffPanel(
  BuildContext context,
  HandoffController controller, {
  bool overVideo = false,
  bool offerBring = false,
}) async {
  final loc = context.loc;
  unawaited(controller.start());
  try {
    return await showRensiPanel<bool>(
      context,
      title: controller.mode == HandoffMode.send
          ? loc.env_send_title
          : loc.env_bring_title,
      overVideo: overVideo,
      builder: (_) => HandoffPanel(controller, offerBring: offerBring),
    );
  } finally {
    controller.dispose();
  }
}

/// Qué decir de cómo acabó.
String handoffMessage(
    AppLocalizations loc, HandoffMode mode, HandoffOutcome o) {
  final device = o.device.isEmpty ? loc.env_unknown_device : o.device;
  final bring = mode == HandoffMode.bring;
  return switch (o.code) {
    HandoffCode.opened => bring ? loc.env_brought(device) : loc.env_sent(device),
    HandoffCode.parental => loc.env_res_parental(device),
    HandoffCode.noSource =>
      bring ? loc.env_here_no_source(device) : loc.env_res_no_source(device),
    HandoffCode.otherSource => bring
        ? loc.env_here_other_source(device)
        : loc.env_res_other_source(device),
    HandoffCode.notFound =>
      bring ? loc.env_here_not_found(device) : loc.env_res_not_found(device),
    HandoffCode.off => loc.env_res_off(device),
    HandoffCode.busy => loc.env_res_busy(device),
    HandoffCode.nothing => loc.env_res_nothing(device),
    HandoffCode.unsupported ||
    HandoffCode.version =>
      loc.env_res_unsupported(device),
    HandoffCode.unreachable ||
    HandoffCode.timeout =>
      loc.env_res_unreachable(device),
    HandoffCode.self => loc.env_res_self,
    _ => loc.env_res_rejected(device),
  };
}

class HandoffPanel extends StatefulWidget {
  const HandoffPanel(this.controller, {super.key, this.offerBring = false});
  final HandoffController controller;

  /// Añade «Traer aquí» a la lista de aparatos.
  final bool offerBring;

  @override
  State<HandoffPanel> createState() => _HandoffPanelState();
}

class _HandoffPanelState extends State<HandoffPanel> {
  HandoffController get c => widget.controller;

  /// El primer elemento de cada paso: el foco va a él al cambiar de paso, o el
  /// mando se quedaría sin dónde estar.
  final _firsts = <HandoffPhase, FocusNode>{};
  FocusNode get _first =>
      _firsts.putIfAbsent(c.phase, () => FocusNode(debugLabel: 'relevo'));
  final _pinKey = FocusNode(debugLabel: 'relevo:1');
  HandoffPhase? _shown;
  String _pin = '';
  final _pinText = TextEditingController();

  @override
  void initState() {
    super.initState();
    c.addListener(_onChange);
    _onChange();
  }

  void _onChange() {
    if (!mounted) return;
    if (_shown != c.phase) {
      _shown = c.phase;
      _pin = '';
      _pinText.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final node = c.phase == HandoffPhase.pin && _isTv ? _pinKey : _first;
        if (node.context != null) node.requestFocus();
      });
    } else if (c.wrongPin) {
      _pin = '';
      _pinText.clear();
    }
    setState(() {});
  }

  bool get _isTv => RensiMetrics.of(context).isTv;

  @override
  void dispose() {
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
    return name.isEmpty ? context.loc.env_unknown_device : name;
  }

  List<Widget> _body(BuildContext context) {
    final loc = context.loc;
    switch (c.phase) {
      case HandoffPhase.searching:
        return [_Waiting(loc.env_searching)];
      case HandoffPhase.connecting:
        return [_Waiting(loc.env_connecting(_deviceName))];
      case HandoffPhase.working:
        return [
          _Waiting(c.mode == HandoffMode.send
              ? loc.env_sending(_deviceName)
              : loc.env_asking(_deviceName))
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
    return [
      if (devices.isEmpty) _Note(loc.env_none, detail: loc.env_none_help),
      for (final (i, d) in devices.indexed)
        RensiListRow(
          key: ValueKey('f:relevo:aparato:$i'),
          focusNode: i == 0 ? _first : null,
          autofocus: i == 0,
          icon: RensiIcons.cast,
          title: d.name,
          subtitle: c.isTrusted(d) ? loc.env_trusted : loc.env_needs_code,
          onPressed: () => c.choose(d),
        ),
      if (c.canStopLocal)
        RensiListRow.toggle(
          key: const ValueKey('f:relevo:seguir'),
          title: loc.env_keep_here,
          subtitle: loc.env_keep_here_help,
          subtitleLines: 2,
          on: c.keepPlaying,
          onChanged: (v) => c.keepPlaying = v,
        ),
      RensiListRow(
        key: const ValueKey('f:relevo:buscar'),
        focusNode: devices.isEmpty ? _first : null,
        autofocus: devices.isEmpty,
        title: loc.env_retry,
        onPressed: c.start,
      ),
      RensiListRow(
        key: const ValueKey('f:relevo:direccion'),
        title: loc.env_address,
        chevron: true,
        onPressed: () => _askAddress(context),
      ),
      if (widget.offerBring)
        RensiListRow(
          key: const ValueKey('f:relevo:traer'),
          title: loc.env_bring,
          subtitle: loc.env_bring_help,
          subtitleLines: 2,
          chevron: true,
          onPressed: () => Navigator.of(context).pop(true),
        ),
    ];
  }

  Future<void> _askAddress(BuildContext context) async {
    final loc = context.loc;
    final text = TextEditingController();
    final address = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(loc.env_address),
        content: TvFieldTraversal(child: TextField(
          controller: text,
          autofocus: true,
          autocorrect: false,
          keyboardType: TextInputType.url,
          textDirection: TextDirection.ltr,
          decoration: InputDecoration(
            hintText: '192.168.1.50',
            helperText: loc.env_address_help,
            helperMaxLines: 3,
          ),
          onSubmitted: (v) => Navigator.pop(dialog, v),
        )),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(loc.env_cancel)),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, text.text),
              child: Text(loc.env_connect)),
        ],
      ),
    );
    text.dispose();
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
      Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: RensiSpace.s2, vertical: RensiSpace.s2),
        child: Text(loc.env_pin_body(_deviceName),
            style: type.body.copyWith(color: colors.text2)),
      ),
      if (c.wrongPin)
        Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: RensiSpace.s2, vertical: RensiSpace.s1),
          child: Text(loc.env_pin_wrong,
              key: const ValueKey('relevo:codigo-mal'),
              style: type.body.copyWith(color: colors.errorText)),
        ),
      if (_isTv)
        Center(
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
      else
        Padding(
          padding: const EdgeInsets.symmetric(vertical: RensiSpace.s2),
          child: CastPinField(controller: _pinText, onComplete: _submitPin),
        ),
      RensiListRow(
        key: const ValueKey('f:relevo:otro'),
        title: loc.env_other_device,
        onPressed: c.start,
      ),
    ];
  }

  List<Widget> _done(BuildContext context, AppLocalizations loc) {
    final o = c.outcome!;
    final sent =
        o.ok && c.mode == HandoffMode.send && c.canStopLocal && !c.keepPlaying;
    return [
      _Note(
        handoffMessage(loc, c.mode, o),
        detail: sent
            ? loc.env_sent_stopped
            : (o.ok && o.title.isNotEmpty ? o.title : null),
        icon: o.ok ? RensiIcons.castOn : RensiIcons.error,
        error: !o.ok && o.code != HandoffCode.parental,
        key: ValueKey('relevo:resultado:${o.code}'),
      ),
      RensiListRow(
        key: const ValueKey('f:relevo:cerrar'),
        focusNode: _first,
        autofocus: true,
        title: loc.env_close,
        onPressed: () => Navigator.of(context).pop(false),
      ),
      if (!o.ok)
        RensiListRow(
          key: const ValueKey('f:relevo:otro'),
          title: loc.env_other_device,
          onPressed: c.start,
        ),
    ];
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = RensiColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: RensiSpace.s2, vertical: RensiSpace.s5),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(
                strokeWidth: 2, color: colors.accentText),
          ),
          const SizedBox(width: RensiSpace.s3),
          Expanded(
            child: Text(text,
                style: RensiType.of(context).body.copyWith(color: colors.text)),
          ),
        ],
      ),
    );
  }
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
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: RensiSpace.s2, vertical: RensiSpace.s3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (icon != null)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: RensiSpace.s3),
                child: Icon(icon,
                    color: error ? colors.errorText : colors.accentText),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(text, style: type.bodyStrong.copyWith(color: colors.text)),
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
