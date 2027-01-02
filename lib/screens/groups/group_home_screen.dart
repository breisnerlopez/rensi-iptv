import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/groups/group_create_screen.dart';
import 'package:rensi_iptv/screens/groups/group_device_screen.dart';
import 'package:rensi_iptv/screens/groups/group_fields.dart';
import 'package:rensi_iptv/screens/groups/group_invite_screen.dart';
import 'package:rensi_iptv/screens/groups/group_join_screen.dart';
import 'package:rensi_iptv/screens/groups/group_sensitive.dart';
import 'package:rensi_iptv/screens/groups/group_ui.dart';
import 'package:rensi_iptv/screens/groups_content/group_activity_screen.dart';
import 'package:rensi_iptv/screens/groups_content/group_list_screen.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/services/groups/group_store.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// Una fila que otra parte de la app añade a «Mi grupo» (la lista del grupo,
/// la actividad…), sin tocar esta pantalla.
class GroupHomeEntry {
  const GroupHomeEntry({
    required this.id,
    required this.title,
    required this.open,
    this.subtitle,
    this.icon,
  });

  /// Para la clave de la fila: `f:grupo:<id>`.
  final String id;
  final String Function(AppLocalizations l) title;
  final String? Function(AppLocalizations l, GroupService service)? subtitle;
  final IconData? icon;
  final Future<void> Function(BuildContext context, GroupService service) open;
}

/// Algo que se puede hacer con un miembro desde su ficha («Ver su actividad»,
/// «Seguir donde lo dejó»), que aporta otra parte de la app.
class GroupMemberAction {
  const GroupMemberAction({
    required this.id,
    required this.label,
    required this.run,
    this.visible,
  });

  final String id;
  final String Function(AppLocalizations l, GroupMember member) label;
  final bool Function(GroupService service, GroupMember member)? visible;
  final Future<void> Function(
      BuildContext context, GroupService service, GroupMember member) run;
}

/// «Mi grupo»: sin grupo, crear o unirse; con grupo, las personas, mi nombre,
/// lo que comparto, invitar y salir o borrar.
class GroupHomeScreen extends StatefulWidget {
  const GroupHomeScreen({
    super.key,
    required this.service,
    this.entries,
    this.memberActions,
    this.now,
    this.initialCode,
    this.askPin = showParentalPinDialog,
    this.confirmPin = confirmParentalPin,
  });

  final GroupService service;

  /// Por defecto, «Lista del grupo» y «Actividad del grupo», más
  /// [extraEntries].
  final List<GroupHomeEntry>? entries;

  /// Por defecto, «Actividad de Ana», más [extraMemberActions].
  final List<GroupMemberAction>? memberActions;

  /// El PIN parental que protege la actividad de los demás.
  final Future<bool> Function(BuildContext context) askPin;

  /// El PIN parental, SIEMPRE (sin periodo de gracia), antes de lo que no
  /// tiene vuelta o abre el grupo a alguien más: borrarlo, salir, expulsar,
  /// traspasarlo, quitar un aparato, crear o anular una invitación y sacar
  /// un código de aparato. Quien encuentra la tele desbloqueada no puede
  /// deshacer el grupo ni meter a nadie. Cierto sin PIN puesto.
  final Future<bool> Function(BuildContext context) confirmPin;
  final DateTime Function()? now;

  /// Un código que llegó por un enlace: abre «Unirme» ya relleno.
  final String? initialCode;

  /// Lo que otras partes de la app enchufan aquí al arrancar.
  static final List<GroupHomeEntry> extraEntries = [];
  static final List<GroupMemberAction> extraMemberActions = [];

  @override
  State<GroupHomeScreen> createState() => _GroupHomeScreenState();
}

class _GroupHomeScreenState extends State<GroupHomeScreen> {
  GroupService get _s => widget.service;
  DateTime get _now => (widget.now ?? DateTime.now)();

  bool _loading = true;

  /// Por qué se acabó el grupo; se enseña una vez.
  GroupError? _ended;

  /// Algo que se pidió aquí (quitar, salir, borrar) y falló.
  GroupError? _failed;
  GroupTask _failedTask = GroupTask.manage;
  String? _working;
  Set<String> _known = {};
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    _s.addListener(_onService);
    // «datos de hace 2 h» avanza solo.
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    // Con esta pantalla abierta el grupo se consulta más a menudo.
    GroupScope.enter();
    unawaited(_start());
  }

  @override
  void dispose() {
    GroupScope.leave();
    _clock?.cancel();
    _s.removeListener(_onService);
    super.dispose();
  }

  Future<void> _start() async {
    try {
      await _s.load();
    } catch (_) {
      // Sin lo guardado se enseña «sin grupo»; no hay nada más que hacer.
    }
    if (!mounted) return;
    _known = _otherIds();
    _takeEnded();
    setState(() => _loading = false);
    final code = widget.initialCode;
    if (code != null && code.isNotEmpty && !_s.hasGroup && _s.isConfigured) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_join(code));
      });
    }
    _syncOnce();
  }

  /// Una puesta al día al entrar; no hay botón para repetirla a mano en la TV.
  /// Con el límite del día agotado el servicio no pide nada hasta que vuelva,
  /// y lo demás (subir mis cambios, consultar cada cierto tiempo) lo decide
  /// `GroupScheduler`.
  void _syncOnce({bool full = false}) {
    if (!_s.hasGroup || !_s.isConfigured) return;
    unawaited(_s.sync(full: full));
  }

  Set<String> _otherIds() => {
        for (final m in _s.members)
          if (!m.isMe) m.id,
      };

  void _takeEnded() {
    final ended = _s.ended;
    if (ended == null) return;
    _ended = ended;
    _s.ended = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        groupAnnounce(context, groupErrorText(context, ended));
      }
    });
  }

  void _onService() {
    if (!mounted) return;
    _takeEnded();
    // «Ana se ha unido»: quien aparece mientras se mira la pantalla.
    final now = _otherIds();
    if (_s.hasGroup && !_loading) {
      final l = context.loc;
      for (final m in _s.members) {
        if (!m.isMe && !_known.contains(m.id) && m.name.isNotEmpty) {
          final text = l.grupos_member_joined(m.name);
          RensiToast.show(context, text, icon: RensiIcons.person);
          groupAnnounce(context, text);
        }
      }
    }
    _known = now;
    setState(() {});
  }

  Future<T?> _push<T>(Widget screen) => Navigator.of(context)
      .push<T>(MaterialPageRoute(builder: (_) => screen));

  /// Lo que se hace con los títulos una vez que hay grupo.
  List<GroupHomeEntry> get _entries =>
      widget.entries ??
      [
        GroupHomeEntry(
          id: 'lista',
          icon: RensiIcons.myList,
          title: (l) => l.grp_lista_title,
          open: (context, service) => _push<void>(GroupListScreen(
            service: service,
            askPin: widget.askPin,
            // Solo invita quien creó el grupo; al resto, «Volver».
            onInvite: (service.membership?.isOwner ?? false)
                ? () => unawaited(_invite())
                : null,
          )),
        ),
        GroupHomeEntry(
          id: 'actividad',
          icon: RensiIcons.history,
          title: (l) => l.grp_act_title,
          open: (context, service) => _push<void>(
              GroupActivityScreen(service: service, askPin: widget.askPin)),
        ),
        ...GroupHomeScreen.extraEntries,
      ];

  List<GroupMemberAction> get _memberActions =>
      widget.memberActions ??
      [
        GroupMemberAction(
          id: 'actividad',
          label: (l, member) => l.grp_act_of(_nameOf(l, member)),
          visible: (_, member) => !member.isMe,
          run: (context, service, member) => _push<void>(GroupPinGate(
            askPin: widget.askPin,
            child: GroupMemberActivityScreen(
                service: service, memberId: member.id),
          )),
        ),
        ...GroupHomeScreen.extraMemberActions,
      ];

  Future<void> _create() async {
    setState(() => _ended = null);
    final created = await _push<bool>(GroupCreateScreen(service: _s));
    if (created == true && mounted) {
      _known = _otherIds();
      // Un grupo de uno no sirve de nada: lo siguiente es invitar.
      await _invite();
    }
  }

  Future<void> _join([String? code]) async {
    setState(() => _ended = null);
    await _push<bool>(GroupJoinScreen(service: _s, initialCode: code));
    if (mounted) _known = _otherIds();
  }

  /// Un código abre el grupo a quien lo tenga: con PIN parental, crearlo o
  /// verlo (la pantalla enseña el que esté vivo) lo pide siempre.
  Future<void> _invite() async {
    if (!await _pinConfirmed()) return;
    await _push<void>(
        GroupInviteScreen(service: _s, confirmPin: widget.confirmPin));
    if (mounted) _syncOnce();
  }

  /// Algo que necesita al servicio: con rótulo mientras dura y con su motivo
  /// si falla.
  Future<bool> _run(String label, Future<void> Function() action,
      {String? done, GroupTask task = GroupTask.manage}) async {
    if (_working != null) return false;
    setState(() {
      _working = label;
      _failed = null;
      _failedTask = task;
    });
    GroupError? error;
    try {
      await action();
    } on GroupException catch (e) {
      error = e.error;
    } catch (_) {
      error = GroupError.invalidResponse;
    }
    if (!mounted) return error == null;
    setState(() {
      _working = null;
      _failed = error;
    });
    if (error != null) {
      groupAnnounce(context,
          groupErrorText(context, error, task: task, until: _s.quotaUntil));
    } else if (done != null) {
      RensiToast.show(context, done, icon: RensiIcons.check);
      groupAnnounce(context, done);
    }
    return error == null;
  }

  Future<void> _editNick() async {
    final l = context.loc;
    final nick = await showGroupNickEditor(context, _s.membership?.nick ?? '');
    if (nick == null || !mounted) return;
    await _s.setNick(nick);
    if (!mounted) return;
    RensiToast.show(context, l.grupos_nick_saved, icon: RensiIcons.check);
  }

  Future<void> _setShare(bool share) async {
    final l = context.loc;
    await _s.setShare(share);
    if (!mounted) return;
    final text = share ? l.grupos_share_resumed : l.grupos_share_paused;
    RensiToast.show(context, text, icon: RensiIcons.check);
    groupAnnounce(context, text);
  }

  /// Tras confirmar en el diálogo y antes de hacerlo. Sin poder comprobar el
  /// PIN, no se hace.
  Future<bool> _pinConfirmed() async {
    if (!mounted) return false;
    bool ok;
    try {
      ok = await widget.confirmPin(context);
    } catch (_) {
      ok = false;
    }
    return ok && mounted;
  }

  Future<void> _expel(GroupMember member) =>
      // La confirmación, solo en este aparato.
      GroupSensitive.during(() => _expelConfirmed(member));

  Future<void> _expelConfirmed(GroupMember member) async {
    final l = context.loc;
    final name = _nameOf(l, member);
    final ok = await showRensiDialog<bool>(
      context,
      title: l.grupos_expel_title(name),
      message: l.grupos_expel_body(name),
      actions: [
        RensiDialogAction(label: l.grupos_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.grupos_expel,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true || !mounted) return;
    if (!await _pinConfirmed()) return;
    _known.remove(member.id);
    await _run(l.grupos_expelling(name), () => _s.expel(member.id),
        done: l.grupos_expelled_done(name));
  }

  Future<void> _leave() async {
    final l = context.loc;
    final group = _s.membership?.name ?? '';
    final name = group.isEmpty ? l.grupos_title : group;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.grupos_leave_title,
      message: l.grupos_leave_body,
      actions: [
        RensiDialogAction(label: l.grupos_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.grupos_leave,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true || !mounted) return;
    if (!await _pinConfirmed()) return;
    await _run(l.grupos_leaving, _s.leave,
        done: l.grupos_left_done(name), task: GroupTask.leave);
  }

  Future<void> _delete() =>
      // La confirmación, solo en este aparato.
      GroupSensitive.during(() => _deleteConfirmed());

  Future<void> _deleteConfirmed() async {
    final l = context.loc;
    final others = _s.members.length - 1;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.grupos_delete_title,
      message: others > 0
          ? l.grupos_delete_body(others)
          : l.grupos_delete_body_alone,
      actions: [
        RensiDialogAction(label: l.grupos_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.grupos_delete,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true || !mounted) return;
    if (!await _pinConfirmed()) return;
    await _run(l.grupos_deleting, _s.deleteGroup, done: l.grupos_deleted_done);
  }

  Future<void> _addDevice() async {
    // El código de aparato es la llave de mi sitio en el grupo.
    if (!await _pinConfirmed()) return;
    await _push<bool>(GroupDeviceScreen(service: _s, now: widget.now));
  }

  /// Quita un aparato que ya no se usa. No es una expulsión.
  Future<void> _removeDevice(GroupMember member, GroupMemberDevice d) =>
      // La confirmación, solo en este aparato.
      GroupSensitive.during(() => _removeDeviceConfirmed(member, d));

  Future<void> _removeDeviceConfirmed(GroupMember member, GroupMemberDevice d) async {
    final l = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.grupos_device_remove_title(d.name),
      message: member.isMe
          ? l.grupos_device_remove_body_mine
          : l.grupos_device_remove_body_other(_nameOf(l, member)),
      actions: [
        RensiDialogAction(label: l.grupos_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.grupos_device_remove_action,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok != true || !mounted) return;
    if (!await _pinConfirmed()) return;
    await _run(l.grupos_device_removing, () => _s.removeDevice(d.id),
        done: l.grupos_device_removed);
  }

  /// Pasa el grupo a otra persona, o a otro aparato mío ([device]).
  Future<void> _transfer(GroupMember member, {String? device}) =>
      // La confirmación, solo en este aparato.
      GroupSensitive.during(() => _transferConfirmed(member, device: device));

  Future<void> _transferConfirmed(GroupMember member, {String? device}) async {
    final l = context.loc;
    final name = _nameOf(l, member);
    final ok = await showRensiDialog<bool>(
      context,
      title: device != null
          ? l.grupos_transfer_mine_title(device)
          : l.grupos_transfer_title(name),
      message: device != null
          ? l.grupos_transfer_mine_body(device)
          : l.grupos_transfer_body(name),
      actions: [
        RensiDialogAction(label: l.grupos_cancel, value: false, autofocus: true),
        RensiDialogAction(label: l.grupos_transfer_action, value: true),
      ],
    );
    if (ok != true || !mounted) return;
    if (!await _pinConfirmed()) return;
    await _run(l.grupos_transferring, () => _s.transferOwnership(member.id),
        done: device != null
            ? l.grupos_transfer_mine_done(device)
            : l.grupos_transfer_done(name));
  }

  String _nameOf(AppLocalizations l, GroupMember m) =>
      m.name.trim().isEmpty ? l.grupos_member_unnamed : m.name;

  /// Lo que se sabe de un miembro, en palabras.
  String _about(AppLocalizations l, GroupMember m) {
    final parts = <String>[
      if (m.isMe) l.grupos_member_you,
      if (m.isOwner) l.grupos_member_owner,
      if (m.devices.length == 1)
        m.devices.first
      else if (m.devices.length > 1)
        l.grupos_member_devices(m.devices.length),
    ];
    final state = switch (m.state) {
      GroupPeerState.newer => l.grupos_member_newer,
      GroupPeerState.damaged => l.grupos_member_damaged,
      GroupPeerState.ok => m.share ? null : (m.isMe
          ? l.grupos_member_paused_me
          : l.grupos_member_paused),
    };
    return [parts.join(' · '), if (state != null) state]
        .where((s) => s.isNotEmpty)
        .join(' · ');
  }

  Future<void> _openMember(GroupMember member) async {
    final l = context.loc;
    final owner = _s.membership?.isOwner ?? false;
    final extras = [
      for (final a in _memberActions)
        if (a.visible?.call(_s, member) ?? true) a,
    ];
    final name = _nameOf(l, member);
    final about = [
      _about(l, member),
      if (member.state == GroupPeerState.newer) l.grupos_member_newer_help,
      if (member.state == GroupPeerState.damaged) l.grupos_member_damaged_help,
      if (!owner && !member.isMe) l.grupos_member_only_owner,
    ].where((s) => s.isNotEmpty).join('\n\n');
    final devices = _s.devicesOf(member.id);
    // Quitar un aparato: los otros míos; o, si llevo el grupo, uno de alguien
    // que tiene más (con uno solo, eso es «Quitar del grupo»).
    bool removable(GroupMemberDevice d) =>
        !d.isThis && (member.isMe || (owner && devices.length > 1));
    final showDevices = member.isMe || devices.any(removable);
    // A quién se traspasa: a otra persona, o a mi otro aparato.
    final other =
        member.isMe ? devices.where((d) => !d.isThis).firstOrNull : null;
    final canTransfer = owner && (member.isMe ? other != null : true);
    final from = FocusManager.instance.primaryFocus;
    // Un panel con las acciones en columna: con tres o más, los botones de un
    // diálogo se parten en dos filas. El foco nace en lo primero que se puede
    // hacer sin quitar a nadie; ATRÁS cierra.
    final choice = await showRensiPanel<String>(
      context,
      title: name,
      builder: (context) {
        final c = RensiColors.of(context);
        final t = RensiType.of(context);
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (about.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      RensiSpace.s2, 0, RensiSpace.s2, RensiSpace.s3),
                  child: Text(about,
                      style: t.bodyLarge.copyWith(color: c.text2)),
                ),
              for (final (i, a) in extras.indexed)
                RensiListRow(
                  key: ValueKey('f:grupo-miembro:${a.id}'),
                  title: a.label(l, member),
                  chevron: true,
                  autofocus: i == 0,
                  onPressed: () => Navigator.of(context).pop('x:${a.id}'),
                ),
              if (showDevices) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      RensiSpace.s2, RensiSpace.s2, RensiSpace.s2, RensiSpace.s1),
                  child: Semantics(
                    header: true,
                    child: Text(
                      member.isMe
                          ? l.grupos_devices_mine
                          : l.grupos_devices_of(name),
                      style: t.label.copyWith(color: c.text2),
                    ),
                  ),
                ),
                for (final d in devices)
                  RensiListRow(
                    key: ValueKey('f:grupo-miembro:aparato:${d.id}'),
                    title: d.name,
                    subtitle: [
                      if (d.isThis) l.grupos_device_this,
                      if (d.isOwner) l.grupos_member_owner,
                      if (removable(d)) l.grupos_device_remove_action,
                    ].join(' · '),
                    subtitleLines: 2,
                    // Sin nada que hacer con él, solo se lee.
                    enabled: removable(d),
                    onPressed: () => Navigator.of(context).pop('d:${d.id}'),
                  ),
              ],
              if (canTransfer)
                RensiListRow(
                  key: const ValueKey('f:grupo-miembro:traspasar'),
                  title: other != null
                      ? l.grupos_transfer_mine(other.name)
                      : l.grupos_transfer(name),
                  onPressed: () => Navigator.of(context).pop('transfer'),
                ),
              if (owner && !member.isMe)
                RensiListRow(
                  key: const ValueKey('f:grupo-miembro:quitar'),
                  title: l.grupos_expel,
                  icon: RensiIcons.delete,
                  destructive: true,
                  onPressed: () => Navigator.of(context).pop('expel'),
                ),
              RensiListRow(
                key: const ValueKey('f:grupo-miembro:cerrar'),
                title: l.grupos_close,
                icon: RensiIcons.close,
                autofocus: extras.isEmpty,
                onPressed: () => Navigator.of(context).pop(''),
              ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;
    if (choice == null || choice.isEmpty) {
      // Cerrada sin hacer nada: el foco vuelve a la fila de esa persona.
      if (from != null && from.context != null) from.requestFocus();
      return;
    }
    if (choice == 'expel') return _expel(member);
    if (choice == 'transfer') {
      return _transfer(member, device: other?.name);
    }
    if (choice.startsWith('d:')) {
      final d = devices.where((d) => 'd:${d.id}' == choice).firstOrNull;
      if (d != null) return _removeDevice(member, d);
      return;
    }
    for (final a in extras) {
      if ('x:${a.id}' == choice) return a.run(context, _s, member);
    }
  }

  // ── Lo que se ve ──────────────────────────────────────────────────────────

  // Compartir, salir del grupo, sus miembros: solo delante de este aparato.
  @override
  Widget build(BuildContext context) =>
      TvOnlyScreen(reason: 'mi-grupo', child: _page(context));

  Widget _page(BuildContext context) {
    final l = context.loc;
    final working = _working;
    final Widget body;
    if (_loading) {
      body = GroupBusy(label: l.grupos_loading);
    } else if (working != null) {
      body = GroupBusy(label: working);
    } else if (!_s.isConfigured) {
      body = RensiStateView.error(
        icon: RensiIcons.info,
        message: l.grupos_err_not_configured,
        actionLabel: l.grupos_back,
        onAction: () => Navigator.of(context).pop(),
      );
    } else if (!_s.hasGroup) {
      body = _noGroup(context);
    } else {
      body = _group(context);
    }
    return PopScope(
      canPop: working == null,
      child: GroupPage(
        title: _s.hasGroup && (_s.membership?.name ?? '').isNotEmpty
            ? _s.membership!.name
            : l.grupos_title,
        child: body,
      ),
    );
  }

  Widget _noGroup(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final ended = _ended;
    return GroupList(children: [
      if (ended != null)
        GroupNotice(
          groupErrorText(context, ended),
          key: const ValueKey('f:grupo:terminado'),
          icon: RensiIcons.info,
        ),
      if (_failed != null)
        GroupNotice(
          groupErrorText(context, _failed!,
              task: _failedTask, until: _s.quotaUntil),
          key: const ValueKey('f:grupo:fallo'),
          error: true,
        ),
      Text(l.grupos_intro, style: t.bodyLarge),
      const SizedBox(height: RensiSpace.s2),
      Text(l.grupos_intro_own, style: t.bodyLarge.copyWith(color: c.text2)),
      const SizedBox(height: RensiSpace.s5),
      Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
        RensiButton.primary(
          key: const ValueKey('f:grupo:crear'),
          label: l.grupos_create,
          autofocus: true,
          onPressed: () => unawaited(_create()),
        ),
        RensiButton(
          key: const ValueKey('f:grupo:unirme'),
          label: l.grupos_join_title,
          onPressed: () => unawaited(_join()),
        ),
        RensiButton(
          key: const ValueKey('f:grupo:privacidad'),
          label: l.grupos_privacy_title,
          onPressed: () => unawaited(showGroupPrivacy(context)),
        ),
      ]),
    ]);
  }

  /// Cómo está la conexión con el grupo, siempre en palabras.
  Widget? _status(BuildContext context) {
    final l = context.loc;
    // Con el límite agotado no se pide nada: el motivo es ese aunque el
    // último intento ni saliera.
    final until = _s.quotaUntil;
    final error = until != null ? GroupError.quota : _s.error;
    final last = _s.lastAt;
    final age = last == null ? null : groupAge(l, _now.difference(last));
    if (error == null) return null;
    final reason = switch (error) {
      GroupError.offline => age == null
          ? l.grupos_status_offline
          : l.grupos_status_offline_age(age),
      GroupError.quota =>
        groupErrorText(context, error, now: _now, until: until),
      _ => age == null
          ? groupErrorText(context, error)
          : l.grupos_status_stale(groupErrorText(context, error), age),
    };
    // Lo cambiado aquí no se pierde: sube cuando se pueda.
    final text = _s.hasPending && error != GroupError.quota
        ? '$reason ${l.grupos_status_pending}'
        : reason;
    return GroupNotice(
      text,
      key: const ValueKey('f:grupo:estado'),
      icon: error == GroupError.offline ? RensiIcons.offline : RensiIcons.info,
    );
  }

  Widget _group(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = _s.membership!;
    final members = _s.members;
    final owner = members.where((x) => x.isOwner).firstOrNull;
    final status = _status(context);
    final entries = _entries;
    final alone = members.length <= 1;
    final list = GroupList(children: [
      if (_failed != null)
        GroupNotice(
          groupErrorText(context, _failed!,
              task: _failedTask, until: _s.quotaUntil),
          key: const ValueKey('f:grupo:fallo'),
          error: true,
        ),
      if (status != null) status,
      if (_s.isRunning && status == null)
        Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s2),
          child: Text(l.grupos_status_syncing,
              style: t.body.copyWith(color: c.text2)),
        ),
      if (alone) ...[
        Text(l.grupos_alone, style: t.bodyLarge),
        const SizedBox(height: RensiSpace.s3),
      ],
      if (m.isOwner)
        RensiListRow(
          key: const ValueKey('f:grupo:invitar'),
          icon: RensiIcons.add,
          title: l.grupos_invite_title,
          subtitle: members.length >= GroupService.maxMembers
              ? l.grupos_err_full(GroupService.maxMembers)
              : l.grupos_invite_row_help,
          subtitleLines: 2,
          chevron: true,
          autofocus: true,
          onPressed: () => unawaited(_invite()),
        )
      else
        Padding(
          padding: const EdgeInsets.only(bottom: RensiSpace.s2),
          child: Text(
            owner != null && owner.isMe
                ? l.grupos_owner_other_device(_s
                        .devicesOf(owner.id)
                        .where((d) => d.isOwner)
                        .firstOrNull
                        ?.name ??
                    '')
                : owner == null || owner.name.isEmpty
                    ? l.grupos_invite_ask_owner
                    : l.grupos_invite_ask(owner.name),
            style: t.bodyLarge.copyWith(color: c.text2),
          ),
        ),
      for (final e in entries)
        RensiListRow(
          key: ValueKey('f:grupo:${e.id}'),
          icon: e.icon,
          title: e.title(l),
          subtitle: e.subtitle?.call(l, _s),
          chevron: true,
          onPressed: () => unawaited(e.open(context, _s)),
        ),
      RensiRowGroup(
        title: l.grupos_members_of(members.length, GroupService.maxMembers),
        flat: true,
        children: [
          for (final (i, member) in members.indexed)
            RensiListRow(
              key: ValueKey('f:grupo:miembro:${member.id}'),
              leading: GroupInitial(member.name),
              title: _nameOf(l, member),
              subtitle: _about(l, member),
              subtitleLines: 2,
              autofocus: !m.isOwner && i == 0,
              onPressed: () => unawaited(_openMember(member)),
            ),
        ],
      ),
      RensiRowGroup(title: l.grupos_section_me, flat: true, children: [
        RensiListRow(
          key: const ValueKey('f:grupo:apodo'),
          icon: RensiIcons.edit,
          title: l.grupos_nick_label,
          value: m.nick,
          onPressed: () => unawaited(_editNick()),
        ),
        RensiListRow(
          key: const ValueKey('f:grupo:aparato'),
          icon: RensiIcons.add,
          title: l.grupos_device_add,
          subtitle: l.grupos_device_add_help,
          subtitleLines: 2,
          chevron: true,
          onPressed: () => unawaited(_addDevice()),
        ),
        RensiListRow.toggle(
          key: const ValueKey('f:grupo:pausar'),
          title: l.grupos_pause_share,
          subtitle: m.share
              ? l.grupos_pause_share_off_help
              : l.grupos_pause_share_on_help,
          subtitleLines: 3,
          on: !m.share,
          onChanged: (paused) => unawaited(_setShare(!paused)),
        ),
        RensiListRow(
          key: const ValueKey('f:grupo:privacidad'),
          icon: RensiIcons.info,
          title: l.grupos_privacy_title,
          chevron: true,
          onPressed: () => unawaited(showGroupPrivacy(context)),
        ),
      ]),
      RensiRowGroup(title: l.grupos_section_group, flat: true, children: [
        if (m.isOwner)
          RensiListRow(
            key: const ValueKey('f:grupo:borrar'),
            title: l.grupos_delete,
            subtitle: l.grupos_delete_help,
            subtitleLines: 2,
            destructive: true,
            onPressed: () => unawaited(_delete()),
          )
        else
          RensiListRow(
            key: const ValueKey('f:grupo:salir'),
            title: l.grupos_leave,
            subtitle: l.grupos_leave_help,
            subtitleLines: 2,
            destructive: true,
            onPressed: () => unawaited(_leave()),
          ),
      ]),
    ]);
    if (RensiMetrics.of(context).isTv) return list;
    // En el teléfono, tirar hacia abajo pone al día; salvo con el límite
    // agotado, que no se gasta nada.
    return RefreshIndicator(
      onRefresh: () async => _syncOnce(full: true),
      child: list,
    );
  }
}

/// Pide «Tu nombre en el grupo». Devuelve el nuevo, o null si no cambia.
Future<String?> showGroupNickEditor(BuildContext context, String current) =>
    Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => _NickScreen(current: current)),
    );

class _NickScreen extends StatefulWidget {
  const _NickScreen({required this.current});
  final String current;

  @override
  State<_NickScreen> createState() => _NickScreenState();
}

class _NickScreenState extends State<_NickScreen> {
  late final _nick = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _nick.dispose();
    super.dispose();
  }

  void _save() {
    final next = clipGroupText(_nick.text, GroupService.maxNick);
    if (next.isEmpty) return;
    Navigator.of(context).pop(next == widget.current ? null : next);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final tv = RensiMetrics.of(context).isTv;
    return GroupPage(
      title: l.grupos_nick_label,
      child: GroupList(children: [
        Text(l.grupos_nick_help, style: t.bodyLarge.copyWith(color: c.text2)),
        const SizedBox(height: RensiSpace.s4),
        GroupTextField(
          key: const ValueKey('f:grupo-apodo:campo'),
          controller: _nick,
          label: l.grupos_nick_label,
          maxLength: GroupService.maxNick,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          onSubmitted: tv ? null : _save,
          error: _nick.text.trim().isEmpty ? l.grupos_nick_empty : null,
        ),
        const SizedBox(height: RensiSpace.s4),
        Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
          RensiButton.primary(
            key: const ValueKey('f:grupo-apodo:guardar'),
            label: l.grupos_save,
            onPressed: _nick.text.trim().isEmpty ? null : _save,
          ),
          RensiButton(
            key: const ValueKey('f:grupo-apodo:cancelar'),
            label: l.grupos_cancel,
            onPressed: () => Navigator.of(context).pop(),
          ),
        ]),
      ]),
    );
  }
}
