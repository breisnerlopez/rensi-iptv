import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart' show DriveQr;
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/groups/group_links.dart';
import 'package:rensi_iptv/screens/groups/group_ui.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_crypto.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:share_plus/share_plus.dart';

/// «Invitar»: el código vivo, cuándo caduca y cómo pasarlo. En el teléfono se
/// comparte por la hoja del sistema (enlace, código y caducidad); en la TV se
/// lee en grande y, si hay página de invitación publicada, se enseña su QR.
///
/// Solo quien creó el grupo puede invitar.
class GroupInviteScreen extends StatefulWidget {
  const GroupInviteScreen({
    super.key,
    required this.service,
    this.links,
    this.share,
    this.now,
    this.confirmPin = confirmParentalPin,
  });

  /// El PIN parental, siempre, antes de crear un código nuevo o anular el que
  /// hay: quien tenga un código entra en el grupo y ve lo que se comparte.
  /// Quien abre esta pantalla ya lo ha pedido para el primer código.
  final Future<bool> Function(BuildContext context) confirmPin;

  final GroupService service;

  /// Por defecto, [GroupInviteLinks.current].
  final GroupInviteLinks? links;

  /// Sustituible en los tests; por defecto, la hoja de compartir del sistema.
  final Future<void> Function(String text, String subject)? share;
  final DateTime Function()? now;

  @override
  State<GroupInviteScreen> createState() => _GroupInviteScreenState();
}

class _GroupInviteScreenState extends State<GroupInviteScreen> {
  bool _busy = false;
  GroupError? _error;
  Timer? _clock;

  GroupService get _s => widget.service;
  GroupInviteLinks get _links => widget.links ?? GroupInviteLinks.current;
  DateTime get _now => (widget.now ?? DateTime.now)();

  bool get _full => _s.members.length >= GroupService.maxMembers;

  @override
  void initState() {
    super.initState();
    _s.addListener(_refresh);
    // La caducidad que se lee en pantalla avanza sola.
    _clock = Timer.periodic(const Duration(minutes: 1), (_) => _refresh());
    if ((_s.membership?.isOwner ?? false) && _s.liveInvite == null && !_full) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_newCode(asked: true));
      });
    }
  }

  @override
  void dispose() {
    _clock?.cancel();
    _s.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    GroupError? error;
    try {
      await action();
    } on GroupException catch (e) {
      error = e.error;
    } catch (_) {
      error = GroupError.invalidResponse;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
    if (error != null) {
      groupAnnounce(
          context, groupErrorText(context, error, task: GroupTask.signUp));
    } else if (done != null) {
      RensiToast.show(context, done, icon: RensiIcons.check);
      groupAnnounce(context, done);
    }
  }

  Future<bool> _pinConfirmed() async {
    if (!mounted) return false;
    bool ok;
    try {
      ok = await widget.confirmPin(context);
    } catch (_) {
      ok = false; // sin poder comprobarlo, no se hace
    }
    return ok && mounted;
  }

  /// [asked]: quien abrió la pantalla ya pidió el PIN para este código.
  Future<void> _newCode({bool asked = false}) async {
    if (!asked && !await _pinConfirmed()) return;
    await _run(() async {
      await _s.invite();
    });
  }

  Future<void> _replace() async {
    final l = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.grupos_invite_new_title,
      message: l.grupos_invite_new_body,
      actions: [
        RensiDialogAction(label: l.grupos_cancel, value: false, autofocus: true),
        RensiDialogAction(label: l.grupos_invite_new, value: true),
      ],
    );
    if (ok == true && await _pinConfirmed()) {
      await _run(() async {
        await _s.invite();
      }, done: l.grupos_invite_new_done);
    }
  }

  Future<void> _revoke() async {
    final l = context.loc;
    final ok = await showRensiDialog<bool>(
      context,
      title: l.grupos_invite_revoke_title,
      message: l.grupos_invite_revoke_body,
      actions: [
        RensiDialogAction(label: l.grupos_cancel, value: false, autofocus: true),
        RensiDialogAction(
          label: l.grupos_invite_revoke,
          value: true,
          style: RensiButtonStyle.destructive,
        ),
      ],
    );
    if (ok == true && await _pinConfirmed()) {
      await _run(_s.revokeInvite, done: l.grupos_invite_revoked);
    }
  }

  Future<void> _copy(GroupInviteCode invite) async {
    final l = context.loc;
    await Clipboard.setData(ClipboardData(text: GroupCode.format(invite.code)));
    if (!mounted) return;
    RensiToast.show(context, l.grupos_code_copied, icon: RensiIcons.check);
  }

  String _shareText(GroupInviteCode invite) {
    final l = context.loc;
    final link = _links.linkFor(invite.code);
    final name = _s.membership?.name ?? '';
    return [
      l.grupos_share_text(name),
      if (link != null) '$link',
      l.grupos_share_code(GroupCode.format(invite.code)),
      // Con fecha y hora: el mensaje se lee después.
      l.grupos_share_expires(
        MaterialLocalizations.of(context).formatMediumDate(invite.expires),
        groupTime(context, invite.expires),
      ),
    ].join('\n');
  }

  Future<void> _share(GroupInviteCode invite) async {
    final l = context.loc;
    final text = _shareText(invite);
    final custom = widget.share;
    if (custom != null) return custom(text, l.grupos_share_subject);
    final box = context.findRenderObject();
    try {
      await SharePlus.instance.share(ShareParams(
        text: text,
        subject: l.grupos_share_subject,
        sharePositionOrigin: box is RenderBox && box.hasSize
            ? box.localToGlobal(Offset.zero) & box.size
            : null,
      ));
    } catch (_) {
      // Sin hoja de compartir queda el código en el portapapeles.
      if (mounted) await _copy(invite);
    }
  }

  String _expiry(GroupInviteCode invite) =>
      groupExpiry(context.loc, invite.expires.difference(_now));

  // El código de invitación y reemplazarlo: solo delante de este aparato.
  @override
  Widget build(BuildContext context) =>
      TvOnlyScreen(reason: 'mi-grupo-invitar', child: _page(context));

  Widget _page(BuildContext context) {
    final l = context.loc;
    final invite = _s.liveInvite;
    final error = _error;
    final owner = _s.membership?.isOwner ?? false;
    Widget body;
    if (!_s.hasGroup || !owner) {
      // Se quedó sin grupo con la pantalla abierta, o no es quien lo creó.
      body = RensiStateView.error(
        icon: RensiIcons.info,
        message: _s.hasGroup ? l.grupos_err_not_owner : l.grupos_err_expelled,
        actionLabel: l.grupos_back,
        onAction: () => Navigator.of(context).pop(),
      );
    } else if (_busy) {
      body = GroupBusy(label: l.grupos_invite_working);
    } else if (invite == null) {
      final quota = error == GroupError.quota;
      body = _full
          ? RensiStateView.error(
              icon: RensiIcons.info,
              message: l.grupos_invite_full(GroupService.maxMembers),
              actionLabel: l.grupos_back,
              onAction: () => Navigator.of(context).pop(),
            )
          : error != null
              ? RensiStateView.error(
                  icon: error == GroupError.offline
                      ? RensiIcons.offline
                      : RensiIcons.error,
                  message:
                      groupErrorText(context, error, task: GroupTask.signUp),
                  // Con el límite del día agotado, repetir gastaría más.
                  actionLabel: quota ? l.grupos_back : l.grupos_retry,
                  onAction: quota
                      ? () => Navigator.of(context).pop()
                      : () => unawaited(_newCode()),
                  secondaryLabel: quota ? null : l.grupos_back,
                  onSecondary: quota ? null : () => Navigator.of(context).pop(),
                )
              : RensiStateView.empty(
                  title: l.grupos_invite_none_title,
                  message: l.grupos_invite_none_body,
                  actionLabel: l.grupos_invite_new,
                  onAction: () => unawaited(_newCode()),
                  secondaryLabel: l.grupos_back,
                  onSecondary: () => Navigator.of(context).pop(),
                );
    } else {
      body = _codeView(context, invite);
    }
    return PopScope(
      canPop: !_busy,
      child: GroupPage(title: l.grupos_invite_title, child: body),
    );
  }

  Widget _codeView(BuildContext context, GroupInviteCode invite) {
    final l = context.loc;
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final error = _error;
    final link = _links.linkFor(invite.code);
    final count = _s.members.length;
    final steps = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          m.isTv
              ? (link != null
                  ? l.grupos_invite_tv_link
                  : l.grupos_invite_tv_plain)
              : l.grupos_invite_phone,
          style: t.bodyLarge,
        ),
        const SizedBox(height: RensiSpace.s4),
        GroupCodeView(invite.code, key: const ValueKey('f:grupo-invitar:codigo')),
        const SizedBox(height: RensiSpace.s3),
        Text(_expiry(invite), style: t.bodyLarge.copyWith(color: c.text2)),
        const SizedBox(height: RensiSpace.s1),
        Text(l.grupos_members_of(count, GroupService.maxMembers),
            style: t.body.copyWith(color: c.text2)),
        const SizedBox(height: RensiSpace.s4),
        if (error != null)
          GroupNotice(
            groupErrorText(context, error, task: GroupTask.signUp),
            key: const ValueKey('f:grupo-invitar:error'),
            error: true,
          ),
        Wrap(spacing: RensiSpace.s2, runSpacing: RensiSpace.s2, children: [
          if (!m.isTv)
            RensiButton.primary(
              key: const ValueKey('f:grupo-invitar:compartir'),
              icon: RensiIcons.share,
              label: l.grupos_share_invite,
              onPressed: () => unawaited(_share(invite)),
            ),
          if (!m.isTv)
            RensiButton(
              key: const ValueKey('f:grupo-invitar:copiar'),
              label: l.grupos_copy_code,
              onPressed: () => unawaited(_copy(invite)),
            ),
          if (m.isTv)
            RensiButton.primary(
              key: const ValueKey('f:grupo-invitar:listo'),
              label: l.grupos_done,
              autofocus: true,
              onPressed: () => Navigator.of(context).pop(),
            ),
          RensiButton(
            key: const ValueKey('f:grupo-invitar:nuevo'),
            label: l.grupos_invite_new,
            onPressed: () => unawaited(_replace()),
          ),
          RensiButton(
            key: const ValueKey('f:grupo-invitar:anular'),
            label: l.grupos_invite_revoke,
            onPressed: () => unawaited(_revoke()),
          ),
        ]),
        const SizedBox(height: RensiSpace.s5),
        Semantics(
          header: true,
          child: Text(l.grupos_invite_tv_help_title, style: t.heading),
        ),
        const SizedBox(height: RensiSpace.s2),
        Text(l.grupos_invite_tv_help,
            style: t.bodyLarge.copyWith(color: c.text2)),
      ],
    );
    if (!m.isTv || link == null) {
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 680),
          child: steps,
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(m.marginH, 0, m.marginH, m.marginV),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: SingleChildScrollView(child: steps)),
        const SizedBox(width: RensiSpace.s6),
        DriveQr(
          key: const ValueKey('f:grupo-invitar:qr'),
          data: '$link',
          label: l.grupos_invite_qr_label,
          size: 220,
        ),
      ]),
    );
  }
}
