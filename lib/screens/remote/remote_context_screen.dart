import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/mando_parts.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/input/remote_toast.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/redesign/rensi_widgets.dart';
import 'package:rensi_iptv/screens/remote/press_key_dialog.dart';
import 'package:rensi_iptv/screens/remote/remote_action_picker.dart';
import 'package:rensi_iptv/screens/remote/remote_labels.dart';
import 'package:rensi_iptv/screens/remote/remote_widgets.dart';

/// Un contexto del mapa, visto por acción («¿con qué botón pauso?», y OK → pulsa
/// el botón) o por botón («¿qué hace la estrella?», y OK → elige la acción).
class RemoteContextScreen extends StatefulWidget {
  const RemoteContextScreen({super.key, required this.remoteContext});
  final RemoteContext remoteContext;

  @override
  State<RemoteContextScreen> createState() => _RemoteContextScreenState();
}

class _RemoteContextScreenState extends State<RemoteContextScreen> {
  final _store = RemoteBindingsStore.instance;
  bool _byAction = true;

  RemoteContext get _context => widget.remoteContext;
  KeyBindings get _bindings => _store.bindings;

  @override
  void initState() {
    super.initState();
    _store.addListener(_changed);
  }

  @override
  void dispose() {
    _store.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  // --- Por acción -----------------------------------------------------------

  Future<void> _assignByPress(RensiAction action) async {
    final loc = context.loc;
    final pressed = await showPressKeyDialog(
        context, loc.map_press_for(loc.remoteAction(action)));
    if (pressed == null || !mounted) return;
    final slot = pressed.slot;
    // Un botón desconocido se añade solo: el usuario ya ha dicho para qué es.
    if (!slot.key.isKnown &&
        !_bindings.learned.any((l) => l.id == slot.key.id)) {
      await _store.learn(slot.key, remote: pressed.raw.device);
      if (!mounted) return;
    }
    final current = _bindings.resolve(_context, slot.key, slot.press);
    if (current.action == action) {
      await showRemoteMessage(context, loc.map_already(loc.remoteSlot(slot)));
      return;
    }
    if (current.action != RensiAction.none) {
      final swapWith = _bindings
          .slotsOf(_context, action)
          .where((s) =>
              s != slot &&
              !KeyBindings.isProtected(_context, s.key, s.press) &&
              current.action.validIn(_context))
          .firstOrNull;
      final choice = await _askConflict(slot, current.action, swapWith);
      if (choice == null || !mounted) return;
      if (choice && swapWith != null) {
        return _report(_store.swap(_context, slot, swapWith), slot, action);
      }
    }
    await _report(
        _store.assign(_context, slot.key, slot.press, action), slot, action);
  }

  /// true = intercambiar, false = reemplazar, null = dejarlo como está.
  Future<bool?> _askConflict(
      KeySlot slot, RensiAction now, KeySlot? swapWith) {
    final loc = context.loc;
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(loc.map_conflict_title),
        content: Text(
          loc.map_conflict_body(loc.remoteSlot(slot), loc.remoteAction(now)),
        ),
        actionsOverflowButtonSpacing: 8,
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.pop(context),
            child: Text(loc.map_cancel),
          ),
          if (swapWith != null)
            OutlinedButton(
              key: const ValueKey('remoteConflictSwap'),
              onPressed: () => Navigator.pop(context, true),
              child: Text(loc.map_conflict_swap(loc.remoteSlot(swapWith))),
            ),
          FilledButton(
            key: const ValueKey('remoteConflictReplace'),
            onPressed: () => Navigator.pop(context, false),
            child: Text(loc.map_conflict_replace),
          ),
        ],
      ),
    );
  }

  Future<void> _report(
      AssignResult result, KeySlot slot, RensiAction action) async {
    if (!mounted) return;
    if (!result.isOk) {
      return showRemoteMessage(context, context.loc.remoteError(result));
    }
    RemoteToast.show((c) => c.loc
        .map_assigned(c.loc.remoteSlot(slot), c.loc.remoteAction(action)));
  }

  // --- Por botón ------------------------------------------------------------

  Future<void> _pickAction(KeySlot slot) async {
    if (KeyBindings.isProtected(_context, slot.key, slot.press)) {
      return showRemoteMessage(context, context.loc.map_locked);
    }
    final choice = await Navigator.of(context).push<ActionChoice>(
      MaterialPageRoute(
        builder: (_) =>
            RemoteActionPicker(remoteContext: _context, slot: slot),
      ),
    );
    if (choice == null || !mounted) return;
    final result = choice.reset
        ? _store.resetKey(_context, slot.key, slot.press)
        : _store.assign(_context, slot.key, slot.press, choice.action!);
    await _report(
        result, slot, _bindings.actionOf(_context, slot.key, slot.press));
  }

  Future<void> _resetContext() async {
    final title = context.loc.map_reset_context;
    if (await confirmRemoteReset(context, title)) {
      await _store.resetContext(_context);
    }
  }

  // --- Listas ---------------------------------------------------------------

  List<Widget> _actionRows(BuildContext context) {
    final loc = context.loc;
    final options = [
      for (final a in KeyBindings.actionsFor(_context))
        if (a != RensiAction.none && RemoteActions.isAvailable(a)) a,
    ];
    return [
      for (final group in ActionGroup.values)
        if (options.any((a) => a.group == group)) ...[
          RemoteHeader(loc.remoteGroup(group)),
          for (final a in options)
            if (a.group == group) _actionRow(context, a),
        ],
    ];
  }

  Widget _actionRow(BuildContext context, RensiAction action) {
    final loc = context.loc;
    final slots = _bindings.slotsOf(_context, action);
    // Delante, los botones del mando del usuario; los de otros mandos solo si no
    // hay ninguno suyo, para no anunciar teclas que no tiene.
    final own = [
      for (final s in slots)
        if (s.key.group != KeyGroup.otherRemotes ||
            _store.table.contains(s.key))
          s,
    ];
    final shown = own.isEmpty ? slots : own;
    return RemoteRow(
      key: ValueKey('remoteByAction:${action.name}'),
      title: loc.remoteAction(action),
      value: shown.isEmpty
          ? loc.map_no_button
          : shown.map(loc.remoteSlot).take(3).join(', '),
      valueEmphasis: slots.any(
          (s) => _bindings.resolve(_context, s.key, s.press).isUser),
      onTap: () => _assignByPress(action),
    );
  }

  List<Widget> _keyRows(BuildContext context) {
    final loc = context.loc;
    final keys = _bindings.allKeys;
    bool inGroup(RemoteKey k, Set<KeyGroup> g) => g.contains(k.group);
    final seen = _store.reachable.map(_bindings.canonical).toSet();
    final usable = keys.where((k) => !RemoteKeys.neverAssignable.contains(k));
    return [
      RemoteHeader(loc.map_group_yours),
      for (final k in usable)
        if (inGroup(k,
            const {KeyGroup.shortcuts, KeyGroup.apps, KeyGroup.learned}))
          ..._keyRow(context, k, seen),
      RemoteHeader(loc.map_group_core),
      for (final k in usable)
        if (inGroup(k, const {KeyGroup.core})) ..._keyRow(context, k, seen),
      RemoteHeader(loc.map_group_other),
      for (final k in usable)
        if (inGroup(k, const {KeyGroup.otherRemotes}))
          ..._keyRow(context, k, seen),
      RemoteHeader(loc.map_group_system, note: loc.map_system_note),
      for (final k in usable)
        if (inGroup(k, const {KeyGroup.system})) ..._keyRow(context, k, seen),
    ];
  }

  List<Widget> _keyRow(
      BuildContext context, RemoteKey key, Set<RemoteKey> seen) {
    final loc = context.loc;
    final String? status;
    if (key.group == KeyGroup.core) {
      status = null;
    } else if (!_bindings.isActive(key)) {
      status = loc.map_status_other_tv;
    } else if (seen.contains(key)) {
      status = loc.map_status_seen;
    } else if (key.code == null && key.isKnown) {
      status = loc.map_status_unknown_code;
    } else {
      status = loc.map_status_unseen;
    }
    return [
      for (final press in KeyPress.values)
        if (press == KeyPress.short || key.acceptsLong)
          Builder(builder: (context) {
            final slot = (key: key, press: press);
            final binding = _bindings.resolve(_context, key, press);
            final locked = KeyBindings.isProtected(_context, key, press);
            return RemoteRow(
              key: ValueKey('remoteByKey:${key.id}:${press.name}'),
              icon: locked ? RensiIcons.lock : null,
              title: loc.remoteSlot(slot),
              subtitle: press == KeyPress.short ? status : null,
              value: loc.remoteBinding(binding),
              valueEmphasis: binding.isUser,
              dimmed: locked,
              onTap: () => _pickAction(slot),
            );
          }),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final rows = [
      if (_context == RemoteContext.global)
        RemoteHeader(loc.remoteContext(_context),
            note: loc.map_ctx_global_hint),
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Wrap(
          spacing: 10,
          children: [
            ChoiceChip(
              key: const ValueKey('remoteTabAction'),
              autofocus: true,
              label: Text(loc.map_by_action),
              labelStyle: _byAction ? TextStyle(color: rensi(context).onAccent) : null,
              selected: _byAction,
              onSelected: (_) => setState(() => _byAction = true),
            ),
            ChoiceChip(
              key: const ValueKey('remoteTabKey'),
              label: Text(loc.map_by_button),
              labelStyle: _byAction ? null : TextStyle(color: rensi(context).onAccent),
              selected: !_byAction,
              onSelected: (_) => setState(() => _byAction = false),
            ),
          ],
        ),
      ),
      ...(_byAction ? _actionRows(context) : _keyRows(context)),
      const SizedBox(height: 12),
      RemoteRow(
        key: const ValueKey('remoteResetContext'),
        icon: MandoIcons.reset,
        title: loc.map_reset_context,
        onTap: _resetContext,
      ),
    ];
    return RemoteScaffold(
      title: loc.remoteContext(_context),
      child: ListView.builder(
        key: PageStorageKey('remoteList:$_byAction'),
        padding: remoteListPadding(context),
        itemCount: rows.length,
        itemBuilder: (_, i) => rows[i],
      ),
    );
  }
}
