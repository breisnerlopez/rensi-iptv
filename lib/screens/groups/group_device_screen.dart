import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/groups/group_sensitive.dart';
import 'package:rensi_iptv/screens/groups/group_ui.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

/// «Añadir otro aparato mío»: un código de un solo uso y pocos minutos con el
/// que mi tele, mi móvil o mi tableta entran como YO, no como otra persona.
///
/// A diferencia de la invitación general, este código es una llave de mi
/// sitio en el grupo: no se comparte, no se copia y no va en ningún QR ni
/// enlace. Solo se lee en pantalla, con su cuenta atrás, y no se guarda: al
/// salir de aquí se pierde y se pide otro.
class GroupDeviceScreen extends StatefulWidget {
  const GroupDeviceScreen({super.key, required this.service, this.now});

  final GroupService service;
  final DateTime Function()? now;

  @override
  State<GroupDeviceScreen> createState() => _GroupDeviceScreenState();
}

class _GroupDeviceScreenState extends State<GroupDeviceScreen> {
  GroupInviteCode? _invite;
  bool _busy = false;
  GroupError? _error;
  Timer? _clock;
  int _spokenMinutes = -1;
  late Set<String> _devices = _mine();

  GroupService get _s => widget.service;
  DateTime get _now => (widget.now ?? DateTime.now)();

  String? get _me => _s.members.where((m) => m.isMe).firstOrNull?.id;

  Set<String> _mine() {
    final me = _me;
    return me == null ? {} : {for (final d in _s.devicesOf(me)) d.id};
  }

  Duration get _left {
    final invite = _invite;
    if (invite == null) return Duration.zero;
    final left = invite.expires.difference(_now);
    return left.isNegative ? Duration.zero : left;
  }

  @override
  void initState() {
    super.initState();
    _s.addListener(_onService);
    // La cuenta atrás, al segundo.
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_newCode());
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _s.removeListener(_onService);
    super.dispose();
  }

  void _tick() {
    if (!mounted || _invite == null) return;
    setState(() {});
    // Al lector de pantalla, solo cuando cambia el minuto.
    final minutes = (_left.inSeconds / 60).ceil();
    if (minutes != _spokenMinutes && minutes > 0) {
      final first = _spokenMinutes < 0;
      _spokenMinutes = minutes;
      if (!first) {
        groupAnnounce(context, context.loc.grupos_device_left_spoken(minutes));
      }
    } else if (minutes == 0 && _spokenMinutes != 0) {
      _spokenMinutes = 0;
      groupAnnounce(context, context.loc.grupos_device_expired);
    }
  }

  /// El aparato nuevo aparece entre los míos: el código ya se usó.
  void _onService() {
    if (!mounted) return;
    final me = _me;
    if (me != null && _invite != null) {
      final now = _s.devicesOf(me);
      final added = now.where((d) => !_devices.contains(d.id)).firstOrNull;
      if (added != null) {
        // Una sola vez, aunque el servicio avise varias.
        _invite = null;
        final l = context.loc;
        final text = l.grupos_device_joined(added.name);
        RensiToast.show(context, text, icon: RensiIcons.check);
        groupAnnounce(context, text);
        Navigator.of(context).pop(true);
        return;
      }
    }
    setState(() {});
  }

  Future<void> _newCode() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _invite = null;
      _spokenMinutes = -1;
    });
    GroupInviteCode? invite;
    GroupError? error;
    try {
      invite = await _s.inviteDevice();
    } on GroupException catch (e) {
      error = e.error;
    } catch (_) {
      error = GroupError.invalidResponse;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _invite = invite;
      _error = error;
      _devices = _mine();
    });
    if (error != null) {
      groupAnnounce(
          context, groupErrorText(context, error, task: GroupTask.manage));
    }
  }

  String _clockText(Duration d) {
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final tv = RensiMetrics.of(context).isTv;
    final invite = _invite;
    final error = _error;
    void close() => Navigator.of(context).pop();
    Widget body;
    if (!_s.hasGroup) {
      body = RensiStateView.error(
        icon: RensiIcons.info,
        message: l.grupos_err_expelled,
        actionLabel: l.grupos_back,
        onAction: close,
      );
    } else if (_busy) {
      body = GroupBusy(label: l.grupos_device_preparing);
    } else if (error != null || invite == null) {
      final e = error ?? GroupError.server;
      // Ni con el límite del día ni con todos los aparatos puestos sirve
      // repetir.
      final dead =
          e == GroupError.quota || e == GroupError.tooManyDevices;
      body = RensiStateView.error(
        icon: e == GroupError.offline ? RensiIcons.offline : RensiIcons.info,
        message: groupErrorText(context, e,
            task: GroupTask.manage, until: _s.quotaUntil),
        actionLabel: dead ? l.grupos_back : l.grupos_retry,
        onAction: dead ? close : () => unawaited(_newCode()),
        secondaryLabel: dead ? null : l.grupos_back,
        onSecondary: dead ? null : close,
      );
    } else if (_left == Duration.zero) {
      body = RensiStateView.empty(
        title: l.grupos_device_add,
        message: l.grupos_device_expired,
        actionLabel: l.grupos_invite_new,
        onAction: () => unawaited(_newCode()),
        secondaryLabel: l.grupos_back,
        onSecondary: close,
      );
    } else {
      final left = _left;
      final done = RensiButton.primary(
        key: const ValueKey('f:grupo-aparato:listo'),
        label: l.grupos_done,
        autofocus: true,
        onPressed: close,
      );
      body = GroupList(children: [
        if (tv) ...[
          Align(alignment: AlignmentDirectional.centerStart, child: done),
          const SizedBox(height: RensiSpace.s3),
        ],
        Text(
          l.grupos_device_intro(
              l.settings, l.grupos_title, l.grupos_join_title),
          style: t.bodyLarge,
        ),
        const SizedBox(height: RensiSpace.s4),
        GroupCodeView(invite.code,
            key: const ValueKey('f:grupo-aparato:codigo')),
        const SizedBox(height: RensiSpace.s2),
        // A la vista corre al segundo; el lector lo oye por minutos.
        Semantics(
          key: const ValueKey('f:grupo-aparato:caduca'),
          label: l.grupos_device_left_spoken((left.inSeconds / 60).ceil()),
          child: ExcludeSemantics(
            child: Text(
              l.grupos_device_left(_clockText(left)),
              style: t.bodyLarge.copyWith(
                color: left.inSeconds <= 60 ? c.accent : c.text2,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
        const SizedBox(height: RensiSpace.s4),
        GroupNotice(l.grupos_device_warning, icon: RensiIcons.lock),
        if (!tv) ...[const SizedBox(height: RensiSpace.s4), done],
      ]);
    }
    // El código es una llave de mi sitio: solo en este aparato.
    return GroupSensitiveScope(
      child: PopScope(
        canPop: !_busy,
        child: GroupPage(title: l.grupos_device_add, child: body),
      ),
    );
  }
}
