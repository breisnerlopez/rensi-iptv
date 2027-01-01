import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/groups/group_home_screen.dart';
import 'package:rensi_iptv/services/groups/group_service.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';

/// Ajustes → «Mi grupo»: la entrada a los grupos con otras personas. No ocupa
/// nada si la app se compiló sin el servicio de grupos.
class GroupSettingsCard extends StatefulWidget {
  const GroupSettingsCard({super.key, this.service, this.guard});

  /// Sustituible en los tests; por defecto, el que da [resolve].
  final GroupService? service;

  /// Pide permiso antes de entrar; por defecto, el PIN parental si lo hay.
  final Future<bool> Function(BuildContext context)? guard;

  /// De dónde sale el servicio de la app. Lo conecta quien la arranca; sin
  /// él, la tarjeta no existe.
  static Future<GroupService?> Function()? resolve;

  @override
  State<GroupSettingsCard> createState() => _GroupSettingsCardState();
}

class _GroupSettingsCardState extends State<GroupSettingsCard> {
  GroupService? _service;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _service?.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _load() async {
    GroupService? s;
    try {
      s = widget.service ?? await GroupSettingsCard.resolve?.call();
      await s?.load();
    } catch (_) {
      // Sin servicio no hay tarjeta.
      return;
    }
    if (!mounted || s == null) return;
    setState(() => _service = s!..addListener(_refresh));
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _open() async {
    // Crear, unirse y ver lo que hacen los demás piden el PIN parental.
    final guard = widget.guard ?? showParentalPinDialog;
    final allowed = await guard(context);
    if (!allowed || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => GroupHomeScreen(service: _service!)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = _service;
    if (s == null || !s.isConfigured) return const SizedBox.shrink();
    final l = context.loc;
    final m = s.membership;
    return RensiRowGroup(title: l.grupos_title, flat: true, children: [
      RensiListRow(
        key: const ValueKey('f:ajustes:grupo'),
        icon: RensiIcons.person,
        title: l.grupos_title,
        subtitle: m == null
            ? l.grupos_card_none
            : l.grupos_card_summary(
                m.name.isEmpty ? l.grupos_title : m.name, s.members.length),
        subtitleLines: 2,
        chevron: true,
        onPressed: () => unawaited(_open()),
      ),
    ]);
  }
}
