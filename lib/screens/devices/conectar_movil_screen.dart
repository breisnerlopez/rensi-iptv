// «Conectar el móvil»: la única pantalla de la TV para dejar que un teléfono
// la maneje. El interruptor (nace apagado), el código —y el QR cuando lo
// haya—, en qué estado está, y los teléfonos recordados con su último uso y
// «Olvidar este móvil», que corta en el acto. Todo con el mando.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart' show DriveQr;

import '../../l10n/app_localizations.dart';
import '../../l10n/localization_extension.dart';
import '../../services/commands/app_commands.dart';
import '../../services/local_hub/hub_sessions.dart';
import '../../widgets/cast/cast_receiver_runtime.dart';
import '../../widgets/cast/handoff_sheet.dart';
import '../companion/companion_marks.dart';
import 'conectar_movil_model.dart';

/// Abre «Conectar el móvil» (desde Ajustes, desde «Mis aparatos» o desde la
/// tecla «Escribir con el móvil» de un campo).
Future<void> openConectarMovil(BuildContext context,
        {CastReceiverRuntime? runtime}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'conectar-movil'),
      builder: (_) => ConectarMovilScreen(runtime: runtime),
    ));

/// «Último uso: hace 5 min», sin plurales que fallen en ruso o árabe.
String phoneLastUsed(BuildContext context, DateTime seen, {DateTime? now}) {
  final loc = context.loc;
  final ago = (now ?? DateTime.now()).difference(seen);
  if (ago.inMinutes < 1) return loc.env_phone_seen_now;
  if (ago.inMinutes < 60) return loc.env_phone_seen_min(ago.inMinutes);
  if (ago.inHours < 24) return loc.env_phone_seen_h(ago.inHours);
  return loc.env_phone_seen_on(
      MaterialLocalizations.of(context).formatMediumDate(seen));
}

class ConectarMovilScreen extends StatefulWidget {
  const ConectarMovilScreen({super.key, this.model, this.runtime, this.now});

  /// El receptor cuyos pases se enseñan, si no se da [model]. null = el de
  /// la app.
  final CastReceiverRuntime? runtime;

  /// null = el de esta TV.
  final ConectarMovilModel? model;

  /// El reloj, para las pruebas.
  final DateTime Function()? now;

  @override
  State<ConectarMovilScreen> createState() => _ConectarMovilScreenState();
}

class _ConectarMovilScreenState extends State<ConectarMovilScreen> {
  late final ConectarMovilModel _model =
      widget.model ?? (_own = RuntimeConectarMovil(widget.runtime));
  RuntimeConectarMovil? _own;
  Timer? _minute;

  @override
  void initState() {
    super.initState();
    _model.addListener(_changed);
    // «hace 5 min» se queda viejo sin que nada cambie.
    _minute = Timer.periodic(const Duration(minutes: 1), (_) => _changed());
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _minute?.cancel();
    _model.removeListener(_changed);
    _own?.dispose();
    super.dispose();
  }

  DateTime get _now => (widget.now ?? DateTime.now)();

  String _nameOf(AppLocalizations loc, HubSession s) => s.name.isNotEmpty
      ? s.name
      : (isTvSession(s) ? loc.env_unknown_device : loc.env_phone_unnamed);

  String _lineOf(BuildContext context, HubSession s) {
    final loc = context.loc;
    final twins = _twins(s);
    final last = twins
        .map((t) => t.lastUsedAt)
        .reduce((a, b) => a.isAfter(b) ? a : b);
    final when = twins.any(_model.isConnected)
        ? loc.env_phone_now
        : phoneLastUsed(context, last, now: _now);
    final used = twins.length > 1
        ? '$when · ${loc.env_phone_times(twins.length)}'
        : when;
    return switch (s.role) {
      CommandRole.guest => '${loc.env_phone_kind_guest(TimeOfDay.fromDateTime(
            s.pairedAt.add(const Duration(hours: 12)),
          ).format(context))} · $used',
      CommandRole.web => '${loc.env_phone_kind_web} · $used',
      _ => used,
    };
  }

  /// Todos los pases de ese aparato.
  List<HubSession> _twins(HubSession s) =>
      [for (final o in _model.sessions) if (sameDevice(o, s)) o];

  /// Lo que puede ese aparato y «Olvidar», en un panel.
  Future<void> _open(HubSession s) async {
    final loc = context.loc;
    final forget = await showRensiPanel<bool>(
      context,
      title: loc.env_perm_title(handoffName(_nameOf(loc, s))),
      builder: (_) => _DevicePanel(model: _model, id: s.id, tv: isTvSession(s)),
    );
    if (forget == true && mounted) await _forget(s);
  }

  Future<void> _forget(HubSession s) async {
    final loc = context.loc;
    final name = handoffName(_nameOf(loc, s));
    final ok = await showRensiDialog<bool>(
      context,
      title: loc.env_phone_forget_title(name),
      message: loc.env_phone_forget_body,
      actions: [
        RensiDialogAction(label: loc.env_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: isTvSession(s) ? loc.env_device_forget : loc.env_phone_forget,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true) return;
    // Con todos sus pases: si quedara uno, seguiría entrando.
    for (final t in _twins(s)) {
      await _model.forget(t);
    }
    if (!mounted) return;
    RensiToast.show(context, loc.env_phone_forgotten(name),
        icon: RensiIcons.check);
  }

  Future<void> _forgetAll() async {
    final loc = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: loc.env_phone_forget_all_title,
      message: loc.env_phone_forget_all_body,
      actions: [
        RensiDialogAction(label: loc.env_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: loc.env_phone_forget_all,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true) return;
    await _model.forgetAll();
    if (!mounted) return;
    RensiToast.show(context, loc.env_phone_all_forgotten,
        icon: RensiIcons.check);
  }

  // Toda la pantalla es de quien está delante: aquí se decide quién entra
  // (interruptores), qué puede cada aparato y a quién se olvida. Un móvil ya
  // conectado no la maneja con sus teclas.
  @override
  Widget build(BuildContext context) =>
      TvOnlyScreen(reason: 'conectar-movil', child: _content(context));

  Widget _content(BuildContext context) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    final state = _model.state;
    final all = _model.sessions;
    // Una fila por aparato: sus pases repetidos se pintan juntos.
    final devices = onePerDevice(all);
    final phones = [for (final s in devices) if (!isTvSession(s)) s];
    final tvs = [for (final s in devices) if (isTvSession(s)) s];
    final myDevices = HandoffLinks.openMyDevices;

    final rows = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        RensiRowGroup(children: [
          RensiListRow.toggle(
            key: const ValueKey('f:conectar-movil:interruptor'),
            title: loc.env_phone_title,
            subtitle: loc.env_phone_switch_help,
            subtitleLines: 5,
            autofocus: true,
            on: _model.on,
            onChanged: _model.setOn,
          ),
          if (_model.on && _model.webAvailable)
            RensiListRow.toggle(
              key: const ValueKey('f:conectar-movil:navegador'),
              title: loc.env_phone_web_title,
              subtitle: loc.env_phone_web_help,
              // Entero también con letra grande: avisa de que va sin cifrar.
              subtitleLines: 7,
              on: _model.webOn,
              onChanged: _model.setWebOn,
            ),
        ]),
        const SizedBox(height: RensiSpace.s4),
        if (phones.isEmpty)
          _Empty(
            key: const ValueKey('conectar-movil:ninguno'),
            title: _model.restored ? loc.env_phone_restored : loc.env_phone_none,
            help: _model.restored
                ? loc.env_phone_restored_help
                : loc.env_phone_none_help,
          )
        else
          RensiRowGroup(title: loc.env_phone_list, children: [
            for (final s in phones)
              RensiListRow(
                key: ValueKey('f:conectar-movil:movil:${phones.indexOf(s)}'),
                title: _nameOf(loc, s),
                subtitle: _lineOf(context, s),
                subtitleLines: 2,
                chevron: true,
                onPressed: () => _open(s),
              ),
          ]),
        if (tvs.isNotEmpty) ...[
          const SizedBox(height: RensiSpace.s4),
          RensiRowGroup(title: loc.env_phone_tvs, children: [
            for (final s in tvs)
              RensiListRow(
                key: ValueKey('f:conectar-movil:tele:${tvs.indexOf(s)}'),
                title: _nameOf(loc, s),
                subtitle: _lineOf(context, s),
                subtitleLines: 2,
                chevron: true,
                onPressed: () => _open(s),
              ),
          ]),
        ],
        if (all.length > 1 || myDevices != null) ...[
          const SizedBox(height: RensiSpace.s4),
          RensiRowGroup(children: [
            if (all.length > 1)
              RensiListRow(
                key: const ValueKey('f:conectar-movil:todos'),
                title: loc.env_phone_forget_all,
                destructive: true,
                onPressed: _forgetAll,
              ),
            if (myDevices != null)
              RensiListRow(
                key: const ValueKey('f:conectar-movil:mis-aparatos'),
                title: loc.env_my_devices,
                chevron: true,
                onPressed: () => myDevices(context),
              ),
          ]),
        ],
      ],
    );

    final how = _How(model: _model, state: state);
    final heading = Semantics(
      header: true,
      child: Text(loc.env_phone_title, style: t.heading),
    );
    final intro =
        Text(loc.env_phone_intro, style: t.body.copyWith(color: c.text2));

    return RensiScreen(
      child: LayoutBuilder(builder: (context, screen) {
        final width = screen.maxWidth - m.screenPadding.horizontal;
        final height = screen.maxHeight - m.screenPadding.vertical;
        // En la TV (ancha y con alto conocido) nada de «cómo conectar» queda
        // por debajo de la pantalla: esa mitad no tiene nada que enfocar, así
        // que con el mando no se podría bajar hasta ella. Se queda quieta y
        // entera a un lado —si no cabe a su tamaño (letra grande, idiomas
        // largos), se encoge lo justo— y lo que se recorre con el mando (los
        // interruptores y los aparatos) baja por su cuenta al otro lado.
        if (width >= 720 && height.isFinite && height >= 360) {
          return Padding(
            key: const ValueKey('conectar-movil:fija'),
            padding: m.screenPadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                heading,
                const SizedBox(height: RensiSpace.s3),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 13, child: _Whole(child: how)),
                      const SizedBox(width: RensiSpace.s6),
                      Expanded(
                        flex: 9,
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              intro,
                              const SizedBox(height: RensiSpace.s4),
                              rows,
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        }
        // Estrecha (o sin alto conocido): una columna que se desliza con el
        // dedo.
        return SingleChildScrollView(
          padding: m.screenPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              heading,
              const SizedBox(height: RensiSpace.s2),
              intro,
              const SizedBox(height: RensiSpace.s5),
              how,
              const SizedBox(height: RensiSpace.s5),
              rows,
            ],
          ),
        );
      }),
    );
  }
}

/// Su hijo entero dentro del hueco que haya: a su tamaño si cabe y, si no,
/// encogido lo justo. Nunca cortado ni fuera de la pantalla.
class _Whole extends StatelessWidget {
  const _Whole({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => SizedBox(
          width: box.maxWidth,
          height: box.maxHeight,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.topStart,
            child: SizedBox(width: box.maxWidth, child: child),
          ),
        ),
      );
}

/// Cómo conectar: los pasos y el código, o por qué ahora no se puede y qué
/// hacer. Siempre en texto; se anuncia al cambiar.
class _How extends StatelessWidget {
  const _How({required this.model, required this.state});
  final ConectarMovilModel model;
  final ConectarMovilState state;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);

    Widget said(String text, {Key? key}) => Semantics(
          liveRegion: true,
          child: Text(text,
              key: key, style: t.bodyLarge.copyWith(color: c.text)),
        );

    switch (state) {
      case ConectarMovilState.off:
        return said(loc.env_phone_off,
            key: const ValueKey('conectar-movil:apagado'));
      case ConectarMovilState.starting:
        return Row(children: [
          const RensiLoadingDots(),
          const SizedBox(width: RensiSpace.s3),
          Expanded(child: said(loc.env_phone_status_starting)),
        ]);
      case ConectarMovilState.needsReceive:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            said(loc.env_phone_need_receive(loc.cst_channel_receive),
                key: const ValueKey('conectar-movil:sin-recibir')),
            const SizedBox(height: RensiSpace.s3),
            RensiButton.primary(
              key: const ValueKey('f:conectar-movil:recibir'),
              label: loc.env_phone_turn_on,
              onPressed: model.enableReceiving,
            ),
          ],
        );
      case ConectarMovilState.noWifi:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            said(loc.env_phone_no_wifi,
                key: const ValueKey('conectar-movil:sin-wifi')),
            const SizedBox(height: RensiSpace.s3),
            RensiButton.primary(
              key: const ValueKey('f:conectar-movil:reintentar'),
              label: loc.env_again,
              onPressed: model.retry,
            ),
          ],
        );
      case ConectarMovilState.ready:
        final tv = handoffName(
            model.tvName.isEmpty ? 'Rensi TV' : model.tvName);
        final invite = model.invite;
        final waiting = Semantics(
          liveRegion: true,
          child: Text(loc.env_phone_status_ready,
              key: const ValueKey('conectar-movil:esperando'),
              style: t.body.copyWith(color: c.text2)),
        );
        final note = Text(loc.env_phone_code_note,
            style: t.caption.copyWith(color: c.text2));
        if (invite == null) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (model.webAvailable && model.webOn)
                Padding(
                  padding: const EdgeInsets.only(bottom: RensiSpace.s2),
                  child: Semantics(
                    header: true,
                    child: Text(loc.env_phone_app_title, style: t.bodyStrong),
                  ),
                ),
              Text(loc.env_phone_step1, style: t.bodyLarge),
              const SizedBox(height: RensiSpace.s1),
              Text(loc.env_phone_step2(tv), style: t.bodyLarge),
              const SizedBox(height: RensiSpace.s1),
              Text(loc.env_phone_step3, style: t.bodyLarge),
              const SizedBox(height: RensiSpace.s3),
              PairingCode(model.code),
              const SizedBox(height: RensiSpace.s2),
              note,
              const SizedBox(height: RensiSpace.s3),
              waiting,
            ],
          );
        }
        // Con el navegador encendido hay dos maneras, cada una en su franja:
        // arriba la app (pasos a un lado, su código al otro) y abajo el
        // navegador (el QR a un lado; la dirección y su código al otro). Así
        // las dos caben en una pantalla de TV sin bajar.
        final steps = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              child: Text(loc.env_phone_app_title, style: t.bodyStrong),
            ),
            const SizedBox(height: RensiSpace.s1),
            Text(loc.env_phone_step1, style: t.body),
            Text(loc.env_phone_step2(tv), style: t.body),
            Text(loc.env_phone_step3, style: t.body),
          ],
        );
        final appCode = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            PairingCode(model.code),
            const SizedBox(height: RensiSpace.s1),
            note,
          ],
        );
        final qr = DriveQr(
          key: const ValueKey('conectar-movil:qr'),
          data: invite.uri.toString(),
          label: loc.env_phone_qr_label(tv),
          size: _qrSize,
        );
        final web = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Semantics(
              header: true,
              child: Text(loc.env_phone_web_title, style: t.bodyStrong),
            ),
            const SizedBox(height: RensiSpace.s1),
            Text(loc.env_phone_web_how, style: t.body),
            const SizedBox(height: RensiSpace.s2),
            // La dirección sin el secreto del QR, siempre de izquierda a
            // derecha.
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(
                invite.uri.removeFragment().replace(path: '').toString(),
                key: const ValueKey('conectar-movil:direccion'),
                style: t.bodyStrong.copyWith(color: c.text),
              ),
            ),
            const SizedBox(height: RensiSpace.s1),
            PairingCode(invite.code,
                key: const ValueKey('conectar-movil:codigo-navegador'),
                textKey: const ValueKey('conectar-movil:codigo-web')),
            const SizedBox(height: RensiSpace.s1),
            Text(loc.env_phone_web_expires,
                style: t.caption.copyWith(color: c.text2)),
          ],
        );
        return LayoutBuilder(builder: (context, box) {
          // En un teléfono (estrecho) va todo en una columna, como siempre.
          final bands = box.maxWidth >= 440;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (bands)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: steps),
                    const SizedBox(width: RensiSpace.s4),
                    SizedBox(width: _side, child: appCode),
                  ],
                )
              else ...[
                steps,
                const SizedBox(height: RensiSpace.s3),
                appCode,
              ],
              const SizedBox(height: RensiSpace.s2),
              waiting,
              const SizedBox(height: RensiSpace.s4),
              if (bands)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: web),
                    const SizedBox(width: RensiSpace.s4),
                    SizedBox(
                      width: _side,
                      child: Align(
                        alignment: AlignmentDirectional.topStart,
                        child: qr,
                      ),
                    ),
                  ],
                )
              else ...[
                web,
                const SizedBox(height: RensiSpace.s3),
                qr,
              ],
            ],
          );
        });
    }
  }

  /// El lado del QR. 220 dp en una TV de 960 dp: se lee con el teléfono a 3 m.
  static const double _qrSize = 220;

  /// El ancho de la columna de los códigos: caben las 6 cifras y el QR.
  static const double _side = 232;
}

/// El código de 6 cifras, grande (se lee a 3 m), siempre de izquierda a
/// derecha y con cifras occidentales; el lector lo dice cifra a cifra.
class PairingCode extends StatelessWidget {
  const PairingCode(this.code,
      {super.key, this.textKey = const ValueKey('conectar-movil:codigo')});
  final String code;
  final Key textKey;

  /// Tamaño mínimo de las cifras.
  static const double size = 44;

  @override
  Widget build(BuildContext context) {
    final c = RensiColors.of(context);
    final half = code.length ~/ 2;
    final shown = code.length >= 4
        ? '${code.substring(0, half)} ${code.substring(half)}'
        : code;
    return Semantics(
      label: context.loc.env_phone_code_spoken(code.split('').join(' ')),
      liveRegion: true,
      child: ExcludeSemantics(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Text(
            shown,
            key: textKey,
            textScaler: TextScaler.noScaling,
            style: TextStyle(
              fontFamily: RensiFonts.display,
              fontSize: size,
              height: 1.1,
              fontWeight: FontWeight.w700,
              letterSpacing: 6,
              color: c.text,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({super.key, required this.title, required this.help});
  final String title;
  final String help;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    return Semantics(
      container: true,
      child: Padding(
        padding: EdgeInsets.symmetric(
            horizontal: RensiMetrics.of(context).rowPadding),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, style: t.bodyStrong.copyWith(color: c.text)),
            const SizedBox(height: RensiSpace.s1),
            Text(help, style: t.body.copyWith(color: c.text2)),
          ],
        ),
      ),
    );
  }
}

/// Lo que puede un aparato conectado (enviar, llevarse lo de aquí, manejar) y
/// «Olvidar». Devuelve true si se pidió olvidarlo.
class _DevicePanel extends StatelessWidget {
  const _DevicePanel({required this.model, required this.id, required this.tv});
  final ConectarMovilModel model;
  final String id;
  final bool tv;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final session =
            [for (final s in model.sessions) if (s.id == id) s].firstOrNull;
        // Olvidado desde otro sitio mientras se miraba.
        if (session == null) return const SizedBox.shrink();
        final can = allowedOf(session);
        Widget toggle(String permission, String title, {bool first = false}) =>
            RensiListRow.toggle(
              key: ValueKey('f:conectar-movil:permiso:$permission'),
              title: title,
              autofocus: first,
              on: can.contains(permission),
              onChanged: (on) {
                final next =
                    on ? {...can, permission} : ({...can}..remove(permission));
                // A todos los pases del aparato: uno con más permiso que
                // otro sería una puerta que no se ve.
                for (final t in model.sessions.where(
                    (o) => sameDevice(o, session)).toList()) {
                  model.setAllowed(t, next);
                }
              },
            );
        return ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: [
            toggle(HubPermission.send, loc.env_perm_send, first: true),
            toggle(HubPermission.bring, loc.env_perm_bring),
            toggle(HubPermission.control, loc.env_perm_control),
            Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: RensiSpace.s2, vertical: RensiSpace.s2),
              child: Text(loc.env_perm_note,
                  style: RensiType.of(context)
                      .caption
                      .copyWith(color: RensiColors.of(context).text2)),
            ),
            RensiListRow(
              key: const ValueKey('f:conectar-movil:olvidar'),
              title: tv ? loc.env_device_forget : loc.env_phone_forget,
              destructive: true,
              onPressed: () => Navigator.of(context).pop(true),
            ),
          ],
        );
      },
    );
  }
}
