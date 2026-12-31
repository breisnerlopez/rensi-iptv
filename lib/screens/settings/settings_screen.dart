import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';

import 'mobile/mobile_settings_screen.dart';
import 'registry/settings_category.dart';
import 'settings_gate.dart';
import 'settings_store.dart';
import 'tv/tv_settings_screen.dart';

export 'registry/settings_category.dart' show SettingsCategory;

/// Abre Ajustes como pantalla propia, en [category] si se indica.
Future<void> openSettings(BuildContext context, {SettingsCategory? category}) =>
    Navigator.of(context).push<void>(MaterialPageRoute(
        builder: (_) => SettingsScreen(initial: category)));

/// Ajustes: dos paneles en TV y en pantallas anchas, lista y detalle en el
/// teléfono. Vale como sección del armazón y como ruta.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.initial});

  final SettingsCategory? initial;

  /// Ancho desde el que caben el índice y el detalle.
  static const double twoPaneWidth = 840;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _store = SettingsStore();

  bool _covered = false;

  @override
  void initState() {
    super.initState();
    _store.load();
  }

  bool _visible = false;

  /// Las pantallas que se abren desde aquí cambian las mismas preferencias.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final covered = !(ModalRoute.isCurrentOf(context) ?? true);
    if (_covered && !covered) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _store.refresh();
      });
    }
    _covered = covered;
    // Ajustes sigue montado detrás de las demás secciones: el panel se consulta
    // cada vez que se vuelve a ver.
    final visible = TickerMode.of(context);
    if (visible && !_visible) unawaited(_store.checkSource());
    _visible = visible;
  }

  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tv = RensiFormFactor.of(context).isTv;
    return SettingsGate(
      child: LayoutBuilder(builder: (context, box) {
        final wide = tv || box.maxWidth >= SettingsScreen.twoPaneWidth;
        final direct = widget.initial;
        if (!wide && direct != null) {
          return SettingsCategoryPage(store: _store, category: direct);
        }
        return RensiScreen(
          appBar: tv ? null : AppBar(title: Text(context.loc.nav_settings)),
          child: SafeArea(
            top: false,
            bottom: !tv,
            left: !tv,
            right: !tv,
            child: ListenableBuilder(
              listenable: _store,
              builder: (context, _) => !_store.ready
                  ? const SizedBox.expand()
                  : wide
                      ? TwoPaneSettings(store: _store, initial: widget.initial)
                      : MobileSettings(store: _store),
            ),
          ),
        );
      }),
    );
  }
}
