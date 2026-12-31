import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/diagnostics/storage_report.dart';
import 'package:rensi_iptv/l10n/app_localizations.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/diagnostics/diagnostics_screen.dart';
import 'package:rensi_iptv/update/update_screen.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

/// Aplicación mínima que se abre cuando Rensi se ha cerrado varias veces
/// seguidas al arrancar. No abre la base de datos ni ningún servicio.
class SafeModeApp extends StatefulWidget {
  const SafeModeApp({super.key, required this.onContinue});
  final VoidCallback onContinue;

  @override
  State<SafeModeApp> createState() => _SafeModeAppState();
}

class _SafeModeAppState extends State<SafeModeApp> {
  Locale? _locale;

  @override
  void initState() {
    super.initState();
    UserPreferences.getLocale().then((code) {
      if (mounted && code != null && code.isNotEmpty) {
        setState(() => _locale = Locale(code));
      }
    }).ignore();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Rensi IPTV',
    debugShowCheckedModeBanner: false,
    locale: _locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: AppThemes.darkTheme,
    home: SafeModeScreen(onContinue: widget.onContinue),
  );
}

class SafeModeScreen extends StatefulWidget {
  const SafeModeScreen({super.key, required this.onContinue});
  final VoidCallback onContinue;

  @override
  State<SafeModeScreen> createState() => _SafeModeScreenState();
}

class _SafeModeScreenState extends State<SafeModeScreen> {
  final Set<String> _done = {};

  Future<void> _fix(String id, Future<void> Function() action) async {
    try {
      await action();
    } catch (_) {
      if (mounted) {
        RensiToast.show(context, context.loc.dia_safe_failed, isError: true);
      }
      return;
    }
    if (mounted) setState(() => _done.add(id));
  }

  Widget _option(
    String id,
    IconData icon,
    String title,
    String help,
    Future<void> Function() action,
  ) => RensiListRow(
    key: ValueKey('f:seguro:$id'),
    icon: icon,
    title: title,
    subtitle: help,
    trailing: _done.contains(id)
        ? Builder(
            builder: (context) =>
                Icon(RensiIcons.check, color: RensiTone.of(context).accent),
          )
        : null,
    onPressed: () => _fix(id, action),
  );

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final m = RensiMetrics.of(context);
    const storage = StorageInspector();
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) SystemNavigator.pop();
      },
      child: RensiScreen(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: m.screenPadding,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(loc.dia_safe_title, style: t.title),
                    const SizedBox(height: RensiSpace.s2),
                    Text(
                      loc.dia_safe_body,
                      style: t.bodyLarge.copyWith(color: c.text2),
                    ),
                    const SizedBox(height: RensiSpace.s4),
                    RensiButton.primary(
                      key: const ValueKey('f:seguro:abrir'),
                      label: loc.dia_safe_open,
                      icon: RensiIcons.play,
                      autofocus: true,
                      onPressed: widget.onContinue,
                    ),
                    const SizedBox(height: RensiSpace.s4),
                    RensiRowGroup(
                      title: loc.dia_safe_try,
                      children: [
                        _option(
                          'cache',
                          RensiIcons.delete,
                          loc.dia_safe_cache,
                          loc.dia_safe_cache_help,
                          () async {
                            await storage.clearImages();
                            await storage.clearTmdb();
                          },
                        ),
                        _option(
                          'lista',
                          RensiIcons.source,
                          loc.dia_safe_list,
                          loc.dia_safe_list_help,
                          UserPreferences.removeLastPlaylist,
                        ),
                        _option(
                          'video',
                          RensiIcons.quality,
                          loc.dia_safe_decoder,
                          loc.dia_safe_decoder_help,
                          () => UserPreferences.setVideoDecoder('auto'),
                        ),
                        RensiListRow(
                          key: const ValueKey('f:seguro:actualizar'),
                          icon: RensiIcons.refresh,
                          title: loc.dia_update_title,
                          subtitle: loc.dia_safe_update_help,
                          chevron: true,
                          onPressed: () =>
                              Navigator.of(context).push(UpdateScreen.route()),
                        ),
                        RensiListRow(
                          key: const ValueKey('f:seguro:informe'),
                          icon: RensiIcons.share,
                          title: loc.dia_title,
                          subtitle: loc.dia_safe_report_help,
                          chevron: true,
                          onPressed: () => Navigator.of(
                            context,
                          ).push(DiagnosticsScreen.route(initial: 'export')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
