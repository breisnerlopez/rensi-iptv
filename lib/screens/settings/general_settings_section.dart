import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';

import 'mobile/mobile_settings_screen.dart';
import 'settings_store.dart';

/// Las secciones de Ajustes como un bloque para meter en una lista ajena. Para
/// abrir Ajustes entero, usa `openSettings`.
class GeneralSettingsWidget extends StatefulWidget {
  const GeneralSettingsWidget({super.key});

  @override
  State<GeneralSettingsWidget> createState() => _GeneralSettingsWidgetState();
}

class _GeneralSettingsWidgetState extends State<GeneralSettingsWidget> {
  final _store = SettingsStore();

  @override
  void initState() {
    super.initState();
    _store.load();
  }

  @override
  void dispose() {
    _store.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RensiTextScale(
        child: ListenableBuilder(
          listenable: _store,
          builder: (context, _) => _store.ready
              ? SettingsCategoryList(store: _store)
              : const SizedBox.shrink(),
        ),
      );
}
