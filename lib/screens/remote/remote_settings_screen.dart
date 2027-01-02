import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/mando_parts.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/remote/press_key_dialog.dart';
import 'package:rensi_iptv/screens/remote/remote_context_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_guide_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_labels.dart';
import 'package:rensi_iptv/screens/remote/remote_test_screen.dart';
import 'package:rensi_iptv/screens/remote/remote_widgets.dart';
import '../../widgets/tv_only_guard.dart';

/// Ajustes → Mando a distancia.
class RemoteSettingsScreen extends StatefulWidget {
  const RemoteSettingsScreen({super.key});

  @override
  State<RemoteSettingsScreen> createState() => _RemoteSettingsScreenState();
}

class _RemoteSettingsScreenState extends State<RemoteSettingsScreen> {
  final _store = RemoteBindingsStore.instance;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
    unawaited(_store.ensureLoaded());
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _open(Widget screen) => unawaited(Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => screen)));

  int _changes(RemoteContext c) => [
        for (final k in _store.bindings.allKeys)
          for (final p in KeyPress.values)
            if (_store.bindings.resolve(c, k, p).source == BindingSource.user)
              k,
      ].length;

  Future<void> _addButton() async {
    final pressed = await showPressKeyDialog(context, context.loc.map_press_add);
    if (pressed == null || !mounted) return;
    final key = pressed.slot.key;
    final loc = context.loc;
    if (key.isKnown || _store.bindings.customKeys.contains(key)) {
      return showRemoteMessage(
          context, loc.map_known_button(loc.remoteKey(key)));
    }
    // Primero los que el mando lleva rotulados y aún no se sabe qué código dan.
    final seen = _store.reachable.map(_store.bindings.canonical).toSet();
    final candidates = [
      for (final k in RemoteKeys.known)
        if ((k.group == KeyGroup.apps || k.group == KeyGroup.shortcuts) &&
            !seen.contains(k))
          k,
    ];
    final alias = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (context) => RemoteScaffold(
          title: loc.map_which_button,
          child: SingleChildScrollView(
            padding: remoteListPadding(context),
            child: Column(
              children: [
                for (final (i, k) in candidates.indexed)
                  RemoteRow(
                    key: ValueKey('remoteAlias:${k.id}'),
                    title: loc.remoteKey(k),
                    autofocus: i == 0,
                    onTap: () => Navigator.pop(context, k.id),
                  ),
                RemoteRow(
                  key: const ValueKey('remoteAlias:other'),
                  title: loc.map_which_other,
                  subtitle: loc.remoteKey(key),
                  autofocus: candidates.isEmpty,
                  onTap: () => Navigator.pop(context, ''),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (alias == null || !mounted) return;
    await _store.learn(key,
        alias: alias.isEmpty ? null : alias, remote: pressed.raw.device);
    if (!mounted) return;
    await showRemoteMessage(context,
        loc.map_added(loc.remoteKey(_store.bindings.canonical(key))));
  }

  Future<void> _removeButton(RemoteKey key) async {
    final loc = context.loc;
    // Quitar un botón del mando: solo con el mando de este aparato.
    final ok = await TvOnlyGuard.during('quitar un botón del mando', () => showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.remoteKey(_store.bindings.canonical(key))),
        content: Text(loc.map_remove_button_subtitle),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.map_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(loc.map_remove_button),
          ),
        ],
      ),
    ));
    if (ok ?? false) await _store.forget(key);
  }

  Future<void> _resetAll() async {
    final title = context.loc.map_reset_all;
    if (await confirmRemoteReset(context, title)) await _store.resetAll();
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final bindings = _store.bindings;
    return RemoteScaffold(
      title: loc.map_title,
      child: ListView(
        padding: remoteListPadding(context),
        children: [
          RemoteRow(
            key: const ValueKey('remoteOpenTest'),
            icon: RensiIcons.remote,
            title: loc.map_test,
            subtitle: loc.map_test_subtitle,
            autofocus: true,
            onTap: () => _open(const RemoteTestScreen()),
          ),
          RemoteRow(
            key: const ValueKey('remoteOpenGuide'),
            icon: MandoIcons.help,
            title: loc.map_quick_guide,
            subtitle: loc.map_quick_guide_subtitle,
            onTap: () => _open(const RemoteGuideScreen()),
          ),
          RemoteHeader(loc.map_what_each_does),
          for (final c in const [
            RemoteContext.navigation,
            RemoteContext.vodPlayer,
            RemoteContext.livePlayer,
            RemoteContext.guide,
            RemoteContext.global,
          ])
            Builder(builder: (context) {
              final n = _changes(c);
              return RemoteRow(
                key: ValueKey('remoteOpen:${c.name}'),
                icon: switch (c) {
                  RemoteContext.vodPlayer => RensiIcons.movies,
                  RemoteContext.livePlayer => RensiIcons.live,
                  RemoteContext.guide => RensiIcons.guide,
                  RemoteContext.global => MandoIcons.everywhere,
                  _ => RensiIcons.viewGrid,
                },
                title: loc.remoteContext(c),
                subtitle:
                    c == RemoteContext.global ? loc.map_ctx_global_hint : null,
                value: n == 0 ? loc.map_unchanged : loc.map_changed(n),
                valueEmphasis: n > 0,
                onTap: () => _open(RemoteContextScreen(remoteContext: c)),
              );
            }),
          const SizedBox(height: 14),
          RemoteRow(
            key: const ValueKey('remoteAdd'),
            icon: RensiIcons.add,
            title: loc.map_add_button,
            subtitle: loc.map_add_button_subtitle,
            onTap: _addButton,
          ),
          for (final l in bindings.learned)
            if (RemoteKey.parse(l.id) case final key?)
              RemoteRow(
                key: ValueKey('remoteLearned:${l.id}'),
                icon: MandoIcons.test,
                title: loc.remoteKey(bindings.canonical(key)),
                subtitle: bindings.isActive(key)
                    ? loc.map_remove_button
                    : loc.map_status_other_tv,
                value: loc.map_key_other(key.code ?? key.id),
                onTap: () => _removeButton(key),
              ),
          RemoteRow(
            key: const ValueKey('remoteResetAll'),
            icon: MandoIcons.reset,
            title: loc.map_reset_all,
            subtitle: loc.map_reset_all_subtitle,
            onTap: _resetAll,
          ),
          RemoteHeader('', note: loc.map_emergency_hint),
        ],
      ),
    );
  }
}
