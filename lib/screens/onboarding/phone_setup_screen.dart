import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:rensi_iptv/controllers/locale_provider.dart';
import 'package:rensi_iptv/controllers/playlist_controller.dart';
import 'package:rensi_iptv/controllers/theme_provider.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/diagnostico_sections.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/models/playlist_model.dart';
import 'package:rensi_iptv/repositories/user_preferences.dart';
import 'package:rensi_iptv/screens/onboarding/account_check.dart';
import 'package:rensi_iptv/screens/onboarding/local_setup_server.dart';
import 'package:rensi_iptv/services/backup_service.dart';
import 'package:rensi_iptv/services/playlist_service.dart';
import 'package:rensi_iptv/utils/app_themes.dart';

typedef StartSetupServer =
    Future<LocalSetupServer> Function({
      required SetupPageTexts texts,
      required Future<String?> Function(SetupRequest) onPlaylist,
      required Future<String?> Function(Uint8List bytes, String password)
      onBackup,
      void Function()? onVisit,
      void Function(String code)? onCodeChanged,
    });

/// «Configurar con el teléfono»: QR y dirección de una página que sirve la
/// propia TV. Se cierra devolviendo la lista que hay que abrir.
class PhoneSetupScreen extends StatefulWidget {
  const PhoneSetupScreen({
    super.key,
    this.startServer = LocalSetupServer.start,
    this.checkAccount = checkXtreamAccount,
    this.patience = const Duration(seconds: 60),
  });

  final StartSetupServer startServer;
  final Future<String?> Function(SetupRequest) checkAccount;

  /// Sin que nadie abra la página en este tiempo se ofrecen las otras vías.
  final Duration patience;

  @override
  State<PhoneSetupScreen> createState() => _PhoneSetupScreenState();
}

class _PhoneSetupScreenState extends State<PhoneSetupScreen> {
  LocalSetupServer? _server;
  Timer? _patience;
  bool _failed = false, _started = false, _visited = false, _slow = false;
  bool _finished = false;
  late PlaylistController _playlists;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _playlists = context.read<PlaylistController>();
    if (_started) return;
    _started = true;
    unawaited(_start());
  }

  @override
  void dispose() {
    _patience?.cancel();
    unawaited(_server?.close());
    super.dispose();
  }

  SetupPageTexts _texts() {
    final loc = context.loc;
    return SetupPageTexts(
      language: loc.localeName,
      rtl: Directionality.of(context) == TextDirection.rtl,
      title: loc.dia_web_title,
      intro: loc.dia_web_intro,
      code: loc.dia_web_code,
      addList: loc.dia_web_add,
      name: loc.dia_web_name,
      url: loc.dia_web_url,
      username: loc.dia_web_user,
      password: loc.dia_web_password,
      m3u: loc.dia_web_m3u,
      send: loc.dia_web_send,
      restore: loc.dia_restore,
      backupPassword: loc.dia_web_backup_password,
      chooseFile: loc.dia_web_file,
      working: loc.dia_web_working,
      done: loc.dia_web_done,
      errors: {
        'code': loc.dia_web_err_code,
        'url': loc.dia_web_err_url,
        'username': loc.dia_web_err_user,
        'password': loc.dia_web_err_password,
        'credentials': loc.dia_web_err_credentials,
        'expired': loc.dia_web_err_expired,
        'unreachable': loc.dia_web_err_unreachable,
        'timeout': loc.dia_web_err_unreachable,
        'panel': loc.dia_web_err_panel,
        'file': loc.dia_web_err_file,
        'backup_password': loc.dia_web_err_backup_password,
        'busy': loc.dia_web_err_busy,
        'other': loc.dia_web_err_other,
      },
    );
  }

  Future<void> _start() async {
    setState(() => _failed = false);
    try {
      final server = await widget.startServer(
        texts: _texts(),
        onPlaylist: _savePlaylist,
        onBackup: _restore,
        onVisit: () {
          if (mounted) setState(() => _visited = true);
        },
        onCodeChanged: (_) {
          if (mounted) setState(() {});
        },
      );
      if (!mounted) return unawaited(server.close());
      // Variante de pruebas: el guion rellena el formulario sin leer la imagen.
      if (const bool.fromEnvironment('RENSI_QA')) {
        debugPrint(
          'RENSI_QA {"ev":"SETUP","code":"${server.code}",'
          '"port":${server.port}}',
        );
      }
      setState(() => _server = server);
      _patience = Timer(widget.patience, () {
        if (mounted && !_visited) setState(() => _slow = true);
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// El teléfono tiene que recibir la respuesta antes de cerrar el servidor.
  void _finish(Playlist playlist) {
    if (_finished) return;
    _finished = true;
    Timer(const Duration(milliseconds: 600), () {
      if (mounted) Navigator.of(context).pop(playlist);
    });
  }

  Future<String?> _savePlaylist(SetupRequest r) async {
    if (_finished) return null;
    if (r.isXtream) {
      final error = await widget.checkAccount(r);
      if (error != null) return error;
    }
    if (!mounted) return 'other';
    // Repetir nombre no debe obligar a volver a escribirlo todo.
    final taken = {
      for (final p in await PlaylistService.getPlaylists())
        p.name.toLowerCase(),
    };
    final base = r.name.length < 2 ? 'Rensi' : r.name;
    var name = base;
    for (var i = 2; taken.contains(name.toLowerCase()); i++) {
      name = '$base $i';
    }
    final playlist = await _playlists.createPlaylist(
      name: name,
      type: r.isXtream ? PlaylistType.xtream : PlaylistType.m3u,
      url: r.url,
      username: r.isXtream ? r.username : null,
      password: r.isXtream ? r.password : null,
    );
    if (playlist == null) return 'other';
    _finish(playlist);
    return null;
  }

  Future<String?> _restore(Uint8List bytes, String password) async {
    if (_finished) return null;
    try {
      await BackupService.importBytes(
        bytes,
        passphrase: password.isEmpty ? null : password,
      );
    } on BackupFormatException catch (e) {
      return e.code.startsWith('backup_passphrase')
          ? 'backup_password'
          : 'file';
    } catch (_) {
      return 'file';
    }
    PlaylistService.invalidateCache();
    final all = await PlaylistService.getPlaylists();
    if (all.isEmpty || !mounted) return 'file';
    await applyRestoredAppearance(context);
    final last = await UserPreferences.getLastPlaylist();
    _finish(all.firstWhere((p) => p.id == last, orElse: () => all.first));
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final loc = context.loc;
    final m = RensiMetrics.of(context);
    final server = _server;
    return RensiScreen(
      appBar: m.isTv ? null : AppBar(title: Text(loc.dia_phone_title)),
      child: SafeArea(
        child: _failed
            ? RensiStateView.error(
                icon: RensiIcons.offline,
                title: loc.dia_no_lan_title,
                message: loc.dia_no_lan,
                onAction: _start,
                secondaryLabel: loc.dia_other_ways,
                onSecondary: () => Navigator.of(context).pop(),
              )
            : server == null
            ? Center(
                child: RensiLoadingDots(color: RensiColors.of(context).text2),
              )
            : _content(context, server, m),
      ),
    );
  }

  Widget _content(
    BuildContext context,
    LocalSetupServer server,
    RensiMetrics m,
  ) {
    final loc = context.loc;
    final t = RensiType.of(context);
    final c = RensiColors.of(context);
    final body = t.bodyLarge.copyWith(color: c.text2);
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final qr = RensiQr('${server.qrUri}', size: wide ? 260 : 220);
    final steps = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (m.isTv) ...[
          Text(loc.dia_phone_title, style: t.title),
          const SizedBox(height: RensiSpace.s4),
        ],
        Text(loc.dia_phone_step1, style: body),
        const SizedBox(height: RensiSpace.s3),
        Text(loc.dia_phone_step2, style: body),
        const SizedBox(height: RensiSpace.s1),
        Text(
          '${server.uri}',
          textDirection: TextDirection.ltr,
          style: t.heading.copyWith(color: c.text),
        ),
        const SizedBox(height: RensiSpace.s4),
        Text(loc.dia_phone_code, style: body),
        const SizedBox(height: RensiSpace.s2),
        RensiCodeBoxes(server.code),
        const SizedBox(height: RensiSpace.s4),
        Semantics(
          liveRegion: true,
          child: Text(
            _visited
                ? loc.dia_phone_connected
                : _slow
                ? loc.dia_phone_slow
                : loc.dia_phone_waiting,
            style: t.body.copyWith(color: _visited ? c.accentText : c.text2),
          ),
        ),
        const SizedBox(height: RensiSpace.s4),
        RensiButton(
          key: const ValueKey('f:telefono:otras'),
          label: loc.dia_other_ways,
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
    );
    return Center(
      child: SingleChildScrollView(
        padding: m.screenPadding,
        child: wide
            ? ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Row(
                  children: [
                    qr,
                    const SizedBox(width: RensiSpace.s7),
                    Expanded(child: steps),
                  ],
                ),
              )
            : Column(
                children: [
                  qr,
                  const SizedBox(height: RensiSpace.s5),
                  steps,
                ],
              ),
      ),
    );
  }
}

/// Idioma y tema recién restaurados, sin tener que reabrir la app.
Future<void> applyRestoredAppearance(BuildContext context) async {
  final locale = context.read<LocaleProvider>();
  final theme = context.read<ThemeProvider>();
  final code = await UserPreferences.getLocale();
  if (code != null && code.isNotEmpty) await locale.setLocale(Locale(code));
  await theme.setTheme(await UserPreferences.getThemeMode());
  await theme.setAmoled(await UserPreferences.getAmoled());
  final accent = await UserPreferences.getAccentId();
  await theme.setAccent(
    AppThemes.accents.firstWhere(
      (a) => a.id == accent,
      orElse: () => AppThemes.defaultAccent,
    ),
  );
  await RensiDisplay.instance.load();
}
