import 'package:flutter/material.dart';
import 'package:rensi_iptv/input/input.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/prefs/retroceso_prefs.dart';
import 'package:rensi_iptv/screens/remote/remote_drawing.dart';
import 'package:rensi_iptv/screens/remote/remote_labels.dart';
import 'package:rensi_iptv/screens/remote/remote_widgets.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';

/// «Guía rápida»: el dibujo del mando y qué hace ahora cada botón, contexto a
/// contexto. Al recorrer la lista se enciende el botón en el dibujo.
class RemoteGuideScreen extends StatefulWidget {
  const RemoteGuideScreen({super.key});

  @override
  State<RemoteGuideScreen> createState() => _RemoteGuideScreenState();
}

class _RemoteGuideScreenState extends State<RemoteGuideScreen> {
  static const _contexts = [
    RemoteContext.navigation,
    RemoteContext.vodPlayer,
    RemoteContext.livePlayer,
  ];

  final ValueNotifier<RemoteKey?> _focused = ValueNotifier(null);

  @override
  void dispose() {
    _focused.dispose();
    super.dispose();
  }

  /// Con el retroceso en directo encendido, IZQUIERDA y DERECHA dejan en la
  /// TV en vivo su oficio de fábrica (lista y último canal) y se mueven por
  /// lo guardado.
  bool _liveShift = false;

  @override
  void initState() {
    super.initState();
    liveShiftMinutes().then((m) {
      if (mounted && m > 0) setState(() => _liveShift = true);
    }).catchError((_) {});
  }

  RensiAction _shown(RemoteContext c, KeySlot slot, RensiAction a) {
    if (!_liveShift ||
        c != RemoteContext.livePlayer ||
        slot.press != KeyPress.short) {
      return a;
    }
    if (slot.key == RemoteKeys.left && a == RensiAction.channelList) {
      return RensiAction.seekBack;
    }
    if (slot.key == RemoteKeys.right && a == RensiAction.lastChannel) {
      return RensiAction.seekForward;
    }
    return a;
  }

  String _describe(BuildContext context, KeySlot slot) {
    final loc = context.loc;
    final bindings = RemoteBindingsStore.instance.bindings;
    return [
      for (final c in _contexts)
        if (bindings.actionOf(c, slot.key, slot.press) case final a
            when a != RensiAction.none &&
                a != RensiAction.system &&
                RemoteActions.isAvailable(a))
          '${loc.remoteContext(c)}: ${loc.remoteAction(_shown(c, slot, a))}',
    ].join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final bindings = RemoteBindingsStore.instance.bindings;
    final rows = <Widget>[];
    for (final key in [...RemoteKeys.known, ...bindings.customKeys]) {
      if (!RemoteDrawing.keys.contains(key) && key.isKnown) continue;
      // No se promete lo que quizá se quede la TV: solo si aquí ya ha llegado.
      if (RemoteKeys.tvOwned.contains(key) &&
          !RemoteBindingsStore.instance.reachable.contains(key)) {
        continue;
      }
      for (final press in KeyPress.values) {
        final slot = (key: key, press: press);
        final text = _describe(context, slot);
        if (text.isEmpty) continue;
        rows.add(_GuideRow(
          title: loc.remoteSlot(slot),
          text: text,
          autofocus: rows.isEmpty,
          onFocus: () => _focused.value = key,
        ));
      }
    }
    final list = ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: rows.length,
      itemBuilder: (_, i) => rows[i],
    );
    final inset = ResponsiveHelper.safeInset(context);
    return RemoteScaffold(
      title: loc.map_quick_guide,
      child: Padding(
        padding: EdgeInsets.fromLTRB(inset, 0, inset, 16),
        child: ResponsiveHelper.isDesktopOrTV(context)
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ValueListenableBuilder(
                    valueListenable: _focused,
                    builder: (_, key, _) => RemoteDrawing(last: key),
                  ),
                  const SizedBox(width: 32),
                  Expanded(child: list),
                ],
              )
            : list,
      ),
    );
  }
}

class _GuideRow extends StatelessWidget {
  const _GuideRow({
    required this.title,
    required this.text,
    required this.autofocus,
    required this.onFocus,
  });

  final String title;
  final String text;
  final bool autofocus;
  final VoidCallback onFocus;

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (f) {
          if (f) onFocus();
        },
        child: RemoteRow(
          title: title,
          subtitle: text,
          subtitleLines: 3,
          autofocus: autofocus,
          onTap: onFocus,
        ),
      );
}
