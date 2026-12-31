import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/mando_parts.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/remote/remote_labels.dart';
import 'package:rensi_iptv/screens/remote/remote_widgets.dart';

/// Elección: una acción, o volver al valor de fábrica ([reset]).
class ActionChoice {
  const ActionChoice(this.action) : reset = false;
  const ActionChoice.reset()
      : action = null,
        reset = true;
  final RensiAction? action;
  final bool reset;
}

/// Lista agrupada de lo que puede hacer una pulsación. El foco entra en la
/// acción actual.
class RemoteActionPicker extends StatelessWidget {
  const RemoteActionPicker({
    super.key,
    required this.remoteContext,
    required this.slot,
  });

  final RemoteContext remoteContext;
  final KeySlot slot;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final bindings = RemoteBindingsStore.instance.bindings;
    final current = bindings.resolve(remoteContext, slot.key, slot.press);
    final factory =
        bindings.factoryActionOf(remoteContext, slot.key, slot.press);
    final options = [
      for (final a in KeyBindings.actionsFor(remoteContext))
        if (a != RensiAction.none &&
            (RemoteActions.isAvailable(a) || a == current.action))
          a,
    ];

    Widget row(RensiAction action) {
      final others = [
        for (final s in bindings.slotsOf(remoteContext, action))
          if (s != slot) loc.remoteSlot(s),
      ];
      final selected = current.action == action &&
          (action != RensiAction.none || current.isUser);
      return RemoteRow(
        key: ValueKey('remoteAction:${action.name}'),
        title: loc.remoteAction(action),
        subtitle: others.isEmpty || action == RensiAction.none
            ? null
            : loc.map_also_on(others.take(3).join(', ')),
        selected: selected,
        autofocus: selected,
        onTap: () => Navigator.pop(context, ActionChoice(action)),
      );
    }

    return RemoteScaffold(
      title: '${loc.remoteSlot(slot)} — ${loc.remoteContext(remoteContext)}',
      // Entera y no perezosa: el foco inicial puede caer en la última fila.
      child: SingleChildScrollView(
        padding: remoteListPadding(context),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RemoteRow(
              key: const ValueKey('remoteAction:default'),
              icon: MandoIcons.reset,
              title: loc.map_default_action(factory == RensiAction.none
                  ? loc.map_act_unset
                  : loc.remoteAction(factory)),
              autofocus: current.action == RensiAction.none && !current.isUser,
              onTap: () => Navigator.pop(context, const ActionChoice.reset()),
            ),
            row(RensiAction.none),
            for (final group in ActionGroup.values)
              if (options.any((a) => a.group == group)) ...[
                RemoteHeader(loc.remoteGroup(group)),
                for (final a in options)
                  if (a.group == group) row(a),
              ],
          ],
        ),
      ),
    );
  }
}
