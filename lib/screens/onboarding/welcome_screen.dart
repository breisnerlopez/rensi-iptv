import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/locale_provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/l10n/supported_languages.dart';
import 'package:rensi_iptv/models/m3u_item.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/redesign/continue_watching_all_screen.dart';
import 'package:rensi_iptv/navigation/no_list_menu.dart';
import 'package:rensi_iptv/screens/help/remote_buttons.dart';
import 'package:rensi_iptv/screens/m3u/m3u_data_loader_screen.dart';
import 'package:rensi_iptv/screens/onboarding/phone_setup_screen.dart';
import 'package:rensi_iptv/screens/playlist_screen.dart';
import 'package:rensi_iptv/screens/playlist_type_screen.dart';
import 'package:rensi_iptv/screens/settings/settings_screen.dart';
import 'package:rensi_iptv/services/m3u_parser.dart';
import 'package:rensi_iptv/services/parental_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/utils/backup_import_flow.dart';
import 'package:rensi_iptv/utils/show_loading_dialog.dart';
import 'package:rensi_iptv/utils/responsive_helper.dart';
import 'package:rensi_iptv/widgets/cast/cast_history_replay.dart';
import 'package:rensi_iptv/widgets/confirm_exit_scope.dart';
import 'package:rensi_iptv/widgets/parental_pin_dialog.dart';
import 'package:rensi_iptv/services/drive/drive_link.dart';

/// Lo que se abre cuando no hay una lista activa: la bienvenida si no hay
/// ninguna guardada, o la pantalla de listas si solo falta elegir.
class WelcomeGate extends StatefulWidget {
  const WelcomeGate({super.key, this.onlySource = false});

  /// La app ya se ha usado: sin las preguntas del primer arranque.
  final bool onlySource;

  @override
  State<WelcomeGate> createState() => _WelcomeGateState();
}

class _WelcomeGateState extends State<WelcomeGate> {
  bool? _hasLists;
  bool _done = false;
  final CastHistoryStore _sent = CastHistoryStore();

  @override
  void dispose() {
    _sent.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    var has = false, done = _done;
    try {
      done = widget.onlySource || await UserPreferences.getWelcomeDone();
      has = (await PlaylistService.getPlaylists()).isNotEmpty;
    } catch (_) {
      has = true; // La pantalla de listas ya sabe contar ese error.
    }
    if (!has && ResponsiveHelper.isTelevisionDevice) await _sent.load();
    if (mounted) {
      setState(() {
        _hasLists = has;
        _done = done;
      });
    }
  }

  /// Desde Ajustes se pueden añadir listas o vaciar lo enviado.
  Future<void> _settings() async {
    await openSettings(context);
    if (mounted) await _look();
  }

  Future<void> _addList() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(builder: (_) => const WelcomeScreen(onlySource: true)),
    );
    if (mounted) await _look();
  }

  @override
  Widget build(BuildContext context) => switch (_hasLists) {
    null => RensiScreen(
      child: Center(
        child: RensiLoadingDots(color: RensiColors.of(context).text2),
      ),
    ),
    true => const PlaylistScreen(),
    // Una TV que solo recibe: su portada es lo que le han enviado.
    false => ListenableBuilder(
      listenable: _sent,
      builder: (context, _) => _sent.items.isEmpty
          ? WelcomeScreen(onlySource: _done, onSettings: _settings)
          : ConfirmExitScope(
              child: NoListMenu(
                onSettings: _settings,
                child: ContinueWatchingAllScreen(
                  title: context.loc.cst_sent_row,
                  listenable: _sent,
                  itemsBuilder: () => _sent.items,
                  onResume: (h) => CastHistoryReplay.play(context, h),
                  onRemove: _sent.remove,
                  onSettings: _settings,
                  actions: [
                    RensiButton(
                      key: const ValueKey('f:enviado:lista'),
                      icon: RensiIcons.add,
                      label: context.loc.dia_source_add,
                      onPressed: _addList,
                    ),
                    RensiButton(
                      key: const ValueKey('f:enviado:restaurar'),
                      icon: RensiIcons.backup,
                      label: context.loc.dia_restore,
                      onPressed: () => runBackupImportFlow(context),
                    ),
                    RensiButton(
                      key: const ValueKey('f:enviado:ajustes'),
                      icon: RensiIcons.settings,
                      label: context.loc.nav_settings,
                      onPressed: _settings,
                    ),
                  ],
                ),
              ),
            ),
    ),
  };
}

enum _Step { language, textSize, remote, source }

/// Primer arranque: idioma, tamaño del texto y botones del mando (estos dos,
/// solo en TV) y cómo traer la primera lista. Tres OK y se está eligiendo.
class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({
    super.key,
    this.onlySource = false,
    this.phoneSetup = _defaultPhoneSetup,
    this.onSettings,
  });

  /// Las preguntas ya se contestaron otra vez: directo a elegir lista.
  final bool onlySource;
  final Widget Function() phoneSetup;

  /// Por defecto, abre Ajustes encima.
  final VoidCallback? onSettings;

  static Widget _defaultPhoneSetup() => const PhoneSetupScreen();

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  /// Fijo desde que se abre: al volver de Ajustes la bienvenida ya consta como
  /// vista, y cambiarlo rehacía la pantalla y perdía el foco.
  late final bool _onlySource = widget.onlySource;

  late _Step _step = _onlySource ? _Step.source : _Step.language;

  List<_Step> _steps(BuildContext context) => RensiFormFactor.of(context).isTv
      ? _Step.values
      : const [_Step.language, _Step.source];

  void _next() {
    final steps = _steps(context);
    final i = steps.indexOf(_step);
    if (i + 1 >= steps.length) return;
    setState(() => _step = steps[i + 1]);
    if (_step == _Step.source) unawaited(UserPreferences.setWelcomeDone(true));
  }

  void _back() {
    final steps = _steps(context);
    final i = steps.indexOf(_step);
    if (i > 0) setState(() => _step = steps[i - 1]);
  }

  void _settings() =>
      widget.onSettings != null ? widget.onSettings!() : openSettings(context);

  Future<void> _withPhone() async {
    if (!await parentalAllows(context, ParentalScope.sources) || !mounted) {
      return;
    }
    final playlist = await Navigator.of(
      context,
    ).push<Playlist>(MaterialPageRoute(builder: (_) => widget.phoneSetup()));
    if (playlist != null && mounted) {
      await openNewPlaylist(context, playlist, justCreated: true);
    }
  }

  /// Directo a la pantalla de restaurar, que ya ofrece las copias de este
  /// aparato, el teléfono, un archivo o una dirección web.
  Future<void> _restore() => runBackupImportFlow(context);

  Future<void> _type() async {
    if (!await parentalAllows(context, ParentalScope.sources) || !mounted) {
      return;
    }
    await Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => const PlaylistTypeScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final first = _onlySource || _step == _Step.language;
    final content = NoListMenu(
      onSettings: _settings,
      child: RensiScreen(
        child: SafeArea(
          child: KeyedSubtree(
            key: ValueKey(_step),
            child: switch (_step) {
              _Step.language => _LanguageStep(onDone: _next),
              _Step.textSize => _TextSizeStep(onDone: _next),
              _Step.remote => _RemoteStep(onDone: _next),
              _Step.source => _SourceStep(
                onPhone: _withPhone,
                onRestore: _restore,
                onType: _type,
                onSettings: _settings,
              ),
            },
          ),
        ),
      ),
    );
    // Uno u otro, nunca los dos: un ATRÁS vetado avisa a todos los PopScope de
    // la ruta, y además de retroceder preguntaría si salir.
    // Abierta desde la portada de lo enviado, ATRÁS vuelve a ella.
    if (first && (ModalRoute.of(context)?.canPop ?? false)) return content;
    if (first) return ConfirmExitScope(child: content);
    return PopScope<Object?>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: content,
    );
  }
}

/// Abre una lista sin catálogo todavía, descargándolo antes.
///
/// Si no se puede descargar, solo se descarta la que se acaba de escribir
/// ([justCreated]): borrar otra se llevaría sus favoritos y su historial.
Future<void> openNewPlaylist(
  BuildContext context,
  Playlist playlist, {
  bool justCreated = false,
}) async {
  final controller = context.read<PlaylistController>();
  if (playlist.type == PlaylistType.xtream || DriveLink.isSource(playlist)) {
    return controller.openPlaylist(context, playlist);
  }
  final loc = context.loc;
  final navigator = Navigator.of(context, rootNavigator: true);
  var open = true;
  unawaited(
    showLoadingDialog(context, loc.loading_m3u).then((_) => open = false),
  );
  var items = const <M3uItem>[];
  try {
    items = await compute(M3uParser.parseM3uUrl, {
      'id': playlist.id,
      'url': playlist.url ?? '',
    }).timeout(const Duration(seconds: 45));
  } catch (_) {
    // Se cuenta abajo, igual que una lista vacía.
  } finally {
    if (open) navigator.pop();
  }
  if (items.isEmpty) {
    if (justCreated) await controller.deletePlaylist(playlist.id);
    if (!context.mounted) return;
    RensiToast.show(context, loc.m3u_error, isError: true);
    // Se abre igual: desde Ajustes se puede actualizar cuando haya red.
    if (!justCreated) await controller.openPlaylist(context, playlist);
    return;
  }
  await UserPreferences.setLastPlaylist(playlist.id);
  if (!context.mounted) return;
  await Navigator.of(context).pushReplacement(
    MaterialPageRoute<void>(
      builder: (_) => M3uDataLoaderScreen(playlist: playlist, m3uItems: items),
    ),
  );
}

/// Marca y explicación a un lado, opciones al otro; en el móvil, en columna.
class _StepLayout extends StatelessWidget {
  const _StepLayout({
    required this.title,
    required this.body,
    required this.child,
    this.footnote,
  });
  final String title, body;
  final String? footnote;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final m = RensiMetrics.of(context);
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final tv = m.isTv;
    final intro = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Image.asset(
          'assets/logo_foreground.png',
          width: tv ? 88 : 72,
          height: tv ? 88 : 72,
          cacheWidth: 264,
        ),
        const SizedBox(height: RensiSpace.s4),
        Semantics(
          header: true,
          child: Text(
            title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: t.display.copyWith(color: c.text),
          ),
        ),
        const SizedBox(height: RensiSpace.s3),
        Text(body,
            style: (tv ? t.heading.weight(500) : t.bodyLarge)
                .copyWith(color: c.text2)),
        if (footnote != null) ...[
          const SizedBox(height: RensiSpace.s4),
          Text(footnote!,
              style: (tv ? t.body : t.label).copyWith(color: c.text2)),
        ],
      ],
    );
    if (!tv && MediaQuery.sizeOf(context).width < 720) {
      return ListView(
        padding: m.screenPadding.add(const EdgeInsets.only(top: RensiSpace.s6)),
        children: [
          intro,
          const SizedBox(height: RensiSpace.s6),
          child,
        ],
      );
    }
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: m.marginH + RensiSpace.s6),
      child: Row(
        children: [
          Expanded(child: SingleChildScrollView(child: intro)),
          const SizedBox(width: RensiSpace.s7),
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(vertical: m.marginV),
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LanguageStep extends StatelessWidget {
  const _LanguageStep({required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final current = Localizations.localeOf(context).languageCode;
    // El que ya se está viendo va primero: casi siempre basta con un OK.
    final languages = [
      ...supportedLanguages.where((l) => l['code'] == current),
      ...supportedLanguages.where((l) => l['code'] != current),
    ];
    return _StepLayout(
      title: loc.dia_welcome_title,
      body: loc.dia_welcome_language,
      child: Column(
        children: [
          for (final (i, l) in languages.indexed)
            RensiListRow(
              key: ValueKey('f:idioma:${l['code']}'),
              title: l['name'] as String,
              selected: i == 0,
              autofocus: i == 0,
              onPressed: () async {
                if (i > 0) {
                  await context.read<LocaleProvider>().setLocale(
                    Locale(l['code'] as String),
                  );
                }
                onDone();
              },
            ),
        ],
      ),
    );
  }
}

class _TextSizeStep extends StatelessWidget {
  const _TextSizeStep({required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final display = RensiDisplay.instance;
    final names = [loc.dia_text_normal, loc.dia_text_large, loc.dia_text_huge];
    return ListenableBuilder(
      listenable: display,
      builder: (context, _) => _StepLayout(
        title: loc.dia_text_title,
        body: loc.dia_text_body,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (i, scale) in RensiDisplay.textScales.indexed)
              RensiListRow.radio(
                key: ValueKey('f:texto:$i'),
                title: names[i],
                on: display.tvTextScale == scale,
                autofocus: display.tvTextScale == scale,
                // La vista previa es la propia pantalla: cambia al pasar.
                onFocusChange: (f) {
                  if (f && display.tvTextScale != scale) {
                    WidgetsBinding.instance.addPostFrameCallback(
                      (_) => unawaited(display.setTvTextScale(scale)),
                    );
                  }
                },
                onPressed: () async {
                  await display.setTvTextScale(scale);
                  onDone();
                },
              ),
            const SizedBox(height: RensiSpace.s4),
            Text(loc.dia_text_sample,
                style: t.bodyLarge.copyWith(color: c.text2)),
          ],
        ),
      ),
    );
  }
}

class _RemoteStep extends StatelessWidget {
  const _RemoteStep({required this.onDone});
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    return _StepLayout(
      title: loc.dia_remote_title,
      body: loc.dia_remote_body,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final b in essentialButtons(loc)) RemoteButtonLine(b),
          const SizedBox(height: RensiSpace.s4),
          RensiButton.primary(
            key: const ValueKey('f:mando:seguir'),
            label: loc.dia_continue,
            autofocus: true,
            onPressed: onDone,
          ),
        ],
      ),
    );
  }
}

class _SourceStep extends StatelessWidget {
  const _SourceStep({
    required this.onPhone,
    required this.onRestore,
    required this.onType,
    required this.onSettings,
  });
  final VoidCallback onPhone, onRestore, onType, onSettings;

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final tv = RensiFormFactor.of(context).isTv;
    final phone = RensiListRow(
      key: const ValueKey('f:bienvenida:telefono'),
      icon: RensiIcons.cast,
      title: tv ? loc.dia_source_phone : loc.dia_source_device,
      subtitle: tv ? loc.dia_source_phone_help : loc.dia_source_device_help,
      autofocus: tv,
      chevron: true,
      largeSubtitle: true,
      subtitleLines: 2,
      onPressed: onPhone,
    );
    final type = RensiListRow(
      key: const ValueKey('f:bienvenida:escribir'),
      icon: tv ? RensiIcons.keyboard : RensiIcons.add,
      title: tv ? loc.dia_source_type : loc.dia_source_add,
      subtitle: loc.dia_source_type_help,
      autofocus: !tv,
      chevron: true,
      largeSubtitle: true,
      subtitleLines: 2,
      onPressed: onType,
    );
    final restore = RensiListRow(
      key: const ValueKey('f:bienvenida:restaurar'),
      icon: RensiIcons.backup,
      title: loc.dia_restore,
      subtitle: loc.dia_restore_help,
      chevron: true,
      largeSubtitle: true,
      subtitleLines: 2,
      onPressed: onRestore,
    );
    // Sin lista no hay raíl: esta es la única puerta a Ajustes.
    final settings = RensiListRow(
      key: const ValueKey('f:bienvenida:ajustes'),
      icon: RensiIcons.settings,
      title: loc.nav_settings,
      subtitle: loc.nav_settings_no_list_help,
      largeSubtitle: true,
      subtitleLines: 2,
      chevron: true,
      onPressed: onSettings,
    );
    return _StepLayout(
      title: loc.dia_source_title,
      body: loc.dia_source_body,
      footnote: loc.dia_no_content,
      child: RensiRowGroup(
        children: tv
            ? [phone, restore, type, settings]
            : [type, restore, phone, settings],
      ),
    );
  }
}
