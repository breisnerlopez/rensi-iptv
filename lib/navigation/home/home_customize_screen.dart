import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/navigation/home/home_layout.dart';
import 'package:rensi_iptv/navigation/reorder_list.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/widgets/groups/group_scope.dart';

/// «Personalizar Inicio»: qué filas salen y en qué orden, la franja de datos y
/// con qué se abre la app. Cada cambio se guarda al momento.
class HomeCustomizeScreen extends StatefulWidget {
  const HomeCustomizeScreen({super.key});

  @override
  State<HomeCustomizeScreen> createState() => _HomeCustomizeScreenState();
}

class _HomeCustomizeScreenState extends State<HomeCustomizeScreen> {
  HomeLayout? _layout;
  String _start = 'home';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final layout = await HomeLayout.load();
    final start = await UserPreferences.getStartSection();
    if (mounted) {
      setState(() {
        _layout = layout;
        _start = start;
      });
    }
  }

  void _set(HomeLayout next) {
    setState(() => _layout = next);
    unawaited(next.save());
  }

  void _toggle(HomeBlock b) {
    final hidden = {..._layout!.hidden};
    if (!hidden.remove(b)) hidden.add(b);
    _set(_layout!.copyWith(hidden: hidden));
  }

  void _step(int by) {
    const all = UserPreferences.startSections;
    final next = all[(all.indexOf(_start) + by) % all.length];
    setState(() => _start = next);
    unawaited(UserPreferences.setStartSection(next));
  }

  String _startLabel(BuildContext context) => switch (_start) {
        'movies' => context.loc.nav_movies,
        'series' => context.loc.nav_series,
        'live' => context.loc.nav_live_tv,
        'last' => context.loc.nav_start_last,
        'channel' => context.loc.nav_start_last_channel,
        _ => context.loc.nav_home,
      };

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final layout = _layout;
    return ReorderPage(
      title: loc.nav_home_customize,
      list: (context, padding) {
        if (layout == null) return const SizedBox.shrink();
        final c = RensiColors.of(context);
        final m = RensiMetrics.of(context);
        return ReorderList<HomeBlock>(
          padding: padding,
          items: [
            for (final b in layout.order)
              if (m.isTv || b != HomeBlock.fromPhone)
                if (b != HomeBlock.group || GroupScope.active != null) b,
          ],
          idOf: (b) => b.id,
          titleOf: (context, b) => b.title(context),
          onChanged: (order) => _set(_layout!.copyWith(order: order)),
          trailing: (context, b) {
            final off = layout.hidden.contains(b);
            return RensiFocusable(
              key: ValueKey('f:home_row:${b.id}'),
              fill: c.surface2,
              onPressed: () => _toggle(b),
              semanticLabel:
                  '${off ? loc.nav_show : loc.nav_hide}: ${b.title(context)}',
              child: SizedBox(
                width: m.rowHeight + 8,
                height: m.rowHeight,
                child: Center(child: RensiSwitchMark(on: !off)),
              ),
            );
          },
          footer: [
            const SizedBox(height: RensiSpace.s4),
            if (m.isTv)
              RensiListRow.toggle(
                key: const ValueKey('f:home_strip'),
                title: loc.nav_home_strip,
                on: layout.strip,
                onChanged: (on) => _set(_layout!.copyWith(strip: on)),
              ),
            RensiListRow.stepper(
              key: const ValueKey('f:start_section'),
              title: loc.nav_start_section,
              value: _startLabel(context),
              onStep: _step,
              onPressed: () => _step(1),
            ),
            RensiListRow(
              key: const ValueKey('f:home_reset'),
              title: loc.nav_home_reset,
              onPressed: () => _set(const HomeLayout()),
            ),
          ],
        );
      },
    );
  }
}
