import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/groups/group_fields.dart';
import 'package:rensi_iptv/screens/groups/group_ui.dart';
import 'package:rensi_iptv/services/groups/group_backend.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';

/// «Crear un grupo»: nombre del grupo y el mío en él, los dos ya propuestos
/// para no tener que escribir con el mando. Devuelve `true` al crearlo.
class GroupCreateScreen extends StatefulWidget {
  const GroupCreateScreen({super.key, required this.service, this.initialNick});

  final GroupService service;

  /// El nombre que se propone; por defecto, el modelo del aparato.
  final String? initialNick;

  @override
  State<GroupCreateScreen> createState() => _GroupCreateScreenState();
}

class _GroupCreateScreenState extends State<GroupCreateScreen> {
  final _name = TextEditingController();
  final _nick = TextEditingController();
  bool _busy = false, _named = false, _nickReady = false;
  bool _share = true;
  GroupError? _error;

  @override
  void initState() {
    super.initState();
    _nick.text = clipGroupText(widget.initialNick ?? '', GroupService.maxNick);
    _nickReady = widget.initialNick != null;
    if (!_nickReady) unawaited(_proposeNick());
  }

  /// El nombre propuesto llega antes de pintar: «Crear» nace ya pulsable.
  Future<void> _proposeNick() async {
    final name = await defaultGroupNick();
    if (!mounted) return;
    setState(() {
      if (_nick.text.isEmpty) _nick.text = name;
      _nickReady = true;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_named) {
      _named = true;
      _name.text =
          clipGroupText(context.loc.grupos_default_name, GroupService.maxName);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _nick.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (_busy) return;
    final l = context.loc;
    final name = clipGroupText(_name.text, GroupService.maxName);
    final nick = clipGroupText(_nick.text, GroupService.maxNick);
    if (name.isEmpty || nick.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    GroupError? error;
    try {
      await widget.service.create(name: name, nick: nick, share: _share);
    } on GroupException catch (e) {
      error = e.error;
    } on StateError {
      error = widget.service.hasGroup ? null : GroupError.server;
    } catch (_) {
      error = GroupError.invalidResponse;
    }
    if (!mounted) return;
    if (error == null) {
      RensiToast.show(context, l.grupos_created, icon: RensiIcons.check);
      groupAnnounce(context, l.grupos_created);
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = error;
    });
    groupAnnounce(
        context, groupErrorText(context, error, task: GroupTask.signUp));
  }

  @override
  Widget build(BuildContext context) {
    final l = context.loc;
    final t = RensiType.of(context);
    final tv = RensiMetrics.of(context).isTv;
    final error = _error;
    final ready =
        _name.text.trim().isNotEmpty && _nick.text.trim().isNotEmpty;
    // Con el límite del día agotado no se ofrece repetir: gastaría más.
    final canRetry = error != GroupError.quota;
    final actions = Wrap(
      spacing: RensiSpace.s2,
      runSpacing: RensiSpace.s2,
      children: [
        if (canRetry)
          RensiButton.primary(
            key: const ValueKey('f:grupo-crear:crear'),
            label: l.grupos_create,
            autofocus: tv,
            onPressed: ready ? () => unawaited(_create()) : null,
          ),
        RensiButton(
          key: const ValueKey('f:grupo-crear:cancelar'),
          label: l.grupos_cancel,
          autofocus: tv && !canRetry,
          onPressed: () => Navigator.of(context).pop(false),
        ),
      ],
    );
    return PopScope(
      canPop: !_busy,
      child: GroupPage(
        title: l.grupos_create,
        child: !_nickReady
            ? GroupBusy(label: l.grupos_loading_form)
            : _busy
            ? GroupBusy(label: l.grupos_creating)
            : GroupList(children: [
                Text(l.grupos_create_intro, style: t.bodyLarge),
                const SizedBox(height: RensiSpace.s4),
                if (error != null)
                  GroupNotice(
                    groupErrorText(context, error, task: GroupTask.signUp),
                    key: const ValueKey('f:grupo-crear:error'),
                    error: true,
                  ),
                if (tv) actions,
                const SizedBox(height: RensiSpace.s4),
                GroupTextField(
                  key: const ValueKey('f:grupo-crear:nombre'),
                  controller: _name,
                  label: l.grupos_name_label,
                  maxLength: GroupService.maxName,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: RensiSpace.s3),
                GroupTextField(
                  key: const ValueKey('f:grupo-crear:apodo'),
                  controller: _nick,
                  label: l.grupos_nick_label,
                  maxLength: GroupService.maxNick,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: RensiSpace.s2),
                GroupShareToggle(
                  key: const ValueKey('f:grupo-crear:compartir'),
                  on: _share,
                  onChanged: (v) => setState(() => _share = v),
                ),
                const SizedBox(height: RensiSpace.s4),
                if (!tv) ...[actions, const SizedBox(height: RensiSpace.s5)],
                const GroupPrivacyText(),
              ]),
      ),
    );
  }
}
