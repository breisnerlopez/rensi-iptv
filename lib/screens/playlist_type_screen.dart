import 'package:rensi_iptv/screens/companion/companion_marks.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:rensi_iptv/design/design.dart';
import 'package:rensi_iptv/design/drive_connect.dart';
import 'package:rensi_iptv/l10n/localization_extension.dart';
import 'package:rensi_iptv/screens/drive/drive_library_screen.dart';
import 'package:rensi_iptv/screens/m3u/new_m3u_playlist_screen.dart';
import 'package:rensi_iptv/screens/xtream-codes/new_xtream_code_playlist_screen.dart';
import 'package:rensi_iptv/services/drive/drive_service.dart';

/// Primer paso del alta: ¿Xtream Codes o M3U? Lado a lado donde cabe, apiladas
/// en el teléfono.
class PlaylistTypeScreen extends StatefulWidget {
  const PlaylistTypeScreen({super.key});

  @override
  State<PlaylistTypeScreen> createState() => _PlaylistTypeScreenState();
}

class _PlaylistTypeScreenState extends State<PlaylistTypeScreen> {
  /// Compilada sin acceso a Google, no se ofrece lo que no se puede usar.
  bool _drive = false;

  @override
  void initState() {
    super.initState();
    unawaited(DriveService.instance().then((s) {
      if (mounted && (s.config.libraryAvailable || s.config.linksAvailable)) {
        setState(() => _drive = true);
      }
    }, onError: (_) {}));
  }

  @override
  Widget build(BuildContext context) {
    final tv = RensiFormFactor.of(context).isTv;
    // Dar de alta una lista (y sus claves) es cosa de quien está delante de
    // la TV: desde el móvil solo se escribe en el campo que él enfoque.
    return TvOnlyScreen(
      reason: 'listas:alta',
      allowsText: true,
      child: RensiScreen(
        appBar: tv
            ? null
            : AppBar(
                title: Text(context.loc.create_new_playlist,
                    style: RensiType.of(context).title),
              ),
        child: Builder(builder: _content),
      ),
    );
  }

  Widget _content(BuildContext context) {
    final c = RensiColors.of(context);
    final t = RensiType.of(context);
    final m = RensiMetrics.of(context);

    void open(Widget screen) => Navigator.push(
        context, MaterialPageRoute<void>(builder: (_) => screen));

    final choices = [
      _TypeChoice(
        key: const ValueKey('f:tipo:xtream'),
        title: 'Xtream Codes',
        support: context.loc.xtream_code_title,
        icon: RensiIcons.live,
        autofocus: m.isTv,
        onPressed: () => open(const NewXtreamCodePlaylistScreen()),
      ),
      _TypeChoice(
        key: const ValueKey('f:tipo:m3u'),
        title: context.loc.dat_type_m3u,
        support: context.loc.m3u_playlist_title,
        icon: RensiIcons.source,
        onPressed: () => open(const NewM3uPlaylistScreen()),
      ),
      if (_drive)
        _TypeChoice(
          key: const ValueKey('f:tipo:drive'),
          title: 'Google Drive',
          support: context.loc.drv_src_type_help,
          icon: DriveIcons.folder,
          onPressed: () => open(const DriveSourceScreen()),
        ),
    ];

    return SingleChildScrollView(
      padding: m.screenPadding,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 848),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (m.isTv) const SizedBox(height: RensiSpace.s7),
              Text(context.loc.select_playlist_type,
                  style: t.display.copyWith(color: c.text)),
              const SizedBox(height: RensiSpace.s2),
              Text(context.loc.select_playlist_message,
                  style: t.bodyLarge.copyWith(color: c.text2)),
              const SizedBox(height: RensiSpace.s5),
              if (m.formFactor == RensiFormFactor.phone)
                for (final choice in choices)
                  Padding(
                    padding: EdgeInsets.only(bottom: m.cardGap),
                    child: choice,
                  )
              else
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (i, choice) in choices.indexed) ...[
                        if (i > 0) SizedBox(width: m.cardGap),
                        Expanded(child: choice),
                      ],
                    ],
                  ),
                ),
              const SizedBox(height: RensiSpace.s5),
              Row(
                children: [
                  Icon(RensiIcons.lock, size: m.iconSize, color: c.text3),
                  const SizedBox(width: RensiSpace.s2),
                  Expanded(
                    child: Text(context.loc.select_playlist_type_footer,
                        style: t.label.copyWith(color: c.text3)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypeChoice extends StatelessWidget {
  const _TypeChoice({
    super.key,
    required this.title,
    required this.support,
    required this.icon,
    required this.onPressed,
    this.autofocus = false,
  });

  final String title, support;
  final IconData icon;
  final VoidCallback onPressed;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final t = RensiType.of(context);
    return RensiFocusable(
      autofocus: autofocus,
      onPressed: onPressed,
      radius: RensiRadius.container,
      fill: RensiColors.of(context).surface2,
      child: Padding(
        padding: const EdgeInsets.all(RensiSpace.s5),
        child: Builder(builder: (context) {
          final tone = RensiTone.of(context);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: tone.accent),
              const SizedBox(height: RensiSpace.s4),
              Text(title, style: t.title.copyWith(color: tone.primary)),
              const SizedBox(height: RensiSpace.s1),
              Text(support,
                  style: t.bodyLarge.copyWith(color: tone.secondary)),
            ],
          );
        }),
      ),
    );
  }
}
